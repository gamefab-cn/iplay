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

	print("Windows x64 playback passed: decoded video, pause, seek, resume and replay.")
	get_tree().quit()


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
