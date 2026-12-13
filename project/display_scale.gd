extends RefCounted

const BASE_WINDOW_SIZE := Vector2i(1920, 1080)
const BASE_MIN_SIZE := Vector2i(480, 320)
const COMPACT_LOGICAL_WIDTH := 1020.0
const MIN_SCALE := 1.0
const MAX_SCALE := 4.0
const DIALOG_MARGIN := Vector2i(24, 56)
const FALLBACK_DIALOG_AVAILABLE := Vector2i(760, 480)


static func normalize_scale(raw_scale: float) -> float:
	if not is_finite(raw_scale) or raw_scale <= 0.0:
		return 1.0
	return clampf(snappedf(raw_scale, 0.01), MIN_SCALE, MAX_SCALE)


static func resolve_screen(window: Window) -> int:
	var count: int = DisplayServer.get_screen_count()
	if count <= 0:
		return -1
	var screen: int = window.current_screen if window != null else -1
	if screen >= 0 and screen < count:
		return screen
	var primary: int = DisplayServer.get_primary_screen()
	if primary >= 0 and primary < count:
		return primary
	return 0


static func detect_scale(window: Window) -> float:
	if DisplayServer.get_name() == "headless" or DisplayServer.get_screen_count() <= 0:
		return 1.0
	var screen: int = resolve_screen(window)
	if screen < 0:
		return 1.0
	var scale_val: float = DisplayServer.screen_get_scale(screen)
	if not is_finite(scale_val) or scale_val <= 0.0:
		scale_val = 1.0
	var dpi: int = DisplayServer.screen_get_dpi(screen)
	var dpi_scale: float = float(dpi) / 96.0 if dpi > 0 else 1.0
	return normalize_scale(maxf(scale_val, dpi_scale))


static func scaled_min_size(scale: float, usable_size: Vector2i = Vector2i.ZERO, decor_size: Vector2i = Vector2i.ZERO) -> Vector2i:
	var factor: float = normalize_scale(scale)
	var desired := Vector2i(roundi(float(BASE_MIN_SIZE.x) * factor), roundi(float(BASE_MIN_SIZE.y) * factor))
	if usable_size.x > 0 and usable_size.y > 0:
		var max_client: Vector2i = (usable_size - decor_size.max(Vector2i.ZERO)).max(Vector2i.ONE)
		return desired.min(max_client)
	return desired


static func scaled_window_size(logical_size: Vector2, scale: float, usable_size: Vector2i = Vector2i.ZERO, decor_size: Vector2i = Vector2i.ZERO) -> Vector2i:
	var factor: float = normalize_scale(scale)
	var base := Vector2(maxf(logical_size.x, float(BASE_MIN_SIZE.x)), maxf(logical_size.y, float(BASE_MIN_SIZE.y)))
	var desired := Vector2i(roundi(base.x * factor), roundi(base.y * factor))
	var min_limit: Vector2i = scaled_min_size(factor, usable_size, decor_size)
	if usable_size.x > 0 and usable_size.y > 0:
		var max_client: Vector2i = (usable_size - decor_size.max(Vector2i.ZERO)).max(Vector2i.ONE)
		return desired.min(max_client).max(min_limit)
	return desired.max(min_limit)


static func centered_client_position(usable_rect: Rect2i, client_size: Vector2i, decor_size: Vector2i, decor_top_left: Vector2i) -> Vector2i:
	var clean_decor: Vector2i = decor_size.max(Vector2i.ZERO)
	var clean_offset: Vector2i = decor_top_left.max(Vector2i.ZERO)
	var frame_size: Vector2i = client_size + clean_decor
	var slack: Vector2i = (usable_rect.size - frame_size).max(Vector2i.ZERO)
	return usable_rect.position + clean_offset + Vector2i(floori(float(slack.x) * 0.5), floori(float(slack.y) * 0.5))


static func clamp_client_position(current_client_pos: Vector2i, usable_rect: Rect2i, client_size: Vector2i, decor_size: Vector2i, decor_top_left: Vector2i) -> Vector2i:
	var clean_decor: Vector2i = decor_size.max(Vector2i.ZERO)
	var clean_offset: Vector2i = decor_top_left.max(Vector2i.ZERO)
	var bottom_right_decor: Vector2i = (clean_decor - clean_offset).max(Vector2i.ZERO)
	var min_pos: Vector2i = usable_rect.position + clean_offset
	var max_pos: Vector2i = (usable_rect.position + usable_rect.size - client_size - bottom_right_decor).max(min_pos)
	return current_client_pos.clamp(min_pos, max_pos)


static func logical_viewport_size(window: Window) -> Vector2:
	if window == null:
		return Vector2.ZERO
	var visible: Vector2 = window.get_visible_rect().size
	if visible.x > 0.0 and visible.y > 0.0:
		return visible
	var factor: float = maxf(window.content_scale_factor, 1.0)
	return Vector2(window.size) / factor


static func is_compact_width(logical_width: float) -> bool:
	return logical_width > 0.0 and logical_width < COMPACT_LOGICAL_WIDTH


static func available_dialog_size(logical_size: Vector2) -> Vector2i:
	if logical_size.x <= 0.0 or logical_size.y <= 0.0:
		return FALLBACK_DIALOG_AVAILABLE
	return (Vector2i(floori(logical_size.x), floori(logical_size.y)) - DIALOG_MARGIN).max(Vector2i.ONE)
