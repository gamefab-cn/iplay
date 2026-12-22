class_name RecorderDialog
extends AcceptDialog

signal start_requested(config: Dictionary, target_hwnd: int)

const UiTheme = preload("res://ui_theme.gd")
const ScreenRecorder = preload("res://screen_recorder.gd")

var _recorder: ScreenRecorder
var _config: Dictionary = {}
var _monitors: Array = []
var _windows: Array = []
var _selected_hwnd := 0

var _mode_full_btn: Button
var _mode_region_btn: Button
var _mode_window_btn: Button
var _target_hint: Label
var _monitor_section: HBoxContainer
var _monitor_opt: OptionButton
var _window_section: VBoxContainer
var _window_list: ItemList
var _sys_audio_chk: CheckButton
var _mic_audio_chk: CheckButton
var _fps_opt: OptionButton
var _codec_opt: OptionButton
var _quality_opt: OptionButton
var _mouse_chk: CheckBox
var _countdown_chk: CheckBox
var _autoplay_chk: CheckBox
var _output_label: Label
var _dir_dialog: FileDialog
var _start_btn: Button


func _ready() -> void:
	title = "Windows 屏幕录制"
	ok_button_text = "取消"
	exclusive = false
	min_size = Vector2i(460, 480)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)

	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_left", 10)
	pad.add_theme_constant_override("margin_top", 8)
	pad.add_theme_constant_override("margin_right", 10)
	pad.add_theme_constant_override("margin_bottom", 8)
	scroll.add_child(pad)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 12)
	pad.add_child(root)

	# 1. Capture range header
	var range_head := HBoxContainer.new()
	var range_title := Label.new()
	range_title.text = "录制范围"
	range_title.theme_type_variation = &"SectionTitle"
	range_head.add_child(range_title)
	var range_spacer := Control.new()
	range_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	range_head.add_child(range_spacer)
	_target_hint = Label.new()
	_target_hint.theme_type_variation = &"MutedHint"
	range_head.add_child(_target_hint)
	root.add_child(range_head)

	var mode_row := HBoxContainer.new()
	mode_row.add_theme_constant_override("separation", 8)
	_mode_full_btn = _make_mode_button("全屏", ScreenRecorder.MODE_FULLSCREEN)
	_mode_region_btn = _make_mode_button("选定区域", ScreenRecorder.MODE_REGION)
	_mode_window_btn = _make_mode_button("应用窗口", ScreenRecorder.MODE_WINDOW)
	mode_row.add_child(_mode_full_btn)
	mode_row.add_child(_mode_region_btn)
	mode_row.add_child(_mode_window_btn)
	root.add_child(mode_row)

	# 1a. Multi-monitor selector (shown in fullscreen & region modes)
	_monitor_section = HBoxContainer.new()
	_monitor_section.add_theme_constant_override("separation", 8)
	var mon_lbl := Label.new()
	mon_lbl.text = "目标显示器"
	mon_lbl.theme_type_variation = &"MutedHint"
	mon_lbl.custom_minimum_size = Vector2(74, 0)
	_monitor_section.add_child(mon_lbl)
	_monitor_opt = OptionButton.new()
	_monitor_opt.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_monitor_opt.item_selected.connect(func(idx: int) -> void:
		if idx >= 0 and idx < _monitors.size():
			_config["monitor_index"] = int(_monitors[idx].get("index", 0))
			_sync_mode_ui()
	)
	_monitor_section.add_child(_monitor_opt)
	root.add_child(_monitor_section)

	# 1b. Application window selector (shown in window mode)
	_window_section = VBoxContainer.new()
	_window_section.visible = false
	_window_section.add_theme_constant_override("separation", 6)
	var win_head := HBoxContainer.new()
	var win_lbl := Label.new()
	win_lbl.text = "WGC 窗口捕获（支持游戏/浏览器，已排除 iplay）"
	win_lbl.theme_type_variation = &"MutedHint"
	win_head.add_child(win_lbl)
	var win_spacer := Control.new()
	win_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	win_head.add_child(win_spacer)
	var refresh_btn := Button.new()
	refresh_btn.text = "刷新列表"
	refresh_btn.custom_minimum_size = Vector2(0, 26)
	refresh_btn.pressed.connect(_refresh_windows)
	win_head.add_child(refresh_btn)
	_window_section.add_child(win_head)

	_window_list = ItemList.new()
	_window_list.custom_minimum_size = Vector2(0, 118)
	_window_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_window_list.item_selected.connect(_on_window_selected)
	_window_section.add_child(_window_list)
	root.add_child(_window_section)

	# 2. Audio sources
	var audio_card := PanelContainer.new()
	audio_card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_SURFACE, 10, UiTheme.BORDER, 1, 10.0, 8.0, 10.0, 8.0))
	var audio_box := VBoxContainer.new()
	audio_box.add_theme_constant_override("separation", 6)
	audio_card.add_child(audio_box)

	var sys_row := HBoxContainer.new()
	var sys_lbl := Label.new()
	sys_lbl.text = "系统声音（扬声器内录 · WASAPI）"
	sys_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	sys_row.add_child(sys_lbl)
	_sys_audio_chk = CheckButton.new()
	_sys_audio_chk.button_pressed = true
	sys_row.add_child(_sys_audio_chk)
	audio_box.add_child(sys_row)

	var mic_row := HBoxContainer.new()
	var mic_lbl := Label.new()
	mic_lbl.text = "麦克风输入"
	mic_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	mic_row.add_child(mic_lbl)
	_mic_audio_chk = CheckButton.new()
	mic_row.add_child(_mic_audio_chk)
	audio_box.add_child(mic_row)
	root.add_child(audio_card)

	# 3. FPS / Codec / Quality grid
	var params_row := HBoxContainer.new()
	params_row.add_theme_constant_override("separation", 8)

	_fps_opt = OptionButton.new()
	for fps_val in [60, 30, 120]:
		_fps_opt.add_item("%d fps" % fps_val, fps_val)
	params_row.add_child(_wrap_param("帧率", _fps_opt))

	_codec_opt = OptionButton.new()
	_codec_opt.add_item("H.264 硬编", 0)
	_codec_opt.set_item_metadata(0, "h264")
	_codec_opt.add_item("HEVC 硬编", 1)
	_codec_opt.set_item_metadata(1, "hevc")
	_codec_opt.add_item("AV1 硬编", 2)
	_codec_opt.set_item_metadata(2, "av1")
	params_row.add_child(_wrap_param("编码器", _codec_opt))

	_quality_opt = OptionButton.new()
	_quality_opt.add_item("高画质", 0)
	_quality_opt.set_item_metadata(0, "high")
	_quality_opt.add_item("标准", 1)
	_quality_opt.set_item_metadata(1, "std")
	_quality_opt.add_item("无损极清", 2)
	_quality_opt.set_item_metadata(2, "ultra")
	params_row.add_child(_wrap_param("画质", _quality_opt))
	root.add_child(params_row)

	# 4. Options checkboxes
	var opts_row := HBoxContainer.new()
	opts_row.add_theme_constant_override("separation", 14)
	_mouse_chk = CheckBox.new()
	_mouse_chk.text = "显示鼠标指针"
	_countdown_chk = CheckBox.new()
	_countdown_chk.text = "3 秒倒计时"
	_autoplay_chk = CheckBox.new()
	_autoplay_chk.text = "录完自动回放"
	opts_row.add_child(_mouse_chk)
	opts_row.add_child(_countdown_chk)
	opts_row.add_child(_autoplay_chk)
	root.add_child(opts_row)

	# 5. Output directory row
	var dir_card := PanelContainer.new()
	dir_card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_WELL, 8, UiTheme.BORDER, 1, 10.0, 6.0, 10.0, 6.0))
	var dir_row := HBoxContainer.new()
	dir_row.add_theme_constant_override("separation", 8)
	dir_card.add_child(dir_row)
	_output_label = Label.new()
	_output_label.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_output_label.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_output_label.theme_type_variation = &"MutedHint"
	dir_row.add_child(_output_label)
	var browse_btn := Button.new()
	browse_btn.text = "更改…"
	browse_btn.custom_minimum_size = Vector2(0, 26)
	browse_btn.pressed.connect(_choose_output_dir)
	dir_row.add_child(browse_btn)
	root.add_child(dir_card)

	# 6. Start CTA button
	_start_btn = Button.new()
	_start_btn.custom_minimum_size = Vector2(0, 38)
	_start_btn.text = "开始录制（全屏）"
	_start_btn.add_theme_stylebox_override("normal", UiTheme.flat(Color("#EF4444"), 10, Color(0, 0, 0, 0), 0, 12.0, 6.0, 12.0, 6.0))
	_start_btn.add_theme_stylebox_override("hover", UiTheme.flat(Color("#DC2626"), 10, Color(0, 0, 0, 0), 0, 12.0, 6.0, 12.0, 6.0))
	_start_btn.add_theme_stylebox_override("pressed", UiTheme.flat(Color("#B91C1C"), 10, Color(0, 0, 0, 0), 0, 12.0, 6.0, 12.0, 6.0))
	_start_btn.add_theme_color_override("font_color", Color.WHITE)
	_start_btn.add_theme_color_override("font_hover_color", Color.WHITE)
	_start_btn.add_theme_color_override("font_pressed_color", Color.WHITE)
	_start_btn.pressed.connect(_on_start_pressed)
	root.add_child(_start_btn)

	_dir_dialog = FileDialog.new()
	_dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_dir_dialog.title = "选择录屏保存目录"
	_dir_dialog.dir_selected.connect(func(dir_path: String) -> void:
		_config["output_dir"] = dir_path
		_update_output_label()
	)
	add_child(_dir_dialog)


func open_dialog(recorder: ScreenRecorder, cfg: Dictionary, available: Vector2i) -> void:
	_recorder = recorder
	_config = ScreenRecorder.normalize_config(cfg)
	_refresh_monitors()
	_apply_config_to_controls()
	_refresh_windows()
	_sync_mode_ui()

	content_scale_factor = 1.0
	var target := Vector2i(496, 580 if str(_config.get("mode", "")) == ScreenRecorder.MODE_WINDOW else 500)
	if available.x > 0 and available.y > 0:
		target = target.min(available).max(Vector2i(360, 340))
	size = target
	popup_centered()


func _make_mode_button(label_text: String, mode_id: String) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.toggle_mode = true
	btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	btn.custom_minimum_size = Vector2(0, 36)
	btn.theme_type_variation = &"TogglePillButton"
	btn.pressed.connect(func() -> void:
		_config["mode"] = mode_id
		if mode_id == ScreenRecorder.MODE_WINDOW:
			_refresh_windows()
		else:
			_refresh_monitors()
		_sync_mode_ui()
	)
	return btn


func _wrap_param(title_text: String, control: Control) -> PanelContainer:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_WELL, 8, UiTheme.BORDER, 1, 8.0, 6.0, 8.0, 6.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 4)
	card.add_child(box)
	var lbl := Label.new()
	lbl.text = title_text
	lbl.theme_type_variation = &"MutedHint"
	box.add_child(lbl)
	control.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(control)
	return card


func _refresh_monitors() -> void:
	_monitor_opt.clear()
	_monitors = _recorder.list_monitors() if _recorder != null else []
	var desired_idx: int = int(_config.get("monitor_index", 0))
	var selected_pos := 0
	for i in range(_monitors.size()):
		var m: Dictionary = _monitors[i]
		var idx: int = int(m.get("index", i))
		var name_text: String = str(m.get("name", "显示器 %d" % (i + 1)))
		var w: int = int(m.get("width", 0))
		var h: int = int(m.get("height", 0))
		_monitor_opt.add_item("%s · %d×%d" % [name_text, w, h], idx)
		if idx == desired_idx:
			selected_pos = i
	if not _monitors.is_empty():
		_monitor_opt.select(selected_pos)
		_config["monitor_index"] = int(_monitors[selected_pos].get("index", 0))


func _apply_config_to_controls() -> void:
	_sys_audio_chk.button_pressed = bool(_config.get("sys_audio", true))
	_mic_audio_chk.button_pressed = bool(_config.get("mic_audio", false))
	_mouse_chk.button_pressed = bool(_config.get("draw_mouse", true))
	_countdown_chk.button_pressed = bool(_config.get("countdown", true))
	_autoplay_chk.button_pressed = bool(_config.get("auto_play", true))

	var fps: int = int(_config.get("fps", 60))
	var fps_idx: int = _fps_opt.get_item_index(fps)
	_fps_opt.select(fps_idx if fps_idx >= 0 else 0)

	var codec: String = str(_config.get("codec", "h264"))
	for i in range(_codec_opt.item_count):
		if str(_codec_opt.get_item_metadata(i)) == codec:
			_codec_opt.select(i)
			break

	var quality: String = str(_config.get("quality", "high"))
	for i in range(_quality_opt.item_count):
		if str(_quality_opt.get_item_metadata(i)) == quality:
			_quality_opt.select(i)
			break
	_update_output_label()


func _update_output_label() -> void:
	_output_label.text = "保存至：" + str(_config.get("output_dir", ScreenRecorder.default_output_dir()))


func _refresh_windows() -> void:
	_window_list.clear()
	_windows = _recorder.list_windows() if _recorder != null else []
	var restored_idx := -1
	for i in range(_windows.size()):
		var item: Dictionary = _windows[i]
		var title_text: String = str(item.get("title", "未命名窗口"))
		var proc_name: String = str(item.get("process", ""))
		var w: int = int(item.get("width", 0))
		var h: int = int(item.get("height", 0))
		var label_text: String = "%s  (%s · %d×%d)" % [title_text, proc_name, w, h] if not proc_name.is_empty() else "%s  (%d×%d)" % [title_text, w, h]
		_window_list.add_item(label_text)
		if int(item.get("hwnd", 0)) == _selected_hwnd and _selected_hwnd != 0:
			restored_idx = i
	if _windows.is_empty():
		_selected_hwnd = 0
		_window_list.add_item("未检测到可录制的可见应用窗口")
		_window_list.set_item_disabled(0, true)
	else:
		var pick: int = restored_idx if restored_idx >= 0 else 0
		_window_list.select(pick)
		_selected_hwnd = int(_windows[pick].get("hwnd", 0))
	_sync_mode_ui()


func _on_window_selected(idx: int) -> void:
	if idx >= 0 and idx < _windows.size():
		_selected_hwnd = int(_windows[idx].get("hwnd", 0))
		_sync_mode_ui()


func _sync_mode_ui() -> void:
	var mode: String = str(_config.get("mode", ScreenRecorder.MODE_FULLSCREEN))
	_mode_full_btn.set_pressed_no_signal(mode == ScreenRecorder.MODE_FULLSCREEN)
	_mode_region_btn.set_pressed_no_signal(mode == ScreenRecorder.MODE_REGION)
	_mode_window_btn.set_pressed_no_signal(mode == ScreenRecorder.MODE_WINDOW)
	_monitor_section.visible = mode != ScreenRecorder.MODE_WINDOW
	_window_section.visible = mode == ScreenRecorder.MODE_WINDOW

	if mode == ScreenRecorder.MODE_FULLSCREEN:
		var m_info: Dictionary = _recorder.find_monitor(int(_config.get("monitor_index", 0))) if _recorder != null else {}
		_target_hint.text = "WGC 系统桌面采集 · %d×%d" % [int(m_info.get("width", 1920)), int(m_info.get("height", 1080))]
		_start_btn.text = "开始录制（全屏）"
		_start_btn.disabled = false
	elif mode == ScreenRecorder.MODE_REGION:
		_target_hint.text = "WGC 桌面区域裁剪 · 实时红框提示"
		_start_btn.text = "进入区域框选…"
		_start_btn.disabled = false
	else:
		if _selected_hwnd != 0:
			var label := "WGC 窗口捕获"
			for w in _windows:
				if int(w.get("hwnd", 0)) == _selected_hwnd:
					label = "WGC · %s · %d×%d" % [str(w.get("process", "")), int(w.get("width", 0)), int(w.get("height", 0))]
					break
			_target_hint.text = label
			_start_btn.disabled = false
		else:
			_target_hint.text = "请先选择一个可见窗口"
			_start_btn.disabled = true
		_start_btn.text = "开始录制（所选窗口）"


func _choose_output_dir() -> void:
	_dir_dialog.current_dir = str(_config.get("output_dir", ScreenRecorder.default_output_dir()))
	_dir_dialog.popup_centered_ratio(0.65)


func _collect_config() -> Dictionary:
	var cfg: Dictionary = _config.duplicate(true)
	if _monitor_opt.item_count > 0 and _monitor_opt.selected >= 0:
		cfg["monitor_index"] = _monitor_opt.get_selected_id()
	cfg["sys_audio"] = _sys_audio_chk.button_pressed
	cfg["mic_audio"] = _mic_audio_chk.button_pressed
	cfg["draw_mouse"] = _mouse_chk.button_pressed
	cfg["countdown"] = _countdown_chk.button_pressed
	cfg["auto_play"] = _autoplay_chk.button_pressed
	cfg["fps"] = _fps_opt.get_selected_id()
	cfg["codec"] = str(_codec_opt.get_item_metadata(_codec_opt.selected))
	cfg["quality"] = str(_quality_opt.get_item_metadata(_quality_opt.selected))
	return ScreenRecorder.normalize_config(cfg)


func _on_start_pressed() -> void:
	var cfg: Dictionary = _collect_config()
	hide()
	start_requested.emit(cfg, _selected_hwnd if str(cfg["mode"]) == ScreenRecorder.MODE_WINDOW else 0)
