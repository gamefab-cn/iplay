extends Window

signal files_selected(paths: PackedStringArray)

const UiTheme = preload("res://ui_theme.gd")
const PICKER_STATE_PATH := "user://picker-state.json"
const MEDIA_EXTENSIONS := ["mp4", "mkv", "mov", "avi", "webm", "ogv", "m4v", "ts", "mts", "m2ts", "mpg", "mpeg", "vob", "wmv", "asf", "flv", "f4v", "rmvb", "rm", "mxf", "divx", "3gp", "ivf", "h264", "h265", "hevc", "av1", "vvc", "mp3", "wav", "flac", "ogg", "m4a", "aac", "opus", "wma", "alac", "ape", "torrent"]
const LIME := Color("#DEFA96")
const SIDEBAR_BREAKPOINT := 590

@export var private_mode := false

@onready var _panel: PanelContainer = %PickerPanel
@onready var _path: LineEdit = %Location
@onready var _list: ItemList = %Entries
@onready var _filter: OptionButton = %Filter
@onready var _message: Label = %Message
@onready var _confirm: Button = %Confirm
@onready var _drives: OptionButton = %Drives

var current_dir := ""
var _icons: Dictionary
var _home := ""
var _recent := PackedStringArray()
var _favorites := PackedStringArray()
var _history := PackedStringArray()
var _history_index := -1
var _selection := PackedStringArray()
var _show_hidden := false
var _sort_order := 0
var _shortcuts: Dictionary


func _ready() -> void:
	close_requested.connect(hide)
	window_input.connect(_handle_key)
	visibility_changed.connect(_clear_private_view)
	size_changed.connect(_adapt_layout)
	%Close.pressed.connect(hide)
	%Cancel.pressed.connect(hide)
	%Back.pressed.connect(_history_step.bind(-1))
	%Forward.pressed.connect(_history_step.bind(1))
	%Up.pressed.connect(_go_up)
	%Favorite.pressed.connect(_toggle_favorite)
	_confirm.pressed.connect(_confirm_selection)
	_path.text_submitted.connect(_submit_path)
	_path.text_changed.connect(func(_value: String) -> void: _update_selection())
	_list.select_mode = ItemList.SELECT_SINGLE if private_mode else ItemList.SELECT_MULTI
	_list.multi_selected.connect(_update_selection.unbind(2))
	_list.item_selected.connect(_update_selection.unbind(1))
	_list.empty_clicked.connect(func(_position: Vector2, _button: int) -> void: _list.deselect_all(); _update_selection())
	_list.item_activated.connect(_activate_entry)
	for places: ItemList in [%Places, %Recents]:
		places.item_selected.connect(func(index: int) -> void: _browse(places.get_item_metadata(index)))
		places.item_activated.connect(func(index: int) -> void: _browse(places.get_item_metadata(index)))
	_drives.visible = OS.has_feature("windows")
	_drives.add_item("磁盘")
	_drives.get_popup().about_to_popup.connect(_populate_drives)
	_drives.item_selected.connect(_select_drive)
	_filter.add_item("常用媒体")
	_filter.add_item("所有文件")
	_filter.item_selected.connect(func(_index: int) -> void: _browse(current_dir, false))
	var options: PopupMenu = %Options.get_popup()
	options.add_check_item("显示隐藏文件", 0)
	options.add_separator()
	options.add_radio_check_item("名称升序", 1)
	options.add_radio_check_item("名称降序", 2)
	options.add_radio_check_item("最近修改优先", 3)
	options.add_radio_check_item("文件类型", 4)
	options.set_item_checked(options.get_item_index(1), true)
	options.id_pressed.connect(_change_options)


func setup(shared_theme: Theme, icons: Dictionary) -> void:
	theme = shared_theme
	_icons = icons
	var accent := UiTheme.PRIVACY if private_mode else LIME
	var border := Color("#353F4F")
	var merged := UiTheme.flat(Color("#151922"), 14, border, 1, 16.0, 12.0, 16.0, 12.0)
	_panel.add_theme_stylebox_override("panel", merged)
	%Title.text = "隐私模式 · 打开本地媒体" if private_mode else "打开本地媒体"
	for name in ["Back", "Forward", "Up", "Options", "Close"]:
		var button: Button = get_node("%" + name)
		button.icon = icons[{"Back": "back", "Forward": "forward", "Up": "up", "Options": "more", "Close": "close"}[name]]
		button.icon_alignment = HORIZONTAL_ALIGNMENT_CENTER
		button.flat = false
		button.add_theme_stylebox_override("normal", UiTheme.flat(Color("#202633"), 7, border, 1))
		# Keep icon dimensions independent of the compact toolbar.
		button.add_theme_constant_override("icon_max_width", 16)
	var selection := UiTheme.flat(Color("#303D23") if not private_mode else Color("#32284A"), 5, accent.darkened(0.45), 1)
	for style in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
		_list.add_theme_stylebox_override(style, selection)
	_list.add_theme_stylebox_override("panel", UiTheme.flat(Color("#10141B"), 8, border, 1, 8.0, 5.0, 8.0, 5.0))
	_list.add_theme_stylebox_override("focus", UiTheme.flat(Color.TRANSPARENT, 8, accent.darkened(0.55), 1))
	for places: ItemList in [%Places, %Recents]:
		for style in ["selected", "selected_focus", "hovered_selected", "hovered_selected_focus"]:
			places.add_theme_stylebox_override(style, selection)
	if private_mode:
		_path.theme_type_variation = &"PrivateLineEdit"
		_list.theme_type_variation = &"PrivateItemList"
	_list.add_theme_constant_override("v_separation", 11)
	for style in ["normal", "hover", "pressed"]:
		_confirm.add_theme_stylebox_override(style, UiTheme.flat(accent.lightened(0.12) if style == "hover" else accent, 7))
	for color in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		_confirm.add_theme_color_override(color, Color("#151D0C"))
	%Favorite.visible = not private_mode


func open(home: String, available: Vector2i, adding: bool = false) -> void:
	_home = home
	_confirm.text = "添加文件" if adding else "打开文件"
	%Title.text = "添加到播放列表" if adding else ("隐私模式 · 打开本地媒体" if private_mode else "打开本地媒体")
	if private_mode:
		_filter.select(0)
	if current_dir.is_empty() or not DirAccess.dir_exists_absolute(current_dir):
		current_dir = _home
	_history.clear()
	_history_index = -1
	_browse(current_dir)
	fit_to(available)
	show()
	_list.grab_focus()
	if _shortcuts.is_empty():
		_load_shortcuts.call_deferred()


func fit_to(available: Vector2i) -> void:
	size = Vector2i(820, 500).min(available).max(Vector2i.ONE)
	_adapt_layout()
	var parent_size := get_parent().get_viewport().get_visible_rect().size
	position = Vector2i((parent_size - Vector2(size)) * 0.5)


func recent_directories() -> PackedStringArray:
	return _recent.duplicate()


func _adapt_layout() -> void:
	%Sidebar.visible = size.x >= SIDEBAR_BREAKPOINT


func _load_shortcuts() -> void:
	_shortcuts["用户目录"] = _home
	for place in [["桌面", OS.SYSTEM_DIR_DESKTOP], ["下载", OS.SYSTEM_DIR_DOWNLOADS], ["视频", OS.SYSTEM_DIR_MOVIES]]:
		var directory := OS.get_system_dir(place[1])
		if not directory.is_empty():
			_shortcuts[place[0]] = directory
	if visible:
		_refresh_places()


func _refresh_places() -> void:
	var places: ItemList = %Places
	var recents: ItemList = %Recents
	for list in [places, recents]:
		list.clear()
	for label in _shortcuts:
		_add_place(places, label, _shortcuts[label])
	if not private_mode:
		for favorite in _favorites:
			_add_place(places, favorite.get_file(), favorite)
		for recent in _recent:
			_add_place(recents, recent.get_file(), recent)
	%RecentSection.visible = not private_mode and recents.item_count > 0
	%Favorite.text = "★" if current_dir in _favorites else "☆"


func _add_place(list: ItemList, label: String, directory: String) -> void:
	var icon: Texture2D = _icons.get({"桌面": "desktop", "下载": "download", "视频": "film"}.get(label, "folder"))
	var index := list.add_item(directory if label.is_empty() else label, icon)
	list.set_item_metadata(index, directory)
	list.set_item_tooltip(index, directory)
	if directory == current_dir:
		list.select(index)


func load_state(path: String = PICKER_STATE_PATH) -> void:
	if private_mode or not FileAccess.file_exists(path):
		return
	var raw: String = FileAccess.get_file_as_string(path)
	if raw.is_empty():
		return
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return
	var data: Dictionary = parsed
	var saved_dir: String = str(data.get("last_dir", ""))
	if not saved_dir.is_empty() and DirAccess.dir_exists_absolute(saved_dir):
		current_dir = saved_dir
	_recent.clear()
	var saved_recent: Variant = data.get("recent", [])
	if saved_recent is Array:
		for item in saved_recent:
			var dir_path: String = str(item)
			if not dir_path.is_empty() and DirAccess.dir_exists_absolute(dir_path) and dir_path not in _recent:
				_recent.append(dir_path)
				if _recent.size() >= 6:
					break
	_favorites.clear()
	var saved_favorites: Variant = data.get("favorites", [])
	if saved_favorites is Array:
		for item in saved_favorites:
			var dir_path: String = str(item)
			if not dir_path.is_empty() and DirAccess.dir_exists_absolute(dir_path) and dir_path not in _favorites:
				_favorites.append(dir_path)


func save_state(path: String = PICKER_STATE_PATH) -> bool:
	if private_mode:
		return false
	var payload := {
		"last_dir": current_dir,
		"recent": Array(_recent),
		"favorites": Array(_favorites),
	}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
	return true


func _toggle_favorite() -> void:
	if private_mode:
		return
	if current_dir in _favorites:
		_favorites.remove_at(_favorites.find(current_dir))
	else:
		_favorites.append(current_dir)
	if DisplayServer.get_name() != "headless":
		save_state()
	_refresh_places()


func _browse(directory: String, record_history: bool = true) -> bool:
	var access := DirAccess.open(directory)
	if access == null:
		_show_error("无法读取此文件夹")
		return false
	access.include_hidden = _show_hidden
	current_dir = access.get_current_dir()
	_path.set_text(current_dir)
	if record_history and (_history_index < 0 or _history[_history_index] != current_dir):
		_history.resize(_history_index + 1)
		_history.append(current_dir)
		_history_index += 1
	%Back.disabled = _history_index <= 0
	%Forward.disabled = _history_index >= _history.size() - 1
	%Up.disabled = current_dir.get_base_dir() in ["", current_dir]
	_selection.clear()
	_list.clear()
	var folders := access.get_directories()
	if _sort_order == 1:
		folders.reverse()
	for folder in folders:
		_add_entry(folder, "folder", true)
	var files := access.get_files()
	if _sort_order == 1:
		files.reverse()
	elif _sort_order > 1:
		# Compute sort keys once for each file before comparing rows.
		var keys := {}
		for file in files:
			keys[file] = -FileAccess.get_modified_time(current_dir.path_join(file)) if _sort_order == 2 else file.get_extension().to_lower()
		var sorted: Array = Array(files)
		sorted.sort_custom(func(a: String, b: String) -> bool: return a.naturalnocasecmp_to(b) < 0 if keys[a] == keys[b] else keys[a] < keys[b])
		files = PackedStringArray(sorted)
	for file in files:
		var extension := file.get_extension().to_lower()
		if _filter.selected == 1 or extension in MEDIA_EXTENSIONS:
			_add_entry(file, "music" if extension in ["mp3", "wav", "flac", "ogg", "m4a", "aac", "opus"] else "film", false)
	_refresh_places()
	_update_selection()
	return true


func _add_entry(label: String, icon: String, directory: bool) -> void:
	var index := _list.add_item(label, _icons[icon])
	_list.set_item_metadata(index, {"path": current_dir.path_join(label), "directory": directory})
	_list.set_item_tooltip(index, label)
	_list.set_item_icon_modulate(index, UiTheme.TEXT_SECONDARY)


func _update_selection() -> void:
	var paths := PackedStringArray()
	for index in _list.get_selected_items():
		var entry: Dictionary = _list.get_item_metadata(index)
		if not entry.directory:
			paths.append(entry.path)
	for selected in _selection.duplicate():
		if selected not in paths:
			_selection.remove_at(_selection.find(selected))
	for selected in paths:
		if selected not in _selection:
			_selection.append(selected)
	_confirm.disabled = _selection.is_empty() and (_path.text.is_empty() or _path.text == current_dir)
	_message.remove_theme_color_override("font_color")
	if private_mode:
		_message.text = "不保留浏览记录"
	elif not _selection.is_empty():
		_message.text = "已选 %d 项" % _selection.size()
	else:
		_message.text = "此文件夹中没有匹配项" if _list.item_count == 0 else ""


func _show_error(message: String) -> void:
	_message.text = message
	_message.add_theme_color_override("font_color", UiTheme.DANGER_TEXT)


func _activate_entry(index: int) -> void:
	var entry: Dictionary = _list.get_item_metadata(index)
	if entry.directory:
		_browse(entry.path)
	elif entry.path in _selection:
		_accept(_selection.duplicate())
	else:
		_accept(PackedStringArray([entry.path]))


func _confirm_selection() -> void:
	if _path.text != current_dir:
		_submit_path(_path.text)
	else:
		_accept(_selection.duplicate())


func _submit_path(text: String) -> void:
	var path := text.strip_edges()
	if path.is_empty():
		return
	if not path.is_absolute_path():
		path = current_dir.path_join(path)
	if DirAccess.dir_exists_absolute(path):
		_browse(path)
	elif FileAccess.file_exists(path):
		_accept(PackedStringArray([path]))
	else:
		_show_error("找不到此文件或文件夹")


func _accept(paths: PackedStringArray) -> void:
	if paths.is_empty():
		return
	for path in paths:
		if not FileAccess.file_exists(path):
			_show_error("所选文件已不存在")
			return
	if not private_mode:
		var directory := paths[0].get_base_dir()
		current_dir = directory
		if directory in _recent:
			_recent.remove_at(_recent.find(directory))
		_recent.insert(0, directory)
		_recent.resize(mini(_recent.size(), 6))
		if DisplayServer.get_name() != "headless":
			save_state()
	hide()
	files_selected.emit(paths)


func _go_up() -> void:
	if not %Up.disabled:
		_browse(current_dir.get_base_dir())


func _history_step(step: int) -> void:
	var index := _history_index + step
	if index < 0 or index >= _history.size():
		return
	var previous := _history_index
	_history_index = index
	if not _browse(_history[index], false):
		_history_index = previous


func _populate_drives() -> void:
	_drives.clear()
	_drives.add_item("磁盘")
	_drives.set_item_disabled(0, true)
	for index in range(DirAccess.get_drive_count()):
		_drives.add_item(DirAccess.get_drive_name(index))
	_drives.select(0)


func _select_drive(index: int) -> void:
	_browse(_drives.get_item_text(index) + "/")
	_drives.select(0)


func _change_options(id: int) -> void:
	var options: PopupMenu = %Options.get_popup()
	var index := options.get_item_index(id)
	options.set_item_checked(index, not options.is_item_checked(index) if id == 0 else true)
	_show_hidden = options.is_item_checked(0)
	if id > 0:
		_sort_order = id - 1
	_browse(current_dir, false)


func _handle_key(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo:
		return
	if event.keycode == KEY_ESCAPE:
		hide()
	elif event.alt_pressed and event.keycode == KEY_UP:
		_go_up()
	elif event.alt_pressed and event.keycode in [KEY_LEFT, KEY_RIGHT]:
		_history_step(-1 if event.keycode == KEY_LEFT else 1)
	elif event.ctrl_pressed and event.keycode == KEY_L:
		_path.grab_focus()
		_path.select_all()
	else:
		return
	set_input_as_handled()


func _clear_private_view() -> void:
	if visible or not private_mode:
		return
	current_dir = ""
	_path.clear()
	_list.clear()
	_selection.clear()
	_history.clear()
	_history_index = -1
