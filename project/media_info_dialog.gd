extends AcceptDialog

var _grid: GridContainer


func _ready() -> void:
	title = "媒体信息"
	ok_button_text = "关闭"
	exclusive = false
	min_size = Vector2i(440, 320)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL

	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_left", 8)
	pad.add_theme_constant_override("margin_top", 6)
	pad.add_theme_constant_override("margin_right", 8)
	pad.add_theme_constant_override("margin_bottom", 6)
	scroll.add_child(pad)

	_grid = GridContainer.new()
	_grid.columns = 2
	_grid.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_grid.add_theme_constant_override("h_separation", 18)
	_grid.add_theme_constant_override("v_separation", 8)
	pad.add_child(_grid)

	add_child(scroll)


func open_info(file_path: String, info: Dictionary, private_mode: bool, available: Vector2i) -> void:
	for child in _grid.get_children():
		child.queue_free()

	var display_name: String = "隐私媒体（已隐藏路径）" if private_mode else file_path.get_file()
	_add_row("文件", display_name)
	if not private_mode and not file_path.is_empty():
		_add_row("路径", file_path.get_base_dir())

	var file_size: int = int(info.get("file_size", 0))
	if file_size > 0:
		_add_row("大小", _format_bytes(file_size))

	var duration: float = float(info.get("duration", 0.0))
	if duration > 0.0:
		_add_row("时长", _format_duration(duration))

	var width: int = int(info.get("width", 0))
	var height: int = int(info.get("height", 0))
	var fps: float = float(info.get("fps", 0.0))
	if width > 0 and height > 0:
		var res_text: String = "%d × %d" % [width, height]
		if fps > 0.0:
			res_text += " @ %.2f fps" % fps
		_add_row("分辨率", res_text)

	var v_codec: String = str(info.get("video_codec", ""))
	if not v_codec.is_empty():
		_add_row("视频编码", v_codec)

	var v_bitrate: int = int(info.get("video_bitrate", 0))
	if v_bitrate > 0:
		_add_row("视频码率", _format_bitrate(v_bitrate))

	var pix_fmt: String = str(info.get("pixel_format", ""))
	var hw_pix_fmt: String = str(info.get("hw_pixel_format", ""))
	var primaries: String = str(info.get("primaries", ""))
	var gamma: String = str(info.get("gamma", ""))
	var color_parts := PackedStringArray()
	if not hw_pix_fmt.is_empty() and not pix_fmt.is_empty() and hw_pix_fmt != pix_fmt:
		color_parts.append("%s (%s)" % [hw_pix_fmt, pix_fmt])
	elif not pix_fmt.is_empty():
		color_parts.append(pix_fmt)
	if not primaries.is_empty():
		color_parts.append(primaries)
	if not gamma.is_empty():
		color_parts.append(gamma)
	if not color_parts.is_empty():
		_add_row("色彩 / 像素", " · ".join(color_parts))

	var a_codec: String = str(info.get("audio_codec", ""))
	var a_channels: int = int(info.get("audio_channels", 0))
	var a_rate: int = int(info.get("audio_samplerate", 0))
	if not a_codec.is_empty() or a_rate > 0:
		var audio_parts := PackedStringArray()
		if not a_codec.is_empty():
			audio_parts.append(a_codec.to_upper())
		if a_channels > 0:
			audio_parts.append("%d 声道" % a_channels)
		if a_rate > 0:
			audio_parts.append("%d Hz" % a_rate)
		_add_row("音频流", " · ".join(audio_parts))

	var a_bitrate: int = int(info.get("audio_bitrate", 0))
	if a_bitrate > 0:
		_add_row("音频码率", _format_bitrate(a_bitrate))

	var hwdec: String = str(info.get("hwdec_current", ""))
	var hwdec_text: String = "软件解码"
	if not hwdec.is_empty() and hwdec != "no":
		var mode_tag: String = "回读" if hwdec.ends_with("-copy") else "零拷贝"
		hwdec_text = "硬件解码（%s · %s）" % [hwdec, mode_tag]
	_add_row("解码方式", hwdec_text)
	_add_row("渲染后端", str(info.get("renderer", "软件渲染")))
	_add_row("渲染丢帧", "%d 帧" % int(info.get("video_drops", 0)))

	content_scale_factor = 1.0
	var target := Vector2i(500, 380)
	if available.x > 0 and available.y > 0:
		target = target.min(available).max(Vector2i(320, 240))
	size = target
	popup_centered()


func _add_row(label_text: String, value_text: String) -> void:
	var key := Label.new()
	key.text = label_text
	key.theme_type_variation = &"MutedHint"
	key.custom_minimum_size = Vector2(88, 0)
	_grid.add_child(key)

	var val := Label.new()
	val.text = value_text
	val.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	val.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	_grid.add_child(val)


static func _format_bytes(bytes_val: int) -> String:
	var f: float = float(bytes_val)
	if f >= 1073741824.0:
		return "%.2f GB" % (f / 1073741824.0)
	if f >= 1048576.0:
		return "%.1f MB" % (f / 1048576.0)
	if f >= 1024.0:
		return "%.1f KB" % (f / 1024.0)
	return "%d B" % bytes_val


static func _format_bitrate(bps: int) -> String:
	var f: float = float(bps)
	if f >= 1000000.0:
		return "%.2f Mbps" % (f / 1000000.0)
	return "%d kbps" % roundi(f / 1000.0)


static func _format_duration(seconds_val: float) -> String:
	var total := int(maxf(seconds_val, 0.0))
	@warning_ignore("integer_division")
	var h := total / 3600
	@warning_ignore("integer_division")
	var m := (total / 60) % 60
	var s := total % 60
	if h > 0:
		return "%d:%02d:%02d" % [h, m, s]
	return "%02d:%02d" % [m, s]
