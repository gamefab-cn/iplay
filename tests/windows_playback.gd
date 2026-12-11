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

	app.call("_toggle_play")
	if not media.snapshot().paused:
		_fail("Could not pause playback.")
		return
	media.seek(1.25)
	await get_tree().create_timer(0.4).timeout
	if absf(float(media.snapshot().position) - 1.25) > 0.3:
		_fail("Could not seek: " + str(media.snapshot()))
		return

	app.call("_toggle_play")
	if media.snapshot().paused:
		_fail("Could not resume playback.")
		return
	media.seek(float(media.snapshot().duration) - 0.2)
	await get_tree().create_timer(1.2).timeout
	if not media.snapshot().finished:
		_fail("End of file was not detected: " + str(media.snapshot()))
		return
	app.call("_toggle_play")
	await get_tree().create_timer(0.5).timeout
	if not media.snapshot().loaded:
		_fail("Could not replay the media.")
		return

	print("Windows x64 playback passed: decoded video, pause, seek, resume and replay.")
	get_tree().quit()


func _fail(message: String) -> void:
	push_error(message)
	get_tree().quit(1)
