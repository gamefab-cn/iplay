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
var _final_output_path := ""
var _active_encoder := ""
var _capture_backend := ""
var _elapsed_before_pause := 0.0
var _run_start_msec := 0
var _countdown_remaining := 0
var _countdown_accum := 0.0
var _mic_muted := false
var _encoder_cache: Dictionary = {}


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


func get_active_config() -> Dictionary:
	return _active_config


func get_elapsed_seconds() -> float:
	if _state == STATE_RECORDING:
		return _elapsed_before_pause + float(maxi(0, Time.get_ticks_msec() - _run_start_msec)) / 1000.0
	return _elapsed_before_pause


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
				"hmonitor": 0,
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
			"hmonitor": 0,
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
	return monitors[0] if not monitors.is_empty() else {"index": 0, "hmonitor": 0, "name": "显示器 1（主屏）", "x": 0, "y": 0, "width": 1920, "height": 1080, "primary": true}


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


func show_native_region_border(global_rect: Rect2i) -> void:
	if _native == null or DisplayServer.get_name() == "headless":
		return
	if global_rect.size.x >= 4 and global_rect.size.y >= 4:
		_native.show_region_border(global_rect.position.x, global_rect.position.y, global_rect.size.x, global_rect.size.y)


func hide_native_region_border() -> void:
	if _native != null:
		_native.hide_region_border()


func reveal_file_in_explorer(path: String) -> bool:
	if _native == null or path.is_empty():
		return false
	return bool(_native.reveal_file_in_explorer(path))


func get_cached_video_encoder(codec_pref: String, quality: String = "high") -> String:
	var codec_key: String = codec_pref if ENCODER_PREFS.has(codec_pref) else "h264"
	var cache_key: String = "%s:%s" % [codec_key, quality]
	return str(_encoder_cache.get(cache_key, ""))


func cache_video_encoder(codec_pref: String, quality: String, encoder: String) -> void:
	if encoder.is_empty():
		return
	var codec_key: String = codec_pref if ENCODER_PREFS.has(codec_pref) else "h264"
	var cache_key: String = "%s:%s" % [codec_key, quality]
	_encoder_cache[cache_key] = encoder


func probe_video_encoder_sync(codec_pref: String, quality: String = "high") -> String:
	var codec_key: String = codec_pref if ENCODER_PREFS.has(codec_pref) else "h264"
	var ffmpeg_exe: String = _ffmpeg_exe_path()
	if _media == null or not FileAccess.file_exists(ffmpeg_exe):
		return "mpeg4"
	var candidates: Array = ENCODER_PREFS[codec_key]
	for cand in candidates:
		var enc: String = str(cand)
		var args := PackedStringArray([
			"-hide_banner", "-v", "error",
			"-f", "lavfi", "-i", "color=c=black:s=256x256:d=0.05",
			"-frames:v", "1",
		])
		args.append_array(_build_encoder_args(enc, quality))
		args.append_array(PackedStringArray(["-f", "null", "-"]))
		var rc: int = int(_media.run_hidden_sync(ffmpeg_exe, args, _runtime_dir, 4000))
		if rc == 0:
			return enc
	return "mpeg4"


func resolve_video_encoder(codec_pref: String, quality: String = "high") -> String:
	var cached: String = get_cached_video_encoder(codec_pref, quality)
	if not cached.is_empty():
		return cached
	var resolved: String = probe_video_encoder_sync(codec_pref, quality)
	cache_video_encoder(codec_pref, quality, resolved)
	return resolved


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
		show_native_region_border(_active_config["region_rect"])
	else:
		_active_config["local_region_rect"] = Rect2i()
	_active_config["target_hwnd"] = target_hwnd
	_elapsed_before_pause = 0.0
	_run_start_msec = 0
	_mic_muted = false
	_capture_backend = ""
	_active_encoder = resolve_video_encoder(str(_active_config["codec"]), str(_active_config["quality"]))

	var stamp: String = Time.get_datetime_string_from_system().replace(":", "").replace("-", "").replace("T", "_")
	_final_output_path = out_dir.path_join("iplay_%s.mp4" % stamp)
	if FileAccess.file_exists(_final_output_path):
		_final_output_path = out_dir.path_join("iplay_%s_%d.mp4" % [stamp, Time.get_ticks_msec() % 1000])

	if bool(_active_config["countdown"]):
		_countdown_remaining = 3
		_countdown_accum = 0.0
		_set_state(STATE_COUNTDOWN)
		countdown_tick.emit(_countdown_remaining)
		return ""

	var err: String = _begin_capture()
	if not err.is_empty():
		hide_native_region_border()
		_set_state(STATE_IDLE)
		return err
	return ""


func cancel_countdown() -> void:
	if _state != STATE_COUNTDOWN:
		return
	hide_native_region_border()
	_set_state(STATE_IDLE)


func toggle_pause() -> String:
	if _state == STATE_RECORDING:
		_elapsed_before_pause = get_elapsed_seconds()
		_native.set_recording_paused(true)
		_set_state(STATE_PAUSED)
		return ""
	if _state == STATE_PAUSED:
		_native.set_recording_paused(false)
		_run_start_msec = Time.get_ticks_msec()
		_set_state(STATE_RECORDING)
		return ""
	return ""


func stop_recording() -> String:
	if _state == STATE_COUNTDOWN:
		cancel_countdown()
		return ""
	if _state != STATE_RECORDING and _state != STATE_PAUSED:
		return ""
	var total_duration: float = get_elapsed_seconds()
	_set_state(STATE_FINALIZING)
	hide_native_region_border()
	var rc: int = int(_native.stop_recording_process(10000))
	_set_state(STATE_IDLE)

	var final_size := 0
	if FileAccess.file_exists(_final_output_path):
		var out_file := FileAccess.open(_final_output_path, FileAccess.READ)
		if out_file != null:
			final_size = out_file.get_length()
			out_file.close()

	if rc != 0 or final_size < 512:
		if FileAccess.file_exists(_final_output_path):
			DirAccess.remove_absolute(_final_output_path)
		var detail: String = str(_native.get_last_error()).strip_edges()
		var err: String = ("录屏封包失败（code %d）：%s" % [rc, detail]) if not detail.is_empty() else "录屏文件封包失败，未能生成有效视频。"
		recording_failed.emit(err)
		return ""

	var encoder_tag: String = ("%s · %s" % [_capture_backend, _active_encoder]) if not _capture_backend.is_empty() else _active_encoder
	recording_finished.emit(_final_output_path, total_duration, final_size, encoder_tag)
	return _final_output_path


func shutdown() -> void:
	if _state == STATE_COUNTDOWN:
		cancel_countdown()
	elif _state == STATE_RECORDING or _state == STATE_PAUSED:
		if _native != null:
			_native.shutdown()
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
				var err: String = _begin_capture()
				if not err.is_empty():
					hide_native_region_border()
					_set_state(STATE_IDLE)
					recording_failed.emit(err)
	elif _state == STATE_RECORDING or _state == STATE_PAUSED:
		if _native != null and not bool(_native.is_recording()):
			stop_recording()


func _begin_capture() -> String:
	var output_args: PackedStringArray = _build_output_args(_active_config, _active_encoder, _final_output_path)
	var sys_audio: bool = bool(_active_config.get("sys_audio", true))
	var mic_audio: bool = bool(_active_config.get("mic_audio", false))
	var fps: int = int(_active_config.get("fps", 60))
	var draw_mouse: bool = bool(_active_config.get("draw_mouse", true))
	var mode: String = str(_active_config.get("mode", MODE_FULLSCREEN))
	var started := false

	if mode == MODE_WINDOW:
		var hwnd: int = int(_active_config.get("target_hwnd", 0))
		started = bool(_native.start_window_recording(
			_ffmpeg_exe_path(), hwnd, fps, draw_mouse, output_args, _runtime_dir, sys_audio, mic_audio
		))
	else:
		var mon: Dictionary = _active_config.get("monitor_info", find_monitor(int(_active_config.get("monitor_index", 0))))
		var hmon: int = int(mon.get("hmonitor", 0))
		var gx: int = int(mon.get("x", 0))
		var gy: int = int(mon.get("y", 0))
		var lx := 0
		var ly := 0
		var cw: int = int(mon.get("width", 1920))
		var ch: int = int(mon.get("height", 1080))
		if mode == MODE_REGION:
			var gr: Rect2i = align_even_rect(_active_config.get("region_rect", Rect2i(gx, gy, 1280, 720)))
			var lr: Rect2i = align_even_rect(_active_config.get("local_region_rect", Rect2i(0, 0, gr.size.x, gr.size.y)))
			gx = gr.position.x
			gy = gr.position.y
			lx = lr.position.x
			ly = lr.position.y
			cw = gr.size.x
			ch = gr.size.y
		started = bool(_native.start_desktop_recording(
			_ffmpeg_exe_path(), hmon, gx, gy, lx, ly, cw, ch, fps, draw_mouse,
			output_args, _runtime_dir, sys_audio, mic_audio
		))

	if not started:
		var reason: String = str(_native.get_last_error()).strip_edges()
		return "无法启动录屏进程：" + (reason if not reason.is_empty() else "未知错误")
	_capture_backend = str(_native.get_capture_backend())
	_native.set_mic_muted(_mic_muted)
	_run_start_msec = Time.get_ticks_msec()
	_set_state(STATE_RECORDING)
	return ""


func _build_encoder_args(encoder: String, quality: String) -> PackedStringArray:
	var args := PackedStringArray()
	if encoder.ends_with("_qsv") or encoder.ends_with("_mf"):
		args.append_array(PackedStringArray(["-pix_fmt", "nv12"]))
	else:
		args.append_array(PackedStringArray(["-pix_fmt", "yuv420p"]))
	args.append_array(PackedStringArray(["-c:v", encoder]))
	if encoder.ends_with("_nvenc"):
		var cq: String = "18" if quality == "ultra" else ("23" if quality == "high" else "28")
		args.append_array(PackedStringArray(["-preset", "p4", "-rc", "vbr", "-cq", cq, "-b:v", "0"]))
	elif encoder.ends_with("_qsv"):
		var gq: String = "18" if quality == "ultra" else ("23" if quality == "high" else "28")
		args.append_array(PackedStringArray(["-preset", "veryfast", "-global_quality", gq]))
	elif encoder.ends_with("_mf"):
		var br: String = "16M" if quality == "ultra" else ("10M" if quality == "high" else "5M")
		var maxr: String = "24M" if quality == "ultra" else ("15M" if quality == "high" else "8M")
		args.append_array(PackedStringArray(["-b:v", br, "-maxrate", maxr]))
	else:
		var qscale: String = "2" if quality == "ultra" else ("4" if quality == "high" else "7")
		args.append_array(PackedStringArray(["-q:v", qscale]))
	return args


func _build_output_args(cfg: Dictionary, encoder: String, out_path: String) -> PackedStringArray:
	var quality: String = str(cfg.get("quality", "high"))
	var args: PackedStringArray = _build_encoder_args(encoder, quality)
	args.append_array(PackedStringArray([
		"-movflags", "+faststart",
		out_path,
	]))
	return args


func _ffmpeg_exe_path() -> String:
	return _runtime_dir.path_join("ffmpeg.exe")


func _set_state(new_state: String) -> void:
	if _state == new_state:
		return
	_state = new_state
	state_changed.emit(_state)
