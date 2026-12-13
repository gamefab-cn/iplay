extends AcceptDialog

signal style_changed(style: Dictionary)
signal style_committed(style: Dictionary)
signal dialog_closed()

const SubtitleModels = preload("res://subtitle_models.gd")
const UiTheme = preload("res://ui_theme.gd")

var _style: Dictionary = {}
var _updating := false

var _preset_buttons: Dictionary = {}
var _color_picker: ColorPickerButton
var _text_alpha_slider: HSlider
var _text_alpha_value: Label
var _bg_alpha_slider: HSlider
var _bg_alpha_value: Label
var _font_size_slider: HSlider
var _font_size_value: Label


func _ready() -> void:
	title = "字幕样式与位置"
	ok_button_text = "完成"
	min_size = Vector2i(460, 310)
	unresizable = false

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var hint := Label.new()
	hint.text = "在画面上直接按住字幕即可拖动位置，双击字幕或点击下方按钮可恢复默认位置。"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	hint.theme_type_variation = &"StatusSubtitle"
	root.add_child(hint)

	# 文字颜色行
	var color_row := HBoxContainer.new()
	color_row.add_theme_constant_override("separation", 8)
	root.add_child(color_row)

	var color_label := Label.new()
	color_label.text = "文字颜色"
	color_label.custom_minimum_size = Vector2(78, 0)
	color_row.add_child(color_label)

	for preset_var in SubtitleModels.COLOR_PRESETS:
		var preset: Dictionary = preset_var
		var hex: String = str(preset.get("hex", SubtitleModels.DEFAULT_TEXT_COLOR))
		var btn := Button.new()
		btn.text = str(preset.get("label", hex))
		btn.toggle_mode = true
		btn.theme_type_variation = &"TogglePillButton"
		btn.icon = _make_color_swatch(Color.html(hex))
		btn.pressed.connect(func() -> void: _select_preset_color(hex))
		color_row.add_child(btn)
		_preset_buttons[hex] = btn

	_color_picker = ColorPickerButton.new()
	_color_picker.edit_alpha = false
	_color_picker.custom_minimum_size = Vector2(44, 28)
	_color_picker.tooltip_text = "自定义字幕颜色"
	_color_picker.color_changed.connect(_on_picker_color_changed)
	_color_picker.popup_closed.connect(_emit_commit)
	color_row.add_child(_color_picker)

	# 文字透明度行
	var text_alpha_row := HBoxContainer.new()
	text_alpha_row.add_theme_constant_override("separation", 10)
	root.add_child(text_alpha_row)

	var text_alpha_label := Label.new()
	text_alpha_label.text = "文字不透明"
	text_alpha_label.custom_minimum_size = Vector2(78, 0)
	text_alpha_row.add_child(text_alpha_label)

	_text_alpha_slider = HSlider.new()
	_text_alpha_slider.min_value = int(round(SubtitleModels.MIN_TEXT_ALPHA * 100.0))
	_text_alpha_slider.max_value = 100
	_text_alpha_slider.step = 1
	_text_alpha_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_text_alpha_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_text_alpha_slider.value_changed.connect(_on_text_alpha_changed)
	_text_alpha_slider.drag_ended.connect(func(_changed: bool) -> void: _emit_commit())
	text_alpha_row.add_child(_text_alpha_slider)

	_text_alpha_value = Label.new()
	_text_alpha_value.custom_minimum_size = Vector2(48, 0)
	_text_alpha_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_text_alpha_value.theme_type_variation = &"Timecode"
	text_alpha_row.add_child(_text_alpha_value)

	# 背景透明度行
	var bg_alpha_row := HBoxContainer.new()
	bg_alpha_row.add_theme_constant_override("separation", 10)
	root.add_child(bg_alpha_row)

	var bg_alpha_label := Label.new()
	bg_alpha_label.text = "背景不透明"
	bg_alpha_label.custom_minimum_size = Vector2(78, 0)
	bg_alpha_row.add_child(bg_alpha_label)

	_bg_alpha_slider = HSlider.new()
	_bg_alpha_slider.min_value = 0
	_bg_alpha_slider.max_value = 100
	_bg_alpha_slider.step = 1
	_bg_alpha_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_bg_alpha_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_bg_alpha_slider.value_changed.connect(_on_bg_alpha_changed)
	_bg_alpha_slider.drag_ended.connect(func(_changed: bool) -> void: _emit_commit())
	bg_alpha_row.add_child(_bg_alpha_slider)

	_bg_alpha_value = Label.new()
	_bg_alpha_value.custom_minimum_size = Vector2(48, 0)
	_bg_alpha_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_bg_alpha_value.theme_type_variation = &"Timecode"
	bg_alpha_row.add_child(_bg_alpha_value)

	# 字体大小行
	var font_row := HBoxContainer.new()
	font_row.add_theme_constant_override("separation", 10)
	root.add_child(font_row)

	var font_label := Label.new()
	font_label.text = "字体大小"
	font_label.custom_minimum_size = Vector2(78, 0)
	font_row.add_child(font_label)

	_font_size_slider = HSlider.new()
	_font_size_slider.min_value = SubtitleModels.MIN_FONT_SIZE
	_font_size_slider.max_value = SubtitleModels.MAX_FONT_SIZE
	_font_size_slider.step = 1
	_font_size_slider.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_font_size_slider.size_flags_vertical = Control.SIZE_SHRINK_CENTER
	_font_size_slider.value_changed.connect(_on_font_size_changed)
	_font_size_slider.drag_ended.connect(func(_changed: bool) -> void: _emit_commit())
	font_row.add_child(_font_size_slider)

	_font_size_value = Label.new()
	_font_size_value.custom_minimum_size = Vector2(48, 0)
	_font_size_value.horizontal_alignment = HORIZONTAL_ALIGNMENT_RIGHT
	_font_size_value.theme_type_variation = &"Timecode"
	font_row.add_child(_font_size_value)

	# 重置操作行
	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	root.add_child(actions)

	var reset_pos_btn := Button.new()
	reset_pos_btn.text = "重置字幕位置"
	reset_pos_btn.theme_type_variation = &"SubtleButton"
	reset_pos_btn.pressed.connect(_on_reset_position)
	actions.add_child(reset_pos_btn)

	var reset_all_btn := Button.new()
	reset_all_btn.text = "恢复默认样式"
	reset_all_btn.theme_type_variation = &"SubtleButton"
	reset_all_btn.pressed.connect(_on_reset_all)
	actions.add_child(reset_all_btn)

	confirmed.connect(_on_closed)
	canceled.connect(_on_closed)
	close_requested.connect(_on_closed)


func open_style_dialog(config: Dictionary, available_size: Vector2i) -> void:
	_style = SubtitleModels.normalize_style(config)
	_sync_controls()
	content_scale_factor = 1.0
	popup_centered(Vector2i(500, 320).min(available_size).max(Vector2i(380, 260)))


func sync_position(pos_x: float, pos_y: float) -> void:
	_style["pos_x"] = pos_x
	_style["pos_y"] = pos_y


func _sync_controls() -> void:
	_updating = true
	var hex: String = str(_style.get("text_color", SubtitleModels.DEFAULT_TEXT_COLOR))
	var color := Color.html(hex)
	_color_picker.color = color
	for key in _preset_buttons.keys():
		var btn: Button = _preset_buttons[key]
		btn.set_pressed_no_signal(str(key).to_upper() == hex.to_upper())
	var text_pct: int = int(round(float(_style.get("text_alpha", SubtitleModels.DEFAULT_TEXT_ALPHA)) * 100.0))
	var bg_pct: int = int(round(float(_style.get("bg_alpha", SubtitleModels.DEFAULT_BG_ALPHA)) * 100.0))
	var fsize: int = int(_style.get("font_size", SubtitleModels.DEFAULT_FONT_SIZE))
	_text_alpha_slider.set_value_no_signal(text_pct)
	_text_alpha_value.text = "%d%%" % text_pct
	_bg_alpha_slider.set_value_no_signal(bg_pct)
	_bg_alpha_value.text = "%d%%" % bg_pct
	_font_size_slider.set_value_no_signal(fsize)
	_font_size_value.text = "%d px" % fsize
	_updating = false


func _select_preset_color(hex: String) -> void:
	_style["text_color"] = SubtitleModels.normalize_color_hex(hex)
	_sync_controls()
	style_changed.emit(_style.duplicate(true))
	_emit_commit()


func _on_picker_color_changed(color: Color) -> void:
	if _updating:
		return
	_style["text_color"] = "#" + color.to_html(false).to_upper()
	for key in _preset_buttons.keys():
		var btn: Button = _preset_buttons[key]
		btn.set_pressed_no_signal(str(key).to_upper() == str(_style["text_color"]).to_upper())
	style_changed.emit(_style.duplicate(true))


func _on_text_alpha_changed(value: float) -> void:
	if _updating:
		return
	var pct: int = clampi(int(round(value)), int(round(SubtitleModels.MIN_TEXT_ALPHA * 100.0)), 100)
	_style["text_alpha"] = snappedf(float(pct) / 100.0, 0.01)
	_text_alpha_value.text = "%d%%" % pct
	style_changed.emit(_style.duplicate(true))


func _on_bg_alpha_changed(value: float) -> void:
	if _updating:
		return
	var pct: int = clampi(int(round(value)), 0, 100)
	_style["bg_alpha"] = snappedf(float(pct) / 100.0, 0.01)
	_bg_alpha_value.text = "%d%%" % pct
	style_changed.emit(_style.duplicate(true))


func _on_font_size_changed(value: float) -> void:
	if _updating:
		return
	var fsize: int = clampi(int(round(value)), SubtitleModels.MIN_FONT_SIZE, SubtitleModels.MAX_FONT_SIZE)
	_style["font_size"] = fsize
	_font_size_value.text = "%d px" % fsize
	style_changed.emit(_style.duplicate(true))


func _on_reset_position() -> void:
	_style["pos_x"] = SubtitleModels.DEFAULT_POS_X
	_style["pos_y"] = SubtitleModels.DEFAULT_POS_Y
	style_changed.emit(_style.duplicate(true))
	_emit_commit()


func _on_reset_all() -> void:
	_style = SubtitleModels.default_style()
	_sync_controls()
	style_changed.emit(_style.duplicate(true))
	_emit_commit()


func _emit_commit() -> void:
	style_committed.emit(_style.duplicate(true))


func _on_closed() -> void:
	_emit_commit()
	dialog_closed.emit()
	hide()


static func _make_color_swatch(color: Color) -> Texture2D:
	var hex: String = "#" + color.to_html(false)
	var svg: String = (
		'<svg xmlns="http://www.w3.org/2000/svg" width="12" height="12" viewBox="0 0 12 12">'
		+ '<circle cx="6" cy="6" r="5" fill="%s" stroke="#0B0F17" stroke-width="1.2"/>' % hex
		+ '</svg>'
	)
	return UiTheme.svg_icon(svg)
