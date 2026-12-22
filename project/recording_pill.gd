class_name RecordingPill
extends Window

signal pause_toggled
signal stop_requested
signal mic_toggled(muted: bool)
signal countdown_cancelled

const UiTheme = preload("res://ui_theme.gd")
const ScreenRecorder = preload("res://screen_recorder.gd")

var _panel: PanelContainer
var _dot: ColorRect
var _timer_lbl: Label
var _vu_bars: Array = []
var _mic_btn: Button
var _pause_btn: Button
var _stop_btn: Button
var _cancel_btn: Button
var _icons: Dictionary = {}
var _dragging := false
var _drag_offset := Vector2i.ZERO
var _pulse_time := 0.0
var _is_paused := false
var _is_countdown := false
var _mic_muted := false


func _ready() -> void:
	borderless = true
	always_on_top = true
	transparent = true
	transparent_bg = true
	unresizable = true
	unfocusable = true
	visible = false

	_panel = PanelContainer.new()
	_panel.set_anchors_preset(Control.PRESET_FULL_RECT)
	_panel.add_theme_stylebox_override("panel", UiTheme.flat(
		Color(0.067, 0.090, 0.137, 0.92), 20, UiTheme.ACCENT_BORDER, 1, 14.0, 6.0, 14.0, 6.0, 12, 0.5
	))
	_panel.gui_input.connect(_on_panel_input)
	add_child(_panel)

	var row := HBoxContainer.new()
	row.alignment = BoxContainer.ALIGNMENT_CENTER
	row.add_theme_constant_override("separation", 10)
	_panel.add_child(row)

	var dot_wrap := CenterContainer.new()
	_dot = ColorRect.new()
	_dot.custom_minimum_size = Vector2(10, 10)
	_dot.color = Color("#EF4444")
	dot_wrap.add_child(_dot)
	row.add_child(dot_wrap)

	_timer_lbl = Label.new()
	_timer_lbl.text = "00:00:00"
	_timer_lbl.custom_minimum_size = Vector2(72, 0)
	_timer_lbl.add_theme_color_override("font_color", UiTheme.TEXT_PRIMARY)
	row.add_child(_timer_lbl)

	var vu_box := HBoxContainer.new()
	vu_box.custom_minimum_size = Vector2(22, 16)
	vu_box.alignment = BoxContainer.ALIGNMENT_CENTER
	vu_box.add_theme_constant_override("separation", 2)
	for i in range(4):
		var bar := ColorRect.new()
		bar.custom_minimum_size = Vector2(3, 4)
		bar.size_flags_vertical = Control.SIZE_SHRINK_END
		bar.color = UiTheme.ACCENT
		vu_box.add_child(bar)
		_vu_bars.append(bar)
	row.add_child(vu_box)

	_mic_btn = Button.new()
	_mic_btn.custom_minimum_size = Vector2(28, 26)
	_mic_btn.tooltip_text = "静音 / 取消静音麦克风"
	_mic_btn.pressed.connect(func() -> void:
		_mic_muted = not _mic_muted
		_sync_mic_icon()
		mic_toggled.emit(_mic_muted)
	)
	row.add_child(_mic_btn)

	_pause_btn = Button.new()
	_pause_btn.custom_minimum_size = Vector2(54, 26)
	_pause_btn.text = "暂停"
	_pause_btn.pressed.connect(func() -> void: pause_toggled.emit())
	row.add_child(_pause_btn)

	_stop_btn = Button.new()
	_stop_btn.custom_minimum_size = Vector2(58, 26)
	_stop_btn.text = "停止"
	_stop_btn.add_theme_stylebox_override("normal", UiTheme.flat(Color("#EF4444"), 12, Color(0, 0, 0, 0), 0, 10.0, 2.0, 10.0, 2.0))
	_stop_btn.add_theme_stylebox_override("hover", UiTheme.flat(Color("#DC2626"), 12, Color(0, 0, 0, 0), 0, 10.0, 2.0, 10.0, 2.0))
	_stop_btn.add_theme_color_override("font_color", Color.WHITE)
	_stop_btn.pressed.connect(func() -> void: stop_requested.emit())
	row.add_child(_stop_btn)

	_cancel_btn = Button.new()
	_cancel_btn.custom_minimum_size = Vector2(58, 26)
	_cancel_btn.text = "取消"
	_cancel_btn.visible = false
	_cancel_btn.pressed.connect(func() -> void: countdown_cancelled.emit())
	row.add_child(_cancel_btn)


func setup_icons(icons: Dictionary) -> void:
	_icons = icons
	_sync_mic_icon()


func show_for_session(recorder: ScreenRecorder, has_mic: bool, is_countdown: bool) -> void:
	_is_countdown = is_countdown
	_is_paused = false
	_mic_muted = false
	_mic_btn.visible = has_mic and not is_countdown
	_pause_btn.visible = not is_countdown
	_stop_btn.visible = not is_countdown
	_cancel_btn.visible = is_countdown
	_pause_btn.text = "暂停"
	_sync_mic_icon()

	content_scale_factor = 1.0
	size = Vector2i(220 if is_countdown else 330, 42)
	if DisplayServer.get_screen_count() > 0:
		var scr: int = DisplayServer.get_primary_screen()
		var usable: Rect2i = DisplayServer.screen_get_usable_rect(scr)
		@warning_ignore("integer_division")
		position = Vector2i(usable.position.x + (usable.size.x - size.x) / 2, usable.position.y + 18)
	show()

	# Hide floating pill from recorded frames via WDA_EXCLUDEFROMCAPTURE.
	if recorder != null and DisplayServer.get_name() != "headless":
		var hwnd: int = DisplayServer.window_get_native_handle(DisplayServer.WINDOW_HANDLE, get_window_id())
		if hwnd != 0:
			recorder.set_window_exclude_from_capture(hwnd, true)


func set_countdown_value(seconds_left: int) -> void:
	_is_countdown = true
	_timer_lbl.text = "准备录制 %d…" % seconds_left
	_dot.color = UiTheme.WARN


func switch_to_recording(recorder: ScreenRecorder, has_mic: bool) -> void:
	show_for_session(recorder, has_mic, false)


func update_status(elapsed_sec: float, paused: bool, audio_level: float, delta: float) -> void:
	if _is_countdown:
		return
	_is_paused = paused
	_timer_lbl.text = ScreenRecorder.format_duration(elapsed_sec)
	_pause_btn.text = "继续" if paused else "暂停"
	_pulse_time += delta
	if paused:
		_dot.color = UiTheme.WARN
	else:
		var alpha: float = 0.45 + 0.55 * absf(sin(_pulse_time * 3.0))
		_dot.color = Color(0.937, 0.267, 0.267, alpha)

	var base: float = clampf(audio_level, 0.0, 1.0)
	var weights := [0.65, 1.0, 0.85, 0.55]
	for i in range(_vu_bars.size()):
		var bar: ColorRect = _vu_bars[i]
		var h: float = 3.0 if paused else clampf(3.0 + base * weights[i] * 13.0, 3.0, 16.0)
		bar.custom_minimum_size = Vector2(3, h)


func _sync_mic_icon() -> void:
	if _mic_btn == null:
		return
	if _icons.has("mic") and _icons.has("mic_off"):
		_mic_btn.icon = _icons["mic_off"] if _mic_muted else _icons["mic"]


func _on_panel_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_dragging = true
				_drag_offset = DisplayServer.mouse_get_position() - position
			else:
				_dragging = false
	elif event is InputEventMouseMotion and _dragging:
		position = DisplayServer.mouse_get_position() - _drag_offset
