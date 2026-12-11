extends Control

const Playlist = preload("res://playlist.gd")
const PRIVATE_MODE_FLAG := "user://private-mode"

@onready var _open_button: Button = %Open
@onready var _play_button: Button = %Play
@onready var _picture: TextureRect = %Picture
@onready var _status: Label = %Status
@onready var _position: HSlider = %Position
@onready var _time: Label = %Time
@onready var _files: FileDialog = %Files
@onready var _private_files = %PrivateFiles
@onready var _queue_panel: PanelContainer = %QueuePanel
@onready var _queue_list = %QueueList
@onready var _previous: Button = %Previous
@onready var _next: Button = %Next
@onready var _add: Button = %AddFiles
@onready var _remove: Button = %RemoveItem
@onready var _repeat: OptionButton = %RepeatMode
@onready var _shuffle: CheckButton = %Shuffle
@onready var _frame_back: Button = %FrameBack
@onready var _frame_forward: Button = %FrameForward
@onready var _screenshot: Button = %Screenshot
@onready var _fullscreen: Button = %Fullscreen
@onready var _notice: Label = %Notice

var _queue := Playlist.new()
var _selected := 0
var _home := ""
var _adding := false
var _picker_items: ItemList
var _picker_order := PackedStringArray()
var _private := false
var _open_error := ""
var _advanced_automatically := false
var _handled_end := false
var _regular_resume_position := 0.0
var _regular_resume_id := 0
var _pending_resume := 0.0

var _media: Object
var _texture: ImageTexture
var _path := ""
var _state: Dictionary = {}
var _poll_elapsed := 0.0
var _dragging := false
var _space_down := false
var _frame_stepping := false
var _windowed_mode := Window.MODE_WINDOWED
var _notice_version := 0


func _ready() -> void:
	get_window().min_size = Vector2i(480, 320)
	_fullscreen.pressed.connect(_toggle_fullscreen)
	%Viewport.gui_input.connect(_video_input)
	get_window().size_changed.connect(_update_fullscreen_controls)
	_update_fullscreen_controls()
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
	_update_fullscreen_controls()
	_home = OS.get_environment("USERPROFILE")
	if _home.is_empty() or not DirAccess.dir_exists_absolute(_home):
		_home = OS.get_user_data_dir()
	_files.current_dir = _home
	_open_button.pressed.connect(_choose_file)
	_play_button.pressed.connect(_toggle_play)
	_frame_back.pressed.connect(func() -> void: _step_frame(false))
	_frame_forward.pressed.connect(func() -> void: _step_frame(true))
	_screenshot.pressed.connect(_take_screenshot)
	_files.files_selected.connect(_receive_selection)
	# FileDialog returns files in list order; keep the order they were selected.
	for list: ItemList in _files.get_vbox().find_children("*", "ItemList", true, false):
		if list.select_mode == ItemList.SELECT_MULTI:
			_picker_items = list
			list.multi_selected.connect(_track_file_selection.unbind(2))
			list.item_selected.connect(_track_file_selection.unbind(1))
			break
	_private_files.file_chosen.connect(_open_private_file)
	%Private.toggled.connect(_set_private)
	%QueueToggle.toggled.connect(func(_open: bool) -> void: _update_fullscreen_controls())
	_queue_list.item_selected.connect(_select_queue_item)
	_queue_list.item_activated.connect(func(index: int) -> void: _play_selected(_queue.entries[index]))
	_queue_list.reorder_requested.connect(_reorder_queue)
	_add.pressed.connect(func() -> void: _choose_file(true))
	_remove.pressed.connect(_remove_selected)
	_previous.pressed.connect(func() -> void: _step_queue(-1))
	_next.pressed.connect(func() -> void: _step_queue(1))
	for label in ["顺序播放", "列表循环", "单曲循环"]:
		_repeat.add_item(label)
	_repeat.select(0)
	_repeat.item_selected.connect(_set_repeat)
	_shuffle.toggled.connect(_set_shuffle)
	_refresh_queue()
	get_window().files_dropped.connect(_files_dropped)
	get_window().focus_exited.connect(func() -> void: _space_down = false)
	_position.drag_started.connect(func() -> void: _dragging = true)
	_position.drag_ended.connect(_seek_after_drag)
	_position.value_changed.connect(_seek_with_keyboard)
	if FileAccess.file_exists(PRIVATE_MODE_FLAG):
		%Private.set_pressed_no_signal(true)
		_set_private(true, false)
	var arguments := OS.get_cmdline_user_args()
	if _private and not arguments.is_empty():
		_open_private_file(arguments[0])
	else:
		_receive_files(arguments)


func _show_startup_error(message: String) -> void:
	push_error(message)
	_status.text = message
	_open_button.disabled = true
	%Private.disabled = true
	%QueueToggle.disabled = true
	_add.disabled = true
	_remove.disabled = true
	set_process(false)


func _choose_file(append: bool = false) -> void:
	var available := get_window().size - Vector2i(24, 56)
	if _private:
		_private_files.open(_home, available)
	else:
		_adding = append
		_picker_order.clear()
		_files.popup_centered(Vector2i(760, 480).min(available))


func _track_file_selection() -> void:
	var selected := PackedStringArray()
	for index in _picker_items.get_selected_items():
		selected.append(_files.current_dir.path_join(_picker_items.get_item_text(index)))
	for path in _picker_order.duplicate():
		if path not in selected:
			_picker_order.remove_at(_picker_order.find(path))
	for path in selected:
		if path not in _picker_order:
			_picker_order.append(path)


func _receive_selection(files: PackedStringArray) -> void:
	var ordered := PackedStringArray()
	for path in _picker_order:
		if path in files:
			ordered.append(path)
	for path in files:
		if path not in ordered:
			ordered.append(path)
	_receive_files(ordered)


func _receive_files(files: PackedStringArray) -> void:
	if files.is_empty() or _private:
		return
	if _adding and not _queue.entries.is_empty():
		_queue.append(files)
		_refresh_queue()
		return

	_queue.replace(files)
	_selected = _queue.entries[0]
	_play_selected(_selected)


func _files_dropped(files: PackedStringArray) -> void:
	if files.is_empty():
		return
	if _private:
		_open_private_file(files[0])
		return
	_adding = _queue_panel.visible and _queue_panel.get_global_rect().has_point(get_global_mouse_position())
	_receive_files(files)


func _open_private_file(path: String) -> void:
	if _private:
		_start_media(path)


func _start_media(path: String, automatic: bool = false) -> void:
	_path = path
	_frame_stepping = false
	_advanced_automatically = automatic
	_handled_end = false
	_pending_resume = 0.0
	if not _private:
		if _queue.current == _regular_resume_id:
			_pending_resume = _regular_resume_position
		_regular_resume_id = 0
		_regular_resume_position = 0.0
	_state = {"loading": true}
	_dragging = false
	get_window().title = "iplay · 隐私模式" if _private else "iplay · " + path.get_file()
	_picture.texture = null
	_texture = null
	_notice.hide()
	_update_video_tools()
	_status.text = "正在打开…"
	_status.show()
	_play_button.disabled = true
	_position.editable = false
	_open_error = _media.open_file(path) if FileAccess.file_exists(path) else "找不到文件"
	if not _open_error.is_empty():
		_media.stop()
	_poll_elapsed = 0.10


func _stop_media() -> void:
	_media.stop()
	_path = ""
	_frame_stepping = false
	_notice.hide()
	_state.clear()
	_open_error = ""
	_pending_resume = 0.0
	_picture.texture = null
	_texture = null
	_dragging = false
	get_window().title = "iplay · 隐私模式" if _private else "iplay"
	_status.text = "隐私模式 · 请选择本地文件" if _private else "拖入媒体，或点击打开文件"
	_status.show()
	_update_controls()


func _set_private(enabled: bool, persist: bool = true) -> void:
	if enabled and not _path.is_empty():
		var regular_state: Dictionary = _media.snapshot()
		_regular_resume_id = _queue.current if regular_state.get("loaded", false) else 0
		_regular_resume_position = regular_state.get("position", 0.0)
	_private = enabled
	%Private.text = "隐私模式已开启" if enabled else "隐私模式"
	_stop_media()
	_refresh_queue()
	if persist and not _save_private_mode(enabled):
		_status.text = "无法保存隐私模式设置，本次切换仅在当前会话生效"
		_status.show()


func _save_private_mode(enabled: bool) -> bool:
	# The marker contains no media metadata. Its presence represents an enabled setting.
	if enabled:
		var flag := FileAccess.open(PRIVATE_MODE_FLAG, FileAccess.WRITE)
		if flag == null:
			return false
		flag.close()
		return true
	return not FileAccess.file_exists(PRIVATE_MODE_FLAG) or DirAccess.remove_absolute(PRIVATE_MODE_FLAG) == OK


func _play_selected(id: int, automatic: bool = false) -> void:
	if _private or not _queue.paths.has(id):
		return
	_queue.errors.erase(id)
	_queue.activate(id)
	_start_media(_queue.paths[id], automatic)
	_refresh_queue()


func _step_queue(direction: int, automatic: bool = false) -> bool:
	if _private:
		return false
	var id := _queue.step(direction)
	if id:
		_start_media(_queue.paths[id], automatic)
		_refresh_queue()
	return id != 0


func _select_queue_item(index: int) -> void:
	_selected = _queue.entries[index]
	_update_queue_buttons()


func _reorder_queue(id: int, target: int, after: bool) -> void:
	if _private:
		return
	_queue.move(id, target, after)
	_refresh_queue()


func _remove_selected() -> void:
	if _private or not _queue.paths.has(_selected):
		return
	var index := _queue.entries.find(_selected)
	var active := _queue.current == _selected and not _path.is_empty()
	_queue.remove(_selected)
	_selected = 0 if _queue.entries.is_empty() else _queue.entries[mini(index, _queue.entries.size() - 1)]
	if active:
		if index < _queue.entries.size():
			_play_selected(_queue.entries[index], true)
		else:
			_stop_media()
	_refresh_queue()


func _set_repeat(mode: int) -> void:
	_queue.repeat = mode as Playlist.RepeatMode
	_update_queue_buttons()


func _set_shuffle(enabled: bool) -> void:
	_queue.set_shuffle(enabled)
	_update_queue_buttons()


func _refresh_queue() -> void:
	var scroll: float = _queue_list.get_v_scroll_bar().value
	_queue_list.clear()
	for id in _queue.entries:
		var path: String = _queue.paths[id]
		var prefix := "▶ " if id == _queue.current and not _private and not _path.is_empty() else ""
		if _queue.errors.has(id):
			prefix = "⚠ "
		var index: int = _queue_list.add_item(prefix + path.get_file())
		_queue_list.set_item_metadata(index, id)
		_queue_list.set_item_tooltip(index, path + ("\n" + _queue.errors[id] if _queue.errors.has(id) else ""))
		if id == _selected:
			_queue_list.select(index)
	_queue_list.get_v_scroll_bar().set_deferred("value", scroll)
	_queue_list.mouse_filter = Control.MOUSE_FILTER_IGNORE if _private else Control.MOUSE_FILTER_STOP
	_queue_list.focus_mode = Control.FOCUS_NONE if _private else Control.FOCUS_ALL
	_update_queue_buttons()


func _update_queue_buttons() -> void:
	_previous.disabled = _private or not _queue.can_step(-1)
	_next.disabled = _private or not _queue.can_step(1)
	_add.disabled = _private
	_remove.disabled = _private or not _queue.paths.has(_selected)
	_repeat.disabled = _private
	_shuffle.disabled = _private


func _toggle_play() -> void:
	if _state.get("loaded", false):
		_frame_stepping = false
		_media.toggle_pause()
	elif _state.get("finished", false) and not _path.is_empty():
		_start_media(_path)
	elif not _private and _path.is_empty():
		_play_selected(_queue.current if _queue.current else _selected)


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
				_update_video_tools()
			else:
				_texture.update(image)


func _update_controls() -> void:
	_state = _media.snapshot()
	_update_video_tools()
	var ready: bool = _state.get("loaded", false)
	var ended: bool = _state.get("finished", false)
	var error: String = _open_error if not _open_error.is_empty() else _state.get("error", "")
	if ready and _pending_resume > 0.0:
		if _state.get("seekable", false):
			_media.seek(_pending_resume)
		_pending_resume = 0.0
	if not _handled_end and (ended or not error.is_empty()):
		_handled_end = true
		if _advance_after_playback(ended, error):
			return
	var can_start_queue := not _private and _path.is_empty() and not _queue.entries.is_empty()
	_play_button.disabled = not (ready or ended or can_start_queue)
	_play_button.text = "暂停" if ready and not _state.get("paused", true) else "播放"
	var duration: float = _state.get("duration", 0.0)
	_position.editable = ready and duration > 0.0 and _state.get("seekable", false)
	if not _dragging:
		_position.max_value = duration
		_position.set_value_no_signal(_state.get("position", 0.0))
	_time.text = "%s / %s" % [_format_time(_position.value), _format_time(duration)]
	if not error.is_empty():
		_status.text = "无法播放：" + error
		_status.show()
	elif ready:
		_status.text = "正在播放音频"
		_status.visible = not _state.get("video", false)
	elif ended:
		_status.text = "播放结束"
		_status.visible = _texture == null


func _advance_after_playback(ended: bool, error: String) -> bool:
	if _private or not _queue.current:
		return false
	if ended:
		if _frame_stepping:
			return false
		if _queue.repeat == Playlist.RepeatMode.ONE:
			_start_media(_path, true)
			return true
		return _step_queue(1, true)
	_queue.mark_failed(_queue.current, error)
	_refresh_queue()
	return _advanced_automatically and _step_queue(1, true)


func _update_video_tools() -> void:
	var video: bool = _state.get("video", false)
	_frame_forward.disabled = not video
	_frame_back.disabled = not video or not _state.get("seekable", false)
	_screenshot.disabled = _texture == null


func _step_frame(forward: bool) -> void:
	var button := _frame_forward if forward else _frame_back
	if button.disabled:
		return
	var error: String = _media.step_frame(forward)
	if error.is_empty():
		_frame_stepping = true
	else:
		_show_notice("无法逐帧播放：" + error)


func _take_screenshot(folder: String = "") -> String:
	if _texture == null:
		return ""
	if folder.is_empty():
		var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
		folder = (OS.get_user_data_dir() if pictures.is_empty() else pictures).path_join("iplay")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		_show_notice("无法创建截图文件夹")
		return ""
	var timestamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var filename := "iplay_%s_%d_%d.png" % [timestamp, OS.get_process_id(), Time.get_ticks_usec()]
	var path := folder.path_join(filename)
	var frame := _texture.get_image()
	if frame == null or frame.save_png(path) != OK:
		_show_notice("无法保存截图")
		return ""
	_show_notice("截图已保存到 " + folder)
	return path


func _show_notice(message: String) -> void:
	_notice_version += 1
	var version := _notice_version
	_notice.text = message
	_notice.show()
	await get_tree().create_timer(3.5).timeout
	if _notice_version == version:
		_notice.hide()


func _is_fullscreen() -> bool:
	return get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


func _toggle_fullscreen() -> void:
	var window := get_window()
	if _is_fullscreen():
		window.mode = _windowed_mode
	else:
		_windowed_mode = Window.MODE_MAXIMIZED if window.mode == Window.MODE_MAXIMIZED else Window.MODE_WINDOWED
		window.mode = Window.MODE_FULLSCREEN
	_update_fullscreen_controls()


func _update_fullscreen_controls() -> void:
	var fullscreen := _is_fullscreen()
	_fullscreen.text = "退出全屏" if fullscreen else "全屏"
	%QueueToggle.disabled = fullscreen or _media == null
	_queue_panel.visible = %QueueToggle.button_pressed and not fullscreen


func _video_input(event: InputEvent) -> void:
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT and event.pressed and event.double_click:
		_toggle_fullscreen()
		get_viewport().set_input_as_handled()


func _input(event: InputEvent) -> void:
	if not event is InputEventKey or event.keycode != KEY_SPACE:
		return
	if not event.pressed:
		_space_down = false
	if _media == null or _files.visible or _private_files.visible:
		return

	# Keep both halves of the keystroke away from the focused button.
	get_viewport().set_input_as_handled()
	if not event.pressed or event.echo or _space_down:
		return
	_space_down = true
	if not _play_button.disabled:
		_toggle_play()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or _files.visible or _private_files.visible:
		return
	if event.keycode == KEY_O and event.ctrl_pressed and _media != null:
		_choose_file()
	elif event.keycode == KEY_F11 or (event.keycode == KEY_ESCAPE and _is_fullscreen()):
		_toggle_fullscreen()
	elif not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed:
		match event.keycode:
			KEY_COMMA:
				_step_frame(false)
			KEY_PERIOD:
				_step_frame(true)
			KEY_S:
				_take_screenshot()
			_:
				return
	else:
		return
	get_viewport().set_input_as_handled()


func _format_time(time: float) -> String:
	var seconds := int(maxf(time, 0.0))
	@warning_ignore("integer_division")
	var hours := seconds / 3600
	@warning_ignore("integer_division")
	var minutes := (seconds / 60) % 60
	if hours > 0:
		return "%d:%02d:%02d" % [hours, minutes, seconds % 60]
	return "%02d:%02d" % [minutes, seconds % 60]
