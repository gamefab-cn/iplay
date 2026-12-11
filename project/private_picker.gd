extends ConfirmationDialog

signal file_chosen(path: String)

@onready var _location: LineEdit = %PrivateLocation
@onready var _items: ItemList = %PrivateItems
@onready var _drives: OptionButton = %PrivateDrives
@onready var _message: Label = %PrivateMessage

var _directory := ""


func _ready() -> void:
	%PrivateUp.pressed.connect(func() -> void: _browse_parent())
	_location.text_submitted.connect(_open_path)
	_items.item_activated.connect(func(index: int) -> void: _open_path(_items.get_item_metadata(index)))
	_drives.visible = OS.has_feature("windows")
	_drives.add_item("磁盘")
	_drives.get_popup().about_to_popup.connect(_load_drives, CONNECT_ONE_SHOT)
	_drives.item_selected.connect(func(index: int) -> void: _browse(_drives.get_item_text(index) + "/"))
	confirmed.connect(_accept)
	visibility_changed.connect(_clear_when_hidden)
	get_ok_button().text = "打开"


func open(home: String, available: Vector2i) -> void:
	_drives.select(0)
	_browse(home)
	popup_centered(Vector2i(760, 480).min(available))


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
		_message.text = "无法读取此文件夹"
		return
	_directory = directory.get_current_dir()
	_location.text = _directory
	_message.text = ""
	_items.clear()
	for folder in directory.get_directories():
		_items.set_item_metadata(_items.add_item(folder + "/"), _directory.path_join(folder))
	for file in directory.get_files():
		_items.set_item_metadata(_items.add_item(file), _directory.path_join(file))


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
		_message.text = "找不到此文件或文件夹"


func _clear_when_hidden() -> void:
	if visible:
		return
	_directory = ""
	_location.clear()
	_items.clear()
	_message.text = ""
