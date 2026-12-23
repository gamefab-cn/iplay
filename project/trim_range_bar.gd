class_name TrimRangeBar
extends Control

signal seek_requested(sec: float)
signal range_changed(start_sec: float, end_sec: float, active_handle: String)

const UiTheme = preload("res://ui_theme.gd")

const PAD_X := 8.0
const HANDLE_W := 10.0
const MIN_GAP_SEC := 0.1

var duration := 0.0:
	set(v):
		duration = maxf(0.0, v)
		queue_redraw()

var position_sec := 0.0:
	set(v):
		position_sec = maxf(0.0, v)
		queue_redraw()

var start_sec := 0.0:
	set(v):
		start_sec = maxf(0.0, v)
		queue_redraw()

var end_sec := -1.0:
	set(v):
		end_sec = v
		queue_redraw()

var show_range := false:
	set(v):
		if show_range != v:
			show_range = v
			queue_redraw()

var _drag_mode := "" # "", "start", "end", "playhead"
var _hover_mode := ""


func _ready() -> void:
	custom_minimum_size = Vector2(0, 28)
	mouse_filter = Control.MOUSE_FILTER_STOP
	mouse_default_cursor_shape = Control.CURSOR_POINTING_HAND


func get_effective_end() -> float:
	if duration <= 0.0:
		return 0.0
	if end_sec <= 0.0 or end_sec > duration:
		return duration
	return clampf(end_sec, 0.0, duration)


func _track_left() -> float:
	return PAD_X


func _track_width() -> float:
	return maxf(1.0, size.x - PAD_X * 2.0)


func _sec_to_x(sec: float) -> float:
	if duration <= 0.001:
		return _track_left()
	return _track_left() + clampf(sec / duration, 0.0, 1.0) * _track_width()


func _x_to_sec(x: float) -> float:
	if duration <= 0.001:
		return 0.0
	var ratio: float = clampf((x - _track_left()) / _track_width(), 0.0, 1.0)
	return ratio * duration


func _hit_test(local_pos: Vector2) -> String:
	if duration <= 0.001:
		return ""
	if show_range:
		var sx: float = _sec_to_x(start_sec)
		var ex: float = _sec_to_x(get_effective_end())
		var dist_s: float = absf(local_pos.x - sx)
		var dist_e: float = absf(local_pos.x - ex)
		if dist_s <= HANDLE_W and dist_s <= dist_e:
			return "start"
		if dist_e <= HANDLE_W:
			return "end"
	return "playhead"


func _gui_input(event: InputEvent) -> void:
	if duration <= 0.001:
		return
	if event is InputEventMouseButton:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_LEFT:
			if mb.pressed:
				_drag_mode = _hit_test(mb.position)
				_apply_drag(mb.position.x)
				accept_event()
			else:
				_drag_mode = ""
				queue_redraw()
				accept_event()
	elif event is InputEventMouseMotion:
		var mm: InputEventMouseMotion = event
		if not _drag_mode.is_empty():
			_apply_drag(mm.position.x)
			accept_event()
		else:
			var next_hover: String = _hit_test(mm.position)
			if next_hover != _hover_mode:
				_hover_mode = next_hover
				mouse_default_cursor_shape = Control.CURSOR_HSIZE if (_hover_mode == "start" or _hover_mode == "end") else Control.CURSOR_POINTING_HAND
				queue_redraw()


func _notification(what: int) -> void:
	if what == NOTIFICATION_MOUSE_EXIT:
		if not _hover_mode.is_empty():
			_hover_mode = ""
			queue_redraw()


func _apply_drag(x: float) -> void:
	var sec: float = snappedf(_x_to_sec(x), 0.05)
	if _drag_mode == "start":
		var eff_end: float = get_effective_end()
		var max_start: float = maxf(0.0, eff_end - MIN_GAP_SEC)
		start_sec = clampf(sec, 0.0, max_start)
		position_sec = start_sec
		range_changed.emit(start_sec, end_sec, "start")
	elif _drag_mode == "end":
		var min_end: float = minf(duration, start_sec + MIN_GAP_SEC)
		var new_end: float = clampf(sec, min_end, duration)
		end_sec = -1.0 if (duration - new_end) < 0.06 else new_end
		position_sec = get_effective_end()
		range_changed.emit(start_sec, end_sec, "end")
	elif _drag_mode == "playhead":
		position_sec = clampf(sec, 0.0, duration)
		seek_requested.emit(position_sec)
	queue_redraw()


func _draw() -> void:
	var w: float = size.x
	var h: float = size.y
	if w < 24.0 or h < 12.0:
		return

	var track_h := 12.0
	var track_y: float = (h - track_h) * 0.5
	var left: float = _track_left()
	var tw: float = _track_width()

	# Base track
	draw_rect(Rect2(left, track_y, tw, track_h), UiTheme.BG_ELEVATED, true)
	draw_rect(Rect2(left, track_y, tw, track_h), UiTheme.BORDER_STRONG, false, 1.0)

	if duration <= 0.001:
		return

	var px: float = _sec_to_x(position_sec)

	if show_range:
		var sx: float = _sec_to_x(start_sec)
		var ex: float = _sec_to_x(get_effective_end())
		var sel_w: float = maxf(2.0, ex - sx)
		# Dim excluded areas
		if sx > left:
			draw_rect(Rect2(left, track_y, sx - left, track_h), Color(0.02, 0.03, 0.06, 0.55), true)
		if ex < left + tw:
			draw_rect(Rect2(ex, track_y, left + tw - ex, track_h), Color(0.02, 0.03, 0.06, 0.55), true)
		# Active clip range fill + crisp borders
		draw_rect(Rect2(sx, track_y, sel_w, track_h), Color(0.2196, 0.7412, 0.9725, 0.28), true)
		draw_line(Vector2(sx, track_y), Vector2(ex, track_y), UiTheme.ACCENT, 2.0)
		draw_line(Vector2(sx, track_y + track_h), Vector2(ex, track_y + track_h), UiTheme.ACCENT, 2.0)

		# In / Out handles
		var handle_h := 20.0
		var handle_y: float = (h - handle_h) * 0.5
		var s_col: Color = UiTheme.ACCENT_HOVER if (_drag_mode == "start" or _hover_mode == "start") else UiTheme.ACCENT
		var e_col: Color = UiTheme.ACCENT_HOVER if (_drag_mode == "end" or _hover_mode == "end") else UiTheme.ACCENT
		draw_rect(Rect2(sx - HANDLE_W * 0.5, handle_y, HANDLE_W, handle_h), s_col, true)
		draw_line(Vector2(sx, handle_y + 4.0), Vector2(sx, handle_y + handle_h - 4.0), UiTheme.ACCENT_INK, 1.5)
		draw_rect(Rect2(ex - HANDLE_W * 0.5, handle_y, HANDLE_W, handle_h), e_col, true)
		draw_line(Vector2(ex, handle_y + 4.0), Vector2(ex, handle_y + handle_h - 4.0), UiTheme.ACCENT_INK, 1.5)
	else:
		# Standard progress fill
		draw_rect(Rect2(left, track_y, maxf(0.0, px - left), track_h), Color(0.2196, 0.7412, 0.9725, 0.45), true)

	# Playhead needle + top cap
	draw_line(Vector2(px, 2.0), Vector2(px, h - 2.0), Color.WHITE, 2.0)
	draw_circle(Vector2(px, 4.5), 3.5, Color.WHITE)
