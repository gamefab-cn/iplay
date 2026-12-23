extends Node

const DisplayScale = preload("res://display_scale.gd")
const VideoShaders = preload("res://video_shaders.gd")
const SubtitleModels = preload("res://subtitle_models.gd")
const LiveSubtitles = preload("res://live_subtitles.gd")
const ScreenRecorder = preload("res://screen_recorder.gd")
const FfmpegToolbox = preload("res://ffmpeg_toolbox.gd")


func _ready() -> void:
	get_window().size = Vector2i(1280, 720)
	var app: Control = load("res://main.tscn").instantiate()
	add_child(app)
	var media: Object = app.get("_media")
	if media == null:
		_fail(app.get_node("%Status").text)
		return

	for attempt in range(100):
		await get_tree().create_timer(0.05).timeout
		if app.get("_texture") != null:
			break
	var texture: Texture2D = app.get("_texture")
	if texture == null or texture.get_size() != Vector2(640, 360):
		_fail("Video was not rendered at 640x360 (got %s): %s" % [texture.get_size() if texture != null else Vector2.ZERO, media.snapshot()])
		return

	var image := texture.get_image()
	var img_size := image.get_size()
	if image.get_pixel(int(img_size.x * 0.2), int(img_size.y * 0.3)).is_equal_approx(image.get_pixel(int(img_size.x * 0.6), int(img_size.y * 0.3))):
		_fail("The video texture does not contain the test bars.")
		return

	var open_button: Button = app.get_node("%Open")
	var files = app.get_node("%Files")
	open_button.grab_focus()
	_press_space()
	if not media.snapshot().paused or files.visible:
		_fail("Space did not pause playback with the Open button focused.")
		return
	media.seek(1.25)
	await get_tree().create_timer(0.4).timeout
	if absf(float(media.snapshot().position) - 1.25) > 0.3:
		_fail("Could not seek: " + str(media.snapshot()))
		return

	if not await _check_video_tools(app, media, img_size):
		return

	var play_button: Button = app.get_node("%Play")
	play_button.grab_focus()
	_press_space()
	if media.snapshot().paused:
		_fail("Space did not resume playback with the Play button focused.")
		return
	var previous_texture: Texture2D = app.get("_texture")
	media.seek(float(media.snapshot().duration) - 0.2)
	var rewound: Dictionary
	var first_frame_ready := false
	for attempt in range(60):
		await get_tree().create_timer(0.05).timeout
		rewound = media.snapshot()
		var current_texture: Texture2D = app.get("_texture")
		if rewound.loaded and rewound.paused and absf(float(rewound.position)) <= 0.05 and current_texture != null and current_texture != previous_texture:
			first_frame_ready = true
			break
	if not first_frame_ready:
		_fail("Video did not stop on the first frame after EOF: " + str(rewound))
		return
	_press_space()
	await get_tree().create_timer(0.5).timeout
	var replay: Dictionary = media.snapshot()
	if not replay.loaded or replay.paused or replay.position <= 0.05:
		_fail("Could not replay the media from the first frame: " + str(replay))
		return

	_trace("start_video_click")
	if not await _check_video_click(app, media):
		return

	_trace("start_display_scale")
	if not _check_display_scale(app):
		return

	_trace("start_decode_mode")
	if not await _check_decode_mode(app, media):
		return

	_trace("start_enhance_mode")
	if not await _check_enhance_mode(app, media):
		return

	_trace("start_playback_speed")
	if not await _check_playback_speed(app, media):
		return

	_trace("start_context_menu")
	if not await _check_context_menu_extensions(app, media):
		return

	_trace("start_live_subtitles")
	if not _check_live_subtitles(app, media):
		return

	_trace("start_screen_recorder")
	if not await _check_screen_recorder(app, media):
		return

	_trace("start_ffmpeg_toolbox")
	if not await _check_ffmpeg_toolbox(app):
		return

	_trace("start_queue")
	if not await _check_queue(app, media):
		return

	_trace("start_portrait")
	if not await _check_portrait_and_viewport_scaling(app, media):
		return
	_trace("all_passed")
	print("Windows x64 playback passed: decoded video, pause, seek, resume, replay, hidpi, aspect, hwdec, enhance, speed, context_menu, live_subtitles, screen_recorder, ffmpeg_toolbox, playlist and privacy.")
	get_tree().quit()


func _check_display_scale(app: Control) -> bool:
	if not is_equal_approx(DisplayScale.normalize_scale(1.0), 1.0) \
			or not is_equal_approx(DisplayScale.normalize_scale(1.25), 1.25) \
			or not is_equal_approx(DisplayScale.normalize_scale(1.5), 1.5) \
			or not is_equal_approx(DisplayScale.normalize_scale(2.0), 2.0) \
			or not is_equal_approx(DisplayScale.normalize_scale(2.5), 2.5) \
			or not is_equal_approx(DisplayScale.normalize_scale(0.5), 1.0) \
			or not is_equal_approx(DisplayScale.normalize_scale(-2.0), 1.0) \
			or not is_equal_approx(DisplayScale.normalize_scale(NAN), 1.0) \
			or not is_equal_approx(DisplayScale.normalize_scale(8.0), 4.0):
		return _fail_check("DisplayScale.normalize_scale did not normalize scale bounds.")

	var uhd_usable := Rect2i(0, 0, 3840, 2080)
	var uhd_decor := Vector2i(32, 78)
	var uhd_offset := Vector2i(16, 62)
	if DisplayScale.scaled_min_size(2.0, uhd_usable.size, uhd_decor) != Vector2i(960, 640):
		return _fail_check("4K 200% minimum size mismatch.")
	if DisplayScale.scaled_window_size(Vector2(960, 600), 2.0, uhd_usable.size, uhd_decor) != Vector2i(1920, 1200):
		return _fail_check("4K 200% initial window size mismatch.")
	if DisplayScale.centered_client_position(uhd_usable, Vector2i(1920, 1200), uhd_decor, uhd_offset) != Vector2i(960, 463):
		return _fail_check("4K 200% centered window position mismatch.")

	var fhd_usable := Rect2i(0, 0, 1920, 1020)
	var fhd_decor := Vector2i(24, 58)
	if DisplayScale.scaled_min_size(1.5, fhd_usable.size, fhd_decor) != Vector2i(720, 480):
		return _fail_check("1080p 150% minimum size mismatch.")
	if DisplayScale.scaled_window_size(Vector2(960, 600), 1.5, fhd_usable.size, fhd_decor) != Vector2i(1440, 900):
		return _fail_check("1080p 150% initial window size mismatch.")

	var small_usable := Rect2i(0, 0, 1280, 660)
	var small_decor := Vector2i(16, 62)
	var small_offset := Vector2i(8, 54)
	if DisplayScale.scaled_min_size(2.0, small_usable.size, small_decor) != Vector2i(960, 598):
		return _fail_check("Small display clamped minimum size mismatch.")
	if DisplayScale.scaled_window_size(Vector2(960, 600), 2.0, small_usable.size, small_decor) != Vector2i(1264, 598):
		return _fail_check("Small display clamped window size mismatch.")
	if DisplayScale.centered_client_position(small_usable, Vector2i(1264, 598), small_decor, small_offset) != Vector2i(8, 54):
		return _fail_check("Small display centered client position mismatch.")
	if DisplayScale.clamp_client_position(Vector2i(-100, -100), small_usable, Vector2i(1264, 598), small_decor, small_offset) != Vector2i(8, 54):
		return _fail_check("Client position clamping allowed off-screen placement.")

	if DisplayScale.BASE_WINDOW_SIZE != Vector2i(1280, 720):
		return _fail_check("DisplayScale.BASE_WINDOW_SIZE should default to 1280x720.")
	if DisplayScale.is_compact_width(0.0) or not DisplayScale.is_compact_width(600.0) \
			or not DisplayScale.is_compact_width(1099.0) or DisplayScale.is_compact_width(1100.0) \
			or DisplayScale.is_compact_width(1280.0):
		return _fail_check("DisplayScale.is_compact_width threshold check failed.")
	if DisplayScale.available_dialog_size(Vector2(600, 350)) != Vector2i(576, 294) \
			or DisplayScale.available_dialog_size(Vector2.ZERO) != Vector2i(760, 480):
		return _fail_check("DisplayScale.available_dialog_size check failed.")

	var window := get_window()
	if not is_equal_approx(float(app.get("_ui_scale")), 1.0) or not is_equal_approx(window.content_scale_factor, 1.0):
		return _fail_check("Headless initial HiDPI scale should default to 1.0.")

	var original_size: Vector2i = window.size
	app.call("_apply_display_scale", 2.0, false)
	if not is_equal_approx(window.content_scale_factor, 2.0) or window.min_size != Vector2i(960, 640):
		return _fail_check("Applying 2.0x display scale did not update content_scale_factor and min_size.")
	var logical_2x: Vector2 = DisplayScale.logical_viewport_size(window)
	if absf(logical_2x.x - float(window.size.x) / 2.0) > 1.0:
		return _fail_check("Logical viewport width did not track 2.0x content_scale_factor: " + str(logical_2x))
	var open_button: Button = app.get_node("%Open")
	var decode_button: Button = app.get_node("%DecodeMode")
	if logical_2x.x > 0.0 and logical_2x.x < DisplayScale.COMPACT_LOGICAL_WIDTH:
		if not open_button.text.is_empty() or not decode_button.text.is_empty():
			return _fail_check("Compact layout did not collapse button labels under 2.0x logical width.")
	var expected_dialog_2x: Vector2i = (Vector2i(floori(logical_2x.x), floori(logical_2x.y)) - DisplayScale.DIALOG_MARGIN).max(Vector2i.ONE)
	if DisplayScale.available_dialog_size(logical_2x) != expected_dialog_2x:
		return _fail_check("Logical dialog bounds mismatch under 2.0x scale.")

	app.call("_apply_display_scale", 1.0, false)
	window.size = original_size
	app.call("_update_fullscreen_controls")
	if not is_equal_approx(window.content_scale_factor, 1.0) or window.min_size != Vector2i(480, 320):
		return _fail_check("Restoring 1.0x display scale did not reset content_scale_factor and min_size.")
	if DisplayScale.logical_viewport_size(window).x >= DisplayScale.COMPACT_LOGICAL_WIDTH and open_button.text != "打开文件":
		return _fail_check("Restoring 1.0x display scale did not restore full button labels.")
	return true


func _check_decode_mode(app: Control, media: Object) -> bool:
	var decode_button: Button = app.get_node("%DecodeMode")
	var notice: Label = app.get_node("%Notice")
	var initial: Dictionary = media.snapshot()
	if decode_button.button_pressed or bool(initial.get("hwdec_requested", true)):
		return _fail_check("Headless playback should start in software decoding: " + str(initial))

	decode_button.button_pressed = true
	var settled: Dictionary = {}
	for attempt in range(35):
		await get_tree().create_timer(0.1).timeout
		settled = media.snapshot()
		if bool(settled.get("hwdec_fallback", false)) or not str(settled.get("hwdec_active", "")).is_empty():
			break

	if not bool(settled.get("hwdec_requested", false)):
		return _fail_check("Enabling decode toggle did not request hardware decoding: " + str(settled))
	if bool(settled.get("hwdec_fallback", false)):
		if not notice.visible or not ("不兼容硬解" in notice.text):
			return _fail_check("Hardware decoding fallback did not display user warning notice: " + notice.text)
		if decode_button.theme_type_variation != &"WarningPillButton":
			return _fail_check("Decode button did not enter warning style on fallback.")
	elif str(settled.get("hwdec_active", "")).is_empty():
		return _fail_check("Hardware decoding neither activated nor reported fallback: " + str(settled))

	decode_button.button_pressed = false
	await get_tree().create_timer(0.25).timeout
	var sw: Dictionary = media.snapshot()
	if bool(sw.get("hwdec_requested", true)) or bool(sw.get("hwdec_fallback", true)):
		return _fail_check("Disabling decode toggle did not restore software decoding: " + str(sw))
	if decode_button.theme_type_variation != &"TogglePillButton" or not bool(sw.get("loaded", false)):
		return _fail_check("Switching back to software decoding broke playback state: " + str(sw))
	return true


func _check_enhance_mode(app: Control, media: Object) -> bool:
	var enhance_button: Button = app.get_node("%Enhance")
	var initial_snap: Dictionary = media.snapshot()
	if str(initial_snap.get("renderer", "")) != "sw" or bool(media.is_gpu()):
		return _fail_check("Headless playback should fall back to software renderer: " + str(initial_snap))
	var shader_dir: String = VideoShaders.prepare_shader_dir()
	if shader_dir.is_empty():
		return _fail_check("VideoShaders.prepare_shader_dir() returned an empty path.")
	for shader_name in ["cas.glsl", "ravu-lite-ar-r3.hook"]:
		var shader_path: String = shader_dir.path_join(shader_name)
		var shader_file := FileAccess.open(shader_path, FileAccess.READ)
		if shader_file == null or shader_file.get_length() <= 0:
			return _fail_check("Bundled shader was not extracted to user data dir: " + shader_path)
		shader_file.close()
	var ravu_text: String = FileAccess.get_file_as_string(shader_dir.path_join("ravu-lite-ar-r3.hook"))
	if ravu_text.length() < 100000 or not ("//!TEXTURE ravu_lite_lut3" in ravu_text):
		return _fail_check("RAVU-Lite-AR-r3 shader content is incomplete: " + str(ravu_text.length()))

	var initial_mode: String = str(initial_snap.get("enhance_mode", ""))
	if initial_mode != "off" or enhance_button.button_pressed or enhance_button.text != "原画":
		return _fail_check("Headless playback should start with enhance mode off: " + initial_mode)

	var invalid_err: String = media.set_enhance_mode("invalid")
	if invalid_err.is_empty():
		return _fail_check("Invalid enhance mode should return an error.")

	var expected_sequence: Array = [
		["clear", "清晰", true],
		["cinema", "影院", true],
		["super", "超分", true],
		["soft", "护眼", true],
		["off", "原画", false],
	]
	for step in expected_sequence:
		var target_mode: String = step[0]
		var target_label: String = step[1]
		var target_pressed: bool = step[2]
		enhance_button.pressed.emit()
		await get_tree().create_timer(0.25).timeout
		var snap: Dictionary = media.snapshot()
		if str(snap.get("enhance_mode", "")) != target_mode or not bool(snap.get("loaded", false)):
			return _fail_check("Enhance preset %s failed to apply cleanly: %s" % [target_mode, str(snap)])
		if enhance_button.button_pressed != target_pressed or enhance_button.text != target_label:
			return _fail_check("Enhance button state mismatch for %s: pressed=%s text=%s" % [target_mode, str(enhance_button.button_pressed), enhance_button.text])
		var tex: Texture2D = app.get("_texture")
		if tex == null or tex.get_size().x <= 0.0 or tex.get_size().y <= 0.0:
			return _fail_check("Video texture became invalid under enhance preset: " + target_mode)
	return true


func _check_playback_speed(app: Control, media: Object) -> bool:
	var speed_button: Button = app.get_node("%Speed")
	var notice: Label = app.get_node("%Notice")
	var initial_snap: Dictionary = media.snapshot()
	if not is_equal_approx(float(initial_snap.get("speed", 0.0)), 1.0) \
			or speed_button.button_pressed or speed_button.text != "倍速":
		return _fail_check("Playback speed should start at 1.0x: " + str(initial_snap))

	var invalid_err: String = str(media.set_speed(-1.0))
	if invalid_err.is_empty():
		return _fail_check("Negative playback speed should return an error.")

	# Test clamping and button state synchronization.
	app.call("_set_playback_speed", 9.0, false)
	if not is_equal_approx(float(media.snapshot().get("speed", 0.0)), 4.0) \
			or not speed_button.button_pressed or speed_button.text != "4.0x":
		return _fail_check("Upper speed clamp failed: " + str(media.snapshot()))
	app.call("_set_playback_speed", 0.1, false)
	if not is_equal_approx(float(media.snapshot().get("speed", 0.0)), 0.25) \
			or speed_button.text != "0.25x":
		return _fail_check("Lower speed clamp failed: " + str(media.snapshot()))

	# Test keyboard shortcuts: reset (\), speed up (]), speed down ([).
	var send_key := func(keycode: Key, pressed: bool) -> void:
		var ev := InputEventKey.new()
		ev.keycode = keycode
		ev.pressed = pressed
		get_window().push_input(ev)

	app.get_node("%Play").grab_focus()
	send_key.call(KEY_BACKSLASH, true)
	send_key.call(KEY_BACKSLASH, false)
	if not is_equal_approx(float(media.snapshot().get("speed", 0.0)), 1.0) \
			or speed_button.button_pressed or speed_button.text != "倍速":
		return _fail_check("Backslash shortcut did not reset playback speed to 1.0x.")

	send_key.call(KEY_BRACKETRIGHT, true)
	send_key.call(KEY_BRACKETRIGHT, false)
	if not is_equal_approx(float(media.snapshot().get("speed", 0.0)), 1.25) \
			or speed_button.text != "1.25x":
		return _fail_check("Right bracket shortcut did not step speed up to 1.25x.")

	send_key.call(KEY_BRACKETLEFT, true)
	send_key.call(KEY_BRACKETLEFT, false)
	if not is_equal_approx(float(media.snapshot().get("speed", 0.0)), 1.0):
		return _fail_check("Left bracket shortcut did not step speed down to 1.0x.")

	# Test holding Right Arrow for temporary 2.0x boost and restoring base speed on release.
	app.call("_set_playback_speed", 1.25, false)
	media.seek(0.2)
	if bool(media.snapshot().get("paused", false)):
		media.toggle_pause()
	await get_tree().create_timer(0.15).timeout

	send_key.call(KEY_RIGHT, true)
	await get_tree().create_timer(0.42).timeout
	var boosted_snap: Dictionary = media.snapshot()
	if not bool(app.get("_temp_speed_boost")) \
			or not is_equal_approx(float(boosted_snap.get("speed", 0.0)), 2.0) \
			or speed_button.text != "2.0x" \
			or not notice.visible or not ("2.0x" in notice.text):
		send_key.call(KEY_RIGHT, false)
		return _fail_check("Holding Right Arrow did not activate temporary 2.0x boost: " + str(boosted_snap))

	send_key.call(KEY_RIGHT, false)
	await get_tree().create_timer(0.08).timeout
	var restored_snap: Dictionary = media.snapshot()
	if bool(app.get("_temp_speed_boost")) \
			or not is_equal_approx(float(restored_snap.get("speed", 0.0)), 1.25) \
			or speed_button.text != "1.25x":
		return _fail_check("Releasing Right Arrow did not restore base 1.25x speed: " + str(restored_snap))

	app.call("_set_playback_speed", 1.0, false)
	return true


func _check_context_menu_extensions(app: Control, media: Object) -> bool:
	media.seek(0.2)
	if bool(media.snapshot().get("paused", false)):
		media.toggle_pause()
	var picture: TextureRect = app.get_node("%Picture")
	# 1. Aspect ratio, fill crop, rotation, horizontal flip, and reset.
	app.call("_set_aspect_mode", "16:9", "16:9", false)
	if str(media.snapshot().get("aspect_mode", "")) != "16:9" or picture.stretch_mode != TextureRect.STRETCH_KEEP_ASPECT_CENTERED:
		return _fail_check("Failed to switch aspect mode to 16:9.")
	app.call("_set_aspect_mode", "fill", "fill", false)
	if str(app.get("_aspect_mode")) != "fill" or picture.stretch_mode != TextureRect.STRETCH_KEEP_ASPECT_COVERED:
		return _fail_check("Failed to switch aspect mode to fill.")
	app.call("_set_video_rotate", 90, false)
	if int(media.snapshot().get("video_rotate", -1)) != 90:
		return _fail_check("Failed to rotate video to 90 degrees.")
	app.call("_set_video_flip_h", true, false)
	await get_tree().create_timer(0.15).timeout
	if not picture.flip_h or not bool(media.snapshot().get("video_flip_h", false)) or not bool(media.snapshot().get("loaded", false)):
		return _fail_check("Horizontal flip broke playback state.")
	app.call("_reset_video_transform")
	var reset_snap: Dictionary = media.snapshot()
	if str(app.get("_aspect_mode")) != "auto" or str(reset_snap.get("aspect_mode", "")) != "auto" \
			or picture.stretch_mode != TextureRect.STRETCH_KEEP_ASPECT_CENTERED \
			or int(reset_snap.get("video_rotate", -1)) != 0 or bool(reset_snap.get("video_flip_h", true)) or picture.flip_h:
		return _fail_check("Resetting video transform did not restore defaults: " + str(reset_snap))

	# 2. Volume boost (up to 200%) and mute toggle.
	app.call("_set_volume", 150.0, false)
	if absf(float(media.snapshot().get("volume", 0.0)) - 150.0) > 1.0:
		return _fail_check("Volume boost 150% did not apply: " + str(media.snapshot()))
	app.call("_set_volume", 260.0, false)
	if absf(float(media.snapshot().get("volume", 0.0)) - 200.0) > 1.0:
		return _fail_check("Volume clamp to 200% failed: " + str(media.snapshot()))
	app.call("_set_mute", true, false)
	if not bool(media.snapshot().get("mute", false)):
		return _fail_check("Mute toggle did not apply.")
	app.call("_set_volume", 100.0, false)
	if bool(media.snapshot().get("mute", true)) or absf(float(media.snapshot().get("volume", 0.0)) - 100.0) > 1.0:
		return _fail_check("Restoring volume to 100% did not unmute.")

	# 3. External subtitle loading, track listing, and subtitle delay.
	var tmp_srt: String = OS.get_user_data_dir().path_join("test_ext_sub_%d.srt" % OS.get_process_id())
	var f := FileAccess.open(tmp_srt, FileAccess.WRITE)
	if f == null:
		return _fail_check("Could not create temporary SRT fixture.")
	f.store_string("1\n00:00:00,000 --> 00:00:04,000\n外挂字幕测试\n")
	f.close()
	var sub_err: String = str(media.add_subtitle_file(tmp_srt))
	if not sub_err.is_empty():
		DirAccess.remove_absolute(tmp_srt)
		return _fail_check("add_subtitle_file failed: " + sub_err)
	var found_ext_sub := false
	var tracks: Array = []
	for attempt in range(20):
		await get_tree().create_timer(0.05).timeout
		tracks = media.get_tracks()
		for tr in tracks:
			if tr is Dictionary and str(tr.get("type", "")) == "sub" and bool(tr.get("external", false)):
				found_ext_sub = true
				break
		if found_ext_sub:
			break
	if not found_ext_sub:
		DirAccess.remove_absolute(tmp_srt)
		return _fail_check("External subtitle track did not appear in get_tracks(): " + str(tracks))
	app.call("_set_subtitle_delay", 0.5, false)
	if absf(float(media.snapshot().get("sub_delay", 0.0)) - 0.5) > 0.05:
		DirAccess.remove_absolute(tmp_srt)
		return _fail_check("Subtitle delay 0.5s did not apply.")
	app.call("_set_subtitle_delay", 0.0, false)
	media.set_subtitle_track(0)
	DirAccess.remove_absolute(tmp_srt)

	# 4. Media info query & dialog, always-on-top toggle, and context menu privacy isolation.
	var info: Dictionary = media.get_media_info()
	if int(info.get("width", 0)) != 640 or int(info.get("height", 0)) != 360 \
			or str(info.get("renderer", "")).is_empty() or str(info.get("hwdec_codecs", "")) != "all":
		return _fail_check("get_media_info() returned incomplete metadata: " + str(info))
	app.call("_open_media_info")
	var info_dlg: AcceptDialog = app.get("_media_info_dialog")
	if info_dlg == null or not info_dlg.visible:
		return _fail_check("MediaInfoDialog did not open.")
	info_dlg.hide()

	app.call("_toggle_always_on_top", false)
	if not bool(app.get("_always_on_top")):
		return _fail_check("Always-on-top toggle did not enable.")
	app.call("_toggle_always_on_top", false)
	if bool(app.get("_always_on_top")):
		return _fail_check("Always-on-top toggle did not disable.")

	app.call("_rebuild_context_menu")
	var ctx_menu: PopupMenu = app.get("_context_menu")
	if ctx_menu == null or ctx_menu.get_item_index(int(app.CTX_REVEAL_FILE)) == -1:
		return _fail_check("Normal context menu should expose reveal-in-explorer item.")

	# Privacy mode must hide reveal-in-explorer and block _reveal_current_file().
	app.set("_private", true)
	app.call("_rebuild_context_menu")
	var reveal_idx_private: int = ctx_menu.get_item_index(int(app.CTX_REVEAL_FILE))
	var reveal_blocked: bool = not bool(app.call("_reveal_current_file"))
	app.set("_private", false)
	if reveal_idx_private != -1 or not reveal_blocked:
		return _fail_check("Privacy mode leaked reveal-in-explorer in context menu.")
	return true


func _check_video_tools(app: Control, media: Object, expected_size: Vector2i) -> bool:
	var before: float = media.snapshot().position
	app.get_node("%FrameForward").pressed.emit()
	await get_tree().create_timer(0.35).timeout
	var advanced: Dictionary = media.snapshot()
	if not advanced.paused or advanced.position <= before or advanced.position - before > 0.15:
		return _fail_check("Forward step did not advance one frame and pause: " + str(advanced))
	app.get_node("%FrameBack").pressed.emit()
	await get_tree().create_timer(0.45).timeout
	var reversed: Dictionary = media.snapshot()
	if not reversed.paused or reversed.position >= advanced.position or advanced.position - reversed.position > 0.15:
		return _fail_check("Backward step did not rewind one frame and pause: " + str(reversed))

	var source := OS.get_cmdline_user_args()[0]
	var folder := source.get_base_dir().path_join("截图")
	var screenshot: String = app.call("_take_screenshot", folder)
	var saved := Image.load_from_file(screenshot) if not screenshot.is_empty() else null
	if saved == null or saved.is_empty() or saved.get_size() != expected_size:
		return _fail_check("Screenshot did not contain the current video frame.")
	if saved.get_pixel(int(expected_size.x * 0.2), int(expected_size.y * 0.3)).is_equal_approx(saved.get_pixel(int(expected_size.x * 0.6), int(expected_size.y * 0.3))):
		return _fail_check("Screenshot does not contain the video test bars.")
	return true


func _check_queue(app: Control, media: Object) -> bool:
	var original: String = OS.get_cmdline_user_args()[0]
	var folder := original.get_base_dir()
	var next := folder.path_join("下一项.mp4")
	var private_folder := folder.path_join("私密目录")
	var private_file := private_folder.path_join("私密文件.mp4")
	if DirAccess.make_dir_recursive_absolute(private_folder) != OK or DirAccess.copy_absolute(original, next) != OK or DirAccess.copy_absolute(original, private_file) != OK:
		return _fail_check("Could not create playlist playback fixtures.")

	var queue: RefCounted = app.get("_queue")
	var open: Button = app.get_node("%Open")
	var files = app.get_node("%Files")
	var private_picker: Window = app.get_node("%PrivateFiles")
	var privacy: CheckButton = app.get_node("%Private")

	app.call("_receive_files", PackedStringArray([original, folder.path_join("不存在.mp4")]))
	if queue.entries.size() != 2 or not await _wait_for_file(app, media, original):
		return _fail_check("Replacing the playlist did not play the first file.")
	var first: int = queue.current
	app.call("_choose_file", true)
	files.hide()
	app.call("_receive_files", PackedStringArray([next]))
	if queue.entries.size() != 3 or queue.current != first:
		return _fail_check("Appending a file interrupted playback or replaced the playlist.")
	app.call("_play_selected", queue.entries[-1])
	app.call("_play_selected", first)
	if not await _wait_for_file(app, media, original):
		return _fail_check("Rapid replacement left the wrong file active.")
	media.seek(float(media.snapshot().duration) - 0.2)
	if not await _wait_for_file(app, media, next) or not queue.errors.has(queue.entries[1]):
		return _fail_check("Natural EOF did not skip and mark an unavailable file.")

	app.call("_set_repeat", 1)
	media.seek(float(media.snapshot().duration) - 0.2)
	if not await _wait_for_file(app, media, original):
		return _fail_check("Playlist repeat did not wrap to the first file.")
	app.call("_set_repeat", 2)
	media.seek(float(media.snapshot().duration) - 0.2)
	await get_tree().create_timer(0.9).timeout
	if not media.snapshot().loaded or media.snapshot().position > 2.0 or app.get("_path") != original:
		return _fail_check("Single repeat did not restart the current file.")

	app.call("_set_shuffle", true)
	app.call("_set_repeat", 0)
	var current: int = queue.current
	app.call("_step_queue", 1)
	if queue.current == current or not await _wait_for_file(app, media, next):
		return _fail_check("Shuffle did not play the healthy unplayed item.")
	app.call("_step_queue", -1)
	if queue.current != current or not await _wait_for_file(app, media, original):
		return _fail_check("Previous did not follow the shuffle history.")

	files.current_dir = folder
	var normal_directory: String = files.current_dir
	var recent: PackedStringArray = files.recent_directories()
	var entries: Array = queue.entries.duplicate()
	var selection: int = app.get("_selected")
	media.seek(1.25)
	await get_tree().create_timer(0.3).timeout
	privacy.button_pressed = true
	open.pressed.emit()
	if not private_picker.visible or files.visible:
		return _fail_check("Privacy mode did not use the private file picker.")
	private_picker.call("_browse", private_folder)
	private_picker.call("_submit_path", private_file)
	if not await _wait_for_file(app, media, private_file):
		return _fail_check("The private picker did not play the selected file.")
	if queue.entries != entries or files.current_dir != normal_directory or files.recent_directories() != recent:
		return _fail_check("Private playback changed the playlist or normal picker history.")

	var tmp_playback: String = OS.get_user_data_dir().path_join("test_playback_state_%d.json" % OS.get_process_id())
	var tmp_picker: String = OS.get_user_data_dir().path_join("test_picker_state_%d.json" % OS.get_process_id())
	if bool(private_picker.call("save_state", tmp_picker)) or FileAccess.file_exists(tmp_picker):
		DirAccess.remove_absolute(tmp_picker)
		return _fail_check("Private picker must refuse to persist directory state.")
	if not bool(app.call("_save_playback_state", tmp_playback)):
		return _fail_check("Failed to save playback state while in privacy mode.")
	var saved_during_private: String = FileAccess.get_file_as_string(tmp_playback)
	if (private_file in saved_during_private) or (private_folder in saved_during_private):
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("Playback state leaked private media path during privacy session.")

	open.pressed.emit()
	var private_location: LineEdit = private_picker.get_node("%Location")
	var home := DirAccess.open(app.get("_home"))
	if private_location.text != home.get_current_dir():
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("The private picker retained the previous directory.")
	private_picker.hide()
	privacy.button_pressed = false
	if media.snapshot().loaded or app.get("_path") != "" or queue.entries != entries or app.get("_selected") != selection:
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("Leaving privacy mode did not restore the stopped regular queue.")
	app.call("_toggle_play")
	if not await _wait_for_file(app, media, original):
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("The original file did not resume on request.")
	await get_tree().create_timer(0.25).timeout
	if media.snapshot().position < 1.0:
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("The regular playback position was lost during the private session.")

	# Verify regular picker directory persistence & reload.
	if not bool(files.call("save_state", tmp_picker)):
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("Normal picker failed to save directory state.")
	files.current_dir = app.get("_home")
	files.call("load_state", tmp_picker)
	DirAccess.remove_absolute(tmp_picker)
	if files.current_dir != normal_directory:
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("Normal picker did not restore last_dir from persisted state.")

	# Verify regular playlist & position persistence across simulated restart.
	if not bool(app.call("_save_playback_state", tmp_playback)):
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("Failed to save regular playback state.")
	app.call("_stop_media")
	queue.replace(PackedStringArray())
	app.call("_set_shuffle", false)
	if not bool(app.call("_load_playback_state", tmp_playback)):
		DirAccess.remove_absolute(tmp_playback)
		return _fail_check("Failed to load regular playback state.")
	DirAccess.remove_absolute(tmp_playback)
	var restored_paths: PackedStringArray = queue.ordered_paths()
	if restored_paths != PackedStringArray([original, next]) or not bool(queue.shuffled) \
			or app.get("_path") != "" or float(app.get("_regular_resume_position")) < 1.0:
		return _fail_check("Restored playback state mismatch: paths=%s shuffled=%s pos=%s" % [str(restored_paths), str(queue.shuffled), str(app.get("_regular_resume_position"))])
	app.call("_toggle_play")
	if not await _wait_for_file(app, media, original):
		return _fail_check("Restored playlist did not start on play request.")
	await get_tree().create_timer(0.25).timeout
	if float(media.snapshot().position) < 1.0:
		return _fail_check("Restored playback did not seek to persisted resume position.")
	return true


func _check_portrait_and_viewport_scaling(app: Control, media: Object) -> bool:
	var portrait: String = OS.get_cmdline_user_args()[0].get_base_dir().path_join("竖屏测试.mp4")
	if not FileAccess.file_exists(portrait):
		return _fail_check("Portrait test fixture is missing: " + portrait)

	media.set_viewport_size(900, 1600)
	app.call("_start_media", portrait)
	var portrait_tex: Texture2D = null
	for attempt in range(80):
		await get_tree().create_timer(0.05).timeout
		var candidate: Texture2D = app.get("_texture")
		if candidate != null and candidate.get_size() == Vector2(720, 1280):
			portrait_tex = candidate
			break
	if portrait_tex == null:
		var actual_tex: Texture2D = app.get("_texture")
		return _fail_check("Portrait video did not render at native 720x1280: " + str(actual_tex.get_size() if actual_tex != null else Vector2.ZERO))

	var portrait_img := portrait_tex.get_image()
	var left_edge: Color = portrait_img.get_pixel(4, int(1280 * 0.3))
	var right_edge: Color = portrait_img.get_pixel(720 - 5, int(1280 * 0.3))
	if maxf(left_edge.r, maxf(left_edge.g, left_edge.b)) <= 0.35 or maxf(right_edge.r, maxf(right_edge.g, right_edge.b)) <= 0.35:
		return _fail_check("Portrait video frame contained baked-in black pillarbox bars: %s / %s" % [left_edge, right_edge])
	if portrait_img.get_pixel(int(720 * 0.2), int(1280 * 0.3)).is_equal_approx(portrait_img.get_pixel(int(720 * 0.6), int(1280 * 0.3))):
		return _fail_check("Portrait video texture does not contain the test bars.")

	if not bool(media.snapshot().get("paused", false)):
		media.toggle_pause()
	await get_tree().create_timer(0.15).timeout
	media.set_viewport_size(360, 640)
	var resized_tex: Texture2D = null
	for attempt in range(30):
		await get_tree().create_timer(0.05).timeout
		var candidate: Texture2D = app.get("_texture")
		if candidate != null and candidate.get_size() == Vector2(360, 640):
			resized_tex = candidate
			break
	if resized_tex == null:
		var actual_resized: Texture2D = app.get("_texture")
		return _fail_check("Paused viewport resize did not rescale portrait video to 360x640: " + str(actual_resized.get_size() if actual_resized != null else Vector2.ZERO))

	app.call("_sync_video_viewport_size")
	return true


func _check_video_click(app: Control, media: Object) -> bool:
	if bool(media.snapshot().get("paused", true)):
		return _fail_check("Media should be playing before checking single-click toggle.")

	var send_click := func(is_double: bool) -> void:
		var click := InputEventMouseButton.new()
		click.button_index = MOUSE_BUTTON_LEFT
		click.pressed = true
		click.double_click = is_double
		app.call("_video_input", click)

	send_click.call(false)
	await get_tree().create_timer(0.35).timeout
	if not bool(media.snapshot().get("paused", false)):
		return _fail_check("Single-clicking the video viewport did not pause playback.")

	send_click.call(false)
	await get_tree().create_timer(0.35).timeout
	if bool(media.snapshot().get("paused", true)):
		return _fail_check("Single-clicking the video viewport did not resume playback.")

	send_click.call(false)
	await get_tree().create_timer(0.05).timeout
	send_click.call(true)
	await get_tree().create_timer(0.35).timeout
	if bool(media.snapshot().get("paused", true)):
		return _fail_check("Double-clicking the video viewport should toggle fullscreen without pausing.")

	var deck: Control = app.get_node("%ControlDeck")
	var slot: Control = app.get_node("%FullscreenDeckSlot")
	var layout: Control = app.get_node("%Layout")
	var native_fs: bool = bool(app.call("_is_fullscreen"))
	if not native_fs:
		app.call("_sync_fullscreen_overlay", true)
	if deck.get_parent() != slot or not deck.visible or not bool(app.get("_fullscreen_ui_visible")):
		return _fail_check("Fullscreen mode did not dock ControlDeck into FullscreenDeckSlot.")

	app.set("_fullscreen_idle_elapsed", float(app.FULLSCREEN_IDLE_HIDE_DELAY) + 0.1)
	app.call("_process", 0.05)
	if bool(app.get("_fullscreen_ui_visible")) or deck.visible:
		return _fail_check("Fullscreen UI did not auto-hide after idle timeout.")

	var motion := InputEventMouseMotion.new()
	motion.position = Vector2(240.0, 180.0)
	motion.relative = Vector2(24.0, 0.0)
	app.call("_input", motion)
	if not bool(app.get("_fullscreen_ui_visible")) or not deck.visible:
		return _fail_check("Mouse movement in fullscreen did not reveal ControlDeck.")

	if native_fs:
		app.call("_toggle_fullscreen")
	else:
		app.call("_sync_fullscreen_overlay", false)
	if deck.get_parent() != layout or not deck.visible or slot.visible:
		return _fail_check("Exiting fullscreen did not restore ControlDeck to regular Layout.")
	return true


func _check_live_subtitles(app: Control, media: Object) -> bool:
	var live: Node = app.get("_live_subtitles")
	var sub_button: Button = app.get_node("%Subtitle")
	var sub_dialog: AcceptDialog = app.get("_subtitle_dialog")
	if live == null or sub_button == null or sub_dialog == null:
		return _fail_check("Live subtitle components were not initialized.")

	var bins: Dictionary = live.call("has_runtime_binaries")
	if not bool(bins.get("ffmpeg", false)) or not bool(bins.get("whisper", false)) or not bool(bins.get("llama", false)):
		return _fail_check("Bundled offline subtitle runtime binaries are missing: " + str(bins))

	var runtime_dir: String = str(app.get("_runtime_dir"))
	var ffmpeg_exit: int = int(media.run_hidden_sync(runtime_dir.path_join("ffmpeg.exe"), PackedStringArray(["-version"]), runtime_dir, 8000))
	if ffmpeg_exit != 0:
		return _fail_check("run_hidden_sync failed for ffmpeg -version: exit=" + str(ffmpeg_exit))

	if not SubtitleModels.is_valid_language("zh-CN") or not SubtitleModels.is_valid_language("ja") \
			or SubtitleModels.is_valid_language("xx-invalid"):
		return _fail_check("SubtitleModels language validation failed.")
	if not SubtitleModels.matches_detected_language("en", "English") \
			or SubtitleModels.matches_detected_language("zh-TW", "chinese"):
		return _fail_check("SubtitleModels detected language matching failed.")

	var tmp_cfg: String = OS.get_user_data_dir().path_join("test_subtitle_cfg_%d.json" % OS.get_process_id())
	if not SubtitleModels.save_config({
		"target_lang": "ja",
		"whisper_model": "",
		"translator_model": "",
		"text_color": "#fde047",
		"text_alpha": 0.75,
		"bg_alpha": 0.0,
		"font_size": 24,
		"pos_x": 0.25,
		"pos_y": 0.20,
	}, tmp_cfg):
		return _fail_check("Failed to save subtitle config.")
	var reloaded: Dictionary = SubtitleModels.load_config(tmp_cfg)
	DirAccess.remove_absolute(tmp_cfg)
	if str(reloaded.get("target_lang", "")) != "ja" \
			or str(reloaded.get("text_color", "")) != "#FDE047" \
			or not is_equal_approx(float(reloaded.get("text_alpha", 0.0)), 0.75) \
			or not is_equal_approx(float(reloaded.get("bg_alpha", 1.0)), 0.0) \
			or int(reloaded.get("font_size", 0)) != 24 \
			or not is_equal_approx(float(reloaded.get("pos_x", 0.0)), 0.25) \
			or not is_equal_approx(float(reloaded.get("pos_y", 0.0)), 0.20):
		return _fail_check("Subtitle config persistence mismatch: " + str(reloaded))

	# Subtitle style clamping & normalized drag coordinate math.
	var clamped_style: Dictionary = SubtitleModels.normalize_style({
		"text_color": "not-a-color",
		"text_alpha": 0.02,
		"bg_alpha": 2.5,
		"font_size": 99,
		"pos_x": -1.0,
		"pos_y": 2.0,
	})
	if str(clamped_style["text_color"]) != SubtitleModels.DEFAULT_TEXT_COLOR \
			or not is_equal_approx(float(clamped_style["text_alpha"]), SubtitleModels.MIN_TEXT_ALPHA) \
			or not is_equal_approx(float(clamped_style["bg_alpha"]), 1.0) \
			or int(clamped_style["font_size"]) != SubtitleModels.MAX_FONT_SIZE:
		return _fail_check("Subtitle style normalization bounds failed: " + str(clamped_style))

	var top_left: Vector2 = SubtitleModels.compute_caption_top_left(Vector2(1000.0, 600.0), Vector2(300.0, 40.0), 0.5, 0.9)
	if absf(top_left.x - 350.0) > 1.0 or absf(top_left.y - 520.0) > 1.0:
		return _fail_check("Subtitle caption top-left layout mismatch: " + str(top_left))
	var snapped_center: Vector2 = SubtitleModels.compute_normalized_pos(Vector2(1000.0, 600.0), Vector2(300.0, 40.0), Vector2(358.0, 100.0), true)
	if not is_equal_approx(snapped_center.x, 0.5):
		return _fail_check("Subtitle horizontal center snap failed: " + str(snapped_center))

	# Silence detection: all-zero PCM should be silent; loud PCM should not be silent.
	var silent_wav := PackedByteArray()
	silent_wav.resize(44 + 640)
	if not LiveSubtitles.is_pcm_silent(silent_wav):
		return _fail_check("All-zero WAV was not detected as silent.")
	var loud_wav := PackedByteArray()
	loud_wav.resize(44 + 640)
	for i in range(44, loud_wav.size(), 2):
		loud_wav[i] = 0x00
		loud_wav[i + 1] = 0x40
	if LiveSubtitles.is_pcm_silent(loud_wav):
		return _fail_check("Non-silent WAV was misclassified as silent.")

	# Whisper response parsing & noise filtering.
	var sample_whisper := '{"detected_language":"english","segments":[{"start":0.2,"end":2.4,"text":" [Music] "},{"start":2.5,"end":5.1,"text":" Hello world! "}]}'
	var parsed: Dictionary = LiveSubtitles.parse_whisper_response(sample_whisper, 12.0)
	var segs: Array = parsed.get("segments", [])
	if str(parsed.get("detected_language", "")) != "english" or segs.size() != 1:
		return _fail_check("Whisper verbose_json parsing failed: " + str(parsed))
	var seg0: Dictionary = segs[0]
	if absf(float(seg0.get("start", 0.0)) - 14.5) > 0.01 or str(seg0.get("text", "")) != "Hello world!":
		return _fail_check("Whisper timestamp offset or text mismatch: " + str(seg0))

	# Translation output cleanup (<think>, prefix, quotes) & cue lookup.
	var sample_chat := '{"choices":[{"message":{"content":"<think>reasoning</think>\\n译文：\\"你好世界！\\""}}]}'
	var cleaned: String = LiveSubtitles.parse_chat_translation(sample_chat)
	if cleaned != "你好世界！":
		return _fail_check("Translation cleanup failed, got: " + cleaned)
	var cues: Array = [{"start": 1.0, "end": 3.0, "text": cleaned}]
	if LiveSubtitles.lookup_cue_text(cues, 2.0) != "你好世界！" or not LiveSubtitles.lookup_cue_text(cues, 5.0).is_empty():
		return _fail_check("Subtitle cue lookup failed.")

	# Selecting a language when models are not installed should open the offline model dialog cleanly.
	app.call("_select_subtitle_language", "zh-CN", false)
	if not sub_dialog.visible:
		return _fail_check("Selecting translation language without local models did not open SubtitleDialog.")
	sub_dialog.hide()
	app.call("_select_subtitle_language", "off", false)
	if sub_button.button_pressed or sub_button.text != "字幕":
		return _fail_check("Turning off subtitles did not restore Subtitle button state.")
	return true


func _check_screen_recorder(app: Control, media: Object) -> bool:
	var recorder: ScreenRecorder = app.get("_recorder")
	var screenshot_btn: Button = app.get_node("%Screenshot")
	var record_btn: Button = app.get_node("%RecordScreen")
	if recorder == null or screenshot_btn == null or record_btn == null:
		return _fail_check("Screen recorder or standalone Screenshot/Record buttons were not initialized.")
	if not recorder.is_available():
		return _fail_check("ScreenRecorder reported unavailable (missing IplayRecorder or ffmpeg.exe).")

	# 1. RecordScreen button sits right next to Screenshot and is enabled in normal mode.
	if record_btn.get_index() != screenshot_btn.get_index() + 1:
		return _fail_check("RecordScreen button is not placed immediately next to Screenshot.")
	if record_btn.disabled:
		return _fail_check("Screen recording button should be enabled in normal mode.")

	# 2. Privacy mode must strictly disable screen recording across standalone button, context menu, and direct action.
	app.set("_private", true)
	app.call("_update_record_button")
	app.call("_rebuild_context_menu")
	var ctx_menu: PopupMenu = app.get("_context_menu")
	var rec_ctx_idx: int = ctx_menu.get_item_index(int(app.CTX_RECORD_SCREEN))
	var rec_ctx_disabled: bool = rec_ctx_idx == -1 or ctx_menu.is_item_disabled(rec_ctx_idx)
	var rec_btn_disabled: bool = record_btn.disabled
	var open_blocked: bool = not bool(app.call("_open_recorder_dialog"))
	app.set("_private", false)
	app.call("_update_record_button")
	if not rec_btn_disabled or not rec_ctx_disabled or not open_blocked:
		return _fail_check("Privacy mode failed to disable screen recording: btn=%s ctx=%s blocked=%s" % [
			str(rec_btn_disabled), str(rec_ctx_disabled), str(open_blocked)
		])

	# 3. Normal mode opens RecorderDialog cleanly and enumerates monitors & windows without crashing.
	var monitors: Array = recorder.list_monitors()
	if monitors.is_empty() or not (monitors[0] is Dictionary) or int(monitors[0].get("width", 0)) <= 0:
		return _fail_check("ScreenRecorder.list_monitors() returned invalid monitor list: " + str(monitors))
	var native_rec: Object = recorder.get("_native")
	if native_rec == null or not native_rec.has_method("start_desktop_recording") \
			or not native_rec.has_method("start_window_recording") \
			or not native_rec.has_method("set_recording_paused") \
			or not native_rec.has_method("stop_recording_process") \
			or not native_rec.has_method("list_monitors") \
			or not native_rec.has_method("open_region_selector") \
			or not native_rec.has_method("poll_region_result") \
			or not native_rec.has_method("show_recording_pill") \
			or not native_rec.has_method("poll_pill_action") \
			or not native_rec.has_method("show_region_border") \
			or not native_rec.has_method("hide_region_border") \
			or not native_rec.has_method("reveal_file_in_explorer"):
		return _fail_check("IplayRecorder missing native pipe capture, reveal, or overlay bindings.")
	var windows: Array = recorder.list_windows()
	if not (windows is Array):
		return _fail_check("IplayRecorder.list_windows() did not return an Array.")
	if not bool(app.call("_open_recorder_dialog")):
		return _fail_check("Failed to open RecorderDialog in normal mode.")
	var rec_dlg: AcceptDialog = app.get("_recorder_dialog")
	if rec_dlg == null or not rec_dlg.visible:
		return _fail_check("RecorderDialog did not become visible.")
	rec_dlg.hide()

	# 4. Even-pixel alignment & config persistence.
	var aligned: Rect2i = ScreenRecorder.align_even_rect(Rect2i(11, 13, 641, 361))
	if aligned != Rect2i(11, 13, 640, 360):
		return _fail_check("Even rect alignment mismatch: " + str(aligned))
	var tmp_cfg: String = OS.get_user_data_dir().path_join("test_rec_cfg_%d.json" % OS.get_process_id())
	if not ScreenRecorder.save_config({
		"mode": ScreenRecorder.MODE_WINDOW,
		"monitor_index": 1,
		"fps": 30,
		"codec": "hevc",
		"quality": "ultra",
		"sys_audio": true,
		"mic_audio": true,
		"draw_mouse": false,
		"countdown": false,
		"auto_play": false,
	}, tmp_cfg):
		return _fail_check("Failed to save screen recorder config.")
	var reloaded: Dictionary = ScreenRecorder.load_config(tmp_cfg)
	DirAccess.remove_absolute(tmp_cfg)
	if str(reloaded.get("mode", "")) != ScreenRecorder.MODE_WINDOW or int(reloaded.get("monitor_index", -1)) != 1 \
			or int(reloaded.get("fps", 0)) != 30 \
			or str(reloaded.get("codec", "")) != "hevc" or str(reloaded.get("quality", "")) != "ultra" \
			or not bool(reloaded.get("mic_audio", false)) or bool(reloaded.get("draw_mouse", true)):
		return _fail_check("Screen recorder config persistence mismatch: " + str(reloaded))

	# 5. Real end-to-end recording test: capture desktop region -> pause -> resume -> clean EOF stop -> decode verify.
	var rec_out_dir: String = OS.get_user_data_dir().path_join("test_rec_out_%d" % OS.get_process_id())
	var rec_err: String = recorder.start_recording({
		"mode": ScreenRecorder.MODE_REGION,
		"monitor_index": 0,
		"fps": 30,
		"codec": "h264",
		"quality": "std",
		"sys_audio": false,
		"mic_audio": false,
		"draw_mouse": true,
		"countdown": false,
		"auto_play": false,
		"output_dir": rec_out_dir,
	}, Rect2i(0, 0, 320, 180), 0, Rect2i(0, 0, 320, 180))
	if not rec_err.is_empty():
		return _fail_check("Real ScreenRecorder.start_recording() failed: " + rec_err)
	if recorder.get_state() != ScreenRecorder.STATE_RECORDING:
		return _fail_check("Recorder did not enter STATE_RECORDING: " + recorder.get_state())
	await get_tree().create_timer(0.45).timeout
	var pause_err: String = recorder.toggle_pause()
	if not pause_err.is_empty() or recorder.get_state() != ScreenRecorder.STATE_PAUSED:
		return _fail_check("Recorder failed to pause cleanly: " + pause_err)
	await get_tree().create_timer(0.15).timeout
	var resume_err: String = recorder.toggle_pause()
	if not resume_err.is_empty() or recorder.get_state() != ScreenRecorder.STATE_RECORDING:
		return _fail_check("Recorder failed to resume cleanly: " + resume_err)
	await get_tree().create_timer(0.45).timeout
	var stop_t0: int = Time.get_ticks_msec()
	var recorded_path: String = recorder.stop_recording()
	var stop_elapsed_ms: int = Time.get_ticks_msec() - stop_t0
	if recorded_path.is_empty() or not FileAccess.file_exists(recorded_path):
		return _fail_check("Real recording did not produce output MP4 (err=%s)." % str(native_rec.get_last_error()))
	if stop_elapsed_ms > 5000:
		DirAccess.remove_absolute(recorded_path)
		return _fail_check("Recording stop hung instead of clean EOF (%dms)." % stop_elapsed_ms)
	var rec_fa := FileAccess.open(recorded_path, FileAccess.READ)
	var rec_size: int = rec_fa.get_length() if rec_fa != null else 0
	if rec_fa != null:
		rec_fa.close()
	var runtime_dir: String = str(app.get("_runtime_dir"))
	var decode_rc: int = int(media.run_hidden_sync(
		runtime_dir.path_join("ffmpeg.exe"),
		PackedStringArray(["-hide_banner", "-v", "error", "-i", recorded_path, "-c:v", "mpeg4", "-f", "null", "-"]),
		runtime_dir,
		10000
	))
	DirAccess.remove_absolute(recorded_path)
	DirAccess.remove_absolute(rec_out_dir)
	if rec_size < 1024 or decode_rc != 0:
		return _fail_check("Recorded MP4 failed full decode verification (size=%d, rc=%d)." % [rec_size, decode_rc])
	_trace("screen_recorder_real_ok backend=%s stop_ms=%d size=%d" % [recorder.get_capture_backend(), stop_elapsed_ms, rec_size])
	return true


func _check_ffmpeg_toolbox(app: Control) -> bool:
	var toolbox: FfmpegToolbox = app.get("_toolbox")
	var record_btn: Button = app.get_node("%RecordScreen")
	var toolbox_btn: Button = app.get_node("%Toolbox")
	if toolbox == null or record_btn == null or toolbox_btn == null:
		return _fail_check("FfmpegToolbox or standalone Toolbox button was not initialized.")
	if not ClassDB.class_exists(&"IplayFfmpegTask") or not toolbox.is_available():
		return _fail_check("IplayFfmpegTask binding or bundled ffmpeg.exe unavailable for toolbox.")

	# 1. Standalone Toolbox button sits immediately next to RecordScreen and is enabled.
	if toolbox_btn.get_index() != record_btn.get_index() + 1:
		return _fail_check("Toolbox button is not placed immediately next to RecordScreen.")
	if toolbox_btn.disabled:
		return _fail_check("Toolbox button should be enabled.")

	# 2. Context menu exposes CTX_TOOLBOX and first open must be instant (non-blocking, <250ms).
	app.call("_rebuild_context_menu")
	var ctx_menu: PopupMenu = app.get("_context_menu")
	var tb_ctx_idx: int = ctx_menu.get_item_index(int(app.CTX_TOOLBOX))
	if tb_ctx_idx == -1 or ctx_menu.is_item_disabled(tb_ctx_idx):
		return _fail_check("Context menu missing enabled CTX_TOOLBOX item.")
	var open_t0: int = Time.get_ticks_msec()
	if not bool(app.call("_open_toolbox_dialog")):
		return _fail_check("Failed to open ToolboxDialog.")
	var open_ms: int = Time.get_ticks_msec() - open_t0
	var tb_dlg: AcceptDialog = app.get("_toolbox_dialog")
	if tb_dlg == null or not tb_dlg.visible:
		return _fail_check("ToolboxDialog did not become visible.")
	if open_ms > 250:
		tb_dlg.hide()
		return _fail_check("First ToolboxDialog open blocked UI thread for %dms (>250ms)." % open_ms)
	# Verify async background probe AND deferred live video preview frame render.
	var async_probed := false
	var pv_rect: TextureRect = tb_dlg.get("_pv_rect")
	var preview_rendered := false
	for _attempt in range(100):
		var dlg_files: Array = tb_dlg.get("_files")
		if not dlg_files.is_empty():
			var first_f: Dictionary = dlg_files[0]
			if not bool(first_f.get("probing", true)) and int(first_f.get("width", 0)) == 640:
				async_probed = true
		if pv_rect != null and pv_rect.texture != null and pv_rect.texture.get_width() > pv_rect.texture.get_height():
			preview_rendered = true
		if async_probed and preview_rendered:
			break
		await get_tree().create_timer(0.05).timeout
	if not async_probed:
		tb_dlg.hide()
		return _fail_check("ToolboxDialog async file probing did not complete within 5s.")
	if not preview_rendered:
		tb_dlg.hide()
		return _fail_check("ToolboxDialog live video preview did not render a frame.")

	# Verify live transform preview (cw90 swaps landscape preview texture to portrait).
	var tb_tabs: TabContainer = tb_dlg.get("_tabs")
	var xform_opt: OptionButton = tb_dlg.get("_conv_transform_opt")
	tb_tabs.current_tab = 0
	xform_opt.select(1) # cw90
	tb_dlg.call("_reapply_preview_transform")
	if pv_rect.texture == null or pv_rect.texture.get_width() >= pv_rect.texture.get_height():
		tb_dlg.hide()
		return _fail_check("ToolboxDialog cw90 transform preview did not rotate preview frame.")
	xform_opt.select(0) # none
	tb_dlg.call("_reapply_preview_transform")

	# Verify Trim tab range bar & bidirectional start/end time sync.
	tb_tabs.current_tab = 1
	var trim_bar: Control = tb_dlg.get("_trim_bar")
	if trim_bar == null or not bool(trim_bar.get("show_range")):
		tb_dlg.hide()
		return _fail_check("TrimRangeBar did not enable range handles on Trim tab.")
	tb_dlg.call("_on_trim_bar_range_changed", 1.0, 3.5, "start")
	var trim_start_edit: LineEdit = tb_dlg.get("_trim_start_edit")
	var trim_end_edit: LineEdit = tb_dlg.get("_trim_end_edit")
	if trim_start_edit.text != "00:00:01" or trim_end_edit.text != "00:00:03.5":
		tb_dlg.hide()
		return _fail_check("TrimRangeBar range change did not sync start/end LineEdits: %s / %s" % [
			trim_start_edit.text, trim_end_edit.text
		])
	tb_dlg.call("_on_preview_loop_toggled", true)
	await get_tree().create_timer(0.15).timeout
	tb_dlg.hide()
	if bool(tb_dlg.call("is_preview_active")):
		return _fail_check("ToolboxDialog did not pause live preview when hidden.")
	_trace("toolbox_first_open_ms=%d preview_ok" % open_ms)

	# 3. Probe real media file (6s, 640x360, video + audio, non-ASCII Chinese filename).
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		return _fail_check("No sample media argument available for toolbox E2E.")
	var sample_path: String = str(args[0])
	var probed: Dictionary = toolbox.probe_file(sample_path)
	if float(probed.get("duration", 0.0)) < 4.5 or int(probed.get("width", 0)) != 640 \
			or int(probed.get("height", 0)) != 360 or not bool(probed.get("has_video", false)) \
			or not bool(probed.get("has_audio", false)):
		return _fail_check("IplayFfmpegTask.probe_media returned unexpected metadata: " + str(probed))

	var out_dir: String = OS.get_user_data_dir().path_join("test_toolbox_out_%d" % OS.get_process_id())
	DirAccess.make_dir_recursive_absolute(out_dir)

	var sample_entry: Dictionary = {
		"path": sample_path,
		"duration": float(probed.get("duration", 6.0)),
		"width": int(probed.get("width", 640)),
		"height": int(probed.get("height", 360)),
		"has_video": true,
		"has_audio": true,
	}

	# 4a. Multi-file batch trim (2 identical-source clips -> clean MP4+AAC for subsequent lossless concat).
	var trim_res: Dictionary = await _run_toolbox_batch(toolbox, [sample_entry, sample_entry], {
		"mode": FfmpegToolbox.MODE_TRIM,
		"use_source_dir": false,
		"output_dir": out_dir,
		"start_sec": 0.0,
		"end_sec": 1.2,
		"trim_accurate": true,
		"codec": "h264",
		"quality": "std",
	})
	var trim_outs: PackedStringArray = trim_res.get("outputs", PackedStringArray())
	if int(trim_res.get("success", 0)) != 2 or int(trim_res.get("fail", 1)) != 0 or trim_outs.size() != 2:
		_cleanup_dir_recursive(out_dir)
		return _fail_check("Toolbox batch trim failed: " + str(trim_res))
	for p in trim_outs:
		if _file_byte_size(p) < 1024:
			_cleanup_dir_recursive(out_dir)
			return _fail_check("Toolbox batch trim output too small: " + p)

	# 4b. FLAC lossless audio extraction (verifies newly enabled CONFIG_FLAC_ENCODER).
	var flac_res: Dictionary = await _run_toolbox_batch(toolbox, [sample_entry], {
		"mode": FfmpegToolbox.MODE_AUDIO,
		"use_source_dir": false,
		"output_dir": out_dir,
		"audio_action": "extract",
		"audio_format": "flac",
		"loudnorm": false,
	})
	var flac_outs: PackedStringArray = flac_res.get("outputs", PackedStringArray())
	if int(flac_res.get("success", 0)) != 1 or flac_outs.is_empty() or _file_byte_size(flac_outs[0]) < 512 \
			or not _file_starts_with(flac_outs[0], PackedByteArray([0x66, 0x4C, 0x61, 0x43])):
		_cleanup_dir_recursive(out_dir)
		return _fail_check("Toolbox FLAC extraction failed: " + str(flac_res))

	# 4c. High-quality palette GIF export (verifies CONFIG_GIF_ENCODER + palettegen/paletteuse).
	var gif_res: Dictionary = await _run_toolbox_batch(toolbox, [sample_entry], {
		"mode": FfmpegToolbox.MODE_GIF,
		"use_source_dir": false,
		"output_dir": out_dir,
		"gif_submode": "gif",
		"start_sec": 0.0,
		"end_sec": 1.2,
		"gif_fps": 8,
		"gif_width": 320,
	})
	var gif_outs: PackedStringArray = gif_res.get("outputs", PackedStringArray())
	if int(gif_res.get("success", 0)) != 1 or gif_outs.is_empty() or _file_byte_size(gif_outs[0]) < 512 \
			or not _file_starts_with(gif_outs[0], PackedByteArray([0x47, 0x49, 0x46, 0x38])):
		_cleanup_dir_recursive(out_dir)
		return _fail_check("Toolbox GIF export failed: " + str(gif_res))

	# 4d. PNG batch frame extraction (verifies zlib + CONFIG_PNG_ENCODER + directory output).
	var frames_res: Dictionary = await _run_toolbox_batch(toolbox, [sample_entry], {
		"mode": FfmpegToolbox.MODE_GIF,
		"use_source_dir": false,
		"output_dir": out_dir,
		"gif_submode": "frames",
		"start_sec": 0.0,
		"end_sec": 2.0,
		"frame_format": "png",
		"frame_interval": 1.0,
	})
	var frames_outs: PackedStringArray = frames_res.get("outputs", PackedStringArray())
	if int(frames_res.get("success", 0)) != 1 or frames_outs.is_empty() or not DirAccess.dir_exists_absolute(frames_outs[0]):
		_cleanup_dir_recursive(out_dir)
		return _fail_check("Toolbox PNG frame extraction failed: " + str(frames_res))
	var first_png: String = frames_outs[0].path_join("frame_0001.png")
	if _file_byte_size(first_png) < 256 or not _file_starts_with(first_png, PackedByteArray([0x89, 0x50, 0x4E, 0x47])):
		_cleanup_dir_recursive(out_dir)
		return _fail_check("Toolbox PNG frame output missing or invalid PNG header: " + first_png)

	# 4e. Lossless concat of the two trimmed MP4 clips.
	var concat_inputs: Array = []
	for p in trim_outs:
		concat_inputs.append({"path": p, "duration": 1.2, "width": 640, "height": 360, "has_video": true, "has_audio": true})
	var concat_res: Dictionary = await _run_toolbox_batch(toolbox, concat_inputs, {
		"mode": FfmpegToolbox.MODE_CONCAT,
		"use_source_dir": false,
		"output_dir": out_dir,
		"concat_reencode": false,
	})
	var concat_outs: PackedStringArray = concat_res.get("outputs", PackedStringArray())
	if int(concat_res.get("success", 0)) != 1 or concat_outs.is_empty() or _file_byte_size(concat_outs[0]) < 2048:
		_cleanup_dir_recursive(out_dir)
		return _fail_check("Toolbox lossless concat failed: " + str(concat_res))
	var merged_probe: Dictionary = toolbox.probe_file(concat_outs[0])
	_cleanup_dir_recursive(out_dir)
	if float(merged_probe.get("duration", 0.0)) < 1.8:
		return _fail_check("Toolbox concat duration shorter than expected: " + str(merged_probe))

	_trace("ffmpeg_toolbox_ok")
	return true


func _run_toolbox_batch(toolbox: FfmpegToolbox, files: Array, cfg: Dictionary) -> Dictionary:
	var result: Dictionary = {
		"done": false,
		"success": 0,
		"fail": 0,
		"cancelled": false,
		"outputs": PackedStringArray(),
		"error": "",
	}
	var cb := func(s: int, f: int, c: bool, outs: PackedStringArray, err: String) -> void:
		result["done"] = true
		result["success"] = s
		result["fail"] = f
		result["cancelled"] = c
		result["outputs"] = outs
		result["error"] = err
	toolbox.batch_finished.connect(cb, CONNECT_ONE_SHOT)
	var start_err: String = toolbox.start_batch(files, cfg)
	if not start_err.is_empty():
		if toolbox.batch_finished.is_connected(cb):
			toolbox.batch_finished.disconnect(cb)
		result["error"] = start_err
		result["fail"] = 1
		return result
	for _i in range(400):
		if bool(result["done"]):
			break
		await get_tree().create_timer(0.05).timeout
	if not bool(result["done"]):
		toolbox.cancel_batch()
		result["error"] = "Toolbox batch timed out after 20s"
		result["fail"] = 1
	return result


func _file_byte_size(path: String) -> int:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return 0
	var sz: int = fa.get_length()
	fa.close()
	return sz


func _file_starts_with(path: String, magic: PackedByteArray) -> bool:
	var fa := FileAccess.open(path, FileAccess.READ)
	if fa == null:
		return false
	var head: PackedByteArray = fa.get_buffer(magic.size())
	fa.close()
	return head == magic


func _cleanup_dir_recursive(dir_path: String) -> void:
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return
	dir.list_dir_begin()
	var name: String = dir.get_next()
	while not name.is_empty():
		if name != "." and name != "..":
			var full: String = dir_path.path_join(name)
			if dir.current_is_dir():
				_cleanup_dir_recursive(full)
			else:
				DirAccess.remove_absolute(full)
		name = dir.get_next()
	dir.list_dir_end()
	DirAccess.remove_absolute(dir_path)


func _wait_for_file(app: Control, media: Object, path: String) -> bool:
	for attempt in range(60):
		await get_tree().create_timer(0.05).timeout
		if app.get("_path") == path and media.snapshot().loaded:
			return true
	return false


func _fail_check(message: String) -> bool:
	_fail(message)
	return false


func _press_space() -> void:
	var key := InputEventKey.new()
	key.keycode = KEY_SPACE
	key.pressed = true
	# Exercise a duplicate press and the OS auto-repeat before releasing.
	get_window().push_input(key)
	get_window().push_input(key)
	key.echo = true
	get_window().push_input(key)
	key.echo = false
	key.pressed = false
	get_window().push_input(key)


func _fail(message: String) -> void:
	_trace("FAIL: " + message)
	push_error(message)
	get_tree().quit(1)


func _trace(step: String) -> void:
	var args := OS.get_cmdline_user_args()
	if args.is_empty():
		return
	var trace_path: String = args[0].get_base_dir().path_join("e2e_trace.txt")
	var f := FileAccess.open(trace_path, FileAccess.WRITE)
	if f != null:
		f.store_string(step + "\n")
		f.close()
