class_name ScreenRecorder
extends Node

signal state_changed(state_name: String)
signal countdown_tick(seconds_left: int)
signal recording_finished(file_path: String, duration_sec: float, file_size: int, encoder_name: String)
signal recording_failed(message: String)

const CONFIG_PATH := "user://recorder-config.json"

const STATE_IDLE := "idle"
const STATE_COUNTDOWN := "countdown"
const STATE_RECORDING := "recording"
const STATE_PAUSED := "paused"
const STATE_FINALIZING := "finalizing"

const MODE_FULLSCREEN := "fullscreen"
const MODE_REGION := "region"
const MODE_WINDOW := "window"

const ENCODER_PREFS := {
	"h264": ["h264_nvenc", "h264_qsv", "h264_mf", "mpeg4"],
	"hevc": ["hevc_nvenc", "hevc_qsv", "hevc_mf", "h264_mf", "mpeg4"],
	"av1": ["av1_nvenc", "av1_qsv", "hevc_nvenc", "h264_mf", "mpeg4"],
}

var _native: Object
var _media: Object
var _runtime_dir := ""
var _state := STATE_IDLE
var _active_config: Dictionary = {}
var _segment_paths := PackedStringArray()
var _temp_dir := ""
var _final_output_path := ""
var _active_encoder := ""
var _capture_backend := ""
var _elapsed_before_segment := 0.0
var _segment_start_msec := 0
var _countdown_remaining := 0
var _countdown_accum := 0.0
var _mic_muted := false
var _encoder_cache: Dictionary = {}
var _ddagrab_cache: Dictionary = {}


static func default_output_dir() -> String:
	var movies: String = OS.get_system_dir(OS.SYSTEM_DIR_MOVIES)
	var base: String = OS.get_user_data_dir() if movies.is_empty() else movies
	return base.path_join("iplay 录屏")


static func default_config() -> Dictionary:
	return {
		"mode": MODE_FULLSCREEN,
		"monitor_index": 0,
		"fps": 60,
		"codec": "h264",
		"quality": "high",
		"sys_audio": true,
		"mic_audio": false,
		"draw_mouse": true,
		"countdown": true,
		"auto_play": true,
		"output_dir": default_output_dir(),
	}


static func normalize_config(raw: Dictionary) -> Dictionary:
	var cfg: Dictionary = default_config()
	var mode: String = str(raw.get("mode", MODE_FULLSCREEN))
	if mode in [MODE_FULLSCREEN, MODE_REGION, MODE_WINDOW]:
		cfg["mode"] = mode
	cfg["monitor_index"] = maxi(0, int(raw.get("monitor_index", 0)))
	var fps: int = int(raw.get("fps", 60))
	if fps in [30, 60, 120]:
		cfg["fps"] = fps
	var codec: String = str(raw.get("codec", "h264"))
	if ENCODER_PREFS.has(codec):
		cfg["codec"] = codec
	var quality: String = str(raw.get("quality", "high"))
	if quality in ["std", "high", "ultra"]:
		cfg["quality"] = quality
	cfg["sys_audio"] = bool(raw.get("sys_audio", true))
	cfg["mic_audio"] = bool(raw.get("mic_audio", false))
	cfg["draw_mouse"] = bool(raw.get("draw_mouse", true))
	cfg["countdown"] = bool(raw.get("countdown", true))
	cfg["auto_play"] = bool(raw.get("auto_play", true))
	var out_dir: String = str(raw.get("output_dir", "")).strip_edges()
	if not out_dir.is_empty():
		cfg["output_dir"] = out_dir
	return cfg


static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	if not FileAccess.file_exists(path):
		return default_config()
	var text: String = FileAccess.get_file_as_string(path)
	var parsed: Variant = JSON.parse_string(text)
	if parsed is Dictionary:
		return normalize_config(parsed)
	return default_config()


static func save_config(cfg: Dictionary, path: String = CONFIG_PATH) -> bool:
	var normalized: Dictionary = normalize_config(cfg)
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(normalized, "\t"))
	file.close()
	return true


static func align_even_rect(rect: Rect2i) -> Rect2i:
	var w: int = maxi(2, rect.size.x)
	var h: int = maxi(2, rect.size.y)
	@warning_ignore("integer_division")
	w = (w / 2) * 2
	@warning_ignore("integer_division")
	h = (h / 2) * 2
	return Rect2i(rect.position.x, rect.position.y, maxi(2, w), maxi(2, h))


static func format_duration(seconds_val: float) -> String:
	var total: int = int(maxf(seconds_val, 0.0))
	@warning_ignore("integer_division")
	var h: int = total / 3600
	@warning_ignore("integer_division")
	var m: int = (total / 60) % 60
	var s: int = total % 60
	return "%02d:%02d:%02d" % [h, m, s]


func setup(media_ref: Object, runtime_dir: String) -> void:
	_media = media_ref
	_runtime_dir = runtime_dir
	if _native == null and ClassDB.class_exists(&"IplayRecorder"):
		_native = ClassDB.instantiate(&"IplayRecorder")


func is_available() -> bool:
	return _native != null and FileAccess.file_exists(_ffmpeg_exe_path())


func get_state() -> String:
	return _state


func is_busy() -> bool:
	return _state != STATE_IDLE


func is_recording_or_paused() -> bool:
	return _state == STATE_RECORDING or _state == STATE_PAUSED


func get_capture_backend() -> String:
	return _capture_backend


func get_elapsed_seconds() -> float:
	if _state == STATE_RECORDING:
		return _elapsed_before_segment + float(maxi(0, Time.get_ticks_msec() - _segment_start_msec)) / 1000.0
	return _elapsed_before_segment


func get_audio_level() -> float:
	if _native == null or _state != STATE_RECORDING:
		return 0.0
	return float(_native.get_audio_level())


func is_mic_muted() -> bool:
	return _mic_muted


func set_mic_muted(muted: bool) -> void:
	_mic_muted = muted
	if _native != null:
		_native.set_mic_muted(muted)


func list_monitors() -> Array:
	if _native != null:
		var result: Variant = _native.list_monitors()
		if result is Array and not result.is_empty():
			return result
	var fallback: Array = []
	var count: int = DisplayServer.get_screen_count()
	if count > 0:
		var primary_idx: int = DisplayServer.get_primary_screen()
		for i in range(count):
			var pos: Vector2i = DisplayServer.screen_get_position(i)
			var sz: Vector2i = DisplayServer.screen_get_size(i)
			var is_primary: bool = i == primary_idx
			fallback.append({
				"index": i,
				"name": "显示器 %d%s" % [i + 1, "（主屏）" if is_primary else ""],
				"x": pos.x,
				"y": pos.y,
				"width": sz.x,
				"height": sz.y,
				"primary": is_primary,
			})
	else:
		fallback.append({
			"index": 0,
			"name": "显示器 1（主屏）",
			"x": 0,
			"y": 0,
			"width": 1920,
			"height": 1080,
			"primary": true,
		})
	return fallback


func find_monitor(monitor_index: int) -> Dictionary:
	var monitors: Array = list_monitors()
	for m in monitors:
		if m is Dictionary and int(m.get("index", -1)) == monitor_index:
			return m
	return monitors[0] if not monitors.is_empty() else {"index": 0, "name": "显示器 1（主屏）", "x": 0, "y": 0, "width": 1920, "height": 1080, "primary": true}


func list_windows() -> Array:
	if _native == null:
		return []
	var result: Variant = _native.list_windows()
	return result if result is Array else []


func set_window_exclude_from_capture(hwnd: int, exclude: bool) -> bool:
	if _native == null or hwnd == 0:
		return false
	return bool(_native.set_window_exclude_from_capture(hwnd, exclude))


func poll_stop_hotkey() -> bool:
	if _native == null:
		return false
	return bool(_native.poll_stop_hotkey())


func open_native_region_selector(monitor_info: Dictionary) -> bool:
	if _native == null or DisplayServer.get_name() == "headless":
		return false
	var mx: int = int(monitor_info.get("x", 0))
	var my: int = int(monitor_info.get("y", 0))
	var mw: int = int(monitor_info.get("width", 1920))
	var mh: int = int(monitor_info.get("height", 1080))
	return bool(_native.open_region_selector(mx, my, mw, mh))


func close_native_region_selector() -> void:
	if _native != null:
		_native.close_region_selector()


func poll_region_result() -> Dictionary:
	if _native == null:
		return {"status": 0}
	var r: Variant = _native.poll_region_result()
	return r if r is Dictionary else {"status": 0}


func show_native_pill(monitor_info: Dictionary, show_mic: bool, is_countdown: bool) -> void:
	if _native == null or DisplayServer.get_name() == "headless":
		return
	var sx: int = int(monitor_info.get("x", 0))
	var sy: int = int(monitor_info.get("y", 0))
	var sw: int = int(monitor_info.get("width", 1920))
	_native.show_recording_pill(sx, sy, sw, show_mic, is_countdown)


func hide_native_pill() -> void:
	if _native != null:
		_native.hide_recording_pill()


func set_native_pill_countdown(seconds_left: int) -> void:
	if _native != null:
		_native.set_pill_countdown(seconds_left)


func switch_native_pill_to_recording(show_mic: bool) -> void:
	if _native != null:
		_native.switch_pill_to_recording(show_mic)


func update_native_pill(elapsed_sec: float, is_paused: bool, level: float, muted: bool) -> void:
	if _native != null:
		_native.update_recording_pill(elapsed_sec, is_paused, level, muted)


func poll_pill_action() -> int:
	if _native == null:
		return 0
	return int(_native.poll_pill_action())


func resolve_video_encoder(codec_pref: String) -> String:
	var key: String = codec_pref if ENCODER_PREFS.has(codec_pref) else "h264"
	if _encoder_cache.has(key):
		return str(_encoder_cache[key])
	var ffmpeg_exe: String = _ffmpeg_exe_path()
	if _media == null or not FileAccess.file_exists(ffmpeg_exe):
		return "mpeg4"
	var candidates: Array = ENCODER_PREFS[key]
	for cand in candidates:
		var enc: String = str(cand)
		var args := PackedStringArray([
			"-hide_banner", "-v", "error",
			"-f", "lavfi", "-i", "color=c=black:s=256x256:d=0.05",
			"-frames:v", "1", "-c:v", enc, "-f", "null", "-",
		])
		var rc: int = int(_media.run_hidden_sync(ffmpeg_exe, args, _runtime_dir, 4000))
		if rc == 0:
			_encoder_cache[key] = enc
			return enc
	_encoder_cache[key] = "mpeg4"
	return "mpeg4"


func start_recording(cfg: Dictionary, region_rect: Rect2i = Rect2i(), target_hwnd: int = 0, local_region_rect: Rect2i = Rect2i()) -> String:
	if _state != STATE_IDLE:
		return "当前已有录屏任务正在进行。"
	if not is_available():
		return "未找到录屏组件或内置 FFmpeg。"
	var normalized: Dictionary = normalize_config(cfg)
	var out_dir: String = str(normalized["output_dir"])
	if DirAccess.make_dir_recursive_absolute(out_dir) != OK:
		return "无法创建录屏保存目录：" + out_dir

	var mode: String = str(normalized["mode"])
	if mode == MODE_WINDOW and target_hwnd == 0:
		return "请先选择要录制的应用窗口。"

	var monitor: Dictionary = find_monitor(int(normalized.get("monitor_index", 0)))
	_active_config = normalized.duplicate(true)
	_active_config["monitor_index"] = int(monitor.get("index", 0))
	_active_config["monitor_info"] = monitor
	_active_config["region_rect"] = align_even_rect(region_rect) if mode == MODE_REGION else Rect2i()
	if mode == MODE_REGION:
		var local_r: Rect2i = local_region_rect
		if local_r.size.x < 2 or local_r.size.y < 2:
			local_r = Rect2i(
				maxi(0, region_rect.position.x - int(monitor.get("x", 0))),
				maxi(0, region_rect.position.y - int(monitor.get("y", 0))),
				region_rect.size.x,
				region_rect.size.y
			)
		_active_config["local_region_rect"] = align_even_rect(local_r)
	else:
		_active_config["local_region_rect"] = Rect2i()
	_active_config["target_hwnd"] = target_hwnd
	_segment_paths = PackedStringArray()
	_elapsed_before_segment = 0.0
	_mic_muted = false
	_capture_backend = ""
	_active_encoder = resolve_video_encoder(str(_active_config["codec"]))

	var stamp: String = Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	_final_output_path = out_dir.path_join("iplay_%s.mp4" % stamp)
	_temp_dir = out_dir.path_join(".iplay_rec_tmp_%d_%d" % [OS.get_process_id(), Time.get_ticks_msec()])
	if DirAccess.make_dir_recursive_absolute(_temp_dir) != OK:
		return "无法创建临时分段目录。"

	if bool(_active_config["countdown"]):
		_countdown_remaining = 3
		_countdown_accum = 0.0
		_set_state(STATE_COUNTDOWN)
		countdown_tick.emit(_countdown_remaining)
		return ""

	var err: String = _begin_segment()
	if not err.is_empty():
		_cleanup_temp_dir()
		_set_state(STATE_IDLE)
		return err
	return ""


func cancel_countdown() -> void:
	if _state != STATE_COUNTDOWN:
		return
	_cleanup_temp_dir()
	_set_state(STATE_IDLE)


func toggle_pause() -> String:
	if _state == STATE_RECORDING:
		_elapsed_before_segment = get_elapsed_seconds()
		_native.stop_segment(8000)
		_set_state(STATE_PAUSED)
		return ""
	if _state == STATE_PAUSED:
		return _begin_segment()
	return ""


func stop_recording() -> String:
	if _state == STATE_COUNTDOWN:
		cancel_countdown()
		return ""
	if _state != STATE_RECORDING and _state != STATE_PAUSED:
		return ""
	var total_duration: float = get_elapsed_seconds()
	if _state == STATE_RECORDING:
		_native.stop_segment(8000)
	_set_state(STATE_FINALIZING)

	var valid_segments := PackedStringArray()
	for seg in _segment_paths:
		if FileAccess.file_exists(seg):
			var fa := FileAccess.open(seg, FileAccess.READ)
			if fa != null:
				var sz: int = fa.get_length()
				fa.close()
				if sz > 256:
					valid_segments.append(seg)

	var final_ok := false
	if valid_segments.size() == 1:
		final_ok = DirAccess.rename_absolute(valid_segments[0], _final_output_path) == OK
		if not final_ok:
			final_ok = DirAccess.copy_absolute(valid_segments[0], _final_output_path) == OK
	elif valid_segments.size() > 1:
		final_ok = _concat_segments(valid_segments, _final_output_path)

	_cleanup_temp_dir()
	_set_state(STATE_IDLE)

	if not final_ok or not FileAccess.file_exists(_final_output_path):
		var err := "录屏文件封包失败，未能生成有效视频。"
		recording_failed.emit(err)
		return ""

	var final_size := 0
	var out_file := FileAccess.open(_final_output_path, FileAccess.READ)
	if out_file != null:
		final_size = out_file.get_length()
		out_file.close()
	var encoder_tag: String = ("%s · %s" % [_capture_backend, _active_encoder]) if not _capture_backend.is_empty() else _active_encoder
	recording_finished.emit(_final_output_path, total_duration, final_size, encoder_tag)
	return _final_output_path


func shutdown() -> void:
	if _state == STATE_COUNTDOWN:
		cancel_countdown()
	elif _state == STATE_RECORDING or _state == STATE_PAUSED:
		if _native != null:
			_native.shutdown()
		_cleanup_temp_dir()
		_set_state(STATE_IDLE)
	elif _native != null:
		_native.shutdown()


func _process(delta: float) -> void:
	if _state == STATE_COUNTDOWN:
		_countdown_accum += delta
		if _countdown_accum >= 1.0:
			_countdown_accum -= 1.0
			_countdown_remaining -= 1
			if _countdown_remaining > 0:
				countdown_tick.emit(_countdown_remaining)
			else:
				var err: String = _begin_segment()
				if not err.is_empty():
					_cleanup_temp_dir()
					_set_state(STATE_IDLE)
					recording_failed.emit(err)
	elif _state == STATE_RECORDING:
		if _native != null and not bool(_native.is_recording()):
			# Recording process ended unexpectedly (e.g. target window closed).
			stop_recording()


func _begin_segment() -> String:
	var seg_index: int = _segment_paths.size()
	var seg_path: String = _temp_dir.path_join("seg_%03d.mp4" % seg_index)
	var output_args: PackedStringArray = _build_output_args(_active_config, _active_encoder, seg_path)
	var sys_audio: bool = bool(_active_config.get("sys_audio", true))
	var mic_audio: bool = bool(_active_config.get("mic_audio", false))
	var mode: String = str(_active_config.get("mode", MODE_FULLSCREEN))
	var started := false

	# Window mode: prefer Windows Graphics Capture (WGC) for GPU-accelerated windows/browsers/games.
	if mode == MODE_WINDOW and DisplayServer.get_name() != "headless":
		var hwnd: int = int(_active_config.get("target_hwnd", 0))
		var fps: int = int(_active_config.get("fps", 60))
		var draw_mouse: bool = bool(_active_config.get("draw_mouse", true))
		started = bool(_native.start_wgc_segment(
			_ffmpeg_exe_path(), hwnd, fps, draw_mouse, output_args, _runtime_dir, sys_audio, mic_audio
		))
		if started:
			_capture_backend = "WGC"

	if not started:
		var video_args: PackedStringArray = _build_video_args(_active_config)
		started = bool(_native.start_segment(
			_ffmpeg_exe_path(), video_args, output_args, _runtime_dir, sys_audio, mic_audio
		))

	if not started:
		var reason: String = str(_native.get_last_error())
		return "无法启动录屏进程：" + (reason if not reason.is_empty() else "未知错误")
	_native.set_mic_muted(_mic_muted)
	_segment_paths.append(seg_path)
	_segment_start_msec = Time.get_ticks_msec()
	_set_state(STATE_RECORDING)
	return ""


func _build_video_args(cfg: Dictionary) -> PackedStringArray:
	var fps: int = int(cfg.get("fps", 60))
	var draw_mouse: String = "1" if bool(cfg.get("draw_mouse", true)) else "0"
	var mode: String = str(cfg.get("mode", MODE_FULLSCREEN))
	var monitor_idx: int = int(cfg.get("monitor_index", 0))
	var monitor: Dictionary = cfg.get("monitor_info", find_monitor(monitor_idx))
	var args := PackedStringArray(["-hide_banner", "-v", "error", "-y"])

	if mode == MODE_WINDOW:
		_capture_backend = "GDI"
		var hwnd: int = int(cfg.get("target_hwnd", 0))
		args.append_array(PackedStringArray([
			"-thread_queue_size", "512",
			"-f", "gdigrab",
			"-framerate", str(fps),
			"-draw_mouse", draw_mouse,
			"-i", "hwnd=0x%X" % hwnd,
		]))
		return args

	if mode == MODE_REGION:
		var local_rect: Rect2i = align_even_rect(cfg.get("local_region_rect", Rect2i(0, 0, 1280, 720)))
		if _can_use_ddagrab(monitor_idx):
			_capture_backend = "DXGI"
			args.append_array(PackedStringArray([
				"-f", "lavfi",
				"-i", "ddagrab=output_idx=%d:offset_x=%d:offset_y=%d:video_size=%dx%d:framerate=%d:draw_mouse=%s,hwdownload,format=bgra" % [
					monitor_idx, local_rect.position.x, local_rect.position.y,
					local_rect.size.x, local_rect.size.y, fps, draw_mouse
				],
			]))
			return args
		_capture_backend = "GDI"
		var rect: Rect2i = align_even_rect(cfg.get("region_rect", Rect2i(0, 0, 1280, 720)))
		args.append_array(PackedStringArray([
			"-thread_queue_size", "512",
			"-f", "gdigrab",
			"-framerate", str(fps),
			"-draw_mouse", draw_mouse,
			"-offset_x", str(rect.position.x),
			"-offset_y", str(rect.position.y),
			"-video_size", "%dx%d" % [rect.size.x, rect.size.y],
			"-i", "desktop",
		]))
		return args

	# Fullscreen: prefer DXGI ddagrab on selected monitor, fallback cleanly to monitor-scoped gdigrab.
	if _can_use_ddagrab(monitor_idx):
		_capture_backend = "DXGI"
		args.append_array(PackedStringArray([
			"-f", "lavfi",
			"-i", "ddagrab=output_idx=%d:framerate=%d:draw_mouse=%s,hwdownload,format=bgra" % [monitor_idx, fps, draw_mouse],
		]))
		return args

	_capture_backend = "GDI"
	var mon_w: int = int(monitor.get("width", 0))
	var mon_h: int = int(monitor.get("height", 0))
	args.append_array(PackedStringArray([
		"-thread_queue_size", "512",
		"-f", "gdigrab",
		"-framerate", str(fps),
		"-draw_mouse", draw_mouse,
	]))
	if mon_w > 0 and mon_h > 0:
		var aligned_mon: Rect2i = align_even_rect(Rect2i(int(monitor.get("x", 0)), int(monitor.get("y", 0)), mon_w, mon_h))
		args.append_array(PackedStringArray([
			"-offset_x", str(aligned_mon.position.x),
			"-offset_y", str(aligned_mon.position.y),
			"-video_size", "%dx%d" % [aligned_mon.size.x, aligned_mon.size.y],
		]))
	args.append_array(PackedStringArray(["-i", "desktop"]))
	return args


func _build_output_args(cfg: Dictionary, encoder: String, out_path: String) -> PackedStringArray:
	var quality: String = str(cfg.get("quality", "high"))
	var args := PackedStringArray([
		"-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2,format=yuv420p",
		"-c:v", encoder,
	])
	if encoder.ends_with("_nvenc"):
		var cq: String = "18" if quality == "ultra" else ("23" if quality == "high" else "28")
		args.append_array(PackedStringArray(["-preset", "p4", "-rc", "vbr", "-cq", cq, "-b:v", "0"]))
	elif encoder.ends_with("_qsv"):
		var gq: String = "18" if quality == "ultra" else ("23" if quality == "high" else "28")
		args.append_array(PackedStringArray(["-preset", "veryfast", "-global_quality", gq]))
	elif encoder.ends_with("_mf"):
		var br: String = "18M" if quality == "ultra" else ("10M" if quality == "high" else "5M")
		args.append_array(PackedStringArray(["-rate_control", "quality", "-b:v", br]))
	else:
		var qscale: String = "2" if quality == "ultra" else ("4" if quality == "high" else "7")
		args.append_array(PackedStringArray(["-q:v", qscale]))

	args.append_array(PackedStringArray([
		"-movflags", "+faststart",
		out_path,
	]))
	return args


func _can_use_ddagrab(output_idx: int = 0) -> bool:
	if _ddagrab_cache.has(output_idx):
		return bool(_ddagrab_cache[output_idx])
	if DisplayServer.get_name() == "headless" or _media == null:
		_ddagrab_cache[output_idx] = false
		return false
	var ffmpeg_exe: String = _ffmpeg_exe_path()
	if not FileAccess.file_exists(ffmpeg_exe):
		_ddagrab_cache[output_idx] = false
		return false
	var args := PackedStringArray([
		"-hide_banner", "-v", "error",
		"-f", "lavfi", "-i", "ddagrab=output_idx=%d:framerate=30,hwdownload,format=bgra" % output_idx,
		"-frames:v", "1", "-f", "null", "-",
	])
	var rc: int = int(_media.run_hidden_sync(ffmpeg_exe, args, _runtime_dir, 4000))
	var ok: bool = rc == 0
	_ddagrab_cache[output_idx] = ok
	return ok


func _concat_segments(segments: PackedStringArray, output_path: String) -> bool:
	if _media == null:
		return false
	var list_path: String = _temp_dir.path_join("concat.txt")
	var f := FileAccess.open(list_path, FileAccess.WRITE)
	if f == null:
		return false
	for seg in segments:
		var escaped: String = seg.replace("\\", "/").replace("'", "'\\''")
		f.store_line("file '%s'" % escaped)
	f.close()
	var args := PackedStringArray([
		"-hide_banner", "-v", "error", "-y",
		"-f", "concat", "-safe", "0", "-i", list_path,
		"-c", "copy", "-movflags", "+faststart",
		output_path,
	])
	return int(_media.run_hidden_sync(_ffmpeg_exe_path(), args, _runtime_dir, 30000)) == 0


func _cleanup_temp_dir() -> void:
	if _temp_dir.is_empty() or not DirAccess.dir_exists_absolute(_temp_dir):
		_temp_dir = ""
		return
	var dir := DirAccess.open(_temp_dir)
	if dir != null:
		dir.list_dir_begin()
		var item: String = dir.get_next()
		while not item.is_empty():
			if item != "." and item != "..":
				DirAccess.remove_absolute(_temp_dir.path_join(item))
			item = dir.get_next()
		dir.list_dir_end()
	DirAccess.remove_absolute(_temp_dir)
	_temp_dir = ""


func _ffmpeg_exe_path() -> String:
	return _runtime_dir.path_join("ffmpeg.exe")


func _set_state(new_state: String) -> void:
	if _state == new_state:
		return
	_state = new_state
	state_changed.emit(_state)
