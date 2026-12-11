extends ConfirmationDialog

signal file_chosen(path: String)

const UiTheme = preload("res://ui_theme.gd")
const AUDIO_EXTENSIONS := ["mp3", "wav", "flac", "ogg", "m4a", "aac", "opus"]
const PRIVACY_HINT := "仅从用户目录打开，退出后不保留列表与浏览记录"

@onready var _location: LineEdit = %PrivateLocation
@onready var _items: ItemList = %PrivateItems
@onready var _drives: OptionButton = %PrivateDrives
@onready var _message: Label = %PrivateMessage

var _icons: Dictionary = {}
var _directory := ""


func _ready() -> void:
	_icons = UiTheme.create_icons()
	add_theme_stylebox_override("embedded_border", UiTheme.make_private_dialog_border())
	%PrivateUp.icon = _icons["up"]
	%PrivateUp.pressed.connect(func() -> void: _browse_parent())
	_location.text_submitted.connect(_open_path)
	_items.item_activated.connect(func(index: int) -> void: _open_path(_items.get_item_metadata(index)))
	_drives.visible = OS.has_feature("windows")
	_drives.add_item("磁盘")
	_drives.get_popup().about_to_popup.connect(_load_drives, CONNECT_ONE_SHOT)
	_drives.item_selected.connect(func(index: int) -> void: _browse(_drives.get_item_text(index) + "/"))
	confirmed.connect(_accept)
	visibility_changed.connect(_clear_when_hidden)
	var ok := get_ok_button()
	ok.text = "打开"
	ok.theme_type_variation = &"PrivacyPrimaryButton"
	ok.custom_minimum_size = Vector2(72, 32)
	var cancel := get_cancel_button()
	cancel.text = "取消"
	cancel.custom_minimum_size = Vector2(68, 32)
	_set_hint()


func open(home: String, available: Vector2i) -> void:
	_drives.select(0)
	_browse(home)
	popup_centered(Vector2i(720, 440).min(available).max(Vector2i.ONE))


func _set_hint() -> void:
	_message.text = PRIVACY_HINT
	_message.remove_theme_color_override("font_color")


func _set_error(text: String) -> void:
	_message.text = text
	_message.add_theme_color_override("font_color", UiTheme.DANGER_TEXT)


func _load_drives() -> void:
	_drives.set_item_disabled(0, true)
	for index in range(DirAccess.get_drive_count()):
		_drives.add_item(DirAccess.get_drive_name(index))


func _browse_parent() -> void:
	var parent := _directory.get_base_dir()
	if not parent.is_empty() and parent != _directory:
		_browse(parent)


func _browse(path: String) -> void:
	var directory := DirAccess.open(path)
	if directory == null:
		_set_error("无法读取此文件夹")
		return
	_directory = directory.get_current_dir()
	_location.text = _directory
	_set_hint()
	_items.clear()
	for folder in directory.get_directories():
		var idx: int = _items.add_item(folder + "/", _icons["folder"])
		_items.set_item_icon_modulate(idx, UiTheme.FOLDER_AMBER)
		_items.set_item_metadata(idx, _directory.path_join(folder))
	for file in directory.get_files():
		var is_audio: bool = file.get_extension().to_lower() in AUDIO_EXTENSIONS
		var idx: int = _items.add_item(file, _icons["music"] if is_audio else _icons["film"])
		_items.set_item_icon_modulate(idx, UiTheme.TEXT_SECONDARY)
		_items.set_item_metadata(idx, _directory.path_join(file))


func _accept() -> void:
	var selected := _items.get_selected_items()
	if _location.text != _directory or selected.is_empty():
		_open_path(_location.text)
	else:
		_open_path(_items.get_item_metadata(selected[0]))


func _open_path(path: String) -> void:
	var target := path.strip_edges()
	if target.is_empty():
		return
	if not target.is_absolute_path():
		target = _directory.path_join(target)
	if DirAccess.dir_exists_absolute(target):
		_browse(target)
	elif FileAccess.file_exists(target):
		hide()
		file_chosen.emit(target)
	else:
		_set_error("找不到此文件或文件夹")


func _clear_when_hidden() -> void:
	if visible:
		return
	_directory = ""
	_location.clear()
	_items.clear()
	_set_hint()
