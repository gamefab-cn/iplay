extends Node

signal torrent_loading(message: String)
signal torrent_ready(torrent_id: String, items: Array, subtitles: Array)
signal torrent_failed(message: String)
signal stats_updated(torrent_id: String, stats: Dictionary)
signal subtitle_ready(torrent_id: String, local_path: String)

const BT_URI_PREFIX := "bt://"
const POLL_STATS_INTERVAL_MSEC := 600

var _media: Object
var _runtime_dir := ""
var _mutex := Mutex.new()
var _worker: Thread

var _running := false
var _stop_requested := false
var _generation := 0

var _bt_pid: int = 0
var _bt_port: int = 0
var _bt_token := ""
var _bt_mode := ""
var _port_file := ""

var _pending_open_source := ""
var _pending_open_private := false
var _has_pending_open := false

var _active_torrent_id := ""
var _active_file_index := -1
var _active_paused := false
var _playback_dirty := false

var _pending_sub_torrent_id := ""
var _pending_sub_file_index := -1
var _pending_sub_name := ""
var _has_pending_sub := false

var _torrent_meta: Dictionary = {} # torrent_id -> { "files": Array, "subtitles": Array }
var _temp_sub_files: PackedStringArray = PackedStringArray()
var _events: Array[Dictionary] = []


static func is_bt_uri(path: String) -> bool:
	return path.begins_with(BT_URI_PREFIX)


static func is_bt_source(path: String) -> bool:
	var low := path.strip_edges().to_lower()
	return low.begins_with("magnet:") or low.ends_with(".torrent") or low.begins_with(BT_URI_PREFIX)


static func parse_bt_uri(uri: String) -> Dictionary:
	if not is_bt_uri(uri):
		return {}
	var body := uri.substr(BT_URI_PREFIX.length())
	var slash := body.find("/")
	if slash <= 0:
		return {}
	var tid := body.substr(0, slash)
	var rest := body.substr(slash + 1)
	var slash2 := rest.find("/")
	var idx_str := rest.substr(0, slash2) if slash2 >= 0 else rest
	if not idx_str.is_valid_int():
		return {}
	return {
		"torrent_id": tid,
		"file_index": int(idx_str),
		"name": rest.substr(slash2 + 1) if slash2 >= 0 else "",
	}


static func make_bt_uri(torrent_id: String, file_index: int, display_name: String) -> String:
	return "%s%s/%d/%s" % [BT_URI_PREFIX, torrent_id, file_index, display_name]


func setup(media: Object, runtime_dir: String) -> void:
	_media = media
	_runtime_dir = runtime_dir


func has_binary() -> bool:
	return FileAccess.file_exists(_bt_exe_path())


func _process(_delta: float) -> void:
	var batch: Array[Dictionary] = []
	_mutex.lock()
	if not _events.is_empty():
		batch = _events.duplicate()
		_events.clear()
	_mutex.unlock()

	for ev in batch:
		match str(ev.get("type", "")):
			"loading":
				torrent_loading.emit(str(ev.get("message", "")))
			"ready":
				torrent_ready.emit(
					str(ev.get("torrent_id", "")),
					ev.get("items", []),
					ev.get("subtitles", []),
				)
			"failed":
				torrent_failed.emit(str(ev.get("message", "")))
			"stats":
				stats_updated.emit(str(ev.get("torrent_id", "")), ev.get("stats", {}))
			"subtitle":
				subtitle_ready.emit(str(ev.get("torrent_id", "")), str(ev.get("path", "")))


func _exit_tree() -> void:
	shutdown()


func shutdown() -> void:
	_mutex.lock()
	_stop_requested = true
	_generation += 1
	_has_pending_open = false
	_has_pending_sub = false
	_active_torrent_id = ""
	_mutex.unlock()
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
	_worker = null
	_running = false
	_stop_sidecar()
	_cleanup_temp_subtitles()


func on_privacy_changed(private_mode: bool) -> void:
	var need_restart := false
	_mutex.lock()
	var target_mode := "private" if private_mode else "ephemeral"
	if _bt_pid > 0 and _bt_mode != target_mode:
		need_restart = true
	_active_torrent_id = ""
	_active_file_index = -1
	_has_pending_open = false
	_generation += 1
	_mutex.unlock()
	if need_restart:
		shutdown()


func open_source(source: String, private_mode: bool) -> void:
	var cleaned := source.strip_edges()
	if cleaned.is_empty():
		return
	if not has_binary():
		torrent_failed.emit("未找到 BT 流媒体组件 iplay-bt.exe")
		return
	_mutex.lock()
	_pending_open_source = cleaned
	_pending_open_private = private_mode
	_has_pending_open = true
	_generation += 1
	_mutex.unlock()
	_ensure_worker_started()


func set_active_stream(bt_uri: String, paused: bool) -> void:
	var parsed := parse_bt_uri(bt_uri)
	_mutex.lock()
	if parsed.is_empty():
		_active_torrent_id = ""
		_active_file_index = -1
		_active_paused = true
	else:
		_active_torrent_id = str(parsed["torrent_id"])
		_active_file_index = int(parsed["file_index"])
		_active_paused = paused
		_playback_dirty = true
	_mutex.unlock()


func update_paused(paused: bool) -> void:
	_mutex.lock()
	if not _active_torrent_id.is_empty() and _active_paused != paused:
		_active_paused = paused
		_playback_dirty = true
	_mutex.unlock()


func get_stream_url(bt_uri: String) -> String:
	var parsed := parse_bt_uri(bt_uri)
	if parsed.is_empty():
		return ""
	_mutex.lock()
	var port := _bt_port
	var token := _bt_token
	_mutex.unlock()
	if port <= 0 or token.is_empty():
		return ""
	return "http://127.0.0.1:%d/v1/torrents/%s/stream/%d?token=%s" % [
		port,
		str(parsed["torrent_id"]),
		int(parsed["file_index"]),
		token,
	]


func request_matching_subtitle(bt_uri: String) -> void:
	var parsed := parse_bt_uri(bt_uri)
	if parsed.is_empty():
		return
	var tid := str(parsed["torrent_id"])
	var video_name := str(parsed["name"]).get_basename().to_lower()
	_mutex.lock()
	var meta: Dictionary = _torrent_meta.get(tid, {})
	var subs: Array = meta.get("subtitles", [])
	var chosen: Dictionary = {}
	for sub in subs:
		if not (sub is Dictionary):
			continue
		var sname := str(sub.get("name", "")).get_basename().to_lower()
		if not video_name.is_empty() and (sname == video_name or sname.begins_with(video_name + ".")):
			chosen = sub
			break
	if chosen.is_empty() and subs.size() == 1 and subs[0] is Dictionary:
		chosen = subs[0]
	if not chosen.is_empty():
		_pending_sub_torrent_id = tid
		_pending_sub_file_index = int(chosen.get("index", -1))
		_pending_sub_name = str(chosen.get("name", "subtitle.srt"))
		_has_pending_sub = _pending_sub_file_index >= 0
	_mutex.unlock()


func _ensure_worker_started() -> void:
	if _running and _worker != null and _worker.is_started():
		return
	_mutex.lock()
	_stop_requested = false
	_mutex.unlock()
	_running = true
	_worker = Thread.new()
	_worker.start(_worker_loop)


func _worker_loop() -> void:
	var last_stats_msec := 0
	while true:
		_mutex.lock()
		var stop := _stop_requested
		var has_open := _has_pending_open
		var open_src := _pending_open_source
		var open_priv := _pending_open_private
		if has_open:
			_has_pending_open = false
		var has_sub := _has_pending_sub
		var sub_tid := _pending_sub_torrent_id
		var sub_idx := _pending_sub_file_index
		var sub_name := _pending_sub_name
		if has_sub:
			_has_pending_sub = false
		var active_tid := _active_torrent_id
		var active_idx := _active_file_index
		var active_paused := _active_paused
		var dirty := _playback_dirty
		if dirty:
			_playback_dirty = false
		var gen := _generation
		_mutex.unlock()

		if stop:
			break

		if has_open:
			_handle_open_source(open_src, open_priv, gen)
			last_stats_msec = 0
			continue

		if dirty and not active_tid.is_empty():
			var body := JSON.stringify({
				"file_index": active_idx,
				"paused": active_paused,
			}).to_utf8_buffer()
			_api_request(HTTPClient.METHOD_POST, "/v1/torrents/%s/playback" % active_tid, body, 3000, gen)

		if has_sub and not sub_tid.is_empty() and sub_idx >= 0:
			_handle_fetch_subtitle(sub_tid, sub_idx, sub_name, gen)

		var now := Time.get_ticks_msec()
		if not active_tid.is_empty() and now - last_stats_msec >= POLL_STATS_INTERVAL_MSEC:
			last_stats_msec = now
			var res := _api_request(HTTPClient.METHOD_GET, "/v1/torrents/%s/stats" % active_tid, PackedByteArray(), 2500, gen)
			if int(res.get("code", 0)) == 200:
				var parsed: Variant = JSON.parse_string(str(res.get("body_text", "")))
				if parsed is Dictionary:
					_push_event({"type": "stats", "torrent_id": active_tid, "stats": parsed})

		OS.delay_msec(100)


func _handle_open_source(source: String, private_mode: bool, gen: int) -> void:
	_push_event({"type": "loading", "message": "正在启动 BT 流媒体引擎…"})
	var target_mode := "private" if private_mode else "ephemeral"
	if not _ensure_sidecar(target_mode, gen):
		if not _should_abort(gen):
			_push_event({"type": "failed", "message": "无法启动 BT 流媒体引擎"})
		return

	var payload: Dictionary = {}
	if source.to_lower().begins_with("magnet:"):
		payload["uri"] = source
	elif FileAccess.file_exists(source):
		var raw := FileAccess.get_file_as_bytes(source)
		if raw.is_empty():
			_push_event({"type": "failed", "message": "种子文件为空或无法读取"})
			return
		payload["torrent_base64"] = Marshalls.raw_to_base64(raw)
	else:
		_push_event({"type": "failed", "message": "不支持的 BT 链接或找不到种子文件"})
		return

	_push_event({"type": "loading", "message": "正在解析种子元数据…"})
	var body := JSON.stringify(payload).to_utf8_buffer()
	var add_res := _api_request(HTTPClient.METHOD_POST, "/v1/torrents", body, 10000, gen)
	if _should_abort(gen):
		return
	if int(add_res.get("code", 0)) != 200:
		var err_msg := _extract_error(str(add_res.get("body_text", "")), "添加 BT 任务失败")
		_push_event({"type": "failed", "message": err_msg})
		return

	var info: Variant = JSON.parse_string(str(add_res.get("body_text", "")))
	if not (info is Dictionary):
		_push_event({"type": "failed", "message": "BT 引擎返回了无效响应"})
		return
	var tid := str(info.get("id", ""))
	if tid.is_empty():
		_push_event({"type": "failed", "message": "未能获取种子 InfoHash"})
		return

	# Poll metadata until ready (up to 60s for cold magnets over DHT/trackers).
	var deadline := Time.get_ticks_msec() + 60000
	while str(info.get("state", "")) != "ready":
		if _should_abort(gen):
			return
		if Time.get_ticks_msec() >= deadline:
			_push_event({"type": "failed", "message": "获取磁力链接元数据超时，请检查网络或更换热门资源"})
			return
		var stats_res := _api_request(HTTPClient.METHOD_GET, "/v1/torrents/%s/stats" % tid, PackedByteArray(), 2500, gen)
		if int(stats_res.get("code", 0)) == 200:
			var st: Variant = JSON.parse_string(str(stats_res.get("body_text", "")))
			if st is Dictionary:
				var peers := int(st.get("peers_total", 0))
				_push_event({"type": "loading", "message": "正在获取种子元数据…（已发现 %d 个节点）" % peers})
		OS.delay_msec(400)
		var info_res := _api_request(HTTPClient.METHOD_GET, "/v1/torrents/%s" % tid, PackedByteArray(), 3000, gen)
		if int(info_res.get("code", 0)) == 200:
			var next_info: Variant = JSON.parse_string(str(info_res.get("body_text", "")))
			if next_info is Dictionary:
				info = next_info

	var files: Array = info.get("files", [])
	var playable: Array = []
	var subs: Array = []
	for f in files:
		if not (f is Dictionary):
			continue
		var kind := str(f.get("media_kind", "other"))
		var is_sample := bool(f.get("is_sample", false))
		if kind == "subtitle":
			subs.append(f)
		elif (kind == "video" or kind == "audio") and not is_sample:
			playable.append(f)

	if playable.is_empty():
		# Fall back to include sample videos if nothing else matched.
		for f in files:
			if f is Dictionary and str(f.get("media_kind", "")) in ["video", "audio"]:
				playable.append(f)

	if playable.is_empty():
		_push_event({"type": "failed", "message": "种子中未找到可播放的音视频文件"})
		return

	playable.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
		return str(a.get("path", "")).naturalnocasecmp_to(str(b.get("path", ""))) < 0
	)

	var items: Array = []
	for f in playable:
		var idx := int(f.get("index", 0))
		var name := str(f.get("name", "media"))
		items.append({
			"uri": make_bt_uri(tid, idx, name),
			"name": name,
			"path": str(f.get("path", name)),
			"index": idx,
			"length": int(f.get("length", 0)),
			"media_kind": str(f.get("media_kind", "video")),
		})

	_mutex.lock()
	_torrent_meta[tid] = {"files": items, "subtitles": subs}
	_mutex.unlock()
	_push_event({
		"type": "ready",
		"torrent_id": tid,
		"items": items,
		"subtitles": subs,
	})


func _handle_fetch_subtitle(tid: String, file_idx: int, file_name: String, gen: int) -> void:
	var res := _api_request(HTTPClient.METHOD_GET, "/v1/torrents/%s/subtitle/%d" % [tid, file_idx], PackedByteArray(), 16000, gen)
	if _should_abort(gen) or int(res.get("code", 0)) != 200:
		return
	var raw: PackedByteArray = res.get("body_bytes", PackedByteArray())
	if raw.is_empty():
		return
	var sub_dir := ProjectSettings.globalize_path("user://bt_subs")
	DirAccess.make_dir_recursive_absolute(sub_dir)
	var ext := file_name.get_extension().to_lower()
	if ext.is_empty():
		ext = "srt"
	var out_path := sub_dir.path_join("%s_%d.%s" % [tid.substr(0, 12), file_idx, ext])
	var f := FileAccess.open(out_path, FileAccess.WRITE)
	if f == null:
		return
	f.store_buffer(raw)
	f.close()
	_mutex.lock()
	if not _temp_sub_files.has(out_path):
		_temp_sub_files.append(out_path)
	_mutex.unlock()
	_push_event({"type": "subtitle", "torrent_id": tid, "path": out_path})


func _ensure_sidecar(mode: String, gen: int) -> bool:
	_mutex.lock()
	var pid := _bt_pid
	var cur_mode := _bt_mode
	_mutex.unlock()

	if pid > 0 and cur_mode == mode and _media != null and bool(_media.is_process_alive(pid)):
		return true

	_stop_sidecar()
	var exe := _bt_exe_path()
	if not FileAccess.file_exists(exe):
		return false

	var user_dir := ProjectSettings.globalize_path("user://")
	var port_file := user_dir.path_join("bt_runtime_%d.json" % OS.get_process_id())
	if FileAccess.file_exists(port_file):
		DirAccess.remove_absolute(port_file)

	var cache_dir := user_dir.path_join("bt_cache")
	var args := PackedStringArray([
		"--listen", "127.0.0.1:0",
		"--port-file", port_file,
		"--parent-pid", str(OS.get_process_id()),
		"--mode", mode,
		"--cache-dir", cache_dir,
		"--cache-limit-mb", "4096",
		"--mem-limit-mb", "512",
	])
	var new_pid: int = int(_media.spawn_hidden(exe, args, exe.get_base_dir()))
	if new_pid <= 0:
		return false

	var deadline := Time.get_ticks_msec() + 15000
	var bound_port := 0
	var bound_token := ""
	while Time.get_ticks_msec() < deadline:
		if _should_abort(gen):
			_media.terminate_process(new_pid)
			return false
		if not bool(_media.is_process_alive(new_pid)):
			return false
		if FileAccess.file_exists(port_file):
			var text := FileAccess.get_file_as_string(port_file)
			var parsed: Variant = JSON.parse_string(text)
			if parsed is Dictionary:
				bound_port = int(parsed.get("port", 0))
				bound_token = str(parsed.get("token", ""))
				if bound_port > 0 and not bound_token.is_empty():
					break
		OS.delay_msec(80)

	if bound_port <= 0 or bound_token.is_empty():
		_media.terminate_process(new_pid)
		return false

	_mutex.lock()
	_bt_pid = new_pid
	_bt_port = bound_port
	_bt_token = bound_token
	_bt_mode = mode
	_port_file = port_file
	_mutex.unlock()

	var health := _api_request(HTTPClient.METHOD_GET, "/health", PackedByteArray(), 3000, gen)
	if int(health.get("code", 0)) != 200:
		_stop_sidecar()
		return false
	return true


func _stop_sidecar() -> void:
	_mutex.lock()
	var pid := _bt_pid
	var port := _bt_port
	var token := _bt_token
	var pf := _port_file
	_bt_pid = 0
	_bt_port = 0
	_bt_token = ""
	_bt_mode = ""
	_port_file = ""
	_mutex.unlock()

	if port > 0 and not token.is_empty():
		_raw_http_request(port, token, HTTPClient.METHOD_POST, "/v1/shutdown", PackedByteArray(), 1200, -1)
	if pid > 0 and _media != null:
		_media.terminate_process(pid)
	if not pf.is_empty() and FileAccess.file_exists(pf):
		DirAccess.remove_absolute(pf)


func _cleanup_temp_subtitles() -> void:
	_mutex.lock()
	var files := _temp_sub_files.duplicate()
	_temp_sub_files.clear()
	_mutex.unlock()
	for p in files:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)


func _bt_exe_path() -> String:
	var candidates := [
		_runtime_dir.path_join("bt").path_join("iplay-bt.exe"),
		_runtime_dir.path_join("iplay-bt.exe"),
		ProjectSettings.globalize_path("res://../.build/bt-runtime/iplay-bt.exe"),
	]
	for c in candidates:
		if FileAccess.file_exists(c):
			return c
	return candidates[0]


func _should_abort(gen: int) -> bool:
	_mutex.lock()
	var abort := _stop_requested or (gen >= 0 and gen != _generation)
	_mutex.unlock()
	return abort


func _push_event(ev: Dictionary) -> void:
	_mutex.lock()
	_events.append(ev)
	_mutex.unlock()


func _api_request(method: int, path: String, body: PackedByteArray, timeout_ms: int, gen: int) -> Dictionary:
	_mutex.lock()
	var port := _bt_port
	var token := _bt_token
	_mutex.unlock()
	if port <= 0:
		return {"code": 0}
	return _raw_http_request(port, token, method, path, body, timeout_ms, gen)


func _raw_http_request(port: int, token: String, method: int, path: String, body: PackedByteArray, timeout_ms: int, gen: int) -> Dictionary:
	var client := HTTPClient.new()
	if client.connect_to_host("127.0.0.1", port) != OK:
		return {"code": 0}
	var deadline := Time.get_ticks_msec() + timeout_ms
	while client.get_status() in [HTTPClient.STATUS_CONNECTING, HTTPClient.STATUS_RESOLVING]:
		if _should_abort(gen) or Time.get_ticks_msec() >= deadline:
			client.close()
			return {"code": 0}
		client.poll()
		OS.delay_msec(10)
	if client.get_status() != HTTPClient.STATUS_CONNECTED:
		client.close()
		return {"code": 0}

	var headers := PackedStringArray([
		"Host: 127.0.0.1:%d" % port,
		"Connection: close",
	])
	if not token.is_empty():
		headers.append("Authorization: Bearer " + token)
	if not body.is_empty():
		headers.append("Content-Type: application/json")
		headers.append("Content-Length: %d" % body.size())

	if client.request_raw(method, path, headers, body) != OK:
		client.close()
		return {"code": 0}

	while client.get_status() == HTTPClient.STATUS_REQUESTING:
		if _should_abort(gen) or Time.get_ticks_msec() >= deadline:
			client.close()
			return {"code": 0}
		client.poll()
		OS.delay_msec(10)

	var code := client.get_response_code()
	var resp_bytes := PackedByteArray()
	while client.get_status() == HTTPClient.STATUS_BODY:
		if _should_abort(gen) or Time.get_ticks_msec() >= deadline:
			client.close()
			return {"code": 0}
		client.poll()
		var chunk := client.read_response_body_chunk()
		if not chunk.is_empty():
			resp_bytes.append_array(chunk)
		else:
			OS.delay_msec(5)
	client.close()
	return {
		"code": code,
		"body_bytes": resp_bytes,
		"body_text": resp_bytes.get_string_from_utf8(),
	}


func _extract_error(body_text: String, fallback: String) -> String:
	var parsed: Variant = JSON.parse_string(body_text)
	if parsed is Dictionary and parsed.has("error"):
		return str(parsed["error"])
	return fallback
