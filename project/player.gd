extends Control

@onready var _open_button: Button = %Open
@onready var _play_button: Button = %Play
@onready var _picture: TextureRect = %Picture
@onready var _status: Label = %Status
@onready var _position: HSlider = %Position
@onready var _time: Label = %Time
@onready var _files: FileDialog = %Files

var _media: Object
var _texture: ImageTexture
var _path := ""
var _state: Dictionary = {}
var _poll_elapsed := 0.0
var _dragging := false
var _space_down := false


func _ready() -> void:
	get_window().min_size = Vector2i(480, 320)
	if not ClassDB.class_exists("IplayMedia"):
		_show_startup_error("播放扩展尚未构建，请先运行 scripts/build.py。")
		return
	var media: Object = ClassDB.instantiate("IplayMedia")
	var runtime_dir := OS.get_executable_path().get_base_dir()
	if OS.has_feature("editor"):
		runtime_dir = ProjectSettings.globalize_path("res://bin")
	var error: String = media.start(runtime_dir, DisplayServer.get_name() == "headless")
	if not error.is_empty():
		_show_startup_error(error)
		return
	_media = media
	# Start in the local profile and let the dialog retain the last folder it browsed.
	var home := OS.get_environment("USERPROFILE")
	if home.is_empty() or not DirAccess.dir_exists_absolute(home):
		home = OS.get_user_data_dir()
	_files.current_dir = home
	_open_button.pressed.connect(_choose_file)
	_play_button.pressed.connect(_toggle_play)
	_files.file_selected.connect(_open_file)
	get_window().files_dropped.connect(_files_dropped)
	get_window().focus_exited.connect(func() -> void: _space_down = false)
	_position.drag_started.connect(func() -> void: _dragging = true)
	_position.drag_ended.connect(_seek_after_drag)
	_position.value_changed.connect(_seek_with_keyboard)
	var arguments := OS.get_cmdline_user_args()
	if not arguments.is_empty():
		_open_file(arguments[0])


func _show_startup_error(message: String) -> void:
	push_error(message)
	_status.text = message
	_open_button.disabled = true
	set_process(false)


func _choose_file() -> void:
	var available := get_window().size - Vector2i(24, 56)
	_files.popup_centered(Vector2i(760, 480).min(available))


func _open_file(path: String) -> void:
	if not FileAccess.file_exists(path):
		_status.text = "无法打开文件"
		_status.show()
		return
	var error: String = _media.open_file(path)
	if not error.is_empty():
		_status.text = "无法播放：" + error
		_status.show()
		return
	_path = path
	get_window().title = "iplay · " + path.get_file()
	_picture.texture = null
	_texture = null
	_status.text = "正在打开…"
	_status.show()
	_update_controls()


func _files_dropped(files: PackedStringArray) -> void:
	if not files.is_empty():
		_open_file(files[0])


func _toggle_play() -> void:
	if _state.get("loaded", false):
		_media.toggle_pause()
	elif _state.get("finished", false) and not _path.is_empty():
		_open_file(_path)


func _seek_after_drag(changed: bool) -> void:
	_dragging = false
	if changed:
		_seek_with_keyboard(_position.value)


func _seek_with_keyboard(seconds: float) -> void:
	if not _dragging and _state.get("seekable", false):
		_media.seek(seconds)


func _process(delta: float) -> void:
	if _media == null:
		return
	_poll_elapsed += delta
	if _poll_elapsed >= 0.10:
		_poll_elapsed = 0.0
		_update_controls()
	if _state.get("video", false):
		var image: Image = _media.next_frame()
		if image != null:
			if _texture == null:
				_texture = ImageTexture.create_from_image(image)
				_picture.texture = _texture
			else:
				_texture.update(image)


func _update_controls() -> void:
	_state = _media.snapshot()
	var ready: bool = _state.get("loaded", false)
	var ended: bool = _state.get("finished", false)
	_play_button.disabled = not (ready or ended)
	_play_button.text = "暂停" if ready and not _state.get("paused", true) else "播放"
	var duration: float = _state.get("duration", 0.0)
	_position.editable = ready and duration > 0.0 and _state.get("seekable", false)
	if not _dragging:
		_position.max_value = duration
		_position.set_value_no_signal(_state.get("position", 0.0))
	_time.text = "%s / %s" % [_format_time(_position.value), _format_time(duration)]
	var error: String = _state.get("error", "")
	if not error.is_empty():
		_status.text = "无法播放：" + error
		_status.show()
	elif ready:
		_status.text = "正在播放音频"
		_status.visible = not _state.get("video", false)
	elif ended:
		_status.text = "播放结束"
		_status.visible = _texture == null


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or event.keycode != KEY_SPACE:
		return
	if not event.pressed:
		_space_down = false
	if _media == null or _files.visible:
		return

	# Keep both halves of the keystroke away from the focused button.
	get_viewport().set_input_as_handled()
	if not event.pressed or event.echo or _space_down:
		return
	_space_down = true
	if not _play_button.disabled:
		_toggle_play()


func _unhandled_key_input(event: InputEvent) -> void:
	if _media == null or not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode == KEY_O and event.ctrl_pressed:
		get_viewport().set_input_as_handled()
		_choose_file()


func _format_time(time: float) -> String:
	var seconds := int(maxf(time, 0.0))
	@warning_ignore("integer_division")
	var hours := seconds / 3600
	@warning_ignore("integer_division")
	var minutes := (seconds / 60) % 60
	if hours > 0:
		return "%d:%02d:%02d" % [hours, minutes, seconds % 60]
	return "%02d:%02d" % [minutes, seconds % 60]
