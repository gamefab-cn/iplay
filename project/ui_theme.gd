extends RefCounted

const BG_WINDOW := Color("#0B0F17")
const BG_STAGE := Color("#05080D")
const BG_SURFACE := Color("#111723")
const BG_WELL := Color("#0C111B")
const BG_ELEVATED := Color("#182132")
const BG_HOVER := Color("#1F2B40")
const BG_PRESSED := Color("#131B2B")
const BORDER := Color("#1E293B")
const BORDER_STRONG := Color("#2E3D56")

const TEXT_PRIMARY := Color("#EDF1F7")
const TEXT_SECONDARY := Color("#94A3B8")
const TEXT_MUTED := Color("#64748B")
const TEXT_DISABLED := Color("#55647B")

const ACCENT := Color("#38BDF8")
const ACCENT_HOVER := Color("#7DD3FC")
const ACCENT_PRESSED := Color("#0EA5E9")
const ACCENT_INK := Color("#07131D")
const ACCENT_SOFT := Color(0.2196, 0.7412, 0.9725, 0.13)
const ACCENT_SOFT_HOVER := Color(0.2196, 0.7412, 0.9725, 0.20)
const ACCENT_BORDER := Color(0.2196, 0.7412, 0.9725, 0.42)

const PRIVACY := Color("#A78BFA")
const PRIVACY_HOVER := Color("#C4B5FD")
const PRIVACY_PRESSED := Color("#8B5CF6")
const PRIVACY_TEXT := Color("#DDD6FE")
const PRIVACY_SOFT := Color(0.6549, 0.5451, 0.9804, 0.15)
const PRIVACY_SOFT_HOVER := Color(0.6549, 0.5451, 0.9804, 0.22)
const PRIVACY_BORDER := Color(0.6549, 0.5451, 0.9804, 0.48)

const DANGER := Color("#F87171")
const DANGER_TEXT := Color("#FCA5A5")
const DANGER_SOFT := Color(0.9725, 0.4431, 0.4431, 0.11)
const FOLDER_AMBER := Color("#FBBF24")

const WARN := Color("#FBBF24")
const WARN_HOVER := Color("#FCD34D")
const WARN_TEXT := Color("#FEF3C7")
const WARN_SOFT := Color(0.9843, 0.7490, 0.1412, 0.14)
const WARN_SOFT_HOVER := Color(0.9843, 0.7490, 0.1412, 0.22)
const WARN_BORDER := Color(0.9843, 0.7490, 0.1412, 0.48)

const SHORTCUTS := [
	["Ctrl+O", "打开"],
	["Space", "播放/暂停"],
	[", / .", "逐帧"],
	["S", "截图"],
	["F11", "全屏"],
]


static func flat(
	bg: Color,
	radius := 8,
	border := Color(0, 0, 0, 0),
	border_w := 0,
	ml := -1.0,
	mt := -1.0,
	mr := -1.0,
	mb := -1.0,
	shadow_size := 0,
	shadow_alpha := 0.45
) -> StyleBoxFlat:
	var box := StyleBoxFlat.new()
	box.bg_color = bg
	box.draw_center = bg.a > 0.0
	box.anti_aliasing = true
	box.anti_aliasing_size = 1.0
	box.corner_radius_top_left = radius
	box.corner_radius_top_right = radius
	box.corner_radius_bottom_left = radius
	box.corner_radius_bottom_right = radius
	if border_w > 0:
		box.border_width_left = border_w
		box.border_width_top = border_w
		box.border_width_right = border_w
		box.border_width_bottom = border_w
		box.border_color = border
	if ml >= 0.0:
		box.content_margin_left = ml
	if mt >= 0.0:
		box.content_margin_top = mt
	if mr >= 0.0:
		box.content_margin_right = mr
	if mb >= 0.0:
		box.content_margin_bottom = mb
	if shadow_size > 0:
		box.shadow_color = Color(0.0, 0.0, 0.0, shadow_alpha)
		box.shadow_size = shadow_size
		box.shadow_offset = Vector2(0, 4)
	return box


static func svg_icon(svg: String) -> Texture2D:
	return DPITexture.create_from_string(svg)


static func _svg_wrap(size_px: int, inner: String, stroke_width := "1.8") -> String:
	return (
		'<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24" '
		% [size_px, size_px]
		+ 'fill="none" stroke="#ffffff" stroke-width="%s" stroke-linecap="round" stroke-linejoin="round">%s</svg>'
		% [stroke_width, inner]
	)


static func _svg_filled(size_px: int, inner: String) -> String:
	return (
		'<svg xmlns="http://www.w3.org/2000/svg" width="%d" height="%d" viewBox="0 0 24 24" fill="#ffffff">%s</svg>'
		% [size_px, size_px, inner]
	)


static func _svg_switch(track: String, knob: String, knob_x: int, track_opacity := "1.0") -> String:
	return (
		'<svg xmlns="http://www.w3.org/2000/svg" width="24" height="14" viewBox="0 0 24 14" fill="none">'
		+ '<rect x="1" y="1" width="22" height="12" rx="6" fill="%s" fill-opacity="%s"/>' % [track, track_opacity]
		+ '<circle cx="%d" cy="7" r="4" fill="%s"/>' % [knob_x, knob]
		+ '</svg>'
	)


static func _svg_grabber(fill_hex: String, ring_hex: String, radius: int) -> String:
	return (
		'<svg xmlns="http://www.w3.org/2000/svg" width="16" height="16" viewBox="0 0 16 16" fill="none">'
		+ '<circle cx="8" cy="8" r="%d" fill="%s" stroke="%s" stroke-width="2"/>' % [radius, fill_hex, ring_hex]
		+ '</svg>'
	)


static func create_icons() -> Dictionary:
	return {
		"play": svg_icon(_svg_filled(14, '<path d="M7.5 5.25a1 1 0 0 1 1.52-.85l10.5 6.75a1 1 0 0 1 0 1.7l-10.5 6.75A1 1 0 0 1 7.5 18.75V5.25z"/>')),
		"pause": svg_icon(_svg_filled(14, '<rect x="6.5" y="5" width="4" height="14" rx="1.2"/><rect x="13.5" y="5" width="4" height="14" rx="1.2"/>')),
		"prev": svg_icon(_svg_filled(15, '<path d="M6 6h2v12H6zM18 6.5L9.5 12 18 17.5V6.5z"/>')),
		"next": svg_icon(_svg_filled(15, '<path d="M16 6h2v12h-2zM6 6.5L14.5 12 6 17.5V6.5z"/>')),
		"frame_back": svg_icon(_svg_wrap(15, '<path d="M6 6v12"/><path d="M12 7l-4.5 5L12 17"/><path d="M18 7l-4.5 5L18 17"/>')),
		"frame_forward": svg_icon(_svg_wrap(15, '<path d="M18 6v12"/><path d="M6 7l4.5 5L6 17"/><path d="M12 7l4.5 5L12 17"/>')),
		"camera": svg_icon(_svg_wrap(14, '<path d="M4 8.5A2.5 2.5 0 0 1 6.5 6h2l1.2-1.8A1.5 1.5 0 0 1 11 3.5h2a1.5 1.5 0 0 1 1.3.7L15.5 6h2A2.5 2.5 0 0 1 20 8.5v9A2.5 2.5 0 0 1 17.5 20h-11A2.5 2.5 0 0 1 4 17.5v-9z"/><circle cx="12" cy="12.5" r="3.2"/>')),
		"fullscreen": svg_icon(_svg_wrap(14, '<path d="M4 9V5.5A1.5 1.5 0 0 1 5.5 4H9"/><path d="M15 4h3.5A1.5 1.5 0 0 1 20 5.5V9"/><path d="M20 15v3.5a1.5 1.5 0 0 1-1.5 1.5H15"/><path d="M9 20H5.5A1.5 1.5 0 0 1 4 18.5V15"/>')),
		"fullscreen_exit": svg_icon(_svg_wrap(14, '<path d="M9 4v3.5A1.5 1.5 0 0 1 7.5 9H4"/><path d="M15 4v3.5A1.5 1.5 0 0 0 16.5 9H20"/><path d="M20 15h-3.5a1.5 1.5 0 0 0-1.5 1.5V20"/><path d="M4 15h3.5A1.5 1.5 0 0 1 9 16.5V20"/>')),
		"shield": svg_icon(_svg_wrap(14, '<path d="M12 3.2L5 6.2v5.3c0 4.4 3 8.4 7 9.5 4-1.1 7-5.1 7-9.5V6.2l-7-3z"/><path d="M9.5 12.2L11.2 14l3.5-3.8"/>')),
		"shield_lock": svg_icon(_svg_wrap(14, '<path d="M12 3.2L5 6.2v5.3c0 4.4 3 8.4 7 9.5 4-1.1 7-5.1 7-9.5V6.2l-7-3z"/><rect x="9.5" y="11" width="5" height="4" rx="1"/><path d="M10.5 11V9.7a1.5 1.5 0 0 1 3 0V11"/>')),
		"playlist": svg_icon(_svg_wrap(14, '<path d="M4 7h12"/><path d="M4 12h12"/><path d="M4 17h7"/><path d="M15.5 15l4.5 2.5-4.5 2.5V15z" fill="#ffffff" stroke="none"/>')),
		"folder": svg_icon(_svg_wrap(14, '<path d="M3.5 7.5A2 2 0 0 1 5.5 5.5h4l1.8 2h7.2a2 2 0 0 1 2 2v8a2 2 0 0 1-2 2h-13a2 2 0 0 1-2-2v-10z"/>')),
		"plus": svg_icon(_svg_wrap(13, '<path d="M12 5v14"/><path d="M5 12h14"/>', "2.0")),
		"trash": svg_icon(_svg_wrap(13, '<path d="M4.5 7h15"/><path d="M9.5 4.5h5"/><path d="M7.5 7l.8 11.5a1.5 1.5 0 0 0 1.5 1.4h4.4a1.5 1.5 0 0 0 1.5-1.4L16.5 7"/>')),
		"shuffle": svg_icon(_svg_wrap(13, '<path d="M16 4h4v4"/><path d="M4 18L20 4"/><path d="M20 16v4h-4"/><path d="M14.5 14.5L20 20"/><path d="M4 6l5.5 5.5"/>')),
		"repeat": svg_icon(_svg_wrap(13, '<path d="M17 3l3 3-3 3"/><path d="M4 11V9a3 3 0 0 1 3-3h13"/><path d="M7 21l-3-3 3-3"/><path d="M20 13v2a3 3 0 0 1-3 3H4"/>')),
		"chevron": svg_icon(_svg_wrap(12, '<path d="M7 10l5 5 5-5"/>', "2.0")),
		"back": svg_icon(_svg_wrap(14, '<path d="M19 12H5m6-6-6 6 6 6"/>')),
		"forward": svg_icon(_svg_wrap(14, '<path d="M5 12h14m-6-6 6 6-6 6"/>')),
		"desktop": svg_icon(_svg_wrap(14, '<rect x="3" y="4" width="18" height="13" rx="2"/><path d="M12 17v3m-4 0h8"/>')),
		"download": svg_icon(_svg_wrap(14, '<path d="M12 3v12m-5-5 5 5 5-5M4 16v4h16v-4"/>')),
		"more": svg_icon(_svg_filled(15, '<circle cx="5" cy="12" r="1.7"/><circle cx="12" cy="12" r="1.7"/><circle cx="19" cy="12" r="1.7"/>')),
		"up": svg_icon(_svg_wrap(13, '<path d="M12 19V5"/><path d="M6.5 10.5L12 5l5.5 5.5"/>', "1.9")),
		"warn": svg_icon(_svg_wrap(13, '<path d="M12 4L3.5 19h17L12 4z"/><path d="M12 10v4"/><circle cx="12" cy="16.5" r="0.9" fill="#ffffff" stroke="none"/>')),
		"film": svg_icon(_svg_wrap(14, '<rect x="3.5" y="5" width="17" height="14" rx="2"/><path d="M8 5v14"/><path d="M16 5v14"/><path d="M3.5 9.5H8"/><path d="M3.5 14.5H8"/><path d="M16 9.5h4.5"/><path d="M16 14.5h4.5"/>', "1.7")),
		"music": svg_icon(_svg_wrap(14, '<path d="M9 17.5V6l10-2v11.5"/><circle cx="6.5" cy="17.5" r="2.5"/><circle cx="16.5" cy="15.5" r="2.5"/>')),
		"close": svg_icon(_svg_wrap(14, '<path d="M6 6l12 12"/><path d="M18 6L6 18"/>')),
		"hwdec": svg_icon(_svg_wrap(14, '<rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4"/><path d="M15 2v4"/><path d="M9 18v4"/><path d="M15 18v4"/><path d="M2 9h4"/><path d="M2 15h4"/><path d="M18 9h4"/><path d="M18 15h4"/><path d="M13 8.5L10.5 12h3L11 15.5"/>', "1.7")),
		"swdec": svg_icon(_svg_wrap(14, '<rect x="6" y="6" width="12" height="12" rx="2"/><path d="M9 2v4"/><path d="M15 2v4"/><path d="M9 18v4"/><path d="M15 18v4"/><path d="M2 9h4"/><path d="M2 15h4"/><path d="M18 9h4"/><path d="M18 15h4"/><rect x="10" y="10" width="4" height="4" rx="0.6"/>', "1.7")),
		"enhance": svg_icon(_svg_wrap(14, '<path d="M12 3l1.9 5.1L19 10l-5.1 1.9L12 17l-1.9-5.1L5 10l5.1-1.9L12 3z"/><path d="M18.5 3.5v3"/><path d="M17 5h3"/><path d="M5.5 17v3"/><path d="M4 18.5h3"/>', "1.7")),
		"subtitle": svg_icon(_svg_wrap(14, '<rect x="3" y="5" width="18" height="14" rx="2.2"/><path d="M7 11.5h4"/><path d="M13 11.5h4"/><path d="M7 15h6"/><path d="M15 15h2"/>', "1.7")),
		"speed": svg_icon(_svg_wrap(14, '<path d="M4.2 15.8A8.5 8.5 0 1 1 19.8 15.8"/><path d="M12 13l4.2-4.2"/><circle cx="12" cy="13" r="1.4" fill="#ffffff" stroke="none"/>', "1.7")),
		"record": svg_icon('<svg xmlns="http://www.w3.org/2000/svg" width="14" height="14" viewBox="0 0 24 24" fill="none"><circle cx="12" cy="12" r="8.5" stroke="#F87171" stroke-width="1.9"/><circle cx="12" cy="12" r="4.5" fill="#EF4444"/></svg>'),
		"record_disabled": svg_icon('<svg xmlns="http://www.w3.org/2000/svg" width="14" height="14" viewBox="0 0 24 24" fill="none"><circle cx="12" cy="12" r="8.5" stroke="#64748B" stroke-width="1.9"/><circle cx="12" cy="12" r="4.5" fill="#64748B"/></svg>'),
		"toolbox": svg_icon(_svg_wrap(14, '<path d="M14.7 6.3a1 1 0 0 0 0 1.4l1.6 1.6a1 1 0 0 0 1.4 0l3.77-3.77a6 6 0 0 1-7.94 7.94l-6.91 6.91a2.12 2.12 0 0 1-3-3l6.91-6.91a6 6 0 0 1 7.94-7.94l-3.76 3.76z"/>', "1.8")),
		"mic": svg_icon(_svg_wrap(14, '<path d="M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3z"/><path d="M19 11v1a7 7 0 0 1-14 0v-1"/><path d="M12 19v3"/>', "1.8")),
		"mic_off": svg_icon('<svg xmlns="http://www.w3.org/2000/svg" width="14" height="14" viewBox="0 0 24 24" fill="none" stroke="#F87171" stroke-width="1.8" stroke-linecap="round" stroke-linejoin="round"><path d="M12 3a3 3 0 0 0-3 3v6a3 3 0 0 0 6 0V6a3 3 0 0 0-3-3z"/><path d="M19 11v1a7 7 0 0 1-14 0v-1"/><path d="M12 19v3"/><path d="M4 4l16 16"/></svg>'),
		"github": svg_icon(_svg_filled(13, '<path d="M12 2C6.48 2 2 6.58 2 12.26c0 4.53 2.87 8.37 6.84 9.73.5.09.68-.22.68-.49 0-.24-.01-.88-.01-1.72-2.78.62-3.37-1.37-3.37-1.37-.45-1.18-1.11-1.49-1.11-1.49-.91-.64.07-.63.07-.63 1 .07 1.53 1.06 1.53 1.06.89 1.57 2.34 1.12 2.91.85.09-.66.35-1.12.63-1.38-2.22-.26-4.56-1.14-4.56-5.07 0-1.12.39-2.03 1.03-2.75-.1-.26-.45-1.3.1-2.71 0 0 .84-.28 2.75 1.05A9.36 9.36 0 0 1 12 6.84c.85 0 1.71.12 2.51.35 1.91-1.33 2.75-1.05 2.75-1.05.55 1.41.2 2.45.1 2.71.64.72 1.03 1.63 1.03 2.75 0 3.94-2.34 4.81-4.57 5.06.36.32.68.94.68 1.9 0 1.37-.01 2.48-.01 2.82 0 .27.18.59.69.49A10.22 10.22 0 0 0 22 12.26C22 6.58 17.52 2 12 2z"/>')),
		"emblem_ice": svg_icon(
			'<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" viewBox="0 0 64 64" fill="none">'
			+ '<rect x="2" y="2" width="60" height="60" rx="14" fill="#0B0F17" stroke="#253349" stroke-width="2.5"/>'
			+ '<path d="M23.5 18.5L47.5 32L23.5 45.5V18.5Z" fill="#38BDF8"/>'
			+ '</svg>'
		),
		"emblem_privacy": svg_icon(
			'<svg xmlns="http://www.w3.org/2000/svg" width="44" height="44" viewBox="0 0 64 64" fill="none">'
			+ '<rect x="2" y="2" width="60" height="60" rx="14" fill="#0B0F17" stroke="#4C3A7A" stroke-width="2.5"/>'
			+ '<path d="M32 16L20 21v9.2c0 7.7 5.1 14.7 12 16.8 6.9-2.1 12-9.1 12-16.8V21L32 16z" stroke="#A78BFA" stroke-width="2.8" stroke-linecap="round" stroke-linejoin="round"/>'
			+ '<rect x="27" y="29" width="10" height="8" rx="2" stroke="#DDD6FE" stroke-width="2.4"/>'
			+ '<path d="M29 29v-2.4a3 3 0 0 1 6 0V29" stroke="#DDD6FE" stroke-width="2.4" stroke-linecap="round"/>'
			+ '</svg>'
		),
		"toggle_on": svg_icon(_svg_switch("#38BDF8", "#07131D", 17, "0.95")),
		"toggle_on_privacy": svg_icon(_svg_switch("#A78BFA", "#F5F3FF", 17, "0.48")),
		"toggle_off": svg_icon(_svg_switch("#233046", "#64748B", 7, "1.0")),
		"toggle_disabled": svg_icon(_svg_switch("#182132", "#475569", 7, "0.6")),
		"grabber_ice": svg_icon(_svg_grabber("#38BDF8", "#0B0F17", 5)),
		"grabber_ice_hl": svg_icon(_svg_grabber("#7DD3FC", "#0B0F17", 6)),
		"grabber_privacy": svg_icon(_svg_grabber("#A78BFA", "#0B0F17", 5)),
		"grabber_privacy_hl": svg_icon(_svg_grabber("#C4B5FD", "#0B0F17", 6)),
		"grabber_disabled": svg_icon(
			'<svg xmlns="http://www.w3.org/2000/svg" width="10" height="10" viewBox="0 0 10 10" fill="none">'
			+ '<circle cx="5" cy="5" r="3" fill="#334155" fill-opacity="0"/>'
			+ '</svg>'
		),
	}


static func populate_shortcut_hints(container: HBoxContainer) -> void:
	for child in container.get_children():
		child.queue_free()
	for entry in SHORTCUTS:
		var pair := HBoxContainer.new()
		pair.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pair.add_theme_constant_override("separation", 5)

		var kbd := Label.new()
		kbd.text = entry[0]
		kbd.theme_type_variation = &"Keycap"
		kbd.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pair.add_child(kbd)

		var desc := Label.new()
		desc.text = entry[1]
		desc.theme_type_variation = &"MutedHint"
		desc.mouse_filter = Control.MOUSE_FILTER_IGNORE
		pair.add_child(desc)

		container.add_child(pair)


static func build_theme(icons: Dictionary) -> Theme:
	var theme := Theme.new()
	var sys_font := SystemFont.new()
	sys_font.font_names = PackedStringArray(["Microsoft YaHei UI", "Segoe UI", "Noto Sans CJK SC", "WenQuanYi Zen Hei", "sans-serif"])
	theme.default_font = sys_font
	theme.default_font_size = 13

	var mono_font := FontVariation.new()
	mono_font.base_font = sys_font
	var text_server := TextServerManager.get_primary_interface()
	if text_server != null:
		var features := {}
		features[text_server.name_to_tag("tnum")] = 1
		mono_font.opentype_features = features

	var empty_icon := ImageTexture.new()
	var empty_focus := flat(Color(0, 0, 0, 0), 8, ACCENT_BORDER, 1)

	# Base Label & PanelContainer
	theme.set_color("font_color", "Label", TEXT_PRIMARY)
	theme.set_stylebox("panel", "PanelContainer", flat(BG_SURFACE, 12, BORDER, 1))

	# Label Variations
	theme.set_type_variation(&"StatusTitle", &"Label")
	theme.set_font_size("font_size", "StatusTitle", 17)
	theme.set_color("font_color", "StatusTitle", TEXT_PRIMARY)

	theme.set_type_variation(&"StatusSubtitle", &"Label")
	theme.set_font_size("font_size", "StatusSubtitle", 12)
	theme.set_color("font_color", "StatusSubtitle", TEXT_MUTED)

	theme.set_type_variation(&"MutedHint", &"Label")
	theme.set_font_size("font_size", "MutedHint", 11)
	theme.set_color("font_color", "MutedHint", TEXT_MUTED)

	theme.set_type_variation(&"SectionTitle", &"Label")
	theme.set_font_size("font_size", "SectionTitle", 14)
	theme.set_color("font_color", "SectionTitle", TEXT_PRIMARY)

	theme.set_type_variation(&"CountBadge", &"Label")
	theme.set_stylebox("normal", "CountBadge", flat(BG_ELEVATED, 999, BORDER_STRONG, 1, 8.0, 2.0, 8.0, 2.0))
	theme.set_font_size("font_size", "CountBadge", 11)
	theme.set_color("font_color", "CountBadge", TEXT_SECONDARY)

	theme.set_type_variation(&"Keycap", &"Label")
	theme.set_stylebox("normal", "Keycap", flat(BG_SURFACE, 5, BORDER_STRONG, 1, 7.0, 2.0, 7.0, 2.0))
	theme.set_font_size("font_size", "Keycap", 11)
	theme.set_color("font_color", "Keycap", TEXT_PRIMARY)

	theme.set_type_variation(&"NoticePill", &"Label")
	theme.set_stylebox("normal", "NoticePill", flat(Color(0.0667, 0.0902, 0.1373, 0.93), 999, ACCENT_BORDER, 1, 14.0, 6.0, 14.0, 6.0, 10, 0.55))
	theme.set_font_size("font_size", "NoticePill", 12)
	theme.set_color("font_color", "NoticePill", TEXT_PRIMARY)

	theme.set_type_variation(&"NoticePillWarning", &"Label")
	theme.set_stylebox("normal", "NoticePillWarning", flat(Color(0.11, 0.09, 0.05, 0.94), 999, WARN_BORDER, 1, 14.0, 6.0, 14.0, 6.0, 10, 0.55))
	theme.set_font_size("font_size", "NoticePillWarning", 12)
	theme.set_color("font_color", "NoticePillWarning", WARN_TEXT)

	theme.set_type_variation(&"SubtitlePill", &"Label")
	theme.set_stylebox("normal", "SubtitlePill", flat(Color(0.03, 0.05, 0.08, 0.80), 8, Color(1.0, 1.0, 1.0, 0.12), 1, 16.0, 7.0, 16.0, 7.0, 8, 0.55))
	theme.set_font_size("font_size", "SubtitlePill", 17)
	theme.set_color("font_color", "SubtitlePill", Color("#F8FAFC"))
	theme.set_color("font_outline_color", "SubtitlePill", Color(0.0, 0.0, 0.0, 0.85))
	theme.set_constant("outline_size", "SubtitlePill", 3)

	theme.set_type_variation(&"PrivacyBadge", &"Label")
	theme.set_stylebox("normal", "PrivacyBadge", flat(Color(0.078, 0.067, 0.133, 0.90), 999, PRIVACY_BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_font_size("font_size", "PrivacyBadge", 12)
	theme.set_color("font_color", "PrivacyBadge", PRIVACY_TEXT)

	theme.set_type_variation(&"Timecode", &"Label")
	theme.set_font("font", "Timecode", mono_font)
	theme.set_font_size("font_size", "Timecode", 12)
	theme.set_color("font_color", "Timecode", TEXT_SECONDARY)

	# PanelContainer Variations
	theme.set_type_variation(&"VideoViewport", &"PanelContainer")
	theme.set_stylebox("panel", "VideoViewport", flat(BG_STAGE, 0))

	theme.set_type_variation(&"VideoViewportPrivate", &"PanelContainer")
	theme.set_stylebox("panel", "VideoViewportPrivate", flat(BG_STAGE, 0))

	theme.set_type_variation(&"ControlDeck", &"PanelContainer")
	theme.set_stylebox("panel", "ControlDeck", flat(Color(0, 0, 0, 0), 0, Color(0, 0, 0, 0), 0, 0.0, 2.0, 0.0, 0.0))

	theme.set_type_variation(&"QueueCard", &"PanelContainer")
	theme.set_stylebox("panel", "QueueCard", flat(BG_SURFACE, 12, BORDER, 1, 12.0, 12.0, 12.0, 12.0))

	theme.set_type_variation(&"IdleDropFrame", &"PanelContainer")
	theme.set_stylebox("panel", "IdleDropFrame", flat(Color(0, 0, 0, 0), 0))

	theme.set_type_variation(&"EmblemCard", &"PanelContainer")
	theme.set_stylebox("panel", "EmblemCard", flat(BG_SURFACE, 18, BORDER_STRONG, 1, 12.0, 12.0, 12.0, 12.0, 10, 0.50))

	# Base Button
	theme.set_stylebox("normal", "Button", flat(BG_ELEVATED, 8, BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("hover", "Button", flat(BG_HOVER, 8, BORDER_STRONG, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("pressed", "Button", flat(BG_PRESSED, 8, BORDER_STRONG, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("hover_pressed", "Button", flat(BG_HOVER, 8, BORDER_STRONG, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("disabled", "Button", flat(Color(0.0667, 0.0902, 0.1373, 0.75), 8, BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("focus", "Button", empty_focus)
	theme.set_constant("h_separation", "Button", 6)
	theme.set_constant("outline_size", "Button", 0)
	theme.set_color("font_color", "Button", TEXT_PRIMARY)
	theme.set_color("font_hover_color", "Button", TEXT_PRIMARY)
	theme.set_color("font_pressed_color", "Button", TEXT_PRIMARY)
	theme.set_color("font_hover_pressed_color", "Button", TEXT_PRIMARY)
	theme.set_color("font_focus_color", "Button", TEXT_PRIMARY)
	theme.set_color("font_disabled_color", "Button", TEXT_DISABLED)
	theme.set_color("icon_normal_color", "Button", TEXT_SECONDARY)
	theme.set_color("icon_hover_color", "Button", TEXT_PRIMARY)
	theme.set_color("icon_pressed_color", "Button", TEXT_PRIMARY)
	theme.set_color("icon_hover_pressed_color", "Button", TEXT_PRIMARY)
	theme.set_color("icon_focus_color", "Button", TEXT_PRIMARY)
	theme.set_color("icon_disabled_color", "Button", Color(0.58, 0.64, 0.72, 0.32))

	# Button Variations
	theme.set_type_variation(&"PrimaryButton", &"Button")
	theme.set_stylebox("normal", "PrimaryButton", flat(ACCENT, 8, Color(0, 0, 0, 0), 0, 15.0, 6.0, 15.0, 6.0))
	theme.set_stylebox("hover", "PrimaryButton", flat(ACCENT_HOVER, 8, Color(0, 0, 0, 0), 0, 15.0, 6.0, 15.0, 6.0))
	theme.set_stylebox("pressed", "PrimaryButton", flat(ACCENT_PRESSED, 8, Color(0, 0, 0, 0), 0, 15.0, 6.0, 15.0, 6.0))
	theme.set_stylebox("disabled", "PrimaryButton", flat(BG_ELEVATED, 8, BORDER, 1, 15.0, 6.0, 15.0, 6.0))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color", "icon_normal_color", "icon_hover_color", "icon_pressed_color", "icon_focus_color"]:
		theme.set_color(k, "PrimaryButton", ACCENT_INK)
	theme.set_color("font_disabled_color", "PrimaryButton", TEXT_MUTED)
	theme.set_color("icon_disabled_color", "PrimaryButton", Color(0.39, 0.45, 0.55, 0.75))

	theme.set_type_variation(&"GhostIconButton", &"Button")
	theme.set_stylebox("normal", "GhostIconButton", flat(Color(0, 0, 0, 0), 8, Color(0, 0, 0, 0), 0, 6.0, 6.0, 6.0, 6.0))
	theme.set_stylebox("hover", "GhostIconButton", flat(BG_ELEVATED, 8, BORDER, 1, 6.0, 6.0, 6.0, 6.0))
	theme.set_stylebox("pressed", "GhostIconButton", flat(BG_PRESSED, 8, BORDER_STRONG, 1, 6.0, 6.0, 6.0, 6.0))
	theme.set_stylebox("disabled", "GhostIconButton", flat(Color(0, 0, 0, 0), 8, Color(0, 0, 0, 0), 0, 6.0, 6.0, 6.0, 6.0))
	theme.set_color("icon_normal_color", "GhostIconButton", Color("#CBD5E1"))
	theme.set_color("icon_hover_color", "GhostIconButton", TEXT_PRIMARY)
	theme.set_color("icon_disabled_color", "GhostIconButton", Color(0.39, 0.45, 0.55, 0.34))

	theme.set_type_variation(&"SubtleIconButton", &"Button")
	theme.set_stylebox("normal", "SubtleIconButton", flat(BG_ELEVATED, 8, BORDER, 1, 6.0, 6.0, 6.0, 6.0))
	theme.set_stylebox("hover", "SubtleIconButton", flat(BG_HOVER, 8, BORDER_STRONG, 1, 6.0, 6.0, 6.0, 6.0))
	theme.set_stylebox("pressed", "SubtleIconButton", flat(BG_PRESSED, 8, BORDER_STRONG, 1, 6.0, 6.0, 6.0, 6.0))
	theme.set_stylebox("disabled", "SubtleIconButton", flat(Color(0.0667, 0.0902, 0.1373, 0.65), 8, BORDER, 1, 6.0, 6.0, 6.0, 6.0))
	theme.set_color("icon_normal_color", "SubtleIconButton", Color("#CBD5E1"))
	theme.set_color("icon_hover_color", "SubtleIconButton", TEXT_PRIMARY)
	theme.set_color("icon_disabled_color", "SubtleIconButton", Color(0.39, 0.45, 0.55, 0.34))

	theme.set_type_variation(&"SubtleButton", &"Button")
	theme.set_stylebox("normal", "SubtleButton", flat(Color("#131A28"), 7, BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("hover", "SubtleButton", flat(BG_HOVER, 7, BORDER_STRONG, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_color("font_color", "SubtleButton", TEXT_SECONDARY)
	theme.set_color("font_hover_color", "SubtleButton", TEXT_PRIMARY)

	theme.set_type_variation(&"RepoLinkButton", &"Button")
	theme.set_font_size("font_size", "RepoLinkButton", 12)
	theme.set_constant("h_separation", "RepoLinkButton", 6)
	theme.set_stylebox("normal", "RepoLinkButton", flat(Color(0, 0, 0, 0), 6, Color(0, 0, 0, 0), 0, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("hover", "RepoLinkButton", flat(Color(0.2196, 0.7412, 0.9725, 0.10), 6, Color(0.2196, 0.7412, 0.9725, 0.25), 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("pressed", "RepoLinkButton", flat(ACCENT_SOFT_HOVER, 6, ACCENT_BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("focus", "RepoLinkButton", flat(Color(0, 0, 0, 0), 6))
	theme.set_color("font_color", "RepoLinkButton", TEXT_MUTED)
	theme.set_color("font_hover_color", "RepoLinkButton", ACCENT_HOVER)
	theme.set_color("font_pressed_color", "RepoLinkButton", ACCENT)
	theme.set_color("icon_normal_color", "RepoLinkButton", TEXT_MUTED)
	theme.set_color("icon_hover_color", "RepoLinkButton", ACCENT_HOVER)
	theme.set_color("icon_pressed_color", "RepoLinkButton", ACCENT)

	theme.set_type_variation(&"TogglePillButton", &"Button")
	theme.set_stylebox("normal", "TogglePillButton", flat(BG_ELEVATED, 8, BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("pressed", "TogglePillButton", flat(ACCENT_SOFT, 8, ACCENT_BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("hover_pressed", "TogglePillButton", flat(ACCENT_SOFT_HOVER, 8, ACCENT_BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_color("font_pressed_color", "TogglePillButton", ACCENT)
	theme.set_color("font_hover_pressed_color", "TogglePillButton", ACCENT_HOVER)
	theme.set_color("icon_pressed_color", "TogglePillButton", ACCENT)
	theme.set_color("icon_hover_pressed_color", "TogglePillButton", ACCENT_HOVER)

	theme.set_type_variation(&"WarningPillButton", &"Button")
	theme.set_stylebox("normal", "WarningPillButton", flat(WARN_SOFT, 8, WARN_BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("pressed", "WarningPillButton", flat(WARN_SOFT, 8, WARN_BORDER, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("hover", "WarningPillButton", flat(WARN_SOFT_HOVER, 8, WARN, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("hover_pressed", "WarningPillButton", flat(WARN_SOFT_HOVER, 8, WARN, 1, 11.0, 5.0, 11.0, 5.0))
	theme.set_stylebox("focus", "WarningPillButton", flat(Color(0, 0, 0, 0), 8, WARN_BORDER, 1))
	for k in ["font_color", "font_pressed_color", "font_focus_color", "icon_normal_color", "icon_pressed_color", "icon_focus_color"]:
		theme.set_color(k, "WarningPillButton", WARN)
	for k in ["font_hover_color", "font_hover_pressed_color", "icon_hover_color", "icon_hover_pressed_color"]:
		theme.set_color(k, "WarningPillButton", WARN_HOVER)

	theme.set_type_variation(&"OpenButton", &"Button")
	theme.set_stylebox("normal", "OpenButton", flat(BG_ELEVATED, 8, BORDER_STRONG, 1, 13.0, 6.0, 13.0, 6.0))
	theme.set_stylebox("hover", "OpenButton", flat(BG_HOVER, 8, ACCENT_BORDER, 1, 13.0, 6.0, 13.0, 6.0))
	theme.set_color("icon_normal_color", "OpenButton", Color("#CBD5E1"))

	theme.set_type_variation(&"OpenButtonIdle", &"Button")
	theme.set_stylebox("normal", "OpenButtonIdle", flat(ACCENT_SOFT, 8, ACCENT_BORDER, 1, 13.0, 6.0, 13.0, 6.0))
	theme.set_stylebox("hover", "OpenButtonIdle", flat(ACCENT_SOFT_HOVER, 8, ACCENT, 1, 13.0, 6.0, 13.0, 6.0))
	theme.set_color("icon_normal_color", "OpenButtonIdle", ACCENT)
	theme.set_color("icon_hover_color", "OpenButtonIdle", ACCENT_HOVER)

	theme.set_type_variation(&"OpenButtonPrivate", &"Button")
	theme.set_stylebox("normal", "OpenButtonPrivate", flat(PRIVACY_SOFT, 8, PRIVACY_BORDER, 1, 13.0, 6.0, 13.0, 6.0))
	theme.set_stylebox("hover", "OpenButtonPrivate", flat(PRIVACY_SOFT_HOVER, 8, PRIVACY, 1, 13.0, 6.0, 13.0, 6.0))
	theme.set_color("icon_normal_color", "OpenButtonPrivate", PRIVACY_TEXT)
	theme.set_color("icon_hover_color", "OpenButtonPrivate", PRIVACY_TEXT)

	theme.set_type_variation(&"PrivacyPrimaryButton", &"Button")
	theme.set_stylebox("normal", "PrivacyPrimaryButton", flat(PRIVACY, 7, Color(0, 0, 0, 0), 0, 16.0, 6.0, 16.0, 6.0))
	theme.set_stylebox("hover", "PrivacyPrimaryButton", flat(PRIVACY_HOVER, 7, Color(0, 0, 0, 0), 0, 16.0, 6.0, 16.0, 6.0))
	theme.set_stylebox("pressed", "PrivacyPrimaryButton", flat(PRIVACY_PRESSED, 7, Color(0, 0, 0, 0), 0, 16.0, 6.0, 16.0, 6.0))
	for k in ["font_color", "font_hover_color", "font_pressed_color", "font_focus_color"]:
		theme.set_color(k, "PrivacyPrimaryButton", ACCENT_INK)

	# CheckButton (Shuffle default + PrivacySwitch variation)
	theme.set_stylebox("normal", "CheckButton", flat(BG_WELL, 7, BORDER, 1, 9.0, 4.0, 9.0, 4.0))
	theme.set_stylebox("hover", "CheckButton", flat(BG_ELEVATED, 7, BORDER_STRONG, 1, 9.0, 4.0, 9.0, 4.0))
	theme.set_stylebox("pressed", "CheckButton", flat(ACCENT_SOFT, 7, ACCENT_BORDER, 1, 9.0, 4.0, 9.0, 4.0))
	theme.set_stylebox("hover_pressed", "CheckButton", flat(ACCENT_SOFT_HOVER, 7, ACCENT_BORDER, 1, 9.0, 4.0, 9.0, 4.0))
	theme.set_stylebox("disabled", "CheckButton", flat(Color(0.047, 0.067, 0.106, 0.60), 7, BORDER, 1, 9.0, 4.0, 9.0, 4.0))
	theme.set_stylebox("focus", "CheckButton", empty_focus)
	theme.set_constant("h_separation", "CheckButton", 6)
	theme.set_constant("check_v_offset", "CheckButton", 0)
	theme.set_color("font_color", "CheckButton", TEXT_SECONDARY)
	theme.set_color("font_hover_color", "CheckButton", TEXT_PRIMARY)
	theme.set_color("font_pressed_color", "CheckButton", ACCENT)
	theme.set_color("font_hover_pressed_color", "CheckButton", ACCENT_HOVER)
	theme.set_color("font_disabled_color", "CheckButton", TEXT_DISABLED)
	theme.set_color("icon_normal_color", "CheckButton", TEXT_SECONDARY)
	theme.set_color("icon_hover_color", "CheckButton", TEXT_PRIMARY)
	theme.set_color("icon_pressed_color", "CheckButton", ACCENT)
	theme.set_color("icon_hover_pressed_color", "CheckButton", ACCENT_HOVER)
	theme.set_color("button_checked_color", "CheckButton", Color(1, 1, 1))
	theme.set_color("button_unchecked_color", "CheckButton", Color(1, 1, 1))
	for k in ["checked", "checked_mirrored"]:
		theme.set_icon(k, "CheckButton", icons["toggle_on"])
	for k in ["unchecked", "unchecked_mirrored"]:
		theme.set_icon(k, "CheckButton", icons["toggle_off"])
	for k in ["checked_disabled", "unchecked_disabled", "checked_disabled_mirrored", "unchecked_disabled_mirrored"]:
		theme.set_icon(k, "CheckButton", icons["toggle_disabled"])

	theme.set_type_variation(&"PrivacySwitch", &"CheckButton")
	var focus_priv := flat(Color(0, 0, 0, 0), 999, PRIVACY_BORDER, 1)
	theme.set_stylebox("normal", "PrivacySwitch", flat(BG_WELL, 999, BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("hover", "PrivacySwitch", flat(BG_ELEVATED, 999, BORDER_STRONG, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("pressed", "PrivacySwitch", flat(PRIVACY_SOFT, 999, PRIVACY_BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("hover_pressed", "PrivacySwitch", flat(PRIVACY_SOFT_HOVER, 999, PRIVACY, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("disabled", "PrivacySwitch", flat(Color(0.047, 0.067, 0.106, 0.60), 999, BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("focus", "PrivacySwitch", focus_priv)
	theme.set_constant("h_separation", "PrivacySwitch", 7)
	theme.set_color("font_pressed_color", "PrivacySwitch", PRIVACY_TEXT)
	theme.set_color("font_hover_pressed_color", "PrivacySwitch", PRIVACY_TEXT)
	theme.set_color("icon_normal_color", "PrivacySwitch", TEXT_MUTED)
	theme.set_color("icon_pressed_color", "PrivacySwitch", PRIVACY)
	theme.set_color("icon_hover_pressed_color", "PrivacySwitch", PRIVACY_HOVER)
	for k in ["checked", "checked_mirrored"]:
		theme.set_icon(k, "PrivacySwitch", icons["toggle_on_privacy"])

	# OptionButton & PopupMenu
	theme.set_stylebox("normal", "OptionButton", flat(BG_WELL, 7, BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("hover", "OptionButton", flat(BG_ELEVATED, 7, BORDER_STRONG, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("pressed", "OptionButton", flat(BG_PRESSED, 7, BORDER_STRONG, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("disabled", "OptionButton", flat(Color(0.047, 0.067, 0.106, 0.60), 7, BORDER, 1, 10.0, 4.0, 10.0, 4.0))
	theme.set_stylebox("focus", "OptionButton", empty_focus)
	theme.set_icon("arrow", "OptionButton", icons["chevron"])
	theme.set_constant("arrow_margin", "OptionButton", 8)
	theme.set_constant("h_separation", "OptionButton", 6)
	theme.set_color("font_color", "OptionButton", Color("#CBD5E1"))
	theme.set_color("font_hover_color", "OptionButton", TEXT_PRIMARY)
	theme.set_color("font_pressed_color", "OptionButton", TEXT_PRIMARY)
	theme.set_color("font_disabled_color", "OptionButton", TEXT_DISABLED)

	var sep_h := StyleBoxLine.new()
	sep_h.color = BORDER
	sep_h.thickness = 1
	var sep_v := StyleBoxLine.new()
	sep_v.vertical = true
	sep_v.color = BORDER
	sep_v.thickness = 1
	theme.set_stylebox("separator", "HSeparator", sep_h)
	theme.set_stylebox("separator", "VSeparator", sep_v)
	theme.set_constant("separation", "HSeparator", 1)
	theme.set_constant("separation", "VSeparator", 1)

	theme.set_stylebox("panel", "PopupPanel", flat(BG_SURFACE, 10, BORDER_STRONG, 1, 8.0, 8.0, 8.0, 8.0, 12, 0.55))
	theme.set_stylebox("panel", "PopupMenu", flat(BG_SURFACE, 8, BORDER_STRONG, 1, 5.0, 5.0, 5.0, 5.0, 12, 0.55))
	theme.set_stylebox("hover", "PopupMenu", flat(ACCENT_SOFT, 5, ACCENT_BORDER, 1))
	theme.set_stylebox("separator", "PopupMenu", sep_h)
	theme.set_color("font_color", "PopupMenu", TEXT_PRIMARY)
	theme.set_color("font_hover_color", "PopupMenu", TEXT_PRIMARY)
	theme.set_color("font_disabled_color", "PopupMenu", TEXT_DISABLED)
	theme.set_constant("v_separation", "PopupMenu", 6)
	theme.set_constant("h_separation", "PopupMenu", 6)

	# HSlider (Default Ice Blue + PrivacySlider)
	theme.set_stylebox("slider", "HSlider", flat(BORDER, 999, Color(0, 0, 0, 0), 0, 0.0, 2.0, 0.0, 2.0))
	theme.set_stylebox("grabber_area", "HSlider", flat(ACCENT, 999, Color(0, 0, 0, 0), 0, 0.0, 2.0, 0.0, 2.0))
	theme.set_stylebox("grabber_area_highlight", "HSlider", flat(ACCENT_HOVER, 999, Color(0, 0, 0, 0), 0, 0.0, 2.0, 0.0, 2.0))
	theme.set_icon("grabber", "HSlider", icons["grabber_ice"])
	theme.set_icon("grabber_highlight", "HSlider", icons["grabber_ice_hl"])
	theme.set_icon("grabber_disabled", "HSlider", icons["grabber_disabled"])
	theme.set_icon("tick", "HSlider", empty_icon)

	theme.set_type_variation(&"PrivacySlider", &"HSlider")
	theme.set_stylebox("grabber_area", "PrivacySlider", flat(PRIVACY, 999, Color(0, 0, 0, 0), 0, 0.0, 2.0, 0.0, 2.0))
	theme.set_stylebox("grabber_area_highlight", "PrivacySlider", flat(PRIVACY_HOVER, 999, Color(0, 0, 0, 0), 0, 0.0, 2.0, 0.0, 2.0))
	theme.set_icon("grabber", "PrivacySlider", icons["grabber_privacy"])
	theme.set_icon("grabber_highlight", "PrivacySlider", icons["grabber_privacy_hl"])

	# ItemList (QueueList + PrivateItemList)
	theme.set_stylebox("panel", "ItemList", flat(BG_WELL, 8, BORDER, 1, 5.0, 5.0, 5.0, 5.0))
	theme.set_stylebox("focus", "ItemList", empty_focus)
	theme.set_stylebox("hovered", "ItemList", flat(BG_ELEVATED, 6, Color(0, 0, 0, 0), 0, 8.0, 6.0, 8.0, 6.0))
	var item_sel := flat(ACCENT_SOFT, 6, ACCENT_BORDER, 1, 8.0, 6.0, 8.0, 6.0)
	var item_sel_hover := flat(ACCENT_SOFT_HOVER, 6, ACCENT_BORDER, 1, 8.0, 6.0, 8.0, 6.0)
	theme.set_stylebox("selected", "ItemList", item_sel)
	theme.set_stylebox("selected_focus", "ItemList", item_sel)
	theme.set_stylebox("hovered_selected", "ItemList", item_sel_hover)
	theme.set_stylebox("hovered_selected_focus", "ItemList", item_sel_hover)
	theme.set_stylebox("cursor", "ItemList", flat(Color(0, 0, 0, 0), 6, ACCENT_BORDER, 1))
	theme.set_stylebox("cursor_unfocused", "ItemList", flat(Color(0, 0, 0, 0), 6, BORDER_STRONG, 1))
	theme.set_constant("v_separation", "ItemList", 6)
	theme.set_constant("h_separation", "ItemList", 6)
	theme.set_constant("icon_margin", "ItemList", 7)
	theme.set_color("font_color", "ItemList", Color("#C7D2E2"))
	theme.set_color("font_hovered_color", "ItemList", TEXT_PRIMARY)
	theme.set_color("font_selected_color", "ItemList", TEXT_PRIMARY)
	theme.set_color("font_hovered_selected_color", "ItemList", TEXT_PRIMARY)
	theme.set_color("font_disabled_color", "ItemList", TEXT_DISABLED)
	theme.set_color("guide_color", "ItemList", Color(0, 0, 0, 0))

	theme.set_type_variation(&"PrivateItemList", &"ItemList")
	var priv_sel := flat(PRIVACY_SOFT, 6, PRIVACY_BORDER, 1, 8.0, 6.0, 8.0, 6.0)
	var priv_sel_hover := flat(PRIVACY_SOFT_HOVER, 6, PRIVACY_BORDER, 1, 8.0, 6.0, 8.0, 6.0)
	theme.set_stylebox("selected", "PrivateItemList", priv_sel)
	theme.set_stylebox("selected_focus", "PrivateItemList", priv_sel)
	theme.set_stylebox("hovered_selected", "PrivateItemList", priv_sel_hover)
	theme.set_stylebox("hovered_selected_focus", "PrivateItemList", priv_sel_hover)
	theme.set_color("font_selected_color", "PrivateItemList", Color("#F5F3FF"))
	theme.set_color("font_hovered_selected_color", "PrivateItemList", Color("#F5F3FF"))

	# LineEdit
	theme.set_stylebox("normal", "LineEdit", flat(BG_WINDOW, 7, BORDER_STRONG, 1, 10.0, 5.0, 10.0, 5.0))
	theme.set_stylebox("focus", "LineEdit", flat(BG_WINDOW, 7, ACCENT, 1, 10.0, 5.0, 10.0, 5.0))
	theme.set_stylebox("read_only", "LineEdit", flat(BG_WELL, 7, BORDER, 1, 10.0, 5.0, 10.0, 5.0))
	theme.set_color("font_color", "LineEdit", TEXT_PRIMARY)
	theme.set_color("font_placeholder_color", "LineEdit", TEXT_MUTED)
	theme.set_color("caret_color", "LineEdit", ACCENT)
	theme.set_color("selection_color", "LineEdit", ACCENT_SOFT)

	theme.set_type_variation(&"PrivateLineEdit", &"LineEdit")
	theme.set_stylebox("focus", "PrivateLineEdit", flat(BG_WINDOW, 7, PRIVACY_BORDER, 1, 10.0, 5.0, 10.0, 5.0))
	theme.set_color("caret_color", "PrivateLineEdit", PRIVACY)
	theme.set_color("selection_color", "PrivateLineEdit", PRIVACY_SOFT)

	# ScrollBars
	var vbar := flat(Color(0, 0, 0, 0), 999, Color(0, 0, 0, 0), 0, 3.0, 0.0, 3.0, 0.0)
	var hbar := flat(Color(0, 0, 0, 0), 999, Color(0, 0, 0, 0), 0, 0.0, 3.0, 0.0, 3.0)
	var bar_grab := flat(Color("#243248"), 999, Color(0, 0, 0, 0), 0, 3.0, 3.0, 3.0, 3.0)
	var bar_grab_hl := flat(Color("#354866"), 999, Color(0, 0, 0, 0), 0, 3.0, 3.0, 3.0, 3.0)
	theme.set_stylebox("scroll", "VScrollBar", vbar)
	theme.set_stylebox("scroll_focus", "VScrollBar", vbar)
	theme.set_stylebox("grabber", "VScrollBar", bar_grab)
	theme.set_stylebox("grabber_highlight", "VScrollBar", bar_grab_hl)
	theme.set_stylebox("grabber_pressed", "VScrollBar", bar_grab_hl)
	theme.set_stylebox("scroll", "HScrollBar", hbar)
	theme.set_stylebox("scroll_focus", "HScrollBar", hbar)
	theme.set_stylebox("grabber", "HScrollBar", bar_grab)
	theme.set_stylebox("grabber_highlight", "HScrollBar", bar_grab_hl)
	theme.set_stylebox("grabber_pressed", "HScrollBar", bar_grab_hl)
	for bar_type in ["VScrollBar", "HScrollBar"]:
		for icon_name in ["increment", "increment_highlight", "increment_pressed", "decrement", "decrement_highlight", "decrement_pressed"]:
			theme.set_icon(icon_name, bar_type, empty_icon)

	# Window, AcceptDialog & FileDialog
	var win_border := flat(BG_SURFACE, 12, BORDER_STRONG, 1, 10.0, 28.0, 10.0, 8.0, 18, 0.60)
	win_border.expand_margin_left = 8.0
	win_border.expand_margin_top = 32.0
	win_border.expand_margin_right = 8.0
	win_border.expand_margin_bottom = 8.0
	var win_border_unfocused := flat(BG_SURFACE, 12, BORDER, 1, 10.0, 28.0, 10.0, 8.0, 14, 0.45)
	win_border_unfocused.expand_margin_left = 8.0
	win_border_unfocused.expand_margin_top = 32.0
	win_border_unfocused.expand_margin_right = 8.0
	win_border_unfocused.expand_margin_bottom = 8.0
	theme.set_stylebox("embedded_border", "Window", win_border)
	theme.set_stylebox("embedded_unfocused_border", "Window", win_border_unfocused)
	theme.set_color("title_color", "Window", TEXT_PRIMARY)
	theme.set_constant("title_height", "Window", 36)
	theme.set_constant("close_h_offset", "Window", 18)
	theme.set_constant("close_v_offset", "Window", 24)
	theme.set_icon("close", "Window", icons["close"])
	theme.set_icon("close_pressed", "Window", icons["close"])

	theme.set_stylebox("panel", "AcceptDialog", flat(BG_SURFACE, 0, Color(0, 0, 0, 0), 0, 14.0, 10.0, 14.0, 12.0))
	theme.set_constant("buttons_separation", "AcceptDialog", 8)
	theme.set_color("folder_icon_color", "FileDialog", FOLDER_AMBER)
	theme.set_color("file_icon_color", "FileDialog", TEXT_SECONDARY)

	return theme
