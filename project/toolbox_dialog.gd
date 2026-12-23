class_name ToolboxDialog
extends AcceptDialog

signal play_output_requested(path: String)
signal reveal_output_requested(path: String)
signal output_dir_changed(dir_path: String)

const UiTheme = preload("res://ui_theme.gd")
const FfmpegToolbox = preload("res://ffmpeg_toolbox.gd")
const TrimRangeBar = preload("res://trim_range_bar.gd")

const PLAYABLE_EXTENSIONS := ["mp4", "mkv", "mov", "ts", "webm", "avi", "mp3", "m4a", "aac", "flac", "wav", "ogg", "opus"]

var _toolbox: FfmpegToolbox
var _get_current_media_cb: Callable
var _get_current_time_cb: Callable
var _private_mode := false

var _files: Array = [] # Array of Dictionary: {path, duration, width, height, has_video, has_audio}
var _last_outputs := PackedStringArray()
var _custom_output_dir := ""

# Video edit & trim preview widgets / engine
var _preview_media: Object
var _preview_texture: ImageTexture
var _preview_raw_image: Image
var _preview_path := ""
var _preview_duration := 0.0
var _preview_pos := 0.0
var _preview_playing := false
var _preview_loop_clip := false
var _preview_needs_frame := false
var _preview_poll_accum := 0.0
var _last_preview_seek_msec := 0
var _pending_preview_seek := -1.0
var _syncing_range_edits := false

var _pv_badge_lbl: Label
var _pv_rect: TextureRect
var _pv_empty_lbl: Label
var _trim_bar: TrimRangeBar
var _pv_play_btn: Button
var _pv_step_back_btn: Button
var _pv_step_fwd_btn: Button
var _pv_mark_in_btn: Button
var _pv_mark_out_btn: Button
var _pv_loop_btn: Button
var _pv_time_lbl: Label

# Queue widgets
var _queue_count_lbl: Label
var _queue_list: ItemList
var _add_current_btn: Button
var _move_up_btn: Button
var _move_down_btn: Button
var _remove_btn: Button
var _clear_btn: Button

# Tabs & controls
var _tabs: TabContainer

# Tab 0: Convert
var _conv_remux_chk: CheckBox
var _conv_container_opt: OptionButton
var _conv_transcode_box: VBoxContainer
var _conv_codec_opt: OptionButton
var _conv_quality_opt: OptionButton
var _conv_res_opt: OptionButton
var _conv_fps_opt: OptionButton
var _conv_transform_opt: OptionButton
var _conv_audio_opt: OptionButton

# Tab 1: Trim
var _trim_start_edit: LineEdit
var _trim_end_edit: LineEdit
var _trim_mode_opt: OptionButton

# Tab 2: Audio
var _audio_action_opt: OptionButton
var _audio_fmt_row: HBoxContainer
var _audio_fmt_opt: OptionButton
var _audio_ext_row: HBoxContainer
var _audio_ext_edit: LineEdit
var _audio_loudnorm_chk: CheckBox

# Tab 3: Concat
var _concat_mode_opt: OptionButton

# Tab 4: GIF / Frames
var _gif_submode_opt: OptionButton
var _gif_start_edit: LineEdit
var _gif_end_edit: LineEdit
var _gif_opts_row: HBoxContainer
var _gif_fps_opt: OptionButton
var _gif_width_opt: OptionButton
var _frame_opts_row: HBoxContainer
var _frame_fmt_opt: OptionButton
var _frame_interval_spin: SpinBox

# Tab 5: Custom
var _custom_ext_edit: LineEdit
var _custom_args_edit: LineEdit

# Output dir & Command preview
var _use_src_dir_chk: CheckBox
var _out_dir_lbl: Label
var _choose_dir_btn: Button
var _preview_toggle_btn: Button
var _preview_box: VBoxContainer
var _extra_args_edit: LineEdit
var _cmd_preview_edit: TextEdit

# Progress, logs & actions
var _status_lbl: Label
var _speed_lbl: Label
var _progress_bar: ProgressBar
var _log_box: TextEdit
var _log_toggle_btn: Button
var _start_btn: Button
var _play_out_btn: Button
var _reveal_out_btn: Button

# File dialogs
var _add_files_dialog: FileDialog
var _ext_audio_dialog: FileDialog
var _out_dir_dialog: FileDialog


func _ready() -> void:
	title = "FFmpeg 影音工具箱"
	ok_button_text = "关闭"
	exclusive = false
	min_size = Vector2i(720, 560)
	visibility_changed.connect(_on_dialog_visibility_changed)

	var scroll := ScrollContainer.new()
	scroll.horizontal_scroll_mode = ScrollContainer.SCROLL_MODE_DISABLED
	scroll.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	scroll.size_flags_vertical = Control.SIZE_EXPAND_FILL
	add_child(scroll)

	var pad := MarginContainer.new()
	pad.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	pad.add_theme_constant_override("margin_left", 10)
	pad.add_theme_constant_override("margin_top", 6)
	pad.add_theme_constant_override("margin_right", 10)
	pad.add_theme_constant_override("margin_bottom", 8)
	scroll.add_child(pad)

	var root := VBoxContainer.new()
	root.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	root.add_theme_constant_override("separation", 10)
	pad.add_child(root)

	var top_split := HBoxContainer.new()
	top_split.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	top_split.add_theme_constant_override("separation", 10)
	_build_preview_section(top_split)
	_build_queue_section(top_split)
	root.add_child(top_split)

	_build_tabs_section(root)
	_build_output_and_preview_section(root)
	_build_progress_and_actions_section(root)
	_build_file_dialogs()
	_sync_all_control_states()


func setup(toolbox: FfmpegToolbox, get_media_cb: Callable, get_time_cb: Callable) -> void:
	_toolbox = toolbox
	_get_current_media_cb = get_media_cb
	_get_current_time_cb = get_time_cb
	if _toolbox != null:
		if not _toolbox.batch_started.is_connected(_on_batch_started):
			_toolbox.batch_started.connect(_on_batch_started)
		if not _toolbox.job_progress.is_connected(_on_job_progress):
			_toolbox.job_progress.connect(_on_job_progress)
		if not _toolbox.batch_finished.is_connected(_on_batch_finished):
			_toolbox.batch_finished.connect(_on_batch_finished)
		if not _toolbox.file_probed.is_connected(_on_file_probed):
			_toolbox.file_probed.connect(_on_file_probed)
		if not _toolbox.encoder_resolved.is_connected(_on_encoder_resolved):
			_toolbox.encoder_resolved.connect(_on_encoder_resolved)


func is_preview_active() -> bool:
	return visible and _preview_media != null and (_preview_playing or _preview_needs_frame)


func shutdown() -> void:
	_preview_playing = false
	_preview_loop_clip = false
	_preview_needs_frame = false
	_preview_path = ""
	if _preview_media != null:
		_preview_media.shutdown()
		_preview_media = null


func open_dialog(available: Vector2i, private_mode: bool, saved_output_dir: String = "") -> void:
	_private_mode = private_mode
	if not private_mode and not saved_output_dir.is_empty() and _custom_output_dir.is_empty():
		_custom_output_dir = saved_output_dir
	if not private_mode and _files.is_empty() and _get_current_media_cb.is_valid():
		var cur: String = str(_get_current_media_cb.call())
		if not cur.is_empty() and FileAccess.file_exists(cur):
			add_input_files(PackedStringArray([cur]))
	_sync_all_control_states()

	content_scale_factor = 1.0
	var target := Vector2i(900, 670)
	if available.x > 0 and available.y > 0:
		target = target.min(available).max(Vector2i(560, 440))
	size = target
	popup_centered(target)
	# Defer preview initialization until after popup so opening remains instantaneous.
	call_deferred("_sync_preview_for_selected_file")
	# Warm up default hardware encoder in background thread so first conversion starts faster without blocking UI.
	if _toolbox != null and _toolbox.resolve_encoder_cached("h264", "high").is_empty():
		_toolbox.resolve_encoder_async("h264", "high")


func add_input_files(paths: PackedStringArray) -> void:
	if _toolbox == null or paths.is_empty():
		return
	var existing: Dictionary = {}
	for entry in _files:
		existing[str(entry.get("path", ""))] = true
	var added_paths := PackedStringArray()
	for raw_path in paths:
		var p: String = str(raw_path).strip_edges()
		if p.is_empty() or not FileAccess.file_exists(p) or existing.has(p):
			continue
		existing[p] = true
		_files.append({
			"path": p,
			"duration": 0.0,
			"width": 0,
			"height": 0,
			"has_video": false,
			"has_audio": true,
			"probing": true,
		})
		added_paths.append(p)
	_refresh_queue_ui()
	_refresh_command_preview()
	if visible and not added_paths.is_empty():
		call_deferred("_sync_preview_for_selected_file")
	for p in added_paths:
		_toolbox.probe_file_async(p)


func _on_file_probed(path: String, info: Dictionary) -> void:
	var updated := false
	for idx in range(_files.size()):
		var entry: Dictionary = _files[idx]
		if str(entry.get("path", "")) == path:
			entry["duration"] = float(info.get("duration", 0.0))
			entry["width"] = int(info.get("width", 0))
			entry["height"] = int(info.get("height", 0))
			entry["has_video"] = bool(info.get("has_video", false))
			entry["has_audio"] = bool(info.get("has_audio", false))
			entry["probing"] = false
			updated = true
	if updated:
		var sel: PackedInt32Array = _queue_list.get_selected_items()
		var keep_sel: int = int(sel[0]) if not sel.is_empty() else -1
		_refresh_queue_ui(keep_sel)
		_refresh_command_preview()
		if path == _preview_path and _preview_duration <= 0.0:
			var d: float = float(info.get("duration", 0.0))
			if d > 0.0:
				_preview_duration = d
				_sync_trim_bar_from_edits()


func _on_encoder_resolved(_codec_pref: String, _quality: String, _encoder: String) -> void:
	if _preview_box != null and _preview_box.visible:
		_refresh_command_preview()


func get_active_config() -> Dictionary:
	var tab_idx: int = _tabs.current_tab if _tabs != null else 0
	var mode: String = FfmpegToolbox.MODE_CONVERT
	match tab_idx:
		0:
			mode = FfmpegToolbox.MODE_CONVERT
		1:
			mode = FfmpegToolbox.MODE_TRIM
		2:
			mode = FfmpegToolbox.MODE_AUDIO
		3:
			mode = FfmpegToolbox.MODE_CONCAT
		4:
			mode = FfmpegToolbox.MODE_GIF
		5:
			mode = FfmpegToolbox.MODE_CUSTOM

	var cfg: Dictionary = {
		"mode": mode,
		"use_source_dir": _use_src_dir_chk.button_pressed if _use_src_dir_chk != null else true,
		"output_dir": _custom_output_dir,
		"extra_args": _extra_args_edit.text.strip_edges() if _extra_args_edit != null else "",
	}
	if mode == FfmpegToolbox.MODE_CONVERT:
		cfg["remux_only"] = _conv_remux_chk.button_pressed
		cfg["container"] = str(_selected_meta(_conv_container_opt, "mp4"))
		cfg["codec"] = str(_selected_meta(_conv_codec_opt, "h264"))
		cfg["quality"] = str(_selected_meta(_conv_quality_opt, "high"))
		cfg["resolution"] = int(_selected_meta(_conv_res_opt, 0))
		cfg["fps"] = int(_selected_meta(_conv_fps_opt, 0))
		cfg["transform"] = str(_selected_meta(_conv_transform_opt, "none"))
		cfg["audio_mode"] = str(_selected_meta(_conv_audio_opt, "copy"))
	elif mode == FfmpegToolbox.MODE_TRIM:
		cfg["start_sec"] = maxf(0.0, FfmpegToolbox.parse_timecode(_trim_start_edit.text))
		cfg["end_sec"] = FfmpegToolbox.parse_timecode(_trim_end_edit.text)
		cfg["trim_accurate"] = _trim_mode_opt.selected == 1
		cfg["codec"] = str(_selected_meta(_conv_codec_opt, "h264"))
		cfg["quality"] = str(_selected_meta(_conv_quality_opt, "high"))
	elif mode == FfmpegToolbox.MODE_AUDIO:
		cfg["audio_action"] = str(_selected_meta(_audio_action_opt, "extract"))
		cfg["audio_format"] = str(_selected_meta(_audio_fmt_opt, "aac"))
		cfg["external_audio"] = _audio_ext_edit.text.strip_edges()
		cfg["loudnorm"] = _audio_loudnorm_chk.button_pressed
	elif mode == FfmpegToolbox.MODE_CONCAT:
		cfg["concat_reencode"] = _concat_mode_opt.selected == 1
		cfg["codec"] = str(_selected_meta(_conv_codec_opt, "h264"))
		cfg["quality"] = str(_selected_meta(_conv_quality_opt, "high"))
	elif mode == FfmpegToolbox.MODE_GIF:
		cfg["gif_submode"] = str(_selected_meta(_gif_submode_opt, "gif"))
		cfg["start_sec"] = maxf(0.0, FfmpegToolbox.parse_timecode(_gif_start_edit.text))
		cfg["end_sec"] = FfmpegToolbox.parse_timecode(_gif_end_edit.text)
		cfg["gif_fps"] = int(_selected_meta(_gif_fps_opt, 12))
		cfg["gif_width"] = int(_selected_meta(_gif_width_opt, 480))
		cfg["frame_format"] = str(_selected_meta(_frame_fmt_opt, "png"))
		cfg["frame_interval"] = float(_frame_interval_spin.value)
	elif mode == FfmpegToolbox.MODE_CUSTOM:
		cfg["custom_ext"] = _custom_ext_edit.text.strip_edges()
		cfg["custom_args"] = _custom_args_edit.text.strip_edges()
	return cfg


func _build_preview_section(parent: HBoxContainer) -> void:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_stretch_ratio = 1.18
	card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_WELL, 10, UiTheme.BORDER, 1, 10.0, 8.0, 10.0, 8.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 8)
	var title_lbl := Label.new()
	title_lbl.text = "视频预览"
	title_lbl.theme_type_variation = &"SectionTitle"
	head.add_child(title_lbl)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)

	_pv_badge_lbl = Label.new()
	_pv_badge_lbl.text = "未选择视频"
	_pv_badge_lbl.theme_type_variation = &"MutedHint"
	_pv_badge_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	head.add_child(_pv_badge_lbl)
	box.add_child(head)

	var stage := PanelContainer.new()
	stage.custom_minimum_size = Vector2(0, 184)
	stage.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	stage.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_STAGE, 8, UiTheme.BORDER, 1, 0.0, 0.0, 0.0, 0.0))

	_pv_rect = TextureRect.new()
	_pv_rect.expand_mode = TextureRect.EXPAND_IGNORE_SIZE
	_pv_rect.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_pv_rect.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_pv_rect.size_flags_vertical = Control.SIZE_EXPAND_FILL
	stage.add_child(_pv_rect)

	_pv_empty_lbl = Label.new()
	_pv_empty_lbl.text = "添加视频后可在此实时预览画面、拖拽剪辑区间"
	_pv_empty_lbl.theme_type_variation = &"MutedHint"
	_pv_empty_lbl.horizontal_alignment = HORIZONTAL_ALIGNMENT_CENTER
	_pv_empty_lbl.vertical_alignment = VERTICAL_ALIGNMENT_CENTER
	_pv_empty_lbl.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	stage.add_child(_pv_empty_lbl)
	box.add_child(stage)

	_trim_bar = TrimRangeBar.new()
	_trim_bar.seek_requested.connect(_on_trim_bar_seek)
	_trim_bar.range_changed.connect(_on_trim_bar_range_changed)
	box.add_child(_trim_bar)

	var ctrl_row := HBoxContainer.new()
	ctrl_row.add_theme_constant_override("separation", 4)

	_pv_play_btn = _make_small_btn("播放")
	_pv_play_btn.custom_minimum_size = Vector2(52, 26)
	_pv_play_btn.pressed.connect(_on_preview_play_pressed)
	ctrl_row.add_child(_pv_play_btn)

	_pv_step_back_btn = _make_small_btn("◀")
	_pv_step_back_btn.tooltip_text = "后退一帧"
	_pv_step_back_btn.custom_minimum_size = Vector2(28, 26)
	_pv_step_back_btn.pressed.connect(func() -> void: _step_preview_frame(false))
	ctrl_row.add_child(_pv_step_back_btn)

	_pv_step_fwd_btn = _make_small_btn("▶")
	_pv_step_fwd_btn.tooltip_text = "前进一帧"
	_pv_step_fwd_btn.custom_minimum_size = Vector2(28, 26)
	_pv_step_fwd_btn.pressed.connect(func() -> void: _step_preview_frame(true))
	ctrl_row.add_child(_pv_step_fwd_btn)

	_pv_mark_in_btn = _make_small_btn("设起点 [")
	_pv_mark_in_btn.tooltip_text = "将预览当前时间设为剪辑起点"
	_pv_mark_in_btn.pressed.connect(_on_preview_mark_in)
	ctrl_row.add_child(_pv_mark_in_btn)

	_pv_mark_out_btn = _make_small_btn("设终点 ]")
	_pv_mark_out_btn.tooltip_text = "将预览当前时间设为剪辑终点"
	_pv_mark_out_btn.pressed.connect(_on_preview_mark_out)
	ctrl_row.add_child(_pv_mark_out_btn)

	_pv_loop_btn = _make_small_btn("预览片段")
	_pv_loop_btn.toggle_mode = true
	_pv_loop_btn.tooltip_text = "在所选起止时间区间内循环试看剪辑效果"
	_pv_loop_btn.toggled.connect(_on_preview_loop_toggled)
	ctrl_row.add_child(_pv_loop_btn)

	var c_spacer := Control.new()
	c_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	ctrl_row.add_child(c_spacer)

	_pv_time_lbl = Label.new()
	_pv_time_lbl.text = "00:00 / 00:00"
	_pv_time_lbl.theme_type_variation = &"Timecode"
	ctrl_row.add_child(_pv_time_lbl)
	box.add_child(ctrl_row)

	parent.add_child(card)


func _build_queue_section(parent: HBoxContainer) -> void:
	var card := PanelContainer.new()
	card.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	card.size_flags_stretch_ratio = 0.88
	card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_WELL, 10, UiTheme.BORDER, 1, 10.0, 8.0, 10.0, 8.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	card.add_child(box)

	var head := HBoxContainer.new()
	head.add_theme_constant_override("separation", 6)
	var title_lbl := Label.new()
	title_lbl.text = "文件队列"
	title_lbl.theme_type_variation = &"SectionTitle"
	head.add_child(title_lbl)

	_queue_count_lbl = Label.new()
	_queue_count_lbl.text = "0 项"
	_queue_count_lbl.theme_type_variation = &"CountBadge"
	head.add_child(_queue_count_lbl)

	var spacer := Control.new()
	spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	head.add_child(spacer)

	var add_btn := _make_small_btn("添加文件…")
	add_btn.pressed.connect(func() -> void:
		if _add_files_dialog != null:
			_add_files_dialog.popup_centered_ratio(0.65)
	)
	head.add_child(add_btn)

	_add_current_btn = _make_small_btn("当前播放")
	_add_current_btn.pressed.connect(_on_add_current_pressed)
	head.add_child(_add_current_btn)
	box.add_child(head)

	_queue_list = ItemList.new()
	_queue_list.custom_minimum_size = Vector2(0, 184)
	_queue_list.size_flags_vertical = Control.SIZE_EXPAND_FILL
	_queue_list.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_queue_list.item_selected.connect(func(_idx: int) -> void:
		_sync_queue_buttons()
		_sync_preview_for_selected_file()
	)
	box.add_child(_queue_list)

	var foot := HBoxContainer.new()
	foot.add_theme_constant_override("separation", 6)
	_move_up_btn = _make_small_btn("上移")
	_move_up_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_move_up_btn.pressed.connect(func() -> void: _move_selected(-1))
	foot.add_child(_move_up_btn)

	_move_down_btn = _make_small_btn("下移")
	_move_down_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_move_down_btn.pressed.connect(func() -> void: _move_selected(1))
	foot.add_child(_move_down_btn)

	_remove_btn = _make_small_btn("移除")
	_remove_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_remove_btn.pressed.connect(_on_remove_selected)
	foot.add_child(_remove_btn)

	_clear_btn = _make_small_btn("清空")
	_clear_btn.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_clear_btn.pressed.connect(_on_clear_queue)
	foot.add_child(_clear_btn)
	box.add_child(foot)

	parent.add_child(card)


func _build_tabs_section(parent: VBoxContainer) -> void:
	_tabs = TabContainer.new()
	_tabs.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_tabs.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_WELL, 10, UiTheme.BORDER, 1, 12.0, 10.0, 12.0, 10.0))
	_tabs.add_theme_stylebox_override("tab_selected", UiTheme.flat(UiTheme.ACCENT_SOFT, 6, UiTheme.ACCENT_BORDER, 1, 10.0, 5.0, 10.0, 5.0))
	_tabs.add_theme_stylebox_override("tab_unselected", UiTheme.flat(UiTheme.BG_ELEVATED, 6, UiTheme.BORDER, 1, 10.0, 5.0, 10.0, 5.0))
	_tabs.add_theme_stylebox_override("tab_hovered", UiTheme.flat(UiTheme.BG_HOVER, 6, UiTheme.BORDER_STRONG, 1, 10.0, 5.0, 10.0, 5.0))
	_tabs.add_theme_color_override("font_selected_color", UiTheme.TEXT_PRIMARY)
	_tabs.add_theme_color_override("font_unselected_color", UiTheme.TEXT_SECONDARY)
	_tabs.add_theme_color_override("font_hovered_color", UiTheme.TEXT_PRIMARY)
	_tabs.tab_changed.connect(func(_tab: int) -> void:
		_sync_all_control_states()
		_sync_trim_bar_from_edits()
		_reapply_preview_transform()
		_refresh_command_preview()
	)

	_build_tab_convert(_tabs)
	_build_tab_trim(_tabs)
	_build_tab_audio(_tabs)
	_build_tab_concat(_tabs)
	_build_tab_gif(_tabs)
	_build_tab_custom(_tabs)
	parent.add_child(_tabs)


func _build_tab_convert(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = "格式转换"
	page.add_theme_constant_override("separation", 8)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 12)
	_conv_container_opt = OptionButton.new()
	for pair in [["MP4（通用推荐）", "mp4"], ["MKV（多轨兼容）", "mkv"], ["MOV（QuickTime）", "mov"], ["TS（传输流）", "ts"]]:
		var idx: int = _conv_container_opt.item_count
		_conv_container_opt.add_item(str(pair[0]), idx)
		_conv_container_opt.set_item_metadata(idx, str(pair[1]))
	_conv_container_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	top_row.add_child(_wrap_field("输出格式", _conv_container_opt))

	_conv_remux_chk = CheckBox.new()
	_conv_remux_chk.text = "无损转封装（仅换容器，不重编码，秒级完成）"
	_conv_remux_chk.toggled.connect(func(_on: bool) -> void:
		_sync_all_control_states()
		_reapply_preview_transform()
		_refresh_command_preview()
	)
	var remux_wrap := VBoxContainer.new()
	remux_wrap.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	var remux_lbl := Label.new()
	remux_lbl.text = "处理模式"
	remux_lbl.theme_type_variation = &"MutedHint"
	remux_wrap.add_child(remux_lbl)
	remux_wrap.add_child(_conv_remux_chk)
	top_row.add_child(remux_wrap)
	page.add_child(top_row)

	_conv_transcode_box = VBoxContainer.new()
	_conv_transcode_box.add_theme_constant_override("separation", 8)

	var row1 := HBoxContainer.new()
	row1.add_theme_constant_override("separation", 8)
	_conv_codec_opt = OptionButton.new()
	for pair in [["H.264 硬编", "h264"], ["HEVC (H.265) 硬编", "hevc"], ["AV1 硬编", "av1"]]:
		var idx: int = _conv_codec_opt.item_count
		_conv_codec_opt.add_item(str(pair[0]), idx)
		_conv_codec_opt.set_item_metadata(idx, str(pair[1]))
	_conv_codec_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	row1.add_child(_wrap_field("视频编码", _conv_codec_opt))

	_conv_quality_opt = OptionButton.new()
	for pair in [["高画质（推荐）", "high"], ["标准（体积更小）", "std"], ["无损极清", "ultra"]]:
		var idx: int = _conv_quality_opt.item_count
		_conv_quality_opt.add_item(str(pair[0]), idx)
		_conv_quality_opt.set_item_metadata(idx, str(pair[1]))
	_conv_quality_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	row1.add_child(_wrap_field("画质档位", _conv_quality_opt))

	_conv_res_opt = OptionButton.new()
	for pair in [["保持原始分辨率", 0], ["2160p (4K)", 2160], ["1080p (Full HD)", 1080], ["720p (HD)", 720], ["480p", 480]]:
		var idx: int = _conv_res_opt.item_count
		_conv_res_opt.add_item(str(pair[0]), idx)
		_conv_res_opt.set_item_metadata(idx, int(pair[1]))
	_conv_res_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	row1.add_child(_wrap_field("目标分辨率", _conv_res_opt))
	_conv_transcode_box.add_child(row1)

	var row2 := HBoxContainer.new()
	row2.add_theme_constant_override("separation", 8)
	_conv_fps_opt = OptionButton.new()
	for pair in [["保持原始帧率", 0], ["60 fps", 60], ["30 fps", 30], ["24 fps", 24]]:
		var idx: int = _conv_fps_opt.item_count
		_conv_fps_opt.add_item(str(pair[0]), idx)
		_conv_fps_opt.set_item_metadata(idx, int(pair[1]))
	_conv_fps_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	row2.add_child(_wrap_field("目标帧率", _conv_fps_opt))

	_conv_transform_opt = OptionButton.new()
	for pair in [["不旋转", "none"], ["顺时针旋转 90°", "cw90"], ["逆时针旋转 90°", "ccw90"], ["旋转 180°", "rot180"], ["水平镜像", "hflip"]]:
		var idx: int = _conv_transform_opt.item_count
		_conv_transform_opt.add_item(str(pair[0]), idx)
		_conv_transform_opt.set_item_metadata(idx, str(pair[1]))
	_conv_transform_opt.item_selected.connect(func(_i: int) -> void:
		_reapply_preview_transform()
		_refresh_command_preview()
	)
	row2.add_child(_wrap_field("画面变换", _conv_transform_opt))

	_conv_audio_opt = OptionButton.new()
	for pair in [["无损直通", "copy"], ["转码 AAC 192k", "aac"], ["去除音轨（静音）", "mute"]]:
		var idx: int = _conv_audio_opt.item_count
		_conv_audio_opt.add_item(str(pair[0]), idx)
		_conv_audio_opt.set_item_metadata(idx, str(pair[1]))
	_conv_audio_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	row2.add_child(_wrap_field("音频轨道", _conv_audio_opt))
	_conv_transcode_box.add_child(row2)

	page.add_child(_conv_transcode_box)
	tabs.add_child(page)


func _build_tab_trim(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = "视频裁剪"
	page.add_theme_constant_override("separation", 10)

	var time_row := HBoxContainer.new()
	time_row.add_theme_constant_override("separation", 10)

	var start_pair := HBoxContainer.new()
	start_pair.add_theme_constant_override("separation", 6)
	_trim_start_edit = LineEdit.new()
	_trim_start_edit.text = "00:00:00"
	_trim_start_edit.placeholder_text = "00:00:00 或秒数"
	_trim_start_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trim_start_edit.text_changed.connect(func(_t: String) -> void: _on_range_edit_changed(true))
	start_pair.add_child(_trim_start_edit)
	var start_now_btn := _make_small_btn("主播放时间")
	start_now_btn.pressed.connect(func() -> void: _fill_current_time(_trim_start_edit, true))
	start_pair.add_child(start_now_btn)
	time_row.add_child(_wrap_field("开始时间", start_pair))

	var end_pair := HBoxContainer.new()
	end_pair.add_theme_constant_override("separation", 6)
	_trim_end_edit = LineEdit.new()
	_trim_end_edit.placeholder_text = "留空则裁至结尾"
	_trim_end_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_trim_end_edit.text_changed.connect(func(_t: String) -> void: _on_range_edit_changed(false))
	end_pair.add_child(_trim_end_edit)
	var end_now_btn := _make_small_btn("主播放时间")
	end_now_btn.pressed.connect(func() -> void: _fill_current_time(_trim_end_edit, false))
	end_pair.add_child(end_now_btn)
	time_row.add_child(_wrap_field("结束时间", end_pair))
	page.add_child(time_row)

	_trim_mode_opt = OptionButton.new()
	_trim_mode_opt.add_item("极速无损裁剪（-c copy，秒级导出，按关键帧对齐）", 0)
	_trim_mode_opt.add_item("帧级精确裁剪（硬件重编码，时间点精确到帧）", 1)
	_trim_mode_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	page.add_child(_wrap_field("裁剪精度", _trim_mode_opt))

	var hint := Label.new()
	hint.text = "提示：可直接拖动上方预览条两侧蓝色滑块或点击「设起点 [ / 设终点 ]」可视化定位，再点「预览片段」循环试看剪辑区间。"
	hint.theme_type_variation = &"MutedHint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(hint)
	tabs.add_child(page)


func _build_tab_audio(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = "音频提取"
	page.add_theme_constant_override("separation", 10)

	_audio_action_opt = OptionButton.new()
	for pair in [
		["提取视频中的音频轨", "extract"],
		["移除视频音轨（输出无声视频）", "strip"],
		["为视频替换为外挂音轨（无损混流）", "mux"],
	]:
		var idx: int = _audio_action_opt.item_count
		_audio_action_opt.add_item(str(pair[0]), idx)
		_audio_action_opt.set_item_metadata(idx, str(pair[1]))
	_audio_action_opt.item_selected.connect(func(_i: int) -> void:
		_sync_all_control_states()
		_refresh_command_preview()
	)
	page.add_child(_wrap_field("音频操作", _audio_action_opt))

	_audio_fmt_row = HBoxContainer.new()
	_audio_fmt_row.add_theme_constant_override("separation", 10)
	_audio_fmt_opt = OptionButton.new()
	for pair in [["AAC 256kbps (.m4a 通用高音质)", "aac"], ["FLAC 无损压缩 (.flac 推荐收藏)", "flac"], ["WAV 未压缩 PCM (.wav 48kHz)", "wav"]]:
		var idx: int = _audio_fmt_opt.item_count
		_audio_fmt_opt.add_item(str(pair[0]), idx)
		_audio_fmt_opt.set_item_metadata(idx, str(pair[1]))
	_audio_fmt_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	_audio_fmt_row.add_child(_wrap_field("导出音频格式", _audio_fmt_opt))
	page.add_child(_audio_fmt_row)

	_audio_ext_row = HBoxContainer.new()
	_audio_ext_row.add_theme_constant_override("separation", 8)
	_audio_ext_row.visible = false
	_audio_ext_edit = LineEdit.new()
	_audio_ext_edit.placeholder_text = "选择要混入视频的外部音频文件（MP3 / M4A / FLAC / WAV）"
	_audio_ext_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_audio_ext_edit.text_changed.connect(func(_t: String) -> void: _refresh_command_preview())
	_audio_ext_row.add_child(_audio_ext_edit)
	var pick_audio_btn := _make_small_btn("选择音频…")
	pick_audio_btn.pressed.connect(func() -> void:
		if _ext_audio_dialog != null:
			_ext_audio_dialog.popup_centered_ratio(0.6)
	)
	_audio_ext_row.add_child(pick_audio_btn)
	page.add_child(_audio_ext_row)

	_audio_loudnorm_chk = CheckBox.new()
	_audio_loudnorm_chk.text = "启用响度标准化（EBU R128 loudnorm，平衡音量忽大忽小）"
	_audio_loudnorm_chk.toggled.connect(func(_on: bool) -> void: _refresh_command_preview())
	page.add_child(_audio_loudnorm_chk)

	tabs.add_child(page)


func _build_tab_concat(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = "片段合并"
	page.add_theme_constant_override("separation", 10)

	_concat_mode_opt = OptionButton.new()
	_concat_mode_opt.add_item("无损极速合并（-f concat -c copy，要求片段编码与分辨率一致）", 0)
	_concat_mode_opt.add_item("兼容重编码合并（自动统一为首个片段的分辨率与硬件编码）", 1)
	_concat_mode_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	page.add_child(_wrap_field("合并方式", _concat_mode_opt))

	var hint := Label.new()
	hint.text = "提示：请先在上方「文件队列」中添加至少 2 个视频，并通过「上移 / 下移」排好先后顺序，系统将按顺序拼合成单个 MP4 文件。"
	hint.theme_type_variation = &"MutedHint"
	hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	page.add_child(hint)
	tabs.add_child(page)


func _build_tab_gif(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = "GIF / 抽帧"
	page.add_theme_constant_override("separation", 8)

	_gif_submode_opt = OptionButton.new()
	for pair in [["导出高质量动图 GIF（双通道调色板优化）", "gif"], ["按时间间隔批量抽帧导出图片序列", "frames"]]:
		var idx: int = _gif_submode_opt.item_count
		_gif_submode_opt.add_item(str(pair[0]), idx)
		_gif_submode_opt.set_item_metadata(idx, str(pair[1]))
	_gif_submode_opt.item_selected.connect(func(_i: int) -> void:
		_sync_all_control_states()
		_refresh_command_preview()
	)
	page.add_child(_wrap_field("导出模式", _gif_submode_opt))

	var time_row := HBoxContainer.new()
	time_row.add_theme_constant_override("separation", 10)
	var gs_pair := HBoxContainer.new()
	gs_pair.add_theme_constant_override("separation", 6)
	_gif_start_edit = LineEdit.new()
	_gif_start_edit.text = "00:00:00"
	_gif_start_edit.placeholder_text = "开始时间"
	_gif_start_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gif_start_edit.text_changed.connect(func(_t: String) -> void: _on_range_edit_changed(true))
	gs_pair.add_child(_gif_start_edit)
	var gs_btn := _make_small_btn("主播放时间")
	gs_btn.pressed.connect(func() -> void: _fill_current_time(_gif_start_edit, true))
	gs_pair.add_child(gs_btn)
	time_row.add_child(_wrap_field("开始时间", gs_pair))

	var ge_pair := HBoxContainer.new()
	ge_pair.add_theme_constant_override("separation", 6)
	_gif_end_edit = LineEdit.new()
	_gif_end_edit.placeholder_text = "留空则至结尾（建议 5-15 秒）"
	_gif_end_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_gif_end_edit.text_changed.connect(func(_t: String) -> void: _on_range_edit_changed(false))
	ge_pair.add_child(_gif_end_edit)
	var ge_btn := _make_small_btn("主播放时间")
	ge_btn.pressed.connect(func() -> void: _fill_current_time(_gif_end_edit, false))
	ge_pair.add_child(ge_btn)
	time_row.add_child(_wrap_field("结束时间", ge_pair))
	page.add_child(time_row)

	_gif_opts_row = HBoxContainer.new()
	_gif_opts_row.add_theme_constant_override("separation", 10)
	_gif_fps_opt = OptionButton.new()
	for pair in [["12 fps（均衡推荐）", 12], ["15 fps（流畅）", 15], ["20 fps（高帧）", 20], ["10 fps（轻量）", 10], ["8 fps（极小体积）", 8]]:
		var idx: int = _gif_fps_opt.item_count
		_gif_fps_opt.add_item(str(pair[0]), idx)
		_gif_fps_opt.set_item_metadata(idx, int(pair[1]))
	_gif_fps_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	_gif_opts_row.add_child(_wrap_field("GIF 帧率", _gif_fps_opt))

	_gif_width_opt = OptionButton.new()
	for pair in [["480 px（推荐表情/分享）", 480], ["640 px（高清）", 640], ["800 px（超清）", 800], ["320 px（轻量）", 320], ["保持原始宽度", 0]]:
		var idx: int = _gif_width_opt.item_count
		_gif_width_opt.add_item(str(pair[0]), idx)
		_gif_width_opt.set_item_metadata(idx, int(pair[1]))
	_gif_width_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	_gif_opts_row.add_child(_wrap_field("目标宽度（高度等比缩放）", _gif_width_opt))
	page.add_child(_gif_opts_row)

	_frame_opts_row = HBoxContainer.new()
	_frame_opts_row.add_theme_constant_override("separation", 10)
	_frame_opts_row.visible = false
	_frame_fmt_opt = OptionButton.new()
	for pair in [["PNG 无损图片 (.png)", "png"], ["JPG 高画质图片 (.jpg)", "jpg"]]:
		var idx: int = _frame_fmt_opt.item_count
		_frame_fmt_opt.add_item(str(pair[0]), idx)
		_frame_fmt_opt.set_item_metadata(idx, str(pair[1]))
	_frame_fmt_opt.item_selected.connect(func(_i: int) -> void: _refresh_command_preview())
	_frame_opts_row.add_child(_wrap_field("图片格式", _frame_fmt_opt))

	_frame_interval_spin = SpinBox.new()
	_frame_interval_spin.min_value = 0.1
	_frame_interval_spin.max_value = 60.0
	_frame_interval_spin.step = 0.1
	_frame_interval_spin.value = 1.0
	_frame_interval_spin.suffix = " 秒 / 帧"
	_frame_interval_spin.value_changed.connect(func(_v: float) -> void: _refresh_command_preview())
	_frame_opts_row.add_child(_wrap_field("抽帧间隔", _frame_interval_spin))
	page.add_child(_frame_opts_row)

	tabs.add_child(page)


func _build_tab_custom(tabs: TabContainer) -> void:
	var page := VBoxContainer.new()
	page.name = "自定义命令"
	page.add_theme_constant_override("separation", 8)

	var top_row := HBoxContainer.new()
	top_row.add_theme_constant_override("separation", 10)
	_custom_ext_edit = LineEdit.new()
	_custom_ext_edit.text = "mp4"
	_custom_ext_edit.custom_minimum_size = Vector2(90, 0)
	_custom_ext_edit.text_changed.connect(func(_t: String) -> void: _refresh_command_preview())
	var ext_wrap := _wrap_field("输出后缀", _custom_ext_edit)
	ext_wrap.size_flags_horizontal = Control.SIZE_FILL
	top_row.add_child(ext_wrap)

	_custom_args_edit = LineEdit.new()
	_custom_args_edit.text = "-c:v copy -c:a aac -b:a 192k"
	_custom_args_edit.placeholder_text = "输入追加在 -i <输入> 与 <输出> 之间的 FFmpeg 参数"
	_custom_args_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_custom_args_edit.text_changed.connect(func(_t: String) -> void: _refresh_command_preview())
	top_row.add_child(_wrap_field("FFmpeg 输出参数（自动套用队列中的每个输入文件）", _custom_args_edit))
	page.add_child(top_row)

	var preset_row := HBoxContainer.new()
	preset_row.add_theme_constant_override("separation", 6)
	var preset_lbl := Label.new()
	preset_lbl.text = "常用模板："
	preset_lbl.theme_type_variation = &"MutedHint"
	preset_row.add_child(preset_lbl)
	for preset in [
		["无损转 MKV", "mkv", "-c copy"],
		["提取 16kHz 单声道 WAV", "wav", "-vn -ac 1 -ar 16000 -c:a pcm_s16le"],
		["提取无损 FLAC", "flac", "-vn -c:a flac"],
		["2 倍速重编码", "mp4", "-vf setpts=0.5*PTS -af atempo=2.0 -c:v mpeg4 -q:v 4 -c:a aac -b:a 192k"],
	]:
		var btn := _make_small_btn(str(preset[0]))
		var p_ext: String = str(preset[1])
		var p_args: String = str(preset[2])
		btn.pressed.connect(func() -> void:
			_custom_ext_edit.text = p_ext
			_custom_args_edit.text = p_args
			_refresh_command_preview()
		)
		preset_row.add_child(btn)
	page.add_child(preset_row)

	tabs.add_child(page)


func _build_output_and_preview_section(parent: VBoxContainer) -> void:
	var dir_card := PanelContainer.new()
	dir_card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_WELL, 8, UiTheme.BORDER, 1, 10.0, 6.0, 10.0, 6.0))
	var dir_row := HBoxContainer.new()
	dir_row.add_theme_constant_override("separation", 8)
	dir_card.add_child(dir_row)

	_use_src_dir_chk = CheckBox.new()
	_use_src_dir_chk.text = "保存到源文件目录"
	_use_src_dir_chk.button_pressed = true
	_use_src_dir_chk.toggled.connect(func(_on: bool) -> void:
		_sync_all_control_states()
		_refresh_command_preview()
	)
	dir_row.add_child(_use_src_dir_chk)

	_out_dir_lbl = Label.new()
	_out_dir_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_out_dir_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	_out_dir_lbl.theme_type_variation = &"MutedHint"
	dir_row.add_child(_out_dir_lbl)

	_choose_dir_btn = _make_small_btn("选择目录…")
	_choose_dir_btn.pressed.connect(func() -> void:
		if _out_dir_dialog != null:
			if not _custom_output_dir.is_empty() and DirAccess.dir_exists_absolute(_custom_output_dir):
				_out_dir_dialog.current_dir = _custom_output_dir
			_out_dir_dialog.popup_centered_ratio(0.6)
	)
	dir_row.add_child(_choose_dir_btn)

	_preview_toggle_btn = _make_small_btn("命令预览 ▾")
	_preview_toggle_btn.pressed.connect(func() -> void:
		_preview_box.visible = not _preview_box.visible
		_preview_toggle_btn.text = "命令预览 ▴" if _preview_box.visible else "命令预览 ▾"
		if _preview_box.visible:
			_refresh_command_preview()
	)
	dir_row.add_child(_preview_toggle_btn)
	parent.add_child(dir_card)

	_preview_box = VBoxContainer.new()
	_preview_box.visible = false
	_preview_box.add_theme_constant_override("separation", 6)

	var extra_row := HBoxContainer.new()
	extra_row.add_theme_constant_override("separation", 8)
	var extra_lbl := Label.new()
	extra_lbl.text = "追加 FFmpeg 参数"
	extra_lbl.theme_type_variation = &"MutedHint"
	extra_row.add_child(extra_lbl)
	_extra_args_edit = LineEdit.new()
	_extra_args_edit.placeholder_text = "可选，例如 -threads 4 -map_metadata -1"
	_extra_args_edit.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_extra_args_edit.text_changed.connect(func(_t: String) -> void: _refresh_command_preview())
	extra_row.add_child(_extra_args_edit)
	var copy_cmd_btn := _make_small_btn("复制命令")
	copy_cmd_btn.pressed.connect(func() -> void:
		if DisplayServer.get_name() != "headless" and _cmd_preview_edit != null:
			DisplayServer.clipboard_set(_cmd_preview_edit.text)
	)
	extra_row.add_child(copy_cmd_btn)
	_preview_box.add_child(extra_row)

	_cmd_preview_edit = TextEdit.new()
	_cmd_preview_edit.editable = false
	_cmd_preview_edit.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_cmd_preview_edit.custom_minimum_size = Vector2(0, 62)
	_cmd_preview_edit.add_theme_stylebox_override("read_only", UiTheme.flat(UiTheme.BG_WINDOW, 6, UiTheme.BORDER, 1, 8.0, 6.0, 8.0, 6.0))
	_cmd_preview_edit.add_theme_color_override("font_readonly_color", UiTheme.TEXT_SECONDARY)
	_preview_box.add_child(_cmd_preview_edit)
	parent.add_child(_preview_box)


func _build_progress_and_actions_section(parent: VBoxContainer) -> void:
	var prog_card := PanelContainer.new()
	prog_card.add_theme_stylebox_override("panel", UiTheme.flat(UiTheme.BG_SURFACE, 10, UiTheme.BORDER, 1, 10.0, 8.0, 10.0, 8.0))
	var box := VBoxContainer.new()
	box.add_theme_constant_override("separation", 6)
	prog_card.add_child(box)

	var status_row := HBoxContainer.new()
	status_row.add_theme_constant_override("separation", 8)
	_status_lbl = Label.new()
	_status_lbl.text = "就绪 · 添加文件并选择功能后开始处理"
	_status_lbl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	_status_lbl.text_overrun_behavior = TextServer.OVERRUN_TRIM_ELLIPSIS
	status_row.add_child(_status_lbl)

	_speed_lbl = Label.new()
	_speed_lbl.theme_type_variation = &"MutedHint"
	status_row.add_child(_speed_lbl)
	box.add_child(status_row)

	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 100.0
	_progress_bar.value = 0.0
	_progress_bar.custom_minimum_size = Vector2(0, 16)
	_progress_bar.add_theme_stylebox_override("background", UiTheme.flat(UiTheme.BG_WINDOW, 6, UiTheme.BORDER, 1))
	_progress_bar.add_theme_stylebox_override("fill", UiTheme.flat(UiTheme.ACCENT, 6))
	box.add_child(_progress_bar)

	_log_box = TextEdit.new()
	_log_box.visible = false
	_log_box.editable = false
	_log_box.wrap_mode = TextEdit.LINE_WRAPPING_BOUNDARY
	_log_box.custom_minimum_size = Vector2(0, 108)
	_log_box.add_theme_stylebox_override("read_only", UiTheme.flat(UiTheme.BG_WINDOW, 6, UiTheme.BORDER, 1, 8.0, 6.0, 8.0, 6.0))
	_log_box.add_theme_color_override("font_readonly_color", UiTheme.TEXT_SECONDARY)
	box.add_child(_log_box)

	var action_row := HBoxContainer.new()
	action_row.add_theme_constant_override("separation", 8)

	_log_toggle_btn = _make_small_btn("查看日志")
	_log_toggle_btn.pressed.connect(func() -> void:
		_log_box.visible = not _log_box.visible
		_log_toggle_btn.text = "隐藏日志" if _log_box.visible else "查看日志"
	)
	action_row.add_child(_log_toggle_btn)

	_play_out_btn = _make_small_btn("在 iplay 播放")
	_play_out_btn.visible = false
	_play_out_btn.pressed.connect(func() -> void:
		if not _last_outputs.is_empty():
			play_output_requested.emit(_last_outputs[0])
	)
	action_row.add_child(_play_out_btn)

	_reveal_out_btn = _make_small_btn("定位输出文件")
	_reveal_out_btn.visible = false
	_reveal_out_btn.pressed.connect(func() -> void:
		if not _last_outputs.is_empty():
			reveal_output_requested.emit(_last_outputs[0])
	)
	action_row.add_child(_reveal_out_btn)

	var act_spacer := Control.new()
	act_spacer.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	action_row.add_child(act_spacer)

	_start_btn = Button.new()
	_start_btn.custom_minimum_size = Vector2(148, 34)
	_start_btn.text = "开始处理"
	_start_btn.theme_type_variation = &"PrimaryButton"
	_start_btn.pressed.connect(_on_start_or_cancel_pressed)
	action_row.add_child(_start_btn)
	box.add_child(action_row)

	parent.add_child(prog_card)


func _build_file_dialogs() -> void:
	_add_files_dialog = FileDialog.new()
	_add_files_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILES
	_add_files_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_add_files_dialog.title = "添加音视频文件到批处理队列"
	_add_files_dialog.filters = PackedStringArray([
		"*.mp4,*.mkv,*.mov,*.ts,*.webm,*.avi,*.flv,*.wmv,*.m4v,*.mp3,*.m4a,*.aac,*.flac,*.wav,*.ogg,*.opus ; 音视频文件",
	])
	_add_files_dialog.files_selected.connect(add_input_files)
	add_child(_add_files_dialog)

	_ext_audio_dialog = FileDialog.new()
	_ext_audio_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_ext_audio_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_ext_audio_dialog.title = "选择外挂音频文件"
	_ext_audio_dialog.filters = PackedStringArray([
		"*.mp3,*.m4a,*.aac,*.flac,*.wav,*.ogg,*.opus ; 音频文件",
	])
	_ext_audio_dialog.file_selected.connect(func(p: String) -> void:
		_audio_ext_edit.text = p
		_refresh_command_preview()
	)
	add_child(_ext_audio_dialog)

	_out_dir_dialog = FileDialog.new()
	_out_dir_dialog.file_mode = FileDialog.FILE_MODE_OPEN_DIR
	_out_dir_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_out_dir_dialog.title = "选择工具箱输出目录"
	_out_dir_dialog.dir_selected.connect(func(dir_path: String) -> void:
		_custom_output_dir = dir_path
		_use_src_dir_chk.set_pressed_no_signal(false)
		if not _private_mode:
			output_dir_changed.emit(dir_path)
		_sync_all_control_states()
		_refresh_command_preview()
	)
	add_child(_out_dir_dialog)


func _on_add_current_pressed() -> void:
	if not _get_current_media_cb.is_valid():
		return
	var cur: String = str(_get_current_media_cb.call())
	if cur.is_empty() or not FileAccess.file_exists(cur):
		_status_lbl.text = "当前未播放可导入的本地文件"
		return
	add_input_files(PackedStringArray([cur]))


func _move_selected(delta: int) -> void:
	var sel: PackedInt32Array = _queue_list.get_selected_items()
	if sel.is_empty():
		return
	var idx: int = int(sel[0])
	var target: int = idx + delta
	if target < 0 or target >= _files.size():
		return
	var item: Dictionary = _files[idx]
	_files[idx] = _files[target]
	_files[target] = item
	_refresh_queue_ui(target)
	_refresh_command_preview()


func _on_remove_selected() -> void:
	var sel: PackedInt32Array = _queue_list.get_selected_items()
	if sel.is_empty():
		return
	var idx: int = int(sel[0])
	if idx >= 0 and idx < _files.size():
		_files.remove_at(idx)
	_refresh_queue_ui(mini(idx, _files.size() - 1))
	_sync_preview_for_selected_file()
	_refresh_command_preview()


func _on_clear_queue() -> void:
	_files.clear()
	_refresh_queue_ui()
	_clear_preview()
	_refresh_command_preview()


func _refresh_queue_ui(select_idx: int = -1) -> void:
	_queue_list.clear()
	for idx in range(_files.size()):
		var d: Dictionary = _files[idx]
		var p: String = str(d.get("path", ""))
		var suffix := ""
		if bool(d.get("probing", false)):
			suffix = "  [读取信息中…]"
		else:
			var dur: float = float(d.get("duration", 0.0))
			var w: int = int(d.get("width", 0))
			var h: int = int(d.get("height", 0))
			var meta_parts := PackedStringArray()
			if dur > 0.0:
				meta_parts.append(FfmpegToolbox.format_timecode(dur))
			if w > 0 and h > 0:
				meta_parts.append("%dx%d" % [w, h])
			if not meta_parts.is_empty():
				suffix = "  [%s]" % " · ".join(meta_parts)
		_queue_list.add_item("%d. %s%s" % [idx + 1, p.get_file(), suffix])
		_queue_list.set_item_tooltip(idx, p)
	_queue_count_lbl.text = "%d 项" % _files.size()
	if select_idx >= 0 and select_idx < _queue_list.item_count:
		_queue_list.select(select_idx)
	_sync_queue_buttons()


func _sync_queue_buttons() -> void:
	var running: bool = _toolbox != null and _toolbox.is_running()
	var sel: PackedInt32Array = _queue_list.get_selected_items()
	var idx: int = int(sel[0]) if not sel.is_empty() else -1
	_move_up_btn.disabled = running or idx <= 0
	_move_down_btn.disabled = running or idx < 0 or idx >= _files.size() - 1
	_remove_btn.disabled = running or idx < 0
	_clear_btn.disabled = running or _files.is_empty()
	_add_current_btn.disabled = running or _private_mode


func _sync_all_control_states() -> void:
	var running: bool = _toolbox != null and _toolbox.is_running()
	_sync_queue_buttons()
	_sync_preview_controls_state()

	if _conv_transcode_box != null and _conv_remux_chk != null:
		_conv_transcode_box.visible = not _conv_remux_chk.button_pressed

	if _audio_action_opt != null:
		var aact: String = str(_selected_meta(_audio_action_opt, "extract"))
		_audio_fmt_row.visible = (aact == "extract")
		_audio_ext_row.visible = (aact == "mux")
		_audio_loudnorm_chk.visible = (aact != "strip")

	if _gif_submode_opt != null:
		var gsub: String = str(_selected_meta(_gif_submode_opt, "gif"))
		_gif_opts_row.visible = (gsub == "gif")
		_frame_opts_row.visible = (gsub == "frames")

	if _out_dir_lbl != null and _use_src_dir_chk != null:
		var use_src: bool = _use_src_dir_chk.button_pressed
		_choose_dir_btn.disabled = running or use_src
		if use_src:
			_out_dir_lbl.text = "输出到各源文件所在文件夹（自动防覆盖命名）"
		elif not _custom_output_dir.is_empty():
			_out_dir_lbl.text = "输出目录：" + _custom_output_dir
		else:
			_out_dir_lbl.text = "尚未选择自定义目录（将回退至源文件目录）"

	if _start_btn != null:
		if running:
			_start_btn.text = "取消任务"
			_start_btn.theme_type_variation = &""
			_start_btn.add_theme_stylebox_override("normal", UiTheme.flat(Color("#EF4444"), 8, Color(0, 0, 0, 0), 0, 12.0, 5.0, 12.0, 5.0))
			_start_btn.add_theme_stylebox_override("hover", UiTheme.flat(Color("#DC2626"), 8, Color(0, 0, 0, 0), 0, 12.0, 5.0, 12.0, 5.0))
			_start_btn.add_theme_color_override("font_color", Color.WHITE)
		else:
			_start_btn.text = "开始处理"
			_start_btn.remove_theme_stylebox_override("normal")
			_start_btn.remove_theme_stylebox_override("hover")
			_start_btn.remove_theme_color_override("font_color")
			_start_btn.theme_type_variation = &"PrimaryButton"


func _fill_current_time(target_edit: LineEdit, is_start: bool = true) -> void:
	if not _get_current_time_cb.is_valid():
		return
	var sec: float = float(_get_current_time_cb.call())
	target_edit.text = FfmpegToolbox.format_timecode(maxf(0.0, sec))
	_on_range_edit_changed(is_start)


func _refresh_command_preview() -> void:
	if _cmd_preview_edit == null or _toolbox == null or _preview_box == null or not _preview_box.visible:
		return
	if _files.is_empty():
		_cmd_preview_edit.text = "添加文件后自动预览将执行的 FFmpeg 命令…"
		return
	var cfg: Dictionary = get_active_config()
	if FfmpegToolbox.needs_video_encoder(cfg):
		var codec_pref: String = str(cfg.get("codec", "h264"))
		var quality: String = str(cfg.get("quality", "high"))
		if _toolbox.resolve_encoder_cached(codec_pref, quality).is_empty():
			_toolbox.resolve_encoder_async(codec_pref, quality)
	var plan: Dictionary = _toolbox.build_job_plan(_files, cfg, false)
	var err: String = str(plan.get("error", ""))
	if not err.is_empty():
		_cmd_preview_edit.text = "参数提示：" + err
		return
	var jobs: Array = plan.get("jobs", [])
	if jobs.is_empty():
		_cmd_preview_edit.text = ""
		return
	var first_job: Dictionary = jobs[0]
	var preview: String = FfmpegToolbox.format_command_preview(first_job.get("args", PackedStringArray()))
	if jobs.size() > 1:
		preview += "\n# （批处理共 %d 个任务，其余文件按相同参数依次执行）" % jobs.size()
	_cmd_preview_edit.text = preview


func _on_start_or_cancel_pressed() -> void:
	if _toolbox == null:
		return
	if _toolbox.is_running():
		_toolbox.cancel_batch()
		return
	_last_outputs = PackedStringArray()
	_play_out_btn.visible = false
	_reveal_out_btn.visible = false
	_log_box.text = ""
	var err: String = _toolbox.start_batch(_files, get_active_config())
	if not err.is_empty():
		_status_lbl.text = err
		_speed_lbl.text = ""


func _on_batch_started(total_jobs: int) -> void:
	_progress_bar.value = 0.0
	_status_lbl.text = "正在准备批处理任务（共 %d 项）…" % total_jobs
	_speed_lbl.text = ""
	_play_out_btn.visible = false
	_reveal_out_btn.visible = false
	_sync_all_control_states()


func _on_job_progress(job_index: int, total_jobs: int, file_name: String, ratio: float, speed_text: String, eta_sec: float, log_text: String) -> void:
	var overall: float = ((float(job_index) + clampf(ratio, 0.0, 1.0)) / float(maxi(1, total_jobs))) * 100.0
	_progress_bar.value = clampf(overall, 0.0, 100.0)
	_status_lbl.text = "处理中 (%d/%d)：%s" % [job_index + 1, total_jobs, file_name]
	var parts := PackedStringArray()
	if not speed_text.is_empty():
		parts.append("速度 " + speed_text)
	if eta_sec >= 0.0:
		parts.append("预计剩余 " + FfmpegToolbox.format_timecode(eta_sec))
	_speed_lbl.text = " · ".join(parts)
	if not log_text.is_empty():
		_log_box.text = log_text
		_log_box.scroll_vertical = _log_box.get_line_count()


func _on_batch_finished(success_count: int, fail_count: int, cancelled: bool, outputs: PackedStringArray, last_error: String) -> void:
	_last_outputs = outputs
	_sync_all_control_states()
	if cancelled:
		_status_lbl.text = "任务已取消（已完成 %d 项）" % success_count
		_speed_lbl.text = ""
	elif fail_count == 0:
		_progress_bar.value = 100.0
		_status_lbl.text = "处理完成！共成功导出 %d 项" % success_count
		_speed_lbl.text = outputs[0].get_file() if outputs.size() == 1 else ""
	else:
		_status_lbl.text = "完成 %d 项，失败 %d 项（可展开日志查看详情）" % [success_count, fail_count]
		_speed_lbl.text = ""
		if not last_error.is_empty():
			_log_box.text = last_error
			_log_box.visible = true
			_log_toggle_btn.text = "隐藏日志"

	if not outputs.is_empty():
		var first_out: String = outputs[0]
		var is_dir: bool = DirAccess.dir_exists_absolute(first_out)
		var ext: String = first_out.get_extension().to_lower()
		_play_out_btn.visible = (not is_dir) and (ext in PLAYABLE_EXTENSIONS)
		_reveal_out_btn.visible = true
		_reveal_out_btn.text = "打开输出目录" if is_dir else "定位输出文件"


# ==================== Interactive Video Edit & Trim Preview ====================

func _process(delta: float) -> void:
	if not visible or _preview_media == null or _preview_path.is_empty():
		return
	if _pending_preview_seek >= 0.0 and (Time.get_ticks_msec() - _last_preview_seek_msec) >= 40:
		var seek_target: float = _pending_preview_seek
		_pending_preview_seek = -1.0
		_last_preview_seek_msec = Time.get_ticks_msec()
		_preview_media.seek(seek_target)
		_preview_needs_frame = true

	var interval: float = 0.016 if (_preview_playing or _preview_needs_frame) else 0.08
	_preview_poll_accum += delta
	if _preview_poll_accum < interval:
		return
	_preview_poll_accum = 0.0

	var st: Dictionary = _preview_media.snapshot()
	var loaded: bool = bool(st.get("loaded", false))
	var finished: bool = bool(st.get("finished", false))
	var dur: float = float(st.get("duration", 0.0))
	if dur > 0.0:
		_preview_duration = dur
	var pos: float = float(st.get("position", _preview_pos)) if loaded else _preview_pos
	_preview_pos = clampf(pos, 0.0, _preview_duration) if _preview_duration > 0.0 else maxf(0.0, pos)
	_preview_playing = loaded and not bool(st.get("paused", true))

	if _preview_loop_clip and _is_range_tab():
		var s_sec: float = _get_active_start_sec()
		var e_sec: float = _get_active_effective_end_sec()
		if finished:
			_preview_media.open_file(_preview_path, false)
			if s_sec > 0.05:
				_preview_media.seek(s_sec)
			_preview_needs_frame = true
		elif _preview_playing and e_sec > s_sec + 0.08 and _preview_pos >= e_sec - 0.04:
			_preview_media.seek(s_sec)
			_preview_pos = s_sec
			_preview_needs_frame = true
	elif finished and _preview_playing:
		_preview_playing = false

	var img: Image = _preview_media.next_frame()
	if img != null and img.get_width() > 0 and img.get_height() > 0:
		_preview_raw_image = img
		_apply_preview_image(img)
		_preview_needs_frame = false
		if _pv_empty_lbl != null:
			_pv_empty_lbl.visible = false
	elif loaded and not bool(st.get("video", false)) and _pv_empty_lbl != null:
		_pv_empty_lbl.text = "当前文件为纯音频（支持下方拖动试定位）"
		_pv_empty_lbl.visible = true
		_preview_needs_frame = false

	if _trim_bar != null:
		_trim_bar.duration = _preview_duration
		_trim_bar.position_sec = _preview_pos
	if _pv_time_lbl != null:
		_pv_time_lbl.text = "%s / %s" % [_format_short_time(_preview_pos), _format_short_time(_preview_duration)]
	if _pv_play_btn != null:
		_pv_play_btn.text = "暂停" if _preview_playing else "播放"


func _ensure_preview_media() -> bool:
	if _preview_media != null:
		return true
	if _toolbox == null or not ClassDB.class_exists(&"IplayMedia"):
		return false
	var runtime_dir: String = _toolbox.get_runtime_dir()
	if runtime_dir.is_empty():
		return false
	var m: Object = ClassDB.instantiate(&"IplayMedia")
	var err: String = str(m.start(runtime_dir, true))
	if not err.is_empty():
		return false
	m.set_viewport_size(480, 270)
	_preview_media = m
	return true


func _sync_preview_for_selected_file() -> void:
	if not visible:
		return
	if _files.is_empty():
		_clear_preview()
		return
	var sel: PackedInt32Array = _queue_list.get_selected_items() if _queue_list != null else PackedInt32Array()
	var idx: int = int(sel[0]) if not sel.is_empty() else 0
	if idx < 0 or idx >= _files.size():
		idx = 0
	var entry: Dictionary = _files[idx]
	var path: String = str(entry.get("path", ""))
	if path.is_empty() or not FileAccess.file_exists(path):
		_clear_preview()
		return
	if path == _preview_path and _preview_media != null:
		var known_dur: float = float(entry.get("duration", 0.0))
		if known_dur > 0.0 and _preview_duration <= 0.0:
			_preview_duration = known_dur
		_sync_trim_bar_from_edits()
		_update_preview_badge()
		return
	_load_preview_file(path, float(entry.get("duration", 0.0)))


func _load_preview_file(path: String, fallback_duration: float = 0.0) -> void:
	if not _ensure_preview_media():
		return
	_preview_path = path
	_preview_duration = maxf(0.0, fallback_duration)
	_preview_pos = 0.0
	_preview_playing = false
	_preview_loop_clip = false
	_preview_needs_frame = true
	_preview_raw_image = null
	_pending_preview_seek = -1.0
	if _pv_loop_btn != null:
		_pv_loop_btn.set_pressed_no_signal(false)
	if _pv_rect != null:
		_pv_rect.texture = null
	if _pv_empty_lbl != null:
		_pv_empty_lbl.text = "正在加载预览画面…"
		_pv_empty_lbl.visible = true
	_preview_media.open_file(path, true)
	OS.low_processor_usage_mode = false
	_sync_preview_controls_state()
	_sync_trim_bar_from_edits()
	_update_preview_badge()


func _clear_preview() -> void:
	_preview_path = ""
	_preview_duration = 0.0
	_preview_pos = 0.0
	_preview_playing = false
	_preview_loop_clip = false
	_preview_needs_frame = false
	_preview_raw_image = null
	_pending_preview_seek = -1.0
	if _preview_media != null:
		_preview_media.stop()
	if _pv_rect != null:
		_pv_rect.texture = null
	if _pv_empty_lbl != null:
		_pv_empty_lbl.text = "添加视频后可在此实时预览画面、拖拽剪辑区间"
		_pv_empty_lbl.visible = true
	if _trim_bar != null:
		_trim_bar.duration = 0.0
		_trim_bar.position_sec = 0.0
	if _pv_time_lbl != null:
		_pv_time_lbl.text = "00:00 / 00:00"
	if _pv_loop_btn != null:
		_pv_loop_btn.set_pressed_no_signal(false)
	_sync_preview_controls_state()
	_update_preview_badge()


func _pause_preview() -> void:
	_preview_loop_clip = false
	if _pv_loop_btn != null:
		_pv_loop_btn.set_pressed_no_signal(false)
	if _preview_media != null and _preview_playing:
		_preview_media.toggle_pause()
	_preview_playing = false
	if _pv_play_btn != null:
		_pv_play_btn.text = "播放"


func _on_dialog_visibility_changed() -> void:
	if not visible:
		_pause_preview()


func _on_preview_play_pressed() -> void:
	if _preview_path.is_empty() or _preview_media == null:
		return
	var st: Dictionary = _preview_media.snapshot()
	if bool(st.get("finished", false)) or not bool(st.get("loaded", false)):
		_preview_media.open_file(_preview_path, false)
		if _preview_loop_clip and _is_range_tab():
			var s_sec: float = _get_active_start_sec()
			if s_sec > 0.05:
				_preview_media.seek(s_sec)
		_preview_playing = true
		_preview_needs_frame = true
	else:
		_preview_media.toggle_pause()
		_preview_playing = not _preview_playing
	if _preview_playing:
		OS.low_processor_usage_mode = false
	_pv_play_btn.text = "暂停" if _preview_playing else "播放"


func _step_preview_frame(forward: bool) -> void:
	if _preview_path.is_empty() or _preview_media == null:
		return
	if _preview_playing:
		_pause_preview()
	_preview_media.step_frame(forward)
	_preview_needs_frame = true
	OS.low_processor_usage_mode = false


func _seek_preview(sec: float, immediate: bool = false) -> void:
	if _preview_path.is_empty() or _preview_media == null:
		return
	var clamped: float = clampf(sec, 0.0, _preview_duration) if _preview_duration > 0.0 else maxf(0.0, sec)
	_preview_pos = clamped
	if _trim_bar != null:
		_trim_bar.position_sec = clamped
	if _pv_time_lbl != null:
		_pv_time_lbl.text = "%s / %s" % [_format_short_time(_preview_pos), _format_short_time(_preview_duration)]
	var now: int = Time.get_ticks_msec()
	if immediate or (now - _last_preview_seek_msec) >= 40:
		_pending_preview_seek = -1.0
		_last_preview_seek_msec = now
		_preview_media.seek(clamped)
		_preview_needs_frame = true
		OS.low_processor_usage_mode = false
	else:
		_pending_preview_seek = clamped


func _on_trim_bar_seek(sec: float) -> void:
	_seek_preview(sec, false)


func _on_trim_bar_range_changed(s_sec: float, e_sec: float, active_handle: String) -> void:
	var s_edit: LineEdit = _active_start_edit()
	var e_edit: LineEdit = _active_end_edit()
	_syncing_range_edits = true
	if s_edit != null:
		s_edit.text = FfmpegToolbox.format_timecode(s_sec)
	if e_edit != null:
		e_edit.text = "" if e_sec <= 0.0 else FfmpegToolbox.format_timecode(e_sec)
	_syncing_range_edits = false
	_update_preview_badge()
	_refresh_command_preview()
	var scrub_target: float = s_sec if active_handle == "start" else (e_sec if e_sec > 0.0 else _preview_duration)
	_seek_preview(scrub_target, false)


func _on_preview_mark_in() -> void:
	var s_edit: LineEdit = _active_start_edit()
	if s_edit == null or _preview_path.is_empty():
		return
	var cur: float = _preview_pos
	var e_sec: float = _get_active_end_sec()
	if e_sec > 0.0 and cur >= e_sec - 0.1:
		cur = maxf(0.0, e_sec - 0.1)
	_syncing_range_edits = true
	s_edit.text = FfmpegToolbox.format_timecode(cur)
	_syncing_range_edits = false
	_sync_trim_bar_from_edits()
	_refresh_command_preview()


func _on_preview_mark_out() -> void:
	var e_edit: LineEdit = _active_end_edit()
	if e_edit == null or _preview_path.is_empty():
		return
	var s_sec: float = _get_active_start_sec()
	var cur: float = maxf(s_sec + 0.1, _preview_pos)
	if _preview_duration > 0.0:
		cur = minf(cur, _preview_duration)
	_syncing_range_edits = true
	e_edit.text = FfmpegToolbox.format_timecode(cur)
	_syncing_range_edits = false
	_sync_trim_bar_from_edits()
	_refresh_command_preview()


func _on_preview_loop_toggled(enabled: bool) -> void:
	_preview_loop_clip = enabled
	if _preview_path.is_empty() or _preview_media == null:
		_preview_loop_clip = false
		if _pv_loop_btn != null:
			_pv_loop_btn.set_pressed_no_signal(false)
		return
	if enabled:
		var s_sec: float = _get_active_start_sec()
		_seek_preview(s_sec, true)
		if not _preview_playing:
			_on_preview_play_pressed()
	else:
		_pause_preview()


func _on_range_edit_changed(is_start: bool) -> void:
	if _syncing_range_edits:
		return
	_sync_trim_bar_from_edits()
	_refresh_command_preview()
	if _preview_path.is_empty():
		return
	if is_start:
		var s_sec: float = _get_active_start_sec()
		_seek_preview(s_sec, true)
	else:
		var e_sec: float = _get_active_end_sec()
		if e_sec > 0.0:
			_seek_preview(e_sec, true)


func _is_range_tab() -> bool:
	return _tabs != null and (_tabs.current_tab == 1 or _tabs.current_tab == 4)


func _active_start_edit() -> LineEdit:
	if _tabs == null:
		return null
	if _tabs.current_tab == 1:
		return _trim_start_edit
	if _tabs.current_tab == 4:
		return _gif_start_edit
	return null


func _active_end_edit() -> LineEdit:
	if _tabs == null:
		return null
	if _tabs.current_tab == 1:
		return _trim_end_edit
	if _tabs.current_tab == 4:
		return _gif_end_edit
	return null


func _get_active_start_sec() -> float:
	var ed: LineEdit = _active_start_edit()
	if ed == null:
		return 0.0
	return maxf(0.0, FfmpegToolbox.parse_timecode(ed.text))


func _get_active_end_sec() -> float:
	var ed: LineEdit = _active_end_edit()
	if ed == null:
		return -1.0
	return FfmpegToolbox.parse_timecode(ed.text)


func _get_active_effective_end_sec() -> float:
	var e_sec: float = _get_active_end_sec()
	if e_sec > 0.0:
		return minf(e_sec, _preview_duration) if _preview_duration > 0.0 else e_sec
	return _preview_duration


func _sync_preview_controls_state() -> void:
	var has_file: bool = not _preview_path.is_empty()
	var is_range: bool = _is_range_tab()
	if _pv_play_btn != null:
		_pv_play_btn.disabled = not has_file
	if _pv_step_back_btn != null:
		_pv_step_back_btn.disabled = not has_file
	if _pv_step_fwd_btn != null:
		_pv_step_fwd_btn.disabled = not has_file
	if _pv_mark_in_btn != null:
		_pv_mark_in_btn.visible = is_range
		_pv_mark_in_btn.disabled = not has_file
	if _pv_mark_out_btn != null:
		_pv_mark_out_btn.visible = is_range
		_pv_mark_out_btn.disabled = not has_file
	if _pv_loop_btn != null:
		_pv_loop_btn.visible = is_range
		_pv_loop_btn.disabled = not has_file
		if not is_range and _preview_loop_clip:
			_preview_loop_clip = false
			_pv_loop_btn.set_pressed_no_signal(false)
	if _trim_bar != null:
		_trim_bar.show_range = is_range


func _sync_trim_bar_from_edits() -> void:
	if _trim_bar == null:
		return
	var is_range: bool = _is_range_tab()
	_trim_bar.show_range = is_range
	_trim_bar.duration = _preview_duration
	if is_range:
		_trim_bar.start_sec = _get_active_start_sec()
		_trim_bar.end_sec = _get_active_end_sec()
	_update_preview_badge()


func _active_preview_transform() -> String:
	if _tabs == null or _tabs.current_tab != 0 or _conv_remux_chk == null or _conv_remux_chk.button_pressed:
		return "none"
	return str(_selected_meta(_conv_transform_opt, "none"))


func _apply_preview_image(src: Image) -> void:
	if _pv_rect == null or src == null:
		return
	var xform: String = _active_preview_transform()
	var display_img: Image = src
	if xform != "none":
		display_img = src.duplicate()
		if xform == "cw90":
			display_img.rotate_90(CLOCKWISE)
		elif xform == "ccw90":
			display_img.rotate_90(COUNTERCLOCKWISE)
		elif xform == "rot180":
			display_img.rotate_180()
		elif xform == "hflip":
			display_img.flip_x()
	if _preview_texture == null or _preview_texture.get_width() != display_img.get_width() or _preview_texture.get_height() != display_img.get_height():
		_preview_texture = ImageTexture.create_from_image(display_img)
		_pv_rect.texture = _preview_texture
	else:
		_preview_texture.update(display_img)


func _reapply_preview_transform() -> void:
	if _preview_raw_image != null:
		_apply_preview_image(_preview_raw_image)
	_update_preview_badge()


func _update_preview_badge() -> void:
	if _pv_badge_lbl == null:
		return
	if _preview_path.is_empty():
		_pv_badge_lbl.text = "未选择视频"
		return
	if _is_range_tab():
		var s_sec: float = _get_active_start_sec()
		var e_sec: float = _get_active_effective_end_sec()
		var span: float = maxf(0.0, e_sec - s_sec) if e_sec > s_sec else 0.0
		if span > 0.0:
			_pv_badge_lbl.text = "剪辑区间 %s → %s（%.1fs）" % [_format_short_time(s_sec), _format_short_time(e_sec), span]
		else:
			_pv_badge_lbl.text = _preview_path.get_file()
		return
	var xform: String = _active_preview_transform()
	var xform_names := {"cw90": "顺时针 90°", "ccw90": "逆时针 90°", "rot180": "旋转 180°", "hflip": "水平镜像"}
	if xform_names.has(xform):
		_pv_badge_lbl.text = "%s · 预览：%s" % [_preview_path.get_file(), str(xform_names[xform])]
	else:
		_pv_badge_lbl.text = _preview_path.get_file()


static func _format_short_time(sec: float) -> String:
	var clamped: float = maxf(0.0, sec)
	var total: int = int(floor(clamped))
	@warning_ignore("integer_division")
	var hh: int = total / 3600
	@warning_ignore("integer_division")
	var mm: int = (total / 60) % 60
	var ss: int = total % 60
	var tenths: int = int(floor((clamped - float(total)) * 10.0))
	if hh > 0:
		return "%d:%02d:%02d.%d" % [hh, mm, ss, tenths]
	return "%02d:%02d.%d" % [mm, ss, tenths]


func _wrap_field(label_text: String, ctrl: Control) -> VBoxContainer:
	var box := VBoxContainer.new()
	box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_theme_constant_override("separation", 4)
	var lbl := Label.new()
	lbl.text = label_text
	lbl.theme_type_variation = &"MutedHint"
	box.add_child(lbl)
	ctrl.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	box.add_child(ctrl)
	return box


func _make_small_btn(label_text: String) -> Button:
	var btn := Button.new()
	btn.text = label_text
	btn.custom_minimum_size = Vector2(0, 26)
	return btn


func _selected_meta(opt: OptionButton, fallback: Variant) -> Variant:
	if opt == null or opt.selected < 0 or opt.selected >= opt.item_count:
		return fallback
	var meta: Variant = opt.get_item_metadata(opt.selected)
	return meta if meta != null else fallback

