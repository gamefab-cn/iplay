class_name RegionSelector
extends Window

signal region_confirmed(global_rect: Rect2i, local_rect: Rect2i)
signal cancelled

const UiTheme = preload("res://ui_theme.gd")
const ScreenRecorder = preload("res://screen_recorder.gd")

var _screen_origin := Vector2i.ZERO
var _screen_size := Vector2i(1920, 1080)
var _canvas: Control
var _sel_rect := Rect2(320.0, 180.0, 1280.0, 720.0)
var _dragging := false
var _moving := false
var _drag_origin := Vector2.ZERO
var _move_offset := Vector2.ZERO
var _aspect_ratio := 0.0 # 0 = free
var _toolbar: PanelContainer
var _size_label: Label


func _ready() -> void:
	borderless = true
	always_on_top = true
	transparent = true
	transparent_bg = true
	unresizable = true
	exclusive = false
	visible = false

	_canvas = Control.new()
	_canvas.set_anchors_preset(Control.PRESET_FULL_RECT)
	_canvas.mouse_filter = Control.MOUSE_FILTER_STOP
	_canvas.draw.connect(_draw_overlay)
	_canvas.gui_input.connect(_on_canvas_input)
	add_child(_canvas)

	# Top aspect ratio bar
	var ratio_bar := PanelContainer.new()
	ratio_bar.add_theme_stylebox_override("panel", UiTheme.flat(Color(0.067, 0.090, 0.137, 0.92), 18, UiTheme.ACCENT_BORDER, 1, 12.0, 6.0, 12.0, 6.0))
	ratio_bar.set_anchors_preset(Control.PRESET_CENTER_TOP)
	ratio_bar.offset_top = 18.0
	ratio_bar.offset_left = -180.0
	ratio_bar.offset_right = 180.0
	var rbox := HBoxContainer.new()
	rbox.alignment = BoxContainer.ALIGNMENT_CENTER
	rbox.add_theme_constant_override("separation", 6)
	ratio_bar.add_child(rbox)
	var rtitle := Label.new()
	rtitle.text = "框选比例："
	rtitle.add_theme_color_override("font_color", UiTheme.TEXT_SECONDARY)
	rbox.add_child(rtitle)
	for entry in [["自由", 0.0], ["16:9", 16.0 / 9.0], ["9:16", 9.0 / 16.0], ["1:1", 1.0]]:
		var btn := Button.new()
		btn.text = str(entry[0])
		var rval: float = float(entry[1])
		btn.pressed.connect(func() -> void: _apply_ratio(rval))
		rbox.add_child(btn)
	_canvas.add_child(ratio_bar)

	# Floating confirm bar anchored near selection
	_toolbar = PanelContainer.new()
	_toolbar.add_theme_stylebox_override("panel", UiTheme.flat(Color(0.067, 0.090, 0.137, 0.94), 10, UiTheme.ACCENT_BORDER, 1, 8.0, 6.0, 8.0, 6.0))
	var tbox := HBoxContainer.new()
	tbox.add_theme_constant_override("separation", 8)
	_toolbar.add_child(tbox)

	_size_label = Label.new()
	_size_label.add_theme_color_override("font_color", UiTheme.ACCENT_HOVER)
	tbox.add_child(_size_label)

	var ok_btn := Button.new()
	ok_btn.text = "开始录制"
	ok_btn.add_theme_stylebox_override("normal", UiTheme.flat(Color("#EF4444"), 8, Color(0, 0, 0, 0), 0, 10.0, 4.0, 10.0, 4.0))
	ok_btn.add_theme_stylebox_override("hover", UiTheme.flat(Color("#DC2626"), 8, Color(0, 0, 0, 0), 0, 10.0, 4.0, 10.0, 4.0))
	ok_btn.add_theme_color_override("font_color", Color.WHITE)
	ok_btn.pressed.connect(_confirm)
	tbox.add_child(ok_btn)

	var cancel_btn := Button.new()
	cancel_btn.text = "取消 (Esc)"
	cancel_btn.pressed.connect(_cancel)
	tbox.add_child(cancel_btn)
	_canvas.add_child(_toolbar)

	window_input.connect(_on_window_input)


func open_selector(monitor_info: Dictionary = {}) -> void:
	if not monitor_info.is_empty() and int(monitor_info.get("width", 0)) > 0 and int(monitor_info.get("height", 0)) > 0:
		_screen_origin = Vector2i(int(monitor_info.get("x", 0)), int(monitor_info.get("y", 0)))
		_screen_size = Vector2i(int(monitor_info.get("width", 1920)), int(monitor_info.get("height", 1080)))
	elif DisplayServer.get_screen_count() > 0:
		var scr: int = DisplayServer.get_primary_screen()
		_screen_origin = DisplayServer.screen_get_position(scr)
		_screen_size = DisplayServer.screen_get_size(scr)
	else:
		_screen_origin = Vector2i.ZERO
		_screen_size = Vector2i(1280, 720)
	position = _screen_origin
	size = _screen_size
	content_scale_factor = 1.0
	var default_w: float = clampf(float(_screen_size.x) * 0.65, 320.0, float(_screen_size.x) - 64.0)
	var default_h: float = clampf(default_w * 9.0 / 16.0, 240.0, float(_screen_size.y) - 140.0)
	_sel_rect = Rect2(
		(float(_screen_size.x) - default_w) * 0.5,
		(float(_screen_size.y) - default_h) * 0.5,
		default_w,
		default_h
	)
	_aspect_ratio = 0.0
	_update_toolbar_pos()
	show()
	grab_focus()
	_canvas.queue_redraw()


func _apply_ratio(ratio: float) -> void:
	_aspect_ratio = ratio
	if ratio > 0.0:
		var center: Vector2 = _sel_rect.get_center()
		var target_h: float = minf(float(_screen_size.y) * 0.72, _sel_rect.size.x / ratio)
		var target_w: float = target_h * ratio
		if target_w > float(_screen_size.x) - 48.0:
			target_w = float(_screen_size.x) - 48.0
			target_h = target_w / ratio
		_sel_rect = Rect2(
			clampf(center.x - target_w * 0.5, 8.0, float(_screen_size.x) - target_w - 8.0),
			clampf(center.y - target_h * 0.5, 64.0, float(_screen_size.y) - target_h - 64.0),
			target_w,
			target_h
		)
	_update_toolbar_pos()
	_canvas.queue_redraw()


func _on_window_input(event: InputEvent) -> void:
	if event is InputEventKey and event.pressed:
		var ke: InputEventKey = event
		if ke.keycode == KEY_ESCAPE:
			_cancel()
		elif ke.keycode == KEY_ENTER or ke.keycode == KEY_KP_ENTER:
			_confirm()


func _on_canvas_input(event: InputEvent) -> void:
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_RIGHT and mb.pressed:
			_cancel()
			return
		if mb.button_index != MOUSE_BUTTON_LEFT:
			return
		if mb.pressed:
			if mb.double_click and _sel_rect.has_point(mb.position):
				_confirm()
				return
			if _sel_rect.has_point(mb.position):
				_moving = true
				_move_offset = mb.position - _sel_rect.position
			else:
				_dragging = true
				_drag_origin = mb.position
				_sel_rect = Rect2(mb.position, Vector2(2.0, 2.0))
		else:
			_dragging = false
			_moving = false
		_update_toolbar_pos()
		_canvas.queue_redraw()
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		if _moving:
			var nx: float = clampf(mm.position.x - _move_offset.x, 0.0, float(_screen_size.x) - _sel_rect.size.x)
			var ny: float = clampf(mm.position.y - _move_offset.y, 0.0, float(_screen_size.y) - _sel_rect.size.y)
			_sel_rect.position = Vector2(nx, ny)
			_update_toolbar_pos()
			_canvas.queue_redraw()
		elif _dragging:
			var dx: float = mm.position.x - _drag_origin.x
			var dy: float = mm.position.y - _drag_origin.y
			if _aspect_ratio > 0.0:
				var abs_w: float = maxf(absf(dx), absf(dy) * _aspect_ratio)
				var abs_h: float = abs_w / _aspect_ratio
				dx = abs_w if dx >= 0.0 else -abs_w
				dy = abs_h if dy >= 0.0 else -abs_h
			var x0: float = clampf(minf(_drag_origin.x, _drag_origin.x + dx), 0.0, float(_screen_size.x))
			var y0: float = clampf(minf(_drag_origin.y, _drag_origin.y + dy), 0.0, float(_screen_size.y))
			var x1: float = clampf(maxf(_drag_origin.x, _drag_origin.x + dx), 0.0, float(_screen_size.x))
			var y1: float = clampf(maxf(_drag_origin.y, _drag_origin.y + dy), 0.0, float(_screen_size.y))
			_sel_rect = Rect2(x0, y0, maxf(64.0, x1 - x0), maxf(64.0, y1 - y0))
			_update_toolbar_pos()
			_canvas.queue_redraw()


func _update_toolbar_pos() -> void:
	var aligned: Rect2i = _current_local_rect()
	_size_label.text = "%d × %d" % [aligned.size.x, aligned.size.y]
	var tb_size: Vector2 = _toolbar.get_combined_minimum_size()
	var tx: float = clampf(_sel_rect.end.x - tb_size.x, 12.0, float(_screen_size.x) - tb_size.x - 12.0)
	var ty: float = _sel_rect.end.y + 10.0
	if ty + tb_size.y > float(_screen_size.y) - 12.0:
		ty = maxf(68.0, _sel_rect.position.y - tb_size.y - 10.0)
	_toolbar.position = Vector2(tx, ty)


func _draw_overlay() -> void:
	var full := Rect2(Vector2.ZERO, Vector2(_screen_size))
	var dim := Color(0.02, 0.03, 0.06, 0.56)
	# Four dark bands around selection rect
	_canvas.draw_rect(Rect2(0.0, 0.0, full.size.x, _sel_rect.position.y), dim)
	_canvas.draw_rect(Rect2(0.0, _sel_rect.end.y, full.size.x, full.size.y - _sel_rect.end.y), dim)
	_canvas.draw_rect(Rect2(0.0, _sel_rect.position.y, _sel_rect.position.x, _sel_rect.size.y), dim)
	_canvas.draw_rect(Rect2(_sel_rect.end.x, _sel_rect.position.y, full.size.x - _sel_rect.end.x, _sel_rect.size.y), dim)

	# Selection outline + corner handles
	_canvas.draw_rect(_sel_rect, UiTheme.ACCENT, false, 2.0)
	for pt in [
		_sel_rect.position,
		Vector2(_sel_rect.end.x, _sel_rect.position.y),
		Vector2(_sel_rect.position.x, _sel_rect.end.y),
		_sel_rect.end,
	]:
		_canvas.draw_circle(pt, 5.0, UiTheme.ACCENT)


func _current_local_rect() -> Rect2i:
	var lx: int = clampi(roundi(_sel_rect.position.x), 0, maxi(0, _screen_size.x - 2))
	var ly: int = clampi(roundi(_sel_rect.position.y), 0, maxi(0, _screen_size.y - 2))
	var lw: int = clampi(roundi(_sel_rect.size.x), 2, maxi(2, _screen_size.x - lx))
	var lh: int = clampi(roundi(_sel_rect.size.y), 2, maxi(2, _screen_size.y - ly))
	return ScreenRecorder.align_even_rect(Rect2i(lx, ly, lw, lh))


func _current_global_rect(local_r: Rect2i) -> Rect2i:
	return Rect2i(_screen_origin.x + local_r.position.x, _screen_origin.y + local_r.position.y, local_r.size.x, local_r.size.y)


func _confirm() -> void:
	var local_r: Rect2i = _current_local_rect()
	var global_r: Rect2i = _current_global_rect(local_r)
	hide()
	region_confirmed.emit(global_r, local_r)


func _cancel() -> void:
	hide()
	cancelled.emit()
