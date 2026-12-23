extends Node

signal status_changed(message: String, warning: bool)

const SubtitleModels = preload("res://subtitle_models.gd")

const CHUNK_SECONDS := 6.0
const LOOKAHEAD_CHUNKS := 4
const CUE_TAIL_HOLD := 0.25
const SILENCE_RMS_THRESHOLD := 0.008
const MAX_CUES := 600

var _media: Object
var _runtime_dir := ""
var _mutex := Mutex.new()
var _worker: Thread

var _running := false
var _stop_requested := false
var _generation := 0

var _media_path := ""
var _media_duration := 0.0
var _playback_pos := 0.0
var _target_lang := "off"
var _whisper_model := ""
var _translator_model := ""

var _cues: Array = []
var _translated_chunks: Dictionary = {}
var _raw_chunks: Dictionary = {}

var _whisper_pid: int = 0
var _whisper_port: int = 0
var _loaded_whisper_model := ""

var _llama_pid: int = 0
var _llama_port: int = 0
var _loaded_llama_model := ""

var _pending_status := ""
var _pending_status_warning := false
var _has_pending_status := false


func setup(media: Object, runtime_dir: String) -> void:
	_media = media
	_runtime_dir = runtime_dir


func _process(_delta: float) -> void:
	var msg := ""
	var warn := false
	var emit_it := false
	_mutex.lock()
	if _has_pending_status:
		msg = _pending_status
		warn = _pending_status_warning
		_has_pending_status = false
		emit_it = true
	_mutex.unlock()
	if emit_it:
		status_changed.emit(msg, warn)


func _exit_tree() -> void:
	shutdown()


func shutdown() -> void:
	_mutex.lock()
	_stop_requested = true
	_generation += 1
	_mutex.unlock()
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
	_worker = null
	_running = false
	_stop_servers()
	_cleanup_temp_wav()


func configure(target_lang: String, whisper_model: String, translator_model: String) -> void:
	var lang_changed := false
	_mutex.lock()
	lang_changed = (_target_lang != target_lang)
	_target_lang = target_lang
	_whisper_model = whisper_model
	_translator_model = translator_model
	if lang_changed:
		_cues.clear()
		_translated_chunks.clear()
		_generation += 1
	_mutex.unlock()

	if target_lang == "off":
		_stop_worker_and_servers()
	else:
		_ensure_worker_started()


func set_media(path: String, duration: float = 0.0) -> void:
	_mutex.lock()
	if _media_path != path:
		_media_path = path
		_media_duration = duration
		_playback_pos = 0.0
		_cues.clear()
		_translated_chunks.clear()
		_raw_chunks.clear()
		_generation += 1
	elif duration > 0.0:
		_media_duration = duration
	_mutex.unlock()


func clear_media() -> void:
	_mutex.lock()
	_media_path = ""
	_media_duration = 0.0
	_playback_pos = 0.0
	_cues.clear()
	_translated_chunks.clear()
	_raw_chunks.clear()
	_generation += 1
	_mutex.unlock()


func update_playback(position: float, duration: float) -> void:
	_mutex.lock()
	_playback_pos = maxf(position, 0.0)
	if duration > 0.0:
		_media_duration = duration
	_mutex.unlock()


func get_subtitle_at(position: float) -> String:
	_mutex.lock()
	var text: String = lookup_cue_text(_cues, position)
	_mutex.unlock()
	return text


func is_active() -> bool:
	_mutex.lock()
	var active: bool = _target_lang != "off"
	_mutex.unlock()
	return active


func has_runtime_binaries() -> Dictionary:
	var whisper_exe: String = _whisper_exe_path()
	var llama_exe: String = _llama_exe_path()
	var ffmpeg_exe: String = _ffmpeg_exe_path()
	return {
		"ffmpeg": FileAccess.file_exists(ffmpeg_exe),
		"whisper": FileAccess.file_exists(whisper_exe),
		"llama": FileAccess.file_exists(llama_exe),
	}


func _ffmpeg_exe_path() -> String:
	return _runtime_dir.path_join("ffmpeg.exe")


func _whisper_exe_path() -> String:
	return _runtime_dir.path_join("ai").path_join("whisper").path_join("whisper-server.exe")


func _llama_exe_path() -> String:
	return _runtime_dir.path_join("ai").path_join("llama").path_join("llama-server.exe")


func _temp_wav_path() -> String:
	return OS.get_user_data_dir().path_join("iplay_live_chunk_%d.wav" % OS.get_process_id())


func _cleanup_temp_wav() -> void:
	var wav: String = _temp_wav_path()
	if FileAccess.file_exists(wav):
		DirAccess.remove_absolute(wav)


func _post_status(message: String, warning: bool = false) -> void:
	_mutex.lock()
	_pending_status = message
	_pending_status_warning = warning
	_has_pending_status = true
	_mutex.unlock()


func _ensure_worker_started() -> void:
	if _running and _worker != null and _worker.is_started():
		return
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
	_mutex.lock()
	_stop_requested = false
	_mutex.unlock()
	_running = true
	_worker = Thread.new()
	_worker.start(_worker_loop)


func _stop_worker_and_servers() -> void:
	_mutex.lock()
	_stop_requested = true
	_generation += 1
	_cues.clear()
	_translated_chunks.clear()
	_mutex.unlock()
	if _worker != null and _worker.is_started():
		_worker.wait_to_finish()
	_worker = null
	_running = false
	_stop_servers()
	_cleanup_temp_wav()


func _stop_servers() -> void:
	if _media != null:
		if _whisper_pid > 0:
			_media.terminate_process(_whisper_pid)
		if _llama_pid > 0:
			_media.terminate_process(_llama_pid)
	_whisper_pid = 0
	_whisper_port = 0
	_loaded_whisper_model = ""
	_llama_pid = 0
	_llama_port = 0
	_loaded_llama_model = ""


func _should_abort(expected_gen: int) -> bool:
	_mutex.lock()
	var abort: bool = _stop_requested or _generation != expected_gen or _target_lang == "off"
	_mutex.unlock()
	return abort


func _worker_loop() -> void:
	var notified_ready := false
	while true:
		_mutex.lock()
		var stop: bool = _stop_requested
		var gen: int = _generation
		var lang: String = _target_lang
		var media_path: String = _media_path
		var duration: float = _media_duration
		var pos: float = _playback_pos
		var w_model: String = _whisper_model
		var l_model: String = _translator_model
		_mutex.unlock()

		if stop or lang == "off":
			break
		if media_path.is_empty() or _media == null or w_model.is_empty():
			OS.delay_msec(150)
			continue
		var need_mt: bool = SubtitleModels.needs_translator(lang)
		if need_mt and l_model.is_empty():
			OS.delay_msec(200)
			continue

		if not _ensure_whisper_server(w_model, gen):
			if _should_abort(gen):
				continue
			OS.delay_msec(1500)
			continue

		if need_mt:
			if not _ensure_llama_server(l_model, gen):
				if _should_abort(gen):
					continue
				OS.delay_msec(1500)
				continue

		if not notified_ready:
			notified_ready = true
			var info: Dictionary = SubtitleModels.get_language_info(lang)
			_post_status("实时离线字幕已就绪（%s）" % str(info.get("label", lang)), false)

		var is_http: bool = media_path.begins_with("http://") or media_path.begins_with("https://")
		var next_chunk: int = _pick_next_chunk(pos, duration, 2 if is_http else LOOKAHEAD_CHUNKS)
		if next_chunk < 0:
			OS.delay_msec(180)
			continue

		_process_chunk(next_chunk, media_path, duration, lang, gen)
	_running = false


func _pick_next_chunk(pos: float, duration: float, lookahead: int = LOOKAHEAD_CHUNKS) -> int:
	var base_chunk: int = maxi(0, int(floor(pos / CHUNK_SECONDS)))
	var max_chunk: int = -1
	if duration > 0.0:
		max_chunk = int(floor(maxf(duration - 0.1, 0.0) / CHUNK_SECONDS))
	_mutex.lock()
	for offset in range(lookahead):
		var idx: int = base_chunk + offset
		if max_chunk >= 0 and idx > max_chunk:
			break
		if not _translated_chunks.has(idx):
			_mutex.unlock()
			return idx
	_mutex.unlock()
	return -1


func _process_chunk(chunk_idx: int, media_path: String, duration: float, target_lang: String, gen: int) -> void:
	var start_sec: float = float(chunk_idx) * CHUNK_SECONDS
	var chunk_dur: float = CHUNK_SECONDS
	if duration > 0.0:
		chunk_dur = minf(CHUNK_SECONDS, maxf(duration - start_sec, 0.0))
	if chunk_dur < 0.25:
		_mark_chunk_done(chunk_idx, gen)
		return

	var cached_raw: Variant = null
	_mutex.lock()
	if _raw_chunks.has(chunk_idx):
		cached_raw = _raw_chunks[chunk_idx]
	_mutex.unlock()

	var detected_lang := ""
	var raw_segments: Array = []

	if cached_raw is Dictionary:
		var raw_dict: Dictionary = cached_raw
		detected_lang = str(raw_dict.get("detected_language", ""))
		raw_segments = raw_dict.get("segments", [])
	else:
		var wav_path: String = _temp_wav_path()
		var ffmpeg_exe: String = _ffmpeg_exe_path()
		if not FileAccess.file_exists(ffmpeg_exe):
			_post_status("未找到 ffmpeg.exe，无法提取音频进行实时字幕识别", true)
			OS.delay_msec(2000)
			return
		var is_http: bool = media_path.begins_with("http://") or media_path.begins_with("https://")
		var args := PackedStringArray([
			"-v", "error", "-y",
			"-ss", "%.3f" % start_sec,
			"-t", "%.3f" % chunk_dur,
			"-i", media_path,
			"-vn", "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le",
			wav_path,
		])
		var timeout_ms: int = 25000 if is_http else 10000
		var exit_code: int = int(_media.run_hidden_sync(ffmpeg_exe, args, _runtime_dir, timeout_ms))
		if _should_abort(gen):
			return
		if exit_code != 0 or not FileAccess.file_exists(wav_path):
			if is_http:
				OS.delay_msec(1500)
				exit_code = int(_media.run_hidden_sync(ffmpeg_exe, args, _runtime_dir, timeout_ms))
				if _should_abort(gen):
					return
			if exit_code != 0 or not FileAccess.file_exists(wav_path):
				_mark_chunk_done(chunk_idx, gen)
				return
		var wav_bytes: PackedByteArray = FileAccess.get_file_as_bytes(wav_path)
		if wav_bytes.size() <= 44 or is_pcm_silent(wav_bytes, SILENCE_RMS_THRESHOLD):
			_store_raw_chunk(chunk_idx, {"detected_language": "", "segments": []}, gen)
			_mark_chunk_done(chunk_idx, gen)
			return

		var resp_json: String = _post_whisper_chunk(wav_bytes, gen)
		if _should_abort(gen):
			return
		if resp_json.is_empty():
			OS.delay_msec(300)
			return
		var parsed: Dictionary = parse_whisper_response(resp_json, start_sec)
		detected_lang = str(parsed.get("detected_language", ""))
		raw_segments = parsed.get("segments", [])
		_store_raw_chunk(chunk_idx, parsed, gen)

	var new_cues: Array = []
	var skip_translation: bool = not SubtitleModels.needs_translator(target_lang) \
			or SubtitleModels.matches_detected_language(target_lang, detected_lang)

	for seg_var in raw_segments:
		if _should_abort(gen):
			return
		if not (seg_var is Dictionary):
			continue
		var seg: Dictionary = seg_var
		var source_text: String = str(seg.get("text", "")).strip_edges()
		if source_text.is_empty():
			continue
		var final_text: String = source_text
		if not skip_translation:
			var translated: String = _translate_text(source_text, target_lang, gen)
			if _should_abort(gen):
				return
			if not translated.is_empty():
				final_text = translated
		new_cues.append({
			"start": float(seg.get("start", start_sec)),
			"end": float(seg.get("end", start_sec + chunk_dur)),
			"text": final_text,
			"source": source_text,
		})

	_commit_chunk_cues(chunk_idx, new_cues, gen)


func _store_raw_chunk(chunk_idx: int, raw_data: Dictionary, gen: int) -> void:
	_mutex.lock()
	if _generation == gen:
		_raw_chunks[chunk_idx] = raw_data
	_mutex.unlock()


func _mark_chunk_done(chunk_idx: int, gen: int) -> void:
	_mutex.lock()
	if _generation == gen:
		_translated_chunks[chunk_idx] = true
	_mutex.unlock()


func _commit_chunk_cues(chunk_idx: int, new_cues: Array, gen: int) -> void:
	_mutex.lock()
	if _generation == gen:
		_translated_chunks[chunk_idx] = true
		for cue in new_cues:
			_cues.append(cue)
		_cues.sort_custom(func(a: Dictionary, b: Dictionary) -> bool:
			return float(a.get("start", 0.0)) < float(b.get("start", 0.0))
		)
		while _cues.size() > MAX_CUES:
			_cues.pop_front()
	_mutex.unlock()


func _worker_threads_count() -> int:
	@warning_ignore("integer_division")
	var half: int = OS.get_processor_count() / 2
	return clampi(half, 2, 6)


func _find_free_port(start_port: int) -> int:
	var server := TCPServer.new()
	for p in range(start_port, start_port + 200):
		if server.listen(p, "127.0.0.1") == OK:
			server.stop()
			return p
	return 0


func _ensure_whisper_server(model_path: String, gen: int) -> bool:
	if _whisper_pid > 0 and _loaded_whisper_model == model_path and bool(_media.is_process_alive(_whisper_pid)):
		return true
	if _whisper_pid > 0:
		_media.terminate_process(_whisper_pid)
		_whisper_pid = 0
		_whisper_port = 0
		_loaded_whisper_model = ""
	var exe: String = _whisper_exe_path()
	if not FileAccess.file_exists(exe):
		_post_status("缺少离线语音引擎 whisper-server.exe", true)
		return false
	var port: int = _find_free_port(18610)
	if port <= 0:
		_post_status("无法分配本地端口以启动语音识别引擎", true)
		return false
	_post_status("正在加载本地离线语音模型…", false)
	var args := PackedStringArray([
		"--host", "127.0.0.1",
		"--port", str(port),
		"--model", model_path,
		"--threads", str(_worker_threads_count()),
		"--language", "auto",
	])
	var pid: int = int(_media.spawn_hidden(exe, args, exe.get_base_dir()))
	if pid <= 0:
		_post_status("启动本地语音识别引擎失败", true)
		return false
	_whisper_pid = pid
	_whisper_port = port
	_loaded_whisper_model = model_path
	if not _wait_for_health(port, pid, 45000, gen):
		if not _should_abort(gen):
			_post_status("本地语音识别引擎启动超时或模型文件异常", true)
		_media.terminate_process(_whisper_pid)
		_whisper_pid = 0
		_whisper_port = 0
		_loaded_whisper_model = ""
		return false
	return true


func _ensure_llama_server(model_path: String, gen: int) -> bool:
	if _llama_pid > 0 and _loaded_llama_model == model_path and bool(_media.is_process_alive(_llama_pid)):
		return true
	if _llama_pid > 0:
		_media.terminate_process(_llama_pid)
		_llama_pid = 0
		_llama_port = 0
		_loaded_llama_model = ""
	var exe: String = _llama_exe_path()
	if not FileAccess.file_exists(exe):
		_post_status("缺少离线翻译引擎 llama-server.exe", true)
		return false
	var port: int = _find_free_port(18820)
	if port <= 0:
		_post_status("无法分配本地端口以启动翻译引擎", true)
		return false
	_post_status("正在加载本地离线翻译模型…", false)
	var args := PackedStringArray([
		"--host", "127.0.0.1",
		"--port", str(port),
		"--model", model_path,
		"--ctx-size", "1024",
		"--parallel", "1",
		"--threads", str(_worker_threads_count()),
		"--no-webui",
	])
	var pid: int = int(_media.spawn_hidden(exe, args, exe.get_base_dir()))
	if pid <= 0:
		_post_status("启动本地离线翻译引擎失败", true)
		return false
	_llama_pid = pid
	_llama_port = port
	_loaded_llama_model = model_path
	if not _wait_for_health(port, pid, 60000, gen):
		if not _should_abort(gen):
			_post_status("本地离线翻译引擎启动超时或模型文件异常", true)
		_media.terminate_process(_llama_pid)
		_llama_pid = 0
		_llama_port = 0
		_loaded_llama_model = ""
		return false
	return true


func _wait_for_health(port: int, pid: int, timeout_ms: int, gen: int) -> bool:
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while Time.get_ticks_msec() < deadline:
		if _should_abort(gen):
			return false
		if not bool(_media.is_process_alive(pid)):
			return false
		var res: Dictionary = _local_http_request(port, HTTPClient.METHOD_GET, "/health", PackedStringArray(), PackedByteArray(), 1500, gen)
		if int(res.get("code", 0)) == 200:
			return true
		OS.delay_msec(150)
	return false


func _post_whisper_chunk(wav_bytes: PackedByteArray, gen: int) -> String:
	var boundary := "----iplayWhisperBoundary7f3a9c"
	var body := PackedByteArray()
	body.append_array(("--%s\r\nContent-Disposition: form-data; name=\"file\"; filename=\"chunk.wav\"\r\nContent-Type: audio/wav\r\n\r\n" % boundary).to_utf8_buffer())
	body.append_array(wav_bytes)
	body.append_array("\r\n".to_utf8_buffer())
	for pair in [
		["response_format", "verbose_json"],
		["temperature", "0.0"],
		["language", "auto"],
	]:
		body.append_array(("--%s\r\nContent-Disposition: form-data; name=\"%s\"\r\n\r\n%s\r\n" % [boundary, pair[0], pair[1]]).to_utf8_buffer())
	body.append_array(("--%s--\r\n" % boundary).to_utf8_buffer())

	var headers := PackedStringArray([
		"Content-Type: multipart/form-data; boundary=" + boundary,
		"Content-Length: " + str(body.size()),
	])
	var res: Dictionary = _local_http_request(_whisper_port, HTTPClient.METHOD_POST, "/inference", headers, body, 30000, gen)
	if int(res.get("code", 0)) != 200:
		return ""
	return str(res.get("body", ""))


func _translate_text(source_text: String, target_lang_code: String, gen: int) -> String:
	var payload: Dictionary = build_translation_payload(source_text, target_lang_code)
	var body: PackedByteArray = JSON.stringify(payload).to_utf8_buffer()
	var headers := PackedStringArray([
		"Content-Type: application/json",
		"Content-Length: " + str(body.size()),
	])
	var res: Dictionary = _local_http_request(_llama_port, HTTPClient.METHOD_POST, "/v1/chat/completions", headers, body, 25000, gen)
	if int(res.get("code", 0)) != 200:
		return ""
	var raw_body: String = str(res.get("body", ""))
	return parse_chat_translation(raw_body)


func _local_http_request(port: int, method: int, path: String, headers: PackedStringArray, body: PackedByteArray, timeout_ms: int, gen: int) -> Dictionary:
	var http := HTTPClient.new()
	if http.connect_to_host("127.0.0.1", port) != OK:
		return {"code": 0, "body": ""}
	var deadline: int = Time.get_ticks_msec() + timeout_ms
	while http.get_status() == HTTPClient.STATUS_CONNECTING or http.get_status() == HTTPClient.STATUS_RESOLVING:
		if _should_abort(gen) or Time.get_ticks_msec() > deadline:
			http.close()
			return {"code": 0, "body": ""}
		http.poll()
		OS.delay_msec(8)
	if http.get_status() != HTTPClient.STATUS_CONNECTED:
		http.close()
		return {"code": 0, "body": ""}
	var req_err: int = http.request_raw(method, path, headers, body)
	if req_err != OK:
		http.close()
		return {"code": 0, "body": ""}
	while http.get_status() == HTTPClient.STATUS_REQUESTING:
		if _should_abort(gen) or Time.get_ticks_msec() > deadline:
			http.close()
			return {"code": 0, "body": ""}
		http.poll()
		OS.delay_msec(10)
	var status: int = http.get_status()
	if status != HTTPClient.STATUS_BODY and status != HTTPClient.STATUS_CONNECTED:
		http.close()
		return {"code": 0, "body": ""}
	var response_code: int = http.get_response_code()
	var chunks := PackedByteArray()
	while http.get_status() == HTTPClient.STATUS_BODY:
		if _should_abort(gen) or Time.get_ticks_msec() > deadline:
			http.close()
			return {"code": 0, "body": ""}
		http.poll()
		var part: PackedByteArray = http.read_response_body_chunk()
		if part.size() > 0:
			chunks.append_array(part)
		else:
			OS.delay_msec(5)
	http.close()
	return {"code": response_code, "body": chunks.get_string_from_utf8()}


static func is_pcm_silent(wav_bytes: PackedByteArray, rms_threshold: float = SILENCE_RMS_THRESHOLD) -> bool:
	var total: int = wav_bytes.size()
	if total <= 44:
		return true
	# Locate the "data" subchunk safely (standard PCM WAV starts at 44, fallback to scanning header).
	var offset: int = 12
	var data_offset: int = 44
	var data_len: int = total - 44
	while offset + 8 <= total and offset < 512:
		var is_data: bool = (
			wav_bytes[offset] == 0x64
			and wav_bytes[offset + 1] == 0x61
			and wav_bytes[offset + 2] == 0x74
			and wav_bytes[offset + 3] == 0x61
		)
		var sub_size: int = wav_bytes[offset + 4] | (wav_bytes[offset + 5] << 8) | (wav_bytes[offset + 6] << 16) | (wav_bytes[offset + 7] << 24)
		if is_data:
			data_offset = offset + 8
			data_len = mini(sub_size, total - data_offset)
			break
		if sub_size <= 0:
			break
		offset += 8 + sub_size + (sub_size & 1)
	if data_len < 16:
		return true
	var sum_sq := 0.0
	var count := 0
	var i: int = data_offset
	var end_pos: int = data_offset + data_len - 1
	while i < end_pos:
		var raw: int = wav_bytes[i] | (wav_bytes[i + 1] << 8)
		if raw >= 32768:
			raw -= 65536
		var normalized: float = float(raw) / 32768.0
		sum_sq += normalized * normalized
		count += 1
		i += 8
	if count == 0:
		return true
	return sqrt(sum_sq / float(count)) < rms_threshold


static func parse_whisper_response(json_text: String, chunk_offset: float) -> Dictionary:
	var result := {"detected_language": "", "segments": []}
	if json_text.is_empty():
		return result
	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		return result
	var data: Dictionary = parsed
	result["detected_language"] = str(data.get("detected_language", ""))
	var raw_segments: Variant = data.get("segments", [])
	var cleaned: Array = []
	if raw_segments is Array:
		for item_var in raw_segments:
			if not (item_var is Dictionary):
				continue
			var item: Dictionary = item_var
			var txt: String = _filter_whisper_text(str(item.get("text", "")))
			if txt.is_empty():
				continue
			var seg_start: float = maxf(0.0, float(item.get("start", 0.0)))
			var seg_end: float = maxf(seg_start + 0.5, float(item.get("end", seg_start + 2.0)))
			cleaned.append({
				"start": chunk_offset + seg_start,
				"end": chunk_offset + seg_end,
				"text": txt,
			})
	if cleaned.is_empty():
		var fallback: String = _filter_whisper_text(str(data.get("text", "")))
		if not fallback.is_empty():
			cleaned.append({
				"start": chunk_offset,
				"end": chunk_offset + CHUNK_SECONDS,
				"text": fallback,
			})
	result["segments"] = cleaned
	return result


static func _filter_whisper_text(raw: String) -> String:
	var txt: String = raw.strip_edges()
	if txt.is_empty():
		return ""
	# Drop common bracketed/musical non-speech hallucination tokens.
	var low: String = txt.to_lower()
	if (low.begins_with("[") and low.ends_with("]")) or (low.begins_with("(") and low.ends_with(")")):
		return ""
	if txt.replace("♪", "").replace(" ", "").is_empty():
		return ""
	return txt


static func build_translation_payload(text: String, target_lang_code: String) -> Dictionary:
	var info: Dictionary = SubtitleModels.get_language_info(target_lang_code)
	var target_english: String = str(info.get("english", "Simplified Chinese"))
	var system_prompt := "You are a concise subtitle translator. Translate the given spoken subtitle into %s. Output ONLY the natural translated subtitle line, with no explanations, notes, or surrounding quotes." % target_english
	return {
		"messages": [
			{"role": "system", "content": system_prompt},
			{"role": "user", "content": text},
		],
		"temperature": 0.1,
		"max_tokens": 160,
		"stop": ["\n\n"],
	}


static func parse_chat_translation(json_text: String) -> String:
	if json_text.is_empty():
		return ""
	var parsed: Variant = JSON.parse_string(json_text)
	if not (parsed is Dictionary):
		return ""
	var data: Dictionary = parsed
	var choices: Variant = data.get("choices", [])
	if not (choices is Array) or choices.is_empty():
		return ""
	var first: Variant = choices[0]
	if not (first is Dictionary):
		return ""
	var message: Variant = (first as Dictionary).get("message", {})
	if not (message is Dictionary):
		return ""
	return clean_translation_output(str((message as Dictionary).get("content", "")))


static func clean_translation_output(raw: String) -> String:
	var txt: String = raw.strip_edges()
	var think_start: int = txt.find("<think>")
	while think_start >= 0:
		var think_end: int = txt.find("</think>", think_start)
		if think_end >= 0:
			txt = (txt.substr(0, think_start) + txt.substr(think_end + 8)).strip_edges()
		else:
			txt = txt.substr(0, think_start).strip_edges()
			break
		think_start = txt.find("<think>")
	txt = txt.replace("\r\n", "\n").replace("\r", "\n")
	var lines: PackedStringArray = txt.split("\n", false)
	if not lines.is_empty():
		txt = lines[0].strip_edges()
	for prefix in ["Translation:", "Translated:", "译文：", "译文:", "翻译：", "翻译:"]:
		if txt.begins_with(prefix):
			txt = txt.substr(prefix.length()).strip_edges()
	if txt.length() >= 2 and ((txt.begins_with("\"") and txt.ends_with("\"")) or (txt.begins_with("“") and txt.ends_with("”"))):
		txt = txt.substr(1, txt.length() - 2).strip_edges()
	return txt


static func lookup_cue_text(cues: Array, position: float) -> String:
	var best_text := ""
	for cue_var in cues:
		if not (cue_var is Dictionary):
			continue
		var cue: Dictionary = cue_var
		var start_t: float = float(cue.get("start", 0.0))
		var end_t: float = float(cue.get("end", 0.0)) + CUE_TAIL_HOLD
		if position >= start_t - 0.1 and position <= end_t:
			best_text = str(cue.get("text", ""))
	return best_text
