extends Node


func _ready() -> void:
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
	var texture: ImageTexture = app.get("_texture")
	if texture == null or texture.get_size() != Vector2(960, 540):
		_fail("Video was not rendered: " + str(media.snapshot()))
		return

	var image := texture.get_image()
	if image.get_pixel(200, 150).is_equal_approx(image.get_pixel(500, 300)):
		_fail("The video texture does not contain the test bars.")
		return

	var open_button: Button = app.get_node("%Open")
	var files: FileDialog = app.get_node("%Files")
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

	if not await _check_video_tools(app, media, image.get_size()):
		return

	var play_button: Button = app.get_node("%Play")
	play_button.grab_focus()
	_press_space()
	if media.snapshot().paused:
		_fail("Space did not resume playback with the Play button focused.")
		return
	media.seek(float(media.snapshot().duration) - 0.2)
	await get_tree().create_timer(1.2).timeout
	if not media.snapshot().finished:
		_fail("End of file was not detected: " + str(media.snapshot()))
		return
	_press_space()
	await get_tree().create_timer(0.5).timeout
	if not media.snapshot().loaded:
		_fail("Could not replay the media.")
		return

	if not await _check_decode_mode(app, media):
		return

	if not await _check_queue(app, media):
		return
	print("Windows x64 playback passed: decoded video, pause, seek, resume, replay, hwdec, playlist and privacy.")
	get_tree().quit()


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
	if saved.get_pixel(200, 150).is_equal_approx(saved.get_pixel(500, 300)):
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
	var files: FileDialog = app.get_node("%Files")
	var private_picker: ConfirmationDialog = app.get_node("%PrivateFiles")
	var privacy: CheckButton = app.get_node("%Private")
	var picker_items: ItemList = app.get("_picker_items")
	if picker_items == null:
		return _fail_check("The player could not register the file selection order.")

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
	var normal_directory := files.current_dir
	var recent := FileDialog.get_recent_list()
	var entries: Array = queue.entries.duplicate()
	var selection: int = app.get("_selected")
	media.seek(1.25)
	await get_tree().create_timer(0.3).timeout
	privacy.button_pressed = true
	open.pressed.emit()
	if not private_picker.visible or files.visible:
		return _fail_check("Privacy mode did not use the private file picker.")
	private_picker.call("_browse", private_folder)
	private_picker.call("_open_path", private_file)
	if not await _wait_for_file(app, media, private_file):
		return _fail_check("The private picker did not play the selected file.")
	if queue.entries != entries or files.current_dir != normal_directory or FileDialog.get_recent_list() != recent:
		return _fail_check("Private playback changed the playlist or normal picker history.")

	open.pressed.emit()
	var private_location: LineEdit = private_picker.get_node("%PrivateLocation")
	var home := DirAccess.open(app.get("_home"))
	if private_location.text != home.get_current_dir():
		return _fail_check("The private picker retained the previous directory.")
	private_picker.hide()
	privacy.button_pressed = false
	if media.snapshot().loaded or app.get("_path") != "" or queue.entries != entries or app.get("_selected") != selection:
		return _fail_check("Leaving privacy mode did not restore the stopped regular queue.")
	app.call("_toggle_play")
	if not await _wait_for_file(app, media, original):
		return _fail_check("The original file did not resume on request.")
	await get_tree().create_timer(0.25).timeout
	if media.snapshot().position < 1.0:
		return _fail_check("The regular playback position was lost during the private session.")
	return true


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
	push_error(message)
	get_tree().quit(1)
