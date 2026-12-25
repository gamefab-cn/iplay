extends Control

const Playlist = preload("res://playlist.gd")
const UiTheme = preload("res://ui_theme.gd")
const DisplayScale = preload("res://display_scale.gd")
const VideoShaders = preload("res://video_shaders.gd")
const SubtitleModels = preload("res://subtitle_models.gd")
const LiveSubtitles = preload("res://live_subtitles.gd")
const SubtitleDialog = preload("res://subtitle_dialog.gd")
const SubtitleStyleDialog = preload("res://subtitle_style_dialog.gd")
const MediaInfoDialog = preload("res://media_info_dialog.gd")
const ScreenRecorder = preload("res://screen_recorder.gd")
const RecorderDialog = preload("res://recorder_dialog.gd")
const FfmpegToolbox = preload("res://ffmpeg_toolbox.gd")
const ToolboxDialog = preload("res://toolbox_dialog.gd")
const BtManager = preload("res://bt_manager.gd")
const PRIVATE_MODE_FLAG := "user://private-mode"
const SOFTWARE_DECODE_FLAG := "user://software-decode"
const ENHANCE_MODE_FILE := "user://enhance-mode"
const PLAYBACK_STATE_PATH := "user://playback-state.json"
const TOOLBOX_CONFIG_PATH := "user://toolbox-config.json"
const PLAYBACK_STATE_SAVE_INTERVAL := 5.0
const ENHANCE_MODES := ["off", "clear", "cinema", "super", "soft"]
const ASPECT_MODES := [
	["auto", "自动（原始比例）"],
	["16:9", "16:9 宽屏"],
	["21:9", "21:9 电影宽银幕"],
	["4:3", "4:3 传统"],
	["fill", "铺满裁剪（去黑边）"],
]
const VOLUME_PRESETS: Array[float] = [50.0, 100.0, 125.0, 150.0, 200.0]
const AUDIO_EXTENSIONS := ["mp3", "wav", "flac", "ogg", "m4a", "aac", "opus"]
const VIDEO_CLICK_DELAY := 0.25
const SUBTITLE_MENU_STYLE_ID := 998
const SUBTITLE_MENU_MANAGE_ID := 999
const SUBTITLE_PREVIEW_SAMPLE := "示例字幕 · 按住可拖动到任意位置"
const SPEED_PRESETS: Array[float] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0, 3.0]
const SPEED_MIN := 0.25
const SPEED_MAX := 4.0
const SPEED_STEP := 0.25
const TEMP_BOOST_SPEED := 2.0
const TEMP_BOOST_HOLD_DELAY := 0.28
const FULLSCREEN_IDLE_HIDE_DELAY := 2.5
const FULLSCREEN_UI_FADE_DURATION := 0.18
const CTX_PLAY_PAUSE := 1
const CTX_PREV := 2
const CTX_NEXT := 3
const CTX_OPEN := 4
const CTX_HWDEC := 5
const CTX_ALWAYS_ON_TOP := 6
const CTX_MEDIA_INFO := 7
const CTX_REVEAL_FILE := 8
const CTX_SCREENSHOT := 9
const CTX_FULLSCREEN := 10
const CTX_RECORD_SCREEN := 11
const CTX_TOOLBOX := 12
const CTX_OPEN_BT := 13
const CTX_VIDEO_ROTATE := 100
const CTX_VIDEO_FLIP_H := 101
const CTX_VIDEO_RESET := 102
const CTX_AUDIO_MUTE := 200
const CTX_AUDIO_VOL_BASE := 210
const CTX_AUDIO_TRACK_BASE := 300
const CTX_SUB_TRACK_OFF := 400
const CTX_SUB_TRACK_BASE := 401
const CTX_SUB_LOAD_FILE := 480
const CTX_SUB_DELAY_MINUS := 481
const CTX_SUB_DELAY_PLUS := 482
const CTX_SUB_DELAY_RESET := 483
const CTX_SUB_AI_BASE := 500
const CTX_SUB_STYLE := 598
const CTX_SUB_MODELS := 599
const CTX_SUBMENU_VIDEO := 900
const CTX_SUBMENU_SPEED := 901
const CTX_SUBMENU_ENHANCE := 902
const CTX_SUBMENU_AUDIO := 903
const CTX_SUBMENU_SUB := 904
const CTX_SEP_1 := 910
const CTX_SEP_2 := 911
const CTX_SEP_3 := 912
const REPO_URL := "https://github.com/gamefab-cn/iplay"

@onready var _margin: MarginContainer = %Margin
@onready var _layout: VBoxContainer = %Layout
@onready var _viewport: PanelContainer = %Viewport
@onready var _control_deck: PanelContainer = %ControlDeck
@onready var _fullscreen_deck_slot: MarginContainer = %FullscreenDeckSlot
@onready var _idle_overlay: MarginContainer = %IdleOverlay
@onready var _emblem_icon: TextureRect = %EmblemIcon
@onready var _status: Label = %Status
@onready var _status_sub: Label = %StatusSub
@onready var _shortcut_hints: HBoxContainer = %ShortcutHints
@onready var _repo_link: Button = %RepoLink
@onready var _privacy_corner: Label = %PrivacyCorner
@onready var _open_button: Button = %Open
@onready var _play_button: Button = %Play
@onready var _picture: TextureRect = %Picture
@onready var _position: HSlider = %Position
@onready var _time: Label = %Time
@onready var _files = %Files
@onready var _private_files = %PrivateFiles
@onready var _queue_panel: PanelContainer = %QueuePanel
@onready var _queue_count: Label = %QueueCount
@onready var _queue_list = %QueueList
@onready var _controls: HBoxContainer = %Controls
@onready var _previous: Button = %Previous
@onready var _next: Button = %Next
@onready var _add: Button = %AddFiles
@onready var _remove: Button = %RemoveItem
@onready var _repeat: OptionButton = %RepeatMode
@onready var _shuffle: CheckButton = %Shuffle
@onready var _frame_back: Button = %FrameBack
@onready var _frame_forward: Button = %FrameForward
@onready var _screenshot: Button = %Screenshot
@onready var _record_button: Button = %RecordScreen
@onready var _toolbox_button: Button = %Toolbox
@onready var _fullscreen: Button = %Fullscreen
@onready var _decode_mode: Button = %DecodeMode
@onready var _enhance: Button = %Enhance
@onready var _subtitle_button: Button = %Subtitle
@onready var _speed_button: Button = %Speed
@onready var _notice: Label = %Notice
@onready var _subtitle_layer: Control = %SubtitleLayer
@onready var _subtitle_caption: Label = %SubtitleCaption

var _icons: Dictionary = {}
var _queue := Playlist.new()
var _selected := 0
var _home := ""
var _adding := false
var _private := false
var _hwdec_enabled := true
var _hwdec_fallback := false
var _hwdec_active := ""
var _warned_hwdec_generation := -1
var _hwdec_switched_by_user := false
var _enhance_mode := "off"
var _playback_speed := 1.0
var _speed_menu: PopupMenu
var _right_key_down := false
var _right_hold_elapsed := 0.0
var _temp_speed_boost := false
var _aspect_mode := "auto"
var _video_rotate := 0
var _video_flip_h := false
var _volume := 100.0
var _muted := false
var _sub_delay := 0.0
var _always_on_top := false
var _media_info_dialog: AcceptDialog
var _subtitle_file_dialog: FileDialog
var _context_menu: PopupMenu
var _ctx_video_menu: PopupMenu
var _ctx_speed_menu: PopupMenu
var _ctx_enhance_menu: PopupMenu
var _ctx_audio_menu: PopupMenu
var _ctx_sub_menu: PopupMenu
var _ctx_audio_track_ids: Array[int] = []
var _ctx_sub_track_ids: Array[int] = []
var _runtime_dir := ""
var _subtitle_config: Dictionary = {}
var _subtitle_lang := "off"
var _pending_subtitle_lang := ""
var _live_subtitles: Node
var _subtitle_menu: PopupMenu
var _subtitle_dialog: AcceptDialog
var _subtitle_style_dialog: AcceptDialog
var _subtitle_style_box: StyleBoxFlat
var _subtitle_previewing := false
var _subtitle_dragging := false
var _subtitle_drag_offset := Vector2.ZERO
var _recorder: ScreenRecorder
var _recorder_dialog: RecorderDialog
var _toolbox: FfmpegToolbox
var _toolbox_dialog: ToolboxDialog
var _toolbox_output_dir := ""
var _bt_manager: Node
var _bt_dialog: ConfirmationDialog
var _bt_input: LineEdit
var _bt_stats: Dictionary = {}
var _bt_private_warned := false
var _bt_last_paused := false
var _region_selecting := false
var _native_pill_active := false
var _recorder_config: Dictionary = {}
var _pending_record_config: Dictionary = {}
var _pre_record_window_mode := Window.MODE_WINDOWED
var _last_recorded_path := ""
var _record_done_bar: PanelContainer
var _record_done_label: Label
var _record_done_version := 0
var _open_error := ""
var _advanced_automatically := false
var _handled_end := false
var _regular_resume_position := 0.0
var _regular_resume_id := 0
var _pending_resume := 0.0

var _media: Object
var _texture: Texture2D
var _rd_texture: Texture2DRD
var _rd_texture_rid: RID
var _rd_texture_size := Vector2i.ZERO
var _path := ""
var _state: Dictionary = {}
var _poll_elapsed := 0.0
var _state_save_elapsed := 0.0
var _dragging := false
var _space_down := false
var _frame_stepping := false
var _windowed_mode := Window.MODE_WINDOWED
var _fullscreen_active := false
var _fullscreen_ui_visible := true
var _fullscreen_idle_elapsed := 0.0
var _fullscreen_deck_style: StyleBoxFlat
var _fullscreen_ui_tween: Tween
var _last_mouse_pos := Vector2(-1.0, -1.0)
var _notice_version := 0
var _video_click_version := 0
var _ui_scale := 1.0
var _applying_scale := false


func _ready() -> void:
	_icons = UiTheme.create_icons()
	theme = UiTheme.build_theme(_icons)
	_files.setup(theme, _icons)
	_private_files.setup(theme, _icons)
	_apply_icons()
	UiTheme.populate_shortcut_hints(_shortcut_hints)

	var window := get_window()
	_apply_display_scale(DisplayScale.detect_scale(window), true)
	_fullscreen.pressed.connect(_toggle_fullscreen)
	_repo_link.pressed.connect(func() -> void:
		if DisplayServer.get_name() != "headless":
			OS.shell_open(REPO_URL)
	)
	_viewport.gui_input.connect(_video_input)
	window.size_changed.connect(_on_window_size_changed)
	window.dpi_changed.connect(_sync_display_scale)
	window.focus_entered.connect(_sync_display_scale)
	_update_fullscreen_controls()
	if not ClassDB.class_exists("IplayMedia"):
		_show_startup_error("播放扩展尚未构建，请先运行 scripts/build.py。")
		return
	var media: Object = ClassDB.instantiate("IplayMedia")
	var runtime_dir := OS.get_executable_path().get_base_dir()
	if OS.has_feature("editor"):
		runtime_dir = ProjectSettings.globalize_path("res://bin")
	var headless := DisplayServer.get_name() == "headless"
	var shader_dir: String = VideoShaders.prepare_shader_dir()
	if not shader_dir.is_empty():
		media.set_shader_directory(shader_dir)
	var error: String = ""
	if headless:
		error = media.start(runtime_dir, true)
	else:
		var start_on_render := func() -> String:
			var rd: RenderingDevice = RenderingServer.get_rendering_device()
			if rd != null:
				var d3d12_dev: int = int(rd.get_driver_resource(RenderingDevice.DRIVER_RESOURCE_LOGICAL_DEVICE, RID(), 0))
				var d3d12_queue: int = int(rd.get_driver_resource(RenderingDevice.DRIVER_RESOURCE_COMMAND_QUEUE, RID(), 0))
				return media.start_d3d12(runtime_dir, false, d3d12_dev, d3d12_queue)
			return media.start(runtime_dir, false)
		if RenderingServer.is_on_render_thread():
			error = str(start_on_render.call())
		else:
			var result: Array = [""]
			RenderingServer.call_on_render_thread(func() -> void: result[0] = start_on_render.call())
			error = str(result[0])
	if not error.is_empty():
		_show_startup_error(error)
		return
	_media = media
	_runtime_dir = runtime_dir
	_picture.resized.connect(_sync_video_viewport_size)
	_sync_video_viewport_size()
	_sync_video_viewport_size.call_deferred()
	if headless:
		_hwdec_enabled = false
	elif FileAccess.file_exists(SOFTWARE_DECODE_FLAG):
		_hwdec_enabled = false
		_media.set_hardware_decoding(false)
	else:
		_hwdec_enabled = true
	_decode_mode.set_pressed_no_signal(_hwdec_enabled)
	_decode_mode.toggled.connect(_set_hardware_decoding)
	_enhance_mode = "off" if headless else _load_enhance_mode()
	if _enhance_mode != "off":
		var enhance_error: String = _media.set_enhance_mode(_enhance_mode)
		if not enhance_error.is_empty():
			_enhance_mode = "off"
	_enhance.pressed.connect(_cycle_enhance_mode)
	_setup_subtitles(headless)
	_setup_bt(headless)
	_setup_speed()
	_setup_recorder(headless)
	_setup_toolbox(headless)
	_setup_context_menu()
	_update_fullscreen_controls()
	_home = OS.get_environment("USERPROFILE")
	if _home.is_empty() or not DirAccess.dir_exists_absolute(_home):
		_home = OS.get_user_data_dir()
	_files.current_dir = _home
	if not headless:
		_files.load_state()
	_open_button.pressed.connect(_choose_file)
	_play_button.pressed.connect(_toggle_play)
	_frame_back.pressed.connect(func() -> void: _step_frame(false))
	_frame_forward.pressed.connect(func() -> void: _step_frame(true))
	_screenshot.pressed.connect(_take_screenshot)
	_record_button.pressed.connect(_trigger_record_action)
	_toolbox_button.pressed.connect(_open_toolbox_dialog)
	_files.files_selected.connect(_receive_files)
	_private_files.files_selected.connect(func(paths: PackedStringArray) -> void: _open_private_file(paths[0]))
	%Private.toggled.connect(_set_private)
	%QueueToggle.toggled.connect(func(_open: bool) -> void:
		_update_fullscreen_controls()
		_save_playback_state()
	)
	_queue_list.item_selected.connect(_select_queue_item)
	_queue_list.item_activated.connect(func(index: int) -> void: _play_selected(_queue.entries[index]))
	_queue_list.reorder_requested.connect(_reorder_queue)
	_add.pressed.connect(func() -> void: _choose_file(true))
	_remove.pressed.connect(_remove_selected)
	_previous.pressed.connect(func() -> void: _step_queue(-1))
	_next.pressed.connect(func() -> void: _step_queue(1))
	for label in ["顺序播放", "列表循环", "单曲循环"]:
		_repeat.add_item(label)
	_repeat.select(0)
	_repeat.item_selected.connect(_set_repeat)
	_shuffle.toggled.connect(_set_shuffle)
	_refresh_queue()
	get_window().files_dropped.connect(_files_dropped)
	get_window().focus_exited.connect(func() -> void:
		_space_down = false
		_end_temp_speed_boost()
		_set_cursor_hidden(false)
	)
	_position.drag_started.connect(func() -> void: _dragging = true)
	_position.drag_ended.connect(_seek_after_drag)
	_position.value_changed.connect(_seek_with_keyboard)
	if not headless:
		_load_playback_state()
	if FileAccess.file_exists(PRIVATE_MODE_FLAG):
		%Private.set_pressed_no_signal(true)
		_set_private(true, false)
	var arguments := _collect_startup_media_args()
	if _private and not arguments.is_empty():
		_open_private_file(arguments[0])
	else:
		_receive_files(arguments)


func _collect_startup_media_args() -> PackedStringArray:
	var user_args := OS.get_cmdline_user_args()
	if not user_args.is_empty():
		return user_args
	var collected := PackedStringArray()
	var skip_next := false
	var flags_with_value := [
		"--path", "--log-file", "--quit-after", "--main-pack", "--rendering-driver",
		"--rendering-method", "--display-driver", "--audio-driver", "--position",
		"--resolution", "--screen", "--script", "--scene", "--locale", "--user-data-dir",
	]
	for raw_arg in OS.get_cmdline_args():
		var arg: String = str(raw_arg)
		if skip_next:
			skip_next = false
			continue
		if arg == "--":
			break
		if arg in flags_with_value:
			skip_next = true
			continue
		if arg.begins_with("-"):
			continue
		var ext: String = arg.get_extension().to_lower()
		if ext in ["pck", "tscn", "scn", "gd", "godot"]:
			continue
		if FileAccess.file_exists(arg) or arg.to_lower().begins_with("magnet:"):
			collected.append(arg)
	return collected


func _exit_tree() -> void:
	_set_cursor_hidden(false)
	if _media != null:
		_save_playback_state()
	OS.low_processor_usage_mode = true
	if _bt_manager != null:
		_bt_manager.shutdown()
		_bt_manager = null
	if _live_subtitles != null:
		_live_subtitles.shutdown()
		_live_subtitles = null
	if _toolbox_dialog != null:
		_toolbox_dialog.shutdown()
	if _toolbox != null:
		_toolbox.shutdown()
		_toolbox = null
	if _recorder != null:
		_recorder.shutdown()
		_recorder = null
	if _picture != null:
		_picture.texture = null
	_texture = null
	if _rd_texture != null:
		_rd_texture.texture_rd_rid = RID()
		_rd_texture = null
	var rd_rid: RID = _rd_texture_rid
	_rd_texture_rid = RID()
	_rd_texture_size = Vector2i.ZERO
	if _media == null:
		return
	var media_ref: Object = _media
	_media = null
	if bool(media_ref.is_gpu()):
		RenderingServer.call_on_render_thread(func() -> void:
			if rd_rid.is_valid():
				var rd: RenderingDevice = RenderingServer.get_rendering_device()
				if rd != null:
					rd.free_rid(rd_rid)
			media_ref.shutdown()
		)
	else:
		media_ref.shutdown()


func _apply_icons() -> void:
	_play_button.icon = _icons["play"]
	_previous.icon = _icons["prev"]
	_next.icon = _icons["next"]
	_frame_back.icon = _icons["frame_back"]
	_frame_forward.icon = _icons["frame_forward"]
	_screenshot.icon = _icons["camera"]
	_record_button.icon = _icons["record"]
	_toolbox_button.icon = _icons["toolbox"]
	_fullscreen.icon = _icons["fullscreen"]
	_decode_mode.icon = _icons["hwdec"]
	_enhance.icon = _icons["enhance"]
	_subtitle_button.icon = _icons["subtitle"]
	_speed_button.icon = _icons["speed"]
	%Private.icon = _icons["shield"]
	%QueueToggle.icon = _icons["playlist"]
	_open_button.icon = _icons["folder"]
	_add.icon = _icons["plus"]
	_remove.icon = _icons["trash"]
	_shuffle.icon = _icons["shuffle"]
	_emblem_icon.texture = _icons["emblem_ice"]
	_repo_link.icon = _icons["github"]


func _set_stage_status(title: String, show_stage: bool, subtitle: String = "", show_shortcuts: bool = false) -> void:
	_status.text = title
	_status.visible = show_stage
	_status_sub.text = subtitle
	_status_sub.visible = show_stage and not subtitle.is_empty()
	_shortcut_hints.visible = show_stage and show_shortcuts
	_repo_link.visible = show_stage and (show_shortcuts or (_private and _path.is_empty()))
	_idle_overlay.visible = show_stage


func _show_startup_error(message: String) -> void:
	push_error(message)
	_set_stage_status(message, true)
	_open_button.disabled = true
	_toolbox_button.disabled = true
	_decode_mode.disabled = true
	_enhance.disabled = true
	_subtitle_button.disabled = true
	_speed_button.disabled = true
	%Private.disabled = true
	%QueueToggle.disabled = true
	_add.disabled = true
	_remove.disabled = true
	set_process(false)


func _choose_file(append: bool = false) -> void:
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	if _private:
		_private_files.open(_home, available)
	else:
		_adding = append
		_files.open(_home, available, append)


func _receive_files(files: PackedStringArray) -> void:
	if files.is_empty() or _private:
		return
	var local_files := PackedStringArray()
	var bt_source := ""
	for f in files:
		if BtManager.is_bt_source(f) and not BtManager.is_bt_uri(f):
			if bt_source.is_empty():
				bt_source = f
		else:
			local_files.append(f)
	if not bt_source.is_empty():
		_open_bt_source(bt_source)
		if local_files.is_empty():
			return
	if local_files.is_empty():
		return
	if _adding and not _queue.entries.is_empty():
		_queue.append(local_files)
		_refresh_queue()
		_save_playback_state()
		return

	_queue.replace(local_files)
	_selected = _queue.entries[0]
	_play_selected(_selected)


func _files_dropped(files: PackedStringArray) -> void:
	if files.is_empty():
		return
	if _private:
		_open_private_file(files[0])
		return
	_adding = _queue_panel.visible and _queue_panel.get_global_rect().has_point(get_global_mouse_position())
	_receive_files(files)


func _open_private_file(path: String) -> void:
	if not _private:
		return
	if BtManager.is_bt_source(path) and not BtManager.is_bt_uri(path):
		_open_bt_source(path)
	else:
		_start_media(path)


func _start_media(path: String, automatic: bool = false, paused: bool = false) -> void:
	_end_temp_speed_boost()
	_video_click_version += 1
	_path = path
	_frame_stepping = false
	_advanced_automatically = automatic
	_handled_end = false
	_pending_resume = 0.0
	_sub_delay = 0.0
	_bt_stats.clear()
	_bt_last_paused = paused
	if _media != null:
		_media.set_subtitle_delay(0.0)
	if not _private:
		if _queue.current == _regular_resume_id:
			_pending_resume = _regular_resume_position
		_regular_resume_id = 0
		_regular_resume_position = 0.0
	_state = {"loading": true}
	_dragging = false
	_hwdec_fallback = false
	_hwdec_active = ""
	_hwdec_switched_by_user = false
	_update_decode_button()
	var is_bt := BtManager.is_bt_uri(path)
	var display_title := _display_title_for_path(path)
	get_window().title = "iplay · 隐私模式" if _private else "iplay · " + display_title
	if not paused:
		_picture.texture = null
	_texture = null
	_notice.hide()
	_subtitle_caption.hide()
	_subtitle_caption.text = ""
	_update_video_tools()
	_set_stage_status("正在缓冲 BT 流…" if is_bt else "正在打开…", not paused, display_title if not _private else "")
	_play_button.disabled = true
	_position.editable = false
	var target_open_path := path
	if is_bt:
		if _bt_manager == null:
			_open_error = "BT 流媒体组件未就绪"
		else:
			target_open_path = _bt_manager.get_stream_url(path)
			if target_open_path.is_empty():
				_open_error = "BT 流地址无效或引擎已停止"
			else:
				_bt_manager.set_active_stream(path, paused)
				_open_error = _media.open_file(target_open_path, paused)
				if _open_error.is_empty():
					_bt_manager.request_matching_subtitle(path)
	else:
		if _bt_manager != null:
			_bt_manager.set_active_stream("", true)
		_open_error = _media.open_file(path, paused) if FileAccess.file_exists(path) else "找不到文件"
	if not _open_error.is_empty():
		_media.stop()
		if _live_subtitles != null:
			_live_subtitles.clear_media()
	elif _live_subtitles != null:
		_live_subtitles.set_media(target_open_path)
	_poll_elapsed = 0.10


func _stop_media() -> void:
	_end_temp_speed_boost()
	_video_click_version += 1
	_media.stop()
	if _live_subtitles != null:
		_live_subtitles.clear_media()
	if _bt_manager != null:
		_bt_manager.set_active_stream("", true)
	_bt_stats.clear()
	_path = ""
	_frame_stepping = false
	_notice.hide()
	_subtitle_caption.hide()
	_subtitle_caption.text = ""
	_state.clear()
	_open_error = ""
	_pending_resume = 0.0
	_hwdec_fallback = false
	_hwdec_active = ""
	_hwdec_switched_by_user = false
	_warned_hwdec_generation = -1
	_update_decode_button()
	_picture.texture = null
	_texture = null
	_dragging = false
	get_window().title = "iplay · 隐私模式" if _private else "iplay"
	if _private:
		_set_stage_status("隐私模式 · 请选择本地文件或种子", true, "单独播放，不加入播放列表或保留本地记录")
	else:
		_set_stage_status("拖入媒体 / 种子，或点击打开文件", true, "支持 MP4 · MKV · MOV · WebM · 音频 · .torrent / 磁力链接", true)
	_update_controls()


func _set_private(enabled: bool, persist: bool = true) -> void:
	if enabled and not _private and not _path.is_empty():
		var regular_state: Dictionary = _media.snapshot()
		_regular_resume_id = _queue.current if regular_state.get("loaded", false) and not BtManager.is_bt_uri(_path) else 0
		_regular_resume_position = float(regular_state.get("position", 0.0))
	_private = enabled
	if _bt_manager != null:
		_bt_manager.on_privacy_changed(enabled)
	if enabled:
		if _region_selecting:
			_region_selecting = false
			if _recorder != null:
				_recorder.close_native_region_selector()
		if _recorder != null and _recorder.is_busy():
			_recorder.shutdown()
			_on_recorder_state_changed(ScreenRecorder.STATE_IDLE)
		if _recorder_dialog != null and _recorder_dialog.visible:
			_recorder_dialog.hide()
		if _record_done_bar != null:
			_record_done_bar.hide()
	_viewport.theme_type_variation = &"VideoViewportPrivate" if enabled else &"VideoViewport"
	_position.theme_type_variation = &"PrivacySlider" if enabled else &""
	_privacy_corner.visible = enabled
	_emblem_icon.texture = _icons["emblem_privacy"] if enabled else _icons["emblem_ice"]
	%Private.icon = _icons["shield_lock"] if enabled else _icons["shield"]
	_update_record_button()
	_update_fullscreen_controls()
	_stop_media()
	_refresh_queue()
	if enabled and persist:
		_save_playback_state()
	if persist and not _save_private_mode(enabled):
		_set_stage_status("无法保存隐私模式设置，本次切换仅在当前会话生效", true)


func _save_private_mode(enabled: bool) -> bool:
	return _save_flag(PRIVATE_MODE_FLAG, enabled)


func _save_flag(flag_path: String, enabled: bool) -> bool:
	# The marker contains no media metadata. Its presence represents an enabled setting.
	if enabled:
		var flag := FileAccess.open(flag_path, FileAccess.WRITE)
		if flag == null:
			return false
		flag.close()
		return true
	return not FileAccess.file_exists(flag_path) or DirAccess.remove_absolute(flag_path) == OK


func _save_playback_state(path: String = PLAYBACK_STATE_PATH) -> bool:
	if path == PLAYBACK_STATE_PATH and DisplayServer.get_name() == "headless":
		return false
	var raw_items: PackedStringArray = _queue.ordered_paths()
	var items := PackedStringArray()
	var current_idx: int = -1
	var raw_current_idx: int = _queue.current_index()
	if _private or _path.is_empty():
		if _regular_resume_id != 0 and _queue.entries.has(_regular_resume_id):
			raw_current_idx = _queue.entries.find(_regular_resume_id)
	for i in range(raw_items.size()):
		if BtManager.is_bt_uri(raw_items[i]):
			continue
		if i == raw_current_idx:
			current_idx = items.size()
		items.append(raw_items[i])
	var position: float = 0.0
	if _private:
		if _regular_resume_id != 0 and _queue.entries.has(_regular_resume_id):
			position = maxf(_regular_resume_position, 0.0)
	elif _path.is_empty():
		if _regular_resume_id != 0 and _queue.entries.has(_regular_resume_id):
			position = maxf(_regular_resume_position, 0.0)
	elif _media != null and not BtManager.is_bt_uri(_path):
		var snap: Dictionary = _media.snapshot()
		if bool(snap.get("loaded", false)) and not bool(snap.get("finished", false)):
			position = maxf(float(snap.get("position", 0.0)), 0.0)
		elif _pending_resume > 0.0:
			position = _pending_resume
	var payload: Dictionary = {
		"entries": Array(items),
		"current_index": current_idx,
		"position": position,
		"repeat": int(_queue.repeat),
		"shuffled": bool(_queue.shuffled),
		"queue_open": bool(%QueueToggle.button_pressed),
	}
	var file := FileAccess.open(path, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(JSON.stringify(payload, "\t"))
	file.close()
	return true


func _load_playback_state(path: String = PLAYBACK_STATE_PATH) -> bool:
	if not FileAccess.file_exists(path):
		return false
	var raw: String = FileAccess.get_file_as_string(path)
	if raw.is_empty():
		return false
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return false
	var data: Dictionary = parsed
	var repeat_mode: int = clampi(int(data.get("repeat", 0)), 0, 2)
	_queue.repeat = repeat_mode as Playlist.RepeatMode
	_repeat.select(repeat_mode)

	var shuffled_mode: bool = bool(data.get("shuffled", false))
	_shuffle.set_pressed_no_signal(shuffled_mode)

	var queue_open: bool = bool(data.get("queue_open", false))
	%QueueToggle.set_pressed_no_signal(queue_open)
	_update_fullscreen_controls()

	var saved_entries: Variant = data.get("entries", [])
	var saved_index: int = int(data.get("current_index", -1))
	var valid_paths := PackedStringArray()
	var mapped_index: int = -1
	if saved_entries is Array:
		var entries_arr: Array = saved_entries
		for i in range(entries_arr.size()):
			var entry_path: String = str(entries_arr[i])
			if not entry_path.is_empty() and FileAccess.file_exists(entry_path):
				if i == saved_index:
					mapped_index = valid_paths.size()
				valid_paths.append(entry_path)

	_queue.replace(valid_paths)
	_queue.set_shuffle(shuffled_mode)
	if valid_paths.is_empty():
		_selected = 0
		_regular_resume_id = 0
		_regular_resume_position = 0.0
	elif mapped_index >= 0 and mapped_index < _queue.entries.size():
		var active_id: int = _queue.entries[mapped_index]
		_queue.activate(active_id)
		_selected = active_id
		_regular_resume_id = active_id
		_regular_resume_position = maxf(float(data.get("position", 0.0)), 0.0)
	else:
		_selected = _queue.entries[0]
		_regular_resume_id = 0
		_regular_resume_position = 0.0
	_refresh_queue()
	_update_controls()
	return true


func _set_hardware_decoding(enabled: bool, persist: bool = true) -> void:
	if _media == null:
		return
	var error: String = _media.set_hardware_decoding(enabled)
	if not error.is_empty():
		_decode_mode.set_pressed_no_signal(_hwdec_enabled)
		_show_notice("无法切换解码模式：" + error, true)
		return
	_hwdec_enabled = enabled
	_hwdec_fallback = false
	_hwdec_active = ""
	_warned_hwdec_generation = -1
	_hwdec_switched_by_user = true
	if persist and DisplayServer.get_name() != "headless" and not _save_flag(SOFTWARE_DECODE_FLAG, not enabled):
		_show_notice("无法保存解码模式设置，本次切换仅在当前会话生效", true)
		_update_decode_button()
		return
	_update_decode_button()
	if not enabled:
		_show_notice("已切换为软件解码")
	elif bool(_state.get("video", false)):
		_show_notice("已切换为硬件解码，不兼容时将自动回退软解")
	else:
		_show_notice("已切换为硬件解码")


func _update_decode_button() -> void:
	var compact: bool = _is_compact_layout()
	_decode_mode.custom_minimum_size = Vector2(32 if compact else 0, 32)
	if _hwdec_fallback and _hwdec_enabled:
		_decode_mode.theme_type_variation = &"WarningPillButton"
		if _icons.has("warn"):
			_decode_mode.icon = _icons["warn"]
		_decode_mode.text = "" if compact else "回退软解"
		_decode_mode.tooltip_text = "当前视频或设备不兼容硬件解码，已自动回退软解（点击切换为纯软解）"
	elif _hwdec_enabled:
		_decode_mode.theme_type_variation = &"TogglePillButton"
		if _icons.has("hwdec"):
			_decode_mode.icon = _icons["hwdec"]
		_decode_mode.text = "" if compact else "硬解"
		_decode_mode.tooltip_text = ("当前使用硬件解码（%s），点击切换为软解" % _hwdec_active) if not _hwdec_active.is_empty() else "已启用硬件解码（不兼容时自动回退软解），点击切换为软解"
	else:
		_decode_mode.theme_type_variation = &"TogglePillButton"
		if _icons.has("swdec"):
			_decode_mode.icon = _icons["swdec"]
		_decode_mode.text = "" if compact else "软解"
		_decode_mode.tooltip_text = "当前使用软件解码，点击切换为硬解"

	if _state.get("video", false):
		var renderer_id: String = str(_state.get("renderer", ""))
		var renderer_label: String = "Direct3D 12" if renderer_id == "d3d12" else ("OpenGL" if renderer_id == "opengl" else "软件渲染")
		_decode_mode.tooltip_text += "\n%s · 渲染丢帧 %d" % [renderer_label, _state.get("video_drops", 0)]


func _load_enhance_mode() -> String:
	if not FileAccess.file_exists(ENHANCE_MODE_FILE):
		return "off"
	var file := FileAccess.open(ENHANCE_MODE_FILE, FileAccess.READ)
	if file == null:
		return "off"
	var saved: String = file.get_as_text().strip_edges()
	file.close()
	return saved if saved in ENHANCE_MODES else "off"


func _save_enhance_mode(mode: String) -> bool:
	if mode == "off":
		return not FileAccess.file_exists(ENHANCE_MODE_FILE) or DirAccess.remove_absolute(ENHANCE_MODE_FILE) == OK
	var file := FileAccess.open(ENHANCE_MODE_FILE, FileAccess.WRITE)
	if file == null:
		return false
	file.store_string(mode)
	file.close()
	return true


func _cycle_enhance_mode() -> void:
	var idx: int = ENHANCE_MODES.find(_enhance_mode)
	var next_mode: String = ENHANCE_MODES[(idx + 1) % ENHANCE_MODES.size()]
	_set_enhance_mode(next_mode, true)


func _set_enhance_mode(mode: String, persist: bool = true) -> void:
	if _media == null:
		return
	var error: String = _media.set_enhance_mode(mode)
	if not error.is_empty():
		_update_enhance_button()
		_show_notice("无法切换画质增强：" + error, true)
		return
	_enhance_mode = mode
	if persist and DisplayServer.get_name() != "headless" and not _save_enhance_mode(mode):
		_show_notice("无法保存画质增强设置，本次切换仅在当前会话生效", true)
		_update_enhance_button()
		return
	_update_enhance_button()
	var gpu: bool = bool(_media.is_gpu())
	match mode:
		"clear":
			_show_notice("画质增强：清晰（GPU 去色带 + AMD CAS 锐化）" if gpu else "画质增强：清晰（自适应锐化 + 去色带）")
		"cinema":
			_show_notice("画质增强：影院（GPU 锐化 + 对比度与色彩增强）" if gpu else "画质增强：影院（锐化 + 对比度与色彩增强）")
		"super":
			_show_notice("画质增强：RAVU 超分（RAVU-Lite-AR 2× 梯度自适应超分 + GPU 去色带）" if gpu else "画质增强：超分（强效自适应锐化 + 去色带）")
		"soft":
			_show_notice("画质增强：护眼（GPU 去色带 + 柔和调色）" if gpu else "画质增强：护眼（去色带 + 柔和调色）")
		_:
			_show_notice("画质模式：原画（GPU 零拷贝渲染 + HDR 色调映射）" if gpu else "画质模式：原画（无滤镜）")


func _update_enhance_button() -> void:
	var compact: bool = _is_compact_layout()
	var gpu: bool = _media != null and bool(_media.is_gpu())
	_enhance.custom_minimum_size = Vector2(32 if compact else 0, 32)
	_enhance.set_pressed_no_signal(_enhance_mode != "off")
	match _enhance_mode:
		"clear":
			_enhance.text = "" if compact else "清晰"
			_enhance.tooltip_text = ("当前画质：清晰（GPU 去色带 + AMD CAS 锐化），点击或按 E 切换" if gpu else "当前画质：清晰（自适应锐化 + 去色带），点击或按 E 切换")
		"cinema":
			_enhance.text = "" if compact else "影院"
			_enhance.tooltip_text = ("当前画质：影院（GPU 锐化 + 对比度与色彩增强），点击或按 E 切换" if gpu else "当前画质：影院（锐化 + 对比度与色彩增强），点击或按 E 切换")
		"super":
			_enhance.text = "" if compact else "超分"
			_enhance.tooltip_text = ("当前画质：RAVU 超分（RAVU-Lite-AR 2× 梯度自适应超分 + GPU 去色带），点击或按 E 切换" if gpu else "当前画质：超分（强效自适应锐化 + 去色带），点击或按 E 切换")
		"soft":
			_enhance.text = "" if compact else "护眼"
			_enhance.tooltip_text = ("当前画质：护眼（GPU 去色带 + 柔和调色），点击或按 E 切换" if gpu else "当前画质：护眼（去色带 + 柔和调色），点击或按 E 切换")
		_:
			_enhance.text = "" if compact else "原画"
			_enhance.tooltip_text = ("当前画质：原画（GPU 高质量缩放 + HDR 色调映射），点击或按 E 切换画质增强" if gpu else "当前画质：原画（无滤镜），点击或按 E 切换画质增强")


func _setup_subtitles(headless: bool) -> void:
	_live_subtitles = LiveSubtitles.new()
	add_child(_live_subtitles)
	_live_subtitles.setup(_media, _runtime_dir)
	_live_subtitles.status_changed.connect(_show_notice)

	_subtitle_menu = PopupMenu.new()
	_subtitle_menu.id_pressed.connect(_on_subtitle_menu_selected)
	add_child(_subtitle_menu)

	_subtitle_dialog = SubtitleDialog.new()
	_subtitle_dialog.models_updated.connect(_on_subtitle_models_updated)
	add_child(_subtitle_dialog)

	_subtitle_style_dialog = SubtitleStyleDialog.new()
	_subtitle_style_dialog.style_changed.connect(_on_subtitle_style_changed)
	_subtitle_style_dialog.style_committed.connect(_on_subtitle_style_committed)
	_subtitle_style_dialog.dialog_closed.connect(_on_subtitle_style_dialog_closed)
	add_child(_subtitle_style_dialog)

	_subtitle_caption.gui_input.connect(_on_subtitle_caption_input)
	_subtitle_caption.resized.connect(_layout_subtitle_caption)
	_subtitle_layer.resized.connect(_layout_subtitle_caption)

	_subtitle_button.pressed.connect(_open_subtitle_menu)
	_subtitle_config = SubtitleModels.load_config()
	_apply_subtitle_style(_subtitle_config, false)
	_rebuild_subtitle_menu()

	var saved_lang: String = "off" if headless else str(_subtitle_config.get("target_lang", "off"))
	if saved_lang != "off" and _has_required_subtitle_models(saved_lang):
		_apply_subtitle_language(saved_lang, false, false)
	else:
		_subtitle_lang = "off"
		_update_subtitle_button()


func _rebuild_subtitle_menu() -> void:
	if _subtitle_menu == null:
		return
	_subtitle_menu.clear()
	for i in range(SubtitleModels.TARGET_LANGUAGES.size()):
		var entry: Dictionary = SubtitleModels.TARGET_LANGUAGES[i]
		var code: String = str(entry.get("code", "off"))
		var label: String = str(entry.get("label", code))
		_subtitle_menu.add_radio_check_item(label, i)
		_subtitle_menu.set_item_checked(i, code == _subtitle_lang)
		if i == 0:
			_subtitle_menu.add_separator()
	_subtitle_menu.add_separator()
	_subtitle_menu.add_item("字幕样式与位置…", SUBTITLE_MENU_STYLE_ID)
	_subtitle_menu.add_item("离线模型管理 / 下载…", SUBTITLE_MENU_MANAGE_ID)


func _open_subtitle_menu() -> void:
	if _subtitle_menu == null:
		return
	_subtitle_button.set_pressed_no_signal(_subtitle_lang != "off")
	_rebuild_subtitle_menu()
	_subtitle_menu.reset_size()
	var btn_rect: Rect2 = _subtitle_button.get_global_rect()
	var menu_size: Vector2 = Vector2(_subtitle_menu.get_contents_minimum_size())
	var pos := Vector2(btn_rect.position.x, maxf(8.0, btn_rect.position.y - menu_size.y - 6.0))
	_subtitle_menu.position = Vector2i(roundi(pos.x), roundi(pos.y))
	_subtitle_menu.popup()


func _on_subtitle_menu_selected(id: int) -> void:
	if id == SUBTITLE_MENU_STYLE_ID:
		_open_subtitle_style_dialog()
		return
	if id == SUBTITLE_MENU_MANAGE_ID:
		_open_subtitle_models_dialog()
		return
	if id < 0 or id >= SubtitleModels.TARGET_LANGUAGES.size():
		return
	var entry: Dictionary = SubtitleModels.TARGET_LANGUAGES[id]
	var code: String = str(entry.get("code", "off"))
	_select_subtitle_language(code)


func _has_required_subtitle_models(lang_code: String) -> bool:
	if lang_code == "off":
		return true
	var w_path: String = SubtitleModels.resolve_whisper_model(_subtitle_config, _runtime_dir)
	if w_path.is_empty():
		return false
	if SubtitleModels.needs_translator(lang_code):
		var t_path: String = SubtitleModels.resolve_translator_model(_subtitle_config, _runtime_dir)
		if t_path.is_empty():
			return false
	return true


func _select_subtitle_language(lang_code: String, persist: bool = true) -> void:
	if not SubtitleModels.is_valid_language(lang_code):
		return
	if lang_code == "off":
		_pending_subtitle_lang = ""
		_apply_subtitle_language("off", persist, true)
		return
	if not _has_required_subtitle_models(lang_code):
		_pending_subtitle_lang = lang_code
		_subtitle_config["target_lang"] = lang_code
		if persist and DisplayServer.get_name() != "headless":
			SubtitleModels.save_config(_subtitle_config)
		_update_subtitle_button()
		var info: Dictionary = SubtitleModels.get_language_info(lang_code)
		_show_notice("开启离线翻译字幕（%s）前需先准备本地模型" % str(info.get("label", lang_code)), true)
		_open_subtitle_models_dialog()
		return
	_pending_subtitle_lang = ""
	_apply_subtitle_language(lang_code, persist, true)


func _apply_subtitle_language(lang_code: String, persist: bool = true, announce: bool = true) -> void:
	_subtitle_lang = lang_code
	_subtitle_config["target_lang"] = lang_code
	if persist and DisplayServer.get_name() != "headless":
		SubtitleModels.save_config(_subtitle_config)
	_update_subtitle_button()
	_rebuild_subtitle_menu()
	if lang_code == "off":
		if not _subtitle_previewing:
			_subtitle_caption.hide()
			_subtitle_caption.text = ""
		if _live_subtitles != null:
			_live_subtitles.configure("off", "", "")
		if announce:
			_show_notice("已关闭实时离线翻译字幕")
		return
	var w_path: String = SubtitleModels.resolve_whisper_model(_subtitle_config, _runtime_dir)
	var t_path: String = SubtitleModels.resolve_translator_model(_subtitle_config, _runtime_dir)
	if _live_subtitles != null:
		_live_subtitles.configure(lang_code, w_path, t_path)
		if not _path.is_empty():
			_live_subtitles.set_media(_path, float(_state.get("duration", 0.0)))
	if announce:
		var info: Dictionary = SubtitleModels.get_language_info(lang_code)
		_show_notice("已开启离线实时字幕：%s" % str(info.get("label", lang_code)))


func _open_subtitle_models_dialog() -> void:
	if _subtitle_dialog == null:
		return
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	_subtitle_dialog.open_manager(_runtime_dir, _subtitle_config, available)


func _open_subtitle_style_dialog() -> void:
	if _subtitle_style_dialog == null:
		return
	_subtitle_previewing = true
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	_subtitle_style_dialog.open_style_dialog(_subtitle_config, available)
	_show_subtitle_text(_subtitle_caption.text if (_subtitle_caption.visible and not _subtitle_caption.text.is_empty()) else SUBTITLE_PREVIEW_SAMPLE)


func _on_subtitle_style_changed(style: Dictionary) -> void:
	_apply_subtitle_style(style, false)


func _on_subtitle_style_committed(style: Dictionary) -> void:
	_apply_subtitle_style(style, true)


func _on_subtitle_style_dialog_closed() -> void:
	_subtitle_previewing = false
	if _subtitle_caption.text == SUBTITLE_PREVIEW_SAMPLE:
		_subtitle_caption.hide()
		_subtitle_caption.text = ""


func _apply_subtitle_style(source: Dictionary, persist: bool = false) -> void:
	var style: Dictionary = SubtitleModels.normalize_style(source)
	for key in style.keys():
		_subtitle_config[key] = style[key]
	if _subtitle_style_box == null:
		_subtitle_style_box = UiTheme.flat(Color(0.03, 0.05, 0.08, 0.80), 8, Color(1.0, 1.0, 1.0, 0.12), 1, 16.0, 7.0, 16.0, 7.0, 8, 0.55)
		_subtitle_caption.add_theme_stylebox_override("normal", _subtitle_style_box)
	var text_hex: String = str(style["text_color"])
	var text_alpha: float = float(style["text_alpha"])
	var bg_alpha: float = float(style["bg_alpha"])
	var font_size: int = int(style["font_size"])

	var text_col := Color.html(text_hex)
	text_col.a = text_alpha
	_subtitle_caption.add_theme_color_override("font_color", text_col)
	_subtitle_caption.add_theme_color_override("font_outline_color", Color(0.0, 0.0, 0.0, 0.85 * text_alpha))
	_subtitle_caption.add_theme_font_size_override("font_size", font_size)

	if bg_alpha <= 0.01:
		_subtitle_style_box.draw_center = false
		_subtitle_style_box.bg_color = Color(0.03, 0.05, 0.08, 0.0)
		_subtitle_style_box.border_width_left = 0
		_subtitle_style_box.border_width_top = 0
		_subtitle_style_box.border_width_right = 0
		_subtitle_style_box.border_width_bottom = 0
		_subtitle_style_box.shadow_size = 0
	else:
		_subtitle_style_box.draw_center = true
		_subtitle_style_box.bg_color = Color(0.03, 0.05, 0.08, bg_alpha)
		_subtitle_style_box.border_width_left = 1
		_subtitle_style_box.border_width_top = 1
		_subtitle_style_box.border_width_right = 1
		_subtitle_style_box.border_width_bottom = 1
		_subtitle_style_box.border_color = Color(1.0, 1.0, 1.0, 0.12 * bg_alpha)
		_subtitle_style_box.shadow_size = 8
		_subtitle_style_box.shadow_color = Color(0.0, 0.0, 0.0, 0.55 * bg_alpha)

	if persist and DisplayServer.get_name() != "headless":
		SubtitleModels.save_config(_subtitle_config)
	_layout_subtitle_caption()


func _layout_subtitle_caption() -> void:
	if _subtitle_caption == null or _subtitle_layer == null or _subtitle_dragging:
		return
	var layer_size: Vector2 = _subtitle_layer.size
	if layer_size.x <= 0.0 or layer_size.y <= 0.0:
		return
	var max_w: float = clampf(layer_size.x * 0.84, 240.0, 760.0)
	_subtitle_caption.custom_minimum_size = Vector2(max_w, 0.0)
	_subtitle_caption.reset_size()
	var caption_size: Vector2 = _subtitle_caption.size
	if caption_size.x <= 0.0 or caption_size.y <= 0.0:
		caption_size = _subtitle_caption.get_combined_minimum_size()
	var pos_x: float = float(_subtitle_config.get("pos_x", SubtitleModels.DEFAULT_POS_X))
	var pos_y: float = float(_subtitle_config.get("pos_y", SubtitleModels.DEFAULT_POS_Y))
	_subtitle_caption.position = SubtitleModels.compute_caption_top_left(layer_size, caption_size, pos_x, pos_y)


func _on_subtitle_caption_input(event: InputEvent) -> void:
	if not _subtitle_caption.visible:
		return
	if event is InputEventMouseButton and event.button_index == MOUSE_BUTTON_LEFT:
		var mb: InputEventMouseButton = event
		if mb.pressed:
			_subtitle_caption.accept_event()
			_video_click_version += 1
			if mb.double_click:
				_subtitle_dragging = false
				_subtitle_config["pos_x"] = SubtitleModels.DEFAULT_POS_X
				_subtitle_config["pos_y"] = SubtitleModels.DEFAULT_POS_Y
				if _subtitle_style_dialog != null:
					_subtitle_style_dialog.sync_position(SubtitleModels.DEFAULT_POS_X, SubtitleModels.DEFAULT_POS_Y)
				if DisplayServer.get_name() != "headless":
					SubtitleModels.save_config(_subtitle_config)
				_layout_subtitle_caption()
				_show_notice("已重置字幕位置")
				return
			_subtitle_dragging = true
			_subtitle_drag_offset = _subtitle_layer.get_local_mouse_position() - _subtitle_caption.position
		elif _subtitle_dragging:
			_subtitle_caption.accept_event()
			_subtitle_dragging = false
			var norm: Vector2 = SubtitleModels.compute_normalized_pos(
				_subtitle_layer.size, _subtitle_caption.size, _subtitle_caption.position, true
			)
			_subtitle_config["pos_x"] = norm.x
			_subtitle_config["pos_y"] = norm.y
			if _subtitle_style_dialog != null:
				_subtitle_style_dialog.sync_position(norm.x, norm.y)
			if DisplayServer.get_name() != "headless":
				SubtitleModels.save_config(_subtitle_config)
			_layout_subtitle_caption()
	elif event is InputEventMouseMotion and _subtitle_dragging:
		_subtitle_caption.accept_event()
		var target_top_left: Vector2 = _subtitle_layer.get_local_mouse_position() - _subtitle_drag_offset
		var norm_live: Vector2 = SubtitleModels.compute_normalized_pos(
			_subtitle_layer.size, _subtitle_caption.size, target_top_left, false
		)
		_subtitle_caption.position = SubtitleModels.compute_caption_top_left(
			_subtitle_layer.size, _subtitle_caption.size, norm_live.x, norm_live.y
		)


func _show_subtitle_text(line: String) -> void:
	_subtitle_caption.text = line
	if not _subtitle_caption.visible:
		_subtitle_caption.show()
	_layout_subtitle_caption()


func _on_subtitle_models_updated(new_config: Dictionary) -> void:
	_subtitle_config["whisper_model"] = str(new_config.get("whisper_model", ""))
	_subtitle_config["translator_model"] = str(new_config.get("translator_model", ""))
	var desired: String = _pending_subtitle_lang if not _pending_subtitle_lang.is_empty() else str(_subtitle_config.get("target_lang", "off"))
	if desired != "off" and _has_required_subtitle_models(desired):
		_pending_subtitle_lang = ""
		_apply_subtitle_language(desired, true, true)
	else:
		_update_subtitle_button()


func _update_subtitle_button() -> void:
	var compact: bool = _is_compact_layout()
	var active: bool = _subtitle_lang != "off"
	_subtitle_button.custom_minimum_size = Vector2(32 if compact else 0, 32)
	_subtitle_button.set_pressed_no_signal(active)
	var info: Dictionary = SubtitleModels.get_language_info(_subtitle_lang)
	_subtitle_button.text = "" if compact else str(info.get("short", "字幕"))
	if active:
		_subtitle_button.tooltip_text = "实时离线字幕：%s（点击或按 T 切换目标语种与样式）" % str(info.get("label", _subtitle_lang))
	else:
		_subtitle_button.tooltip_text = "实时离线语音翻译字幕（点击或按 T 选择目标语种与样式）"


func _update_subtitle_caption(ready: bool, position: float, duration: float) -> void:
	if _live_subtitles == null or not _live_subtitles.is_active() or not ready:
		if _subtitle_previewing:
			_show_subtitle_text(SUBTITLE_PREVIEW_SAMPLE)
		elif _subtitle_caption.visible:
			_subtitle_caption.hide()
			_subtitle_caption.text = ""
		return
	_live_subtitles.update_playback(position, duration)
	var line: String = _live_subtitles.get_subtitle_at(position)
	if line.is_empty():
		if _subtitle_previewing:
			_show_subtitle_text(SUBTITLE_PREVIEW_SAMPLE)
		elif _subtitle_caption.visible:
			_subtitle_caption.hide()
			_subtitle_caption.text = ""
	else:
		_show_subtitle_text(line)


func _setup_speed() -> void:
	_speed_menu = PopupMenu.new()
	_speed_menu.id_pressed.connect(_on_speed_menu_selected)
	add_child(_speed_menu)
	_speed_button.pressed.connect(_open_speed_menu)
	_speed_button.gui_input.connect(_on_speed_button_gui_input)
	_playback_speed = 1.0
	_rebuild_speed_menu()
	_update_speed_button()


func _format_speed(rate: float) -> String:
	var rounded: float = snappedf(rate, 0.01)
	if is_equal_approx(rounded * 10.0, roundf(rounded * 10.0)):
		return "%.1fx" % rounded
	return "%.2fx" % rounded


func _rebuild_speed_menu() -> void:
	if _speed_menu == null:
		return
	_speed_menu.clear()
	for i in range(SPEED_PRESETS.size()):
		var rate: float = SPEED_PRESETS[i]
		var label: String = _format_speed(rate) + ("（正常）" if is_equal_approx(rate, 1.0) else "")
		_speed_menu.add_radio_check_item(label, i)
		_speed_menu.set_item_checked(i, is_equal_approx(_playback_speed, rate))


func _open_speed_menu() -> void:
	if _speed_menu == null:
		return
	_update_speed_button()
	_rebuild_speed_menu()
	_speed_menu.reset_size()
	var btn_rect: Rect2 = _speed_button.get_global_rect()
	var menu_size: Vector2 = Vector2(_speed_menu.get_contents_minimum_size())
	var pos := Vector2(btn_rect.position.x, maxf(8.0, btn_rect.position.y - menu_size.y - 6.0))
	_speed_menu.position = Vector2i(roundi(pos.x), roundi(pos.y))
	_speed_menu.popup()


func _on_speed_menu_selected(id: int) -> void:
	if id < 0 or id >= SPEED_PRESETS.size():
		return
	_set_playback_speed(SPEED_PRESETS[id])


func _on_speed_button_gui_input(event: InputEvent) -> void:
	if _media == null or _speed_button.disabled:
		return
	if event is InputEventMouseButton and event.pressed:
		var mb: InputEventMouseButton = event
		if mb.button_index == MOUSE_BUTTON_WHEEL_UP:
			_speed_button.accept_event()
			_step_playback_speed(1)
		elif mb.button_index == MOUSE_BUTTON_WHEEL_DOWN:
			_speed_button.accept_event()
			_step_playback_speed(-1)


func _set_playback_speed(rate: float, announce: bool = true) -> void:
	if _media == null:
		return
	_end_temp_speed_boost(false)
	var target: float = clampf(snappedf(rate, 0.01), SPEED_MIN, SPEED_MAX)
	var error: String = str(_media.set_speed(target))
	if not error.is_empty():
		_update_speed_button()
		_show_notice("无法设置播放速度：" + error, true)
		return
	_playback_speed = target
	_rebuild_speed_menu()
	_update_speed_button()
	if announce:
		_show_notice("播放速度：%s" % _format_speed(_playback_speed))


func _step_playback_speed(direction: int) -> void:
	if _media == null or direction == 0:
		return
	var target: float = _playback_speed
	if direction > 0:
		var found := false
		for rate in SPEED_PRESETS:
			if rate > _playback_speed + 0.01:
				target = rate
				found = true
				break
		if not found:
			target = minf(SPEED_MAX, _playback_speed + SPEED_STEP)
	else:
		var found := false
		for i in range(SPEED_PRESETS.size() - 1, -1, -1):
			var rate: float = SPEED_PRESETS[i]
			if rate < _playback_speed - 0.01:
				target = rate
				found = true
				break
		if not found:
			target = maxf(SPEED_MIN, _playback_speed - SPEED_STEP)
	_set_playback_speed(target)


func _start_temp_speed_boost() -> void:
	if _media == null or _temp_speed_boost:
		return
	var boost_rate: float = maxf(TEMP_BOOST_SPEED, _playback_speed)
	var error: String = str(_media.set_speed(boost_rate))
	if not error.is_empty():
		return
	_temp_speed_boost = true
	_update_speed_button()
	_notice_version += 1
	_notice.theme_type_variation = &"NoticePill"
	_notice.text = "» %s 倍速播放中" % _format_speed(boost_rate)
	_notice.show()


func _end_temp_speed_boost(restore_media: bool = true) -> void:
	_right_key_down = false
	_right_hold_elapsed = 0.0
	if not _temp_speed_boost:
		return
	_temp_speed_boost = false
	if restore_media and _media != null:
		_media.set_speed(_playback_speed)
	_update_speed_button()
	_notice_version += 1
	_notice.hide()


func _update_speed_button() -> void:
	if _speed_button == null:
		return
	var compact: bool = _is_compact_layout()
	var active_rate: float = maxf(TEMP_BOOST_SPEED, _playback_speed) if _temp_speed_boost else _playback_speed
	var is_modified: bool = not is_equal_approx(active_rate, 1.0)
	_speed_button.custom_minimum_size = Vector2(46 if compact else 0, 32)
	_speed_button.set_pressed_no_signal(is_modified)
	_speed_button.text = _format_speed(active_rate) if is_modified else ("1x" if compact else "倍速")
	_speed_button.tooltip_text = "当前播放速度：%s（点击或滚轮调速，[ / ] 增减，\\ 重置 1.0x，长按 → 临时 2.0x）" % _format_speed(active_rate)


func _setup_context_menu() -> void:
	_media_info_dialog = MediaInfoDialog.new()
	add_child(_media_info_dialog)

	_subtitle_file_dialog = FileDialog.new()
	_subtitle_file_dialog.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_subtitle_file_dialog.access = FileDialog.ACCESS_FILESYSTEM
	_subtitle_file_dialog.title = "选择本地外挂字幕文件"
	_subtitle_file_dialog.filters = PackedStringArray(["*.srt,*.ass,*.ssa,*.vtt,*.sub ; 字幕文件"])
	_subtitle_file_dialog.file_selected.connect(_on_external_subtitle_selected)
	add_child(_subtitle_file_dialog)

	_context_menu = PopupMenu.new()
	_context_menu.id_pressed.connect(_on_context_menu_selected)
	add_child(_context_menu)

	_ctx_video_menu = PopupMenu.new()
	_ctx_video_menu.name = "VideoSubMenu"
	_ctx_video_menu.id_pressed.connect(_on_ctx_video_selected)
	_context_menu.add_child(_ctx_video_menu)

	_ctx_speed_menu = PopupMenu.new()
	_ctx_speed_menu.name = "SpeedSubMenu"
	_ctx_speed_menu.id_pressed.connect(_on_speed_menu_selected)
	_context_menu.add_child(_ctx_speed_menu)

	_ctx_enhance_menu = PopupMenu.new()
	_ctx_enhance_menu.name = "EnhanceSubMenu"
	_ctx_enhance_menu.id_pressed.connect(_on_ctx_enhance_selected)
	_context_menu.add_child(_ctx_enhance_menu)

	_ctx_audio_menu = PopupMenu.new()
	_ctx_audio_menu.name = "AudioSubMenu"
	_ctx_audio_menu.id_pressed.connect(_on_ctx_audio_selected)
	_context_menu.add_child(_ctx_audio_menu)

	_ctx_sub_menu = PopupMenu.new()
	_ctx_sub_menu.name = "SubSubMenu"
	_ctx_sub_menu.id_pressed.connect(_on_ctx_sub_selected)
	_context_menu.add_child(_ctx_sub_menu)


func _format_track_label(track: Dictionary, fallback_prefix: String) -> String:
	var tid: int = int(track.get("id", 0))
	var title_val: String = str(track.get("title", "")).strip_edges()
	var lang_val: String = str(track.get("lang", "")).strip_edges()
	var codec_val: String = str(track.get("codec", "")).strip_edges()
	var ext_val: bool = bool(track.get("external", false))
	var parts := PackedStringArray()
	if not title_val.is_empty():
		parts.append(title_val)
	if not lang_val.is_empty() and lang_val != title_val:
		parts.append(lang_val)
	if not codec_val.is_empty():
		parts.append(codec_val.to_upper())
	if ext_val:
		parts.append("外挂")
	if parts.is_empty():
		return "%s #%d" % [fallback_prefix, tid]
	return "#%d %s" % [tid, " · ".join(parts)]


func _rebuild_context_menu() -> void:
	if _context_menu == null:
		return
	var loaded_now: bool = bool(_state.get("loaded", false))
	var playing_now: bool = loaded_now and not bool(_state.get("paused", true))
	var has_video: bool = bool(_state.get("video", false))
	var tracks: Array = _media.get_tracks() if (_media != null and loaded_now) else []

	# 1. Video submenu (aspect, fill, rotate, flip)
	_ctx_video_menu.clear()
	for i in range(ASPECT_MODES.size()):
		var pair: Array = ASPECT_MODES[i]
		_ctx_video_menu.add_radio_check_item(str(pair[1]), i)
		_ctx_video_menu.set_item_checked(i, _aspect_mode == str(pair[0]))
		_ctx_video_menu.set_item_disabled(i, not has_video)
	_ctx_video_menu.add_separator()
	var rotate_label: String = "顺时针旋转 90°" + ("（当前 %d°）" % _video_rotate if _video_rotate != 0 else "")
	_ctx_video_menu.add_item(rotate_label, CTX_VIDEO_ROTATE)
	_ctx_video_menu.set_item_disabled(_ctx_video_menu.get_item_index(CTX_VIDEO_ROTATE), not has_video)
	_ctx_video_menu.add_check_item("水平镜像翻转", CTX_VIDEO_FLIP_H)
	var flip_idx: int = _ctx_video_menu.get_item_index(CTX_VIDEO_FLIP_H)
	_ctx_video_menu.set_item_checked(flip_idx, _video_flip_h)
	_ctx_video_menu.set_item_disabled(flip_idx, not has_video)
	_ctx_video_menu.add_item("重置画面变换", CTX_VIDEO_RESET)
	_ctx_video_menu.set_item_disabled(_ctx_video_menu.get_item_index(CTX_VIDEO_RESET), not has_video)

	# 2. Speed submenu
	_ctx_speed_menu.clear()
	for i in range(SPEED_PRESETS.size()):
		var rate: float = SPEED_PRESETS[i]
		var label: String = _format_speed(rate) + ("（正常）" if is_equal_approx(rate, 1.0) else "")
		_ctx_speed_menu.add_radio_check_item(label, i)
		_ctx_speed_menu.set_item_checked(i, is_equal_approx(_playback_speed, rate))

	# 3. Enhance submenu
	_ctx_enhance_menu.clear()
	var enhance_labels := ["原画", "清晰（AMD CAS）", "影院", "超分（RAVU 2×）", "护眼"]
	for i in range(ENHANCE_MODES.size()):
		_ctx_enhance_menu.add_radio_check_item(enhance_labels[i], i)
		_ctx_enhance_menu.set_item_checked(i, _enhance_mode == ENHANCE_MODES[i])

	# 4. Audio tracks & volume boost submenu
	_ctx_audio_menu.clear()
	_ctx_audio_track_ids.clear()
	var audio_count := 0
	for item in tracks:
		if item is Dictionary and str(item.get("type", "")) == "audio":
			var tid: int = int(item.get("id", 0))
			var menu_id: int = CTX_AUDIO_TRACK_BASE + _ctx_audio_track_ids.size()
			_ctx_audio_track_ids.append(tid)
			_ctx_audio_menu.add_radio_check_item(_format_track_label(item, "音轨"), menu_id)
			_ctx_audio_menu.set_item_checked(_ctx_audio_menu.get_item_index(menu_id), bool(item.get("selected", false)))
			audio_count += 1
	if audio_count == 0:
		_ctx_audio_menu.add_item("无可用音轨", CTX_AUDIO_TRACK_BASE)
		_ctx_audio_menu.set_item_disabled(_ctx_audio_menu.get_item_index(CTX_AUDIO_TRACK_BASE), true)
	_ctx_audio_menu.add_separator()
	_ctx_audio_menu.add_check_item("静音", CTX_AUDIO_MUTE)
	_ctx_audio_menu.set_item_checked(_ctx_audio_menu.get_item_index(CTX_AUDIO_MUTE), _muted)
	_ctx_audio_menu.add_separator("音量增益")
	for i in range(VOLUME_PRESETS.size()):
		var vol: float = VOLUME_PRESETS[i]
		var suffix: String = "（标准）" if is_equal_approx(vol, 100.0) else ("（增益）" if vol > 100.0 else "")
		var vid: int = CTX_AUDIO_VOL_BASE + i
		_ctx_audio_menu.add_radio_check_item("%d%%%s" % [roundi(vol), suffix], vid)
		_ctx_audio_menu.set_item_checked(_ctx_audio_menu.get_item_index(vid), not _muted and is_equal_approx(_volume, vol))

	# 5. Subtitles submenu (embedded/external tracks + delay + offline AI)
	_ctx_sub_menu.clear()
	_ctx_sub_track_ids.clear()
	var any_sub_selected := false
	for item in tracks:
		if item is Dictionary and str(item.get("type", "")) == "sub":
			if bool(item.get("selected", false)):
				any_sub_selected = true
				break
	_ctx_sub_menu.add_radio_check_item("关闭内嵌 / 外挂字幕", CTX_SUB_TRACK_OFF)
	var sub_off_idx: int = _ctx_sub_menu.get_item_index(CTX_SUB_TRACK_OFF)
	_ctx_sub_menu.set_item_checked(sub_off_idx, loaded_now and not any_sub_selected)
	_ctx_sub_menu.set_item_disabled(sub_off_idx, not loaded_now)
	for item in tracks:
		if item is Dictionary and str(item.get("type", "")) == "sub":
			var tid: int = int(item.get("id", 0))
			var menu_id: int = CTX_SUB_TRACK_BASE + _ctx_sub_track_ids.size()
			_ctx_sub_track_ids.append(tid)
			_ctx_sub_menu.add_radio_check_item(_format_track_label(item, "字幕轨"), menu_id)
			_ctx_sub_menu.set_item_checked(_ctx_sub_menu.get_item_index(menu_id), bool(item.get("selected", false)))
	_ctx_sub_menu.add_separator()
	_ctx_sub_menu.add_item("加载本地外挂字幕…", CTX_SUB_LOAD_FILE)
	_ctx_sub_menu.set_item_disabled(_ctx_sub_menu.get_item_index(CTX_SUB_LOAD_FILE), not loaded_now)
	var delay_suffix: String = "（当前 %+.1fs）" % _sub_delay if not is_equal_approx(_sub_delay, 0.0) else ""
	_ctx_sub_menu.add_item("字幕提前 0.5 秒" + delay_suffix, CTX_SUB_DELAY_MINUS)
	_ctx_sub_menu.set_item_disabled(_ctx_sub_menu.get_item_index(CTX_SUB_DELAY_MINUS), not loaded_now)
	_ctx_sub_menu.add_item("字幕延迟 0.5 秒" + delay_suffix, CTX_SUB_DELAY_PLUS)
	_ctx_sub_menu.set_item_disabled(_ctx_sub_menu.get_item_index(CTX_SUB_DELAY_PLUS), not loaded_now)
	_ctx_sub_menu.add_item("重置字幕时间轴", CTX_SUB_DELAY_RESET)
	_ctx_sub_menu.set_item_disabled(_ctx_sub_menu.get_item_index(CTX_SUB_DELAY_RESET), not loaded_now or is_equal_approx(_sub_delay, 0.0))
	_ctx_sub_menu.add_separator("离线 AI 实时翻译字幕")
	for i in range(SubtitleModels.TARGET_LANGUAGES.size()):
		var entry: Dictionary = SubtitleModels.TARGET_LANGUAGES[i]
		var code: String = str(entry.get("code", "off"))
		var label: String = str(entry.get("label", code))
		var aid: int = CTX_SUB_AI_BASE + i
		_ctx_sub_menu.add_radio_check_item(label, aid)
		_ctx_sub_menu.set_item_checked(_ctx_sub_menu.get_item_index(aid), code == _subtitle_lang)
	_ctx_sub_menu.add_separator()
	_ctx_sub_menu.add_item("字幕样式与位置…", CTX_SUB_STYLE)
	_ctx_sub_menu.add_item("离线模型管理 / 下载…", CTX_SUB_MODELS)

	# 6. Top-level context menu
	_context_menu.clear()
	_context_menu.add_item("暂停" if playing_now else "播放", CTX_PLAY_PAUSE)
	_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_PLAY_PAUSE), _play_button.disabled)
	if not _private:
		_context_menu.add_item("上一项", CTX_PREV)
		_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_PREV), _previous.disabled)
		_context_menu.add_item("下一项", CTX_NEXT)
		_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_NEXT), _next.disabled)
	_context_menu.add_item("打开文件…", CTX_OPEN)
	_context_menu.add_item("打开磁力链接 / 种子…（Ctrl+Shift+O）", CTX_OPEN_BT)
	_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_OPEN_BT), _bt_manager == null or not _bt_manager.has_binary())
	_context_menu.add_separator("", CTX_SEP_1)
	_context_menu.add_submenu_node_item("画面比例与旋转", _ctx_video_menu, CTX_SUBMENU_VIDEO)
	_context_menu.add_submenu_node_item("播放速度（%s）" % _format_speed(_playback_speed), _ctx_speed_menu, CTX_SUBMENU_SPEED)
	_context_menu.add_submenu_node_item("画质增强", _ctx_enhance_menu, CTX_SUBMENU_ENHANCE)
	_context_menu.add_submenu_node_item("音轨与音量（%s）" % ("静音" if _muted else "%d%%" % roundi(_volume)), _ctx_audio_menu, CTX_SUBMENU_AUDIO)
	_context_menu.add_submenu_node_item("字幕", _ctx_sub_menu, CTX_SUBMENU_SUB)
	_context_menu.add_separator("", CTX_SEP_2)
	_context_menu.add_check_item("硬件解码", CTX_HWDEC)
	_context_menu.set_item_checked(_context_menu.get_item_index(CTX_HWDEC), _hwdec_enabled)
	_context_menu.add_check_item("窗口置顶", CTX_ALWAYS_ON_TOP)
	_context_menu.set_item_checked(_context_menu.get_item_index(CTX_ALWAYS_ON_TOP), _always_on_top)
	_context_menu.add_item("媒体信息…", CTX_MEDIA_INFO)
	_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_MEDIA_INFO), not loaded_now)
	if not _private:
		_context_menu.add_item("在资源管理器中显示", CTX_REVEAL_FILE)
		var can_reveal: bool = not _path.is_empty() and FileAccess.file_exists(_path)
		_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_REVEAL_FILE), not can_reveal)
	_context_menu.add_separator("", CTX_SEP_3)
	_context_menu.add_item("截图", CTX_SCREENSHOT)
	_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_SCREENSHOT), _texture == null)
	var rec_busy: bool = _recorder != null and _recorder.is_busy()
	var rec_label: String = "停止屏幕录制（Ctrl+Shift+R）" if rec_busy else ("屏幕录制（隐私模式已禁用）" if _private else "屏幕录制…（Ctrl+Shift+R）")
	_context_menu.add_item(rec_label, CTX_RECORD_SCREEN)
	_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_RECORD_SCREEN), _private or _recorder == null or not _recorder.is_available())
	var tb_running: bool = _toolbox != null and _toolbox.is_running()
	_context_menu.add_item("影音工具箱（处理中…）" if tb_running else "影音工具箱…", CTX_TOOLBOX)
	_context_menu.set_item_disabled(_context_menu.get_item_index(CTX_TOOLBOX), _toolbox == null or not _toolbox.is_available())
	_context_menu.add_item("退出全屏" if _is_fullscreen() else "切换全屏", CTX_FULLSCREEN)


func _open_context_menu(mouse_pos: Vector2) -> void:
	if _context_menu == null or _media == null:
		return
	_rebuild_context_menu()
	_context_menu.reset_size()
	var viewport_size: Vector2 = DisplayScale.logical_viewport_size(get_window())
	var menu_size: Vector2 = Vector2(_context_menu.get_contents_minimum_size())
	var target_x: float = clampf(mouse_pos.x, 4.0, maxf(4.0, viewport_size.x - menu_size.x - 4.0))
	var target_y: float = clampf(mouse_pos.y, 4.0, maxf(4.0, viewport_size.y - menu_size.y - 4.0))
	_context_menu.position = Vector2i(roundi(target_x), roundi(target_y))
	_context_menu.popup()


func _on_context_menu_selected(id: int) -> void:
	match id:
		CTX_PLAY_PAUSE:
			_toggle_play()
		CTX_PREV:
			_step_queue(-1)
		CTX_NEXT:
			_step_queue(1)
		CTX_OPEN:
			_choose_file()
		CTX_OPEN_BT:
			_open_bt_dialog()
		CTX_HWDEC:
			_decode_mode.button_pressed = not _hwdec_enabled
		CTX_ALWAYS_ON_TOP:
			_toggle_always_on_top()
		CTX_MEDIA_INFO:
			_open_media_info()
		CTX_REVEAL_FILE:
			_reveal_current_file()
		CTX_SCREENSHOT:
			_take_screenshot()
		CTX_RECORD_SCREEN:
			_trigger_record_action()
		CTX_TOOLBOX:
			_open_toolbox_dialog()
		CTX_FULLSCREEN:
			_toggle_fullscreen()


func _on_ctx_video_selected(id: int) -> void:
	if id >= 0 and id < ASPECT_MODES.size():
		var pair: Array = ASPECT_MODES[id]
		_set_aspect_mode(str(pair[0]), str(pair[1]))
	elif id == CTX_VIDEO_ROTATE:
		_set_video_rotate((_video_rotate + 90) % 360)
	elif id == CTX_VIDEO_FLIP_H:
		_set_video_flip_h(not _video_flip_h)
	elif id == CTX_VIDEO_RESET:
		_reset_video_transform()


func _on_ctx_enhance_selected(id: int) -> void:
	if id >= 0 and id < ENHANCE_MODES.size():
		_set_enhance_mode(ENHANCE_MODES[id], true)


func _on_ctx_audio_selected(id: int) -> void:
	if id == CTX_AUDIO_MUTE:
		_set_mute(not _muted)
	elif id >= CTX_AUDIO_VOL_BASE and id < CTX_AUDIO_VOL_BASE + VOLUME_PRESETS.size():
		_set_volume(VOLUME_PRESETS[id - CTX_AUDIO_VOL_BASE])
	elif id >= CTX_AUDIO_TRACK_BASE and id < CTX_AUDIO_TRACK_BASE + _ctx_audio_track_ids.size():
		var tid: int = _ctx_audio_track_ids[id - CTX_AUDIO_TRACK_BASE]
		var err: String = str(_media.set_audio_track(tid))
		if err.is_empty():
			_show_notice("已切换至音轨 #%d" % tid)
		else:
			_show_notice("切换音轨失败：" + err, true)


func _on_ctx_sub_selected(id: int) -> void:
	if id == CTX_SUB_TRACK_OFF:
		var err: String = str(_media.set_subtitle_track(0))
		if err.is_empty():
			_show_notice("已关闭内嵌 / 外挂字幕")
		else:
			_show_notice("关闭字幕失败：" + err, true)
	elif id >= CTX_SUB_TRACK_BASE and id < CTX_SUB_TRACK_BASE + _ctx_sub_track_ids.size():
		var tid: int = _ctx_sub_track_ids[id - CTX_SUB_TRACK_BASE]
		var err: String = str(_media.set_subtitle_track(tid))
		if err.is_empty():
			_show_notice("已切换至字幕轨 #%d" % tid)
		else:
			_show_notice("切换字幕轨失败：" + err, true)
	elif id == CTX_SUB_LOAD_FILE:
		_open_external_subtitle_dialog()
	elif id == CTX_SUB_DELAY_MINUS:
		_set_subtitle_delay(_sub_delay - 0.5)
	elif id == CTX_SUB_DELAY_PLUS:
		_set_subtitle_delay(_sub_delay + 0.5)
	elif id == CTX_SUB_DELAY_RESET:
		_set_subtitle_delay(0.0)
	elif id >= CTX_SUB_AI_BASE and id < CTX_SUB_AI_BASE + SubtitleModels.TARGET_LANGUAGES.size():
		var entry: Dictionary = SubtitleModels.TARGET_LANGUAGES[id - CTX_SUB_AI_BASE]
		_select_subtitle_language(str(entry.get("code", "off")))
	elif id == CTX_SUB_STYLE:
		_open_subtitle_style_dialog()
	elif id == CTX_SUB_MODELS:
		_open_subtitle_models_dialog()


func _set_aspect_mode(mode: String, display_label: String = "", announce: bool = true) -> void:
	if _media == null:
		return
	var mpv_mode: String = "auto" if mode == "fill" else mode
	var err: String = str(_media.set_aspect_mode(mpv_mode))
	if not err.is_empty():
		_show_notice("无法切换画面比例：" + err, true)
		return
	_picture.stretch_mode = TextureRect.STRETCH_KEEP_ASPECT_COVERED if mode == "fill" else TextureRect.STRETCH_KEEP_ASPECT_CENTERED
	_aspect_mode = mode
	if announce:
		_show_notice("画面比例：%s" % (display_label if not display_label.is_empty() else mode))


func _set_video_rotate(degrees: int, announce: bool = true) -> void:
	if _media == null:
		return
	var err: String = str(_media.set_video_rotate(degrees))
	if not err.is_empty():
		_show_notice("无法旋转画面：" + err, true)
		return
	_video_rotate = ((degrees % 360) + 360) % 360
	if announce:
		_show_notice("画面旋转：%d°" % _video_rotate)


func _set_video_flip_h(enabled: bool, announce: bool = true) -> void:
	if _media == null:
		return
	var err: String = str(_media.set_video_flip_h(enabled))
	if not err.is_empty():
		_show_notice("无法切换镜像翻转：" + err, true)
		return
	_video_flip_h = enabled
	_picture.flip_h = enabled
	if announce:
		_show_notice("已开启水平镜像" if enabled else "已关闭水平镜像")


func _reset_video_transform() -> void:
	_set_aspect_mode("auto", "", false)
	_set_video_rotate(0, false)
	_set_video_flip_h(false, false)
	_show_notice("已重置画面比例与旋转")


func _set_volume(percent: float, announce: bool = true) -> void:
	if _media == null:
		return
	var target: float = clampf(percent, 0.0, 200.0)
	if _muted and target > 0.0:
		_set_mute(false, false)
	var err: String = str(_media.set_volume(target))
	if not err.is_empty():
		_show_notice("无法调整音量：" + err, true)
		return
	_volume = target
	if announce:
		_show_notice("音量：%d%%%s" % [roundi(_volume), "（增益）" if _volume > 100.0 else ""])


func _set_mute(muted: bool, announce: bool = true) -> void:
	if _media == null:
		return
	var err: String = str(_media.set_mute(muted))
	if not err.is_empty():
		_show_notice("无法切换静音：" + err, true)
		return
	_muted = muted
	if announce:
		_show_notice("已静音" if muted else "已取消静音（%d%%）" % roundi(_volume))


func _set_subtitle_delay(seconds: float, announce: bool = true) -> void:
	if _media == null:
		return
	var target: float = clampf(snappedf(seconds, 0.1), -30.0, 30.0)
	var err: String = str(_media.set_subtitle_delay(target))
	if not err.is_empty():
		_show_notice("无法调整字幕时间轴：" + err, true)
		return
	_sub_delay = target
	if announce:
		_show_notice("字幕时间轴已重置" if is_equal_approx(_sub_delay, 0.0) else "字幕偏移：%+.1f 秒" % _sub_delay)


func _open_external_subtitle_dialog() -> void:
	if _subtitle_file_dialog == null or not bool(_state.get("loaded", false)):
		return
	if not _private and not _path.is_empty():
		var dir: String = _path.get_base_dir()
		if DirAccess.dir_exists_absolute(dir):
			_subtitle_file_dialog.current_dir = dir
	else:
		_subtitle_file_dialog.current_dir = _home
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	_subtitle_file_dialog.content_scale_factor = 1.0
	_subtitle_file_dialog.size = Vector2i(720, 460).min(available).max(Vector2i(360, 260))
	_subtitle_file_dialog.popup_centered()


func _on_external_subtitle_selected(path: String) -> void:
	if _media == null or path.is_empty():
		return
	var err: String = str(_media.add_subtitle_file(path))
	if err.is_empty():
		_show_notice("已加载外挂字幕：" + path.get_file())
	else:
		_show_notice("加载外挂字幕失败：" + err, true)


func _toggle_always_on_top(announce: bool = true) -> void:
	_always_on_top = not _always_on_top
	get_window().always_on_top = _always_on_top
	if announce:
		_show_notice("已开启窗口置顶" if _always_on_top else "已取消窗口置顶")


func _open_media_info() -> void:
	if _media == null or _media_info_dialog == null or not bool(_state.get("loaded", false)):
		return
	var info: Dictionary = _media.get_media_info()
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	_media_info_dialog.open_info(_path, info, _private, available)


func _reveal_current_file() -> bool:
	return _reveal_file_path(_path)


func _play_selected(id: int, automatic: bool = false) -> void:
	if _private or not _queue.paths.has(id):
		return
	_queue.errors.erase(id)
	_queue.activate(id)
	_start_media(_queue.paths[id], automatic)
	_refresh_queue()
	_save_playback_state()


func _step_queue(direction: int, automatic: bool = false) -> bool:
	if _private:
		return false
	var id := _queue.step(direction)
	if id:
		_start_media(_queue.paths[id], automatic)
		_refresh_queue()
		_save_playback_state()
	return id != 0


func _select_queue_item(index: int) -> void:
	_selected = _queue.entries[index]
	_update_queue_buttons()


func _reorder_queue(id: int, target: int, after: bool) -> void:
	if _private:
		return
	_queue.move(id, target, after)
	_refresh_queue()
	_save_playback_state()


func _remove_selected() -> void:
	if _private or not _queue.paths.has(_selected):
		return
	var index := _queue.entries.find(_selected)
	var active := _queue.current == _selected and not _path.is_empty()
	_queue.remove(_selected)
	_selected = 0 if _queue.entries.is_empty() else _queue.entries[mini(index, _queue.entries.size() - 1)]
	if active:
		if index < _queue.entries.size():
			_play_selected(_queue.entries[index], true)
		else:
			_stop_media()
	_refresh_queue()
	_save_playback_state()


func _set_repeat(mode: int) -> void:
	_queue.repeat = mode as Playlist.RepeatMode
	_update_queue_buttons()
	_save_playback_state()


func _set_shuffle(enabled: bool) -> void:
	_queue.set_shuffle(enabled)
	_update_queue_buttons()
	_save_playback_state()


func _refresh_queue() -> void:
	var scroll: float = _queue_list.get_v_scroll_bar().value
	_queue_list.clear()
	_queue_count.text = "%d 项" % _queue.entries.size()
	for id in _queue.entries:
		var path: String = _queue.paths[id]
		var is_active := id == _queue.current and not _private and not _path.is_empty()
		var has_error := _queue.errors.has(id)
		var item_name: String = _queue.display_name(id)
		var is_audio: bool = item_name.get_extension().to_lower() in AUDIO_EXTENSIONS
		var item_icon: Texture2D = _icons["warn"] if has_error else (_icons["play"] if is_active else (_icons["music"] if is_audio else _icons["film"]))
		var index: int = _queue_list.add_item(item_name, item_icon)
		_queue_list.set_item_metadata(index, id)
		_queue_list.set_item_tooltip(index, path + ("\n" + _queue.errors[id] if has_error else ""))
		if has_error:
			_queue_list.set_item_icon_modulate(index, UiTheme.DANGER)
			_queue_list.set_item_custom_fg_color(index, UiTheme.DANGER_TEXT)
			_queue_list.set_item_custom_bg_color(index, UiTheme.DANGER_SOFT)
		elif is_active:
			_queue_list.set_item_icon_modulate(index, UiTheme.ACCENT)
			_queue_list.set_item_custom_fg_color(index, UiTheme.TEXT_PRIMARY)
			_queue_list.set_item_custom_bg_color(index, UiTheme.ACCENT_SOFT)
		else:
			_queue_list.set_item_icon_modulate(index, UiTheme.TEXT_MUTED)
		if id == _selected:
			_queue_list.select(index)
	_queue_list.get_v_scroll_bar().set_deferred("value", scroll)
	_queue_list.mouse_filter = Control.MOUSE_FILTER_IGNORE if _private else Control.MOUSE_FILTER_STOP
	_queue_list.focus_mode = Control.FOCUS_NONE if _private else Control.FOCUS_ALL
	_update_queue_buttons()


func _update_queue_buttons() -> void:
	_previous.disabled = _private or not _queue.can_step(-1)
	_next.disabled = _private or not _queue.can_step(1)
	_add.disabled = _private
	_remove.disabled = _private or not _queue.paths.has(_selected)
	_repeat.disabled = _private
	_shuffle.disabled = _private


func _toggle_play() -> void:
	_video_click_version += 1
	if _state.get("loaded", false):
		_end_temp_speed_boost()
		_frame_stepping = false
		_media.toggle_pause()
		if not _private:
			_save_playback_state()
	elif _state.get("finished", false) and not _path.is_empty():
		_start_media(_path)
	elif not _private and _path.is_empty():
		_play_selected(_queue.current if _queue.current else _selected)


func _seek_after_drag(changed: bool) -> void:
	_dragging = false
	if changed:
		_seek_with_keyboard(_position.value)


func _seek_with_keyboard(seconds: float) -> void:
	if not _dragging and _state.get("seekable", false):
		_media.seek(seconds)
		if not _private:
			_save_playback_state()


func _render_d3d12_on_render_thread(media_ref: Object, width: int, height: int) -> void:
	if media_ref == null or _rd_texture == null:
		return
	if _rd_texture_size != Vector2i(width, height) or not _rd_texture_rid.is_valid():
		var native_ptr: int = int(media_ref.ensure_d3d12_texture(width, height))
		if native_ptr <= 0:
			return
		var rd: RenderingDevice = RenderingServer.get_rendering_device()
		if rd == null:
			return
		var new_rid: RID = rd.texture_create_from_extension(
			RenderingDevice.TEXTURE_TYPE_2D,
			RenderingDevice.DATA_FORMAT_R8G8B8A8_UNORM,
			RenderingDevice.TEXTURE_SAMPLES_1,
			RenderingDevice.TEXTURE_USAGE_SAMPLING_BIT | RenderingDevice.TEXTURE_USAGE_CAN_COPY_FROM_BIT,
			native_ptr,
			width,
			height,
			1,
			1
		)
		if not new_rid.is_valid():
			return
		var old_rid: RID = _rd_texture_rid
		_rd_texture_rid = new_rid
		_rd_texture_size = Vector2i(width, height)
		_rd_texture.texture_rd_rid = new_rid
		if old_rid.is_valid():
			rd.free_rid(old_rid)
	media_ref.render_d3d12_frame(width, height)


func _process(delta: float) -> void:
	if _media == null:
		return
	_poll_elapsed += delta
	if _poll_elapsed >= 0.10:
		_poll_elapsed = 0.0
		_update_controls()
	if _right_key_down:
		var playing_now: bool = bool(_state.get("loaded", false)) and not bool(_state.get("paused", true))
		if not playing_now:
			_end_temp_speed_boost()
		elif not _temp_speed_boost:
			_right_hold_elapsed += delta
			if _right_hold_elapsed >= TEMP_BOOST_HOLD_DELAY:
				_start_temp_speed_boost()
	if _region_selecting and _recorder != null:
		var sel_res: Dictionary = _recorder.poll_region_result()
		var sel_status: int = int(sel_res.get("status", 0))
		if sel_status == 1:
			_region_selecting = false
			var global_r := Rect2i(
				int(sel_res.get("global_x", 0)), int(sel_res.get("global_y", 0)),
				int(sel_res.get("width", 0)), int(sel_res.get("height", 0))
			)
			var local_r := Rect2i(
				int(sel_res.get("local_x", 0)), int(sel_res.get("local_y", 0)),
				int(sel_res.get("width", 0)), int(sel_res.get("height", 0))
			)
			_on_region_confirmed(global_r, local_r)
		elif sel_status == 2:
			_region_selecting = false
			_on_region_cancelled()
	if _recorder != null and _recorder.is_busy():
		if _recorder.poll_stop_hotkey():
			_stop_screen_recording()
		else:
			var pill_action: int = _recorder.poll_pill_action()
			if pill_action == 1:
				var perr: String = _recorder.toggle_pause()
				if not perr.is_empty():
					_show_notice(perr, true)
			elif pill_action == 2:
				_stop_screen_recording()
			elif pill_action == 3:
				_recorder.set_mic_muted(not _recorder.is_mic_muted())
			elif pill_action == 4:
				_recorder.cancel_countdown()
				_restore_after_recording()
			if _native_pill_active and _recorder.is_busy():
				_recorder.update_native_pill(
					_recorder.get_elapsed_seconds(),
					_recorder.get_state() == ScreenRecorder.STATE_PAUSED,
					_recorder.get_audio_level(),
					_recorder.is_mic_muted()
				)
	if _fullscreen_active:
		if _should_keep_fullscreen_ui_visible():
			_fullscreen_idle_elapsed = 0.0
		elif _fullscreen_ui_visible:
			_fullscreen_idle_elapsed += delta
			if _fullscreen_idle_elapsed >= FULLSCREEN_IDLE_HIDE_DELAY:
				_set_fullscreen_ui_visible(false, true)
	if not _private and not _path.is_empty() and bool(_state.get("loaded", false)) and not bool(_state.get("paused", true)):
		_state_save_elapsed += delta
		if _state_save_elapsed >= PLAYBACK_STATE_SAVE_INTERVAL:
			_state_save_elapsed = 0.0
			_save_playback_state()
	else:
		_state_save_elapsed = 0.0
	if _state.get("video", false):
		if bool(_media.is_d3d12()):
			var target: Vector2i = _media.prepare_gl_frame()
			if target.x > 0 and target.y > 0:
				if _rd_texture == null:
					_rd_texture = Texture2DRD.new()
				if _texture != _rd_texture:
					_texture = _rd_texture
					_picture.texture = _texture
					_update_video_tools()
				RenderingServer.call_on_render_thread(_render_d3d12_on_render_thread.bind(_media, target.x, target.y))
				_picture.queue_redraw()
		elif bool(_media.is_opengl()):
			var target: Vector2i = _media.prepare_gl_frame()
			if target.x > 0 and target.y > 0:
				if _texture == null or _texture.get_size() != Vector2(target):
					var blank := Image.create_empty(target.x, target.y, false, Image.FORMAT_RGBA8)
					_texture = ImageTexture.create_from_image(blank)
					_picture.texture = _texture
					_update_video_tools()
				var tex_id: int = RenderingServer.texture_get_native_handle(_texture.get_rid())
				if tex_id > 0:
					RenderingServer.call_on_render_thread(_media.render_gl_frame.bind(tex_id, target.x, target.y))
					_picture.queue_redraw()
		else:
			var image: Image = _media.next_frame()
			if image != null:
				if _texture == null or not (_texture is ImageTexture) or _texture.get_size() != Vector2(image.get_size()):
					_texture = ImageTexture.create_from_image(image)
					_picture.texture = _texture
					_update_video_tools()
				else:
					(_texture as ImageTexture).update(image)


func _update_controls() -> void:
	var previous_video: bool = _state.get("video", false)
	var previous_drops: int = _state.get("video_drops", 0)
	_state = _media.snapshot()
	_update_video_tools()
	var ready: bool = _state.get("loaded", false)
	var ended: bool = _state.get("finished", false)
	var error: String = _open_error if not _open_error.is_empty() else _state.get("error", "")
	if ready and _pending_resume > 0.0:
		if _state.get("seekable", false):
			_media.seek(_pending_resume)
		_pending_resume = 0.0
	if not _handled_end and (ended or not error.is_empty()):
		_handled_end = true
		if _advance_after_playback(ended, error):
			return
	var can_start_queue := not _private and _path.is_empty() and not _queue.entries.is_empty()
	_play_button.disabled = not (ready or ended or can_start_queue)
	var playing: bool = ready and not bool(_state.get("paused", true))
	if _bt_manager != null and BtManager.is_bt_uri(_path):
		var cur_paused: bool = not playing
		if cur_paused != _bt_last_paused:
			_bt_last_paused = cur_paused
			_bt_manager.update_paused(cur_paused)
	var rec_busy: bool = _recorder != null and _recorder.is_busy()
	var tb_busy: bool = (_toolbox != null and _toolbox.is_running()) or (_toolbox_dialog != null and _toolbox_dialog.is_preview_active())
	OS.low_processor_usage_mode = not ((playing and bool(_state.get("video", false))) or rec_busy or _region_selecting or tb_busy)
	_play_button.text = "暂停" if playing else "播放"
	_play_button.icon = _icons["pause"] if playing else _icons["play"]
	_open_button.theme_type_variation = &"OpenButton" if (ready or not _path.is_empty()) else (&"OpenButtonPrivate" if _private else &"OpenButtonIdle")
	var duration: float = _state.get("duration", 0.0)
	var pos: float = _state.get("position", 0.0)
	_position.editable = ready and duration > 0.0 and _state.get("seekable", false)
	if not _dragging:
		_position.max_value = duration if duration > 0.0 else 1.0
		_position.set_value_no_signal(pos if duration > 0.0 else 0.0)
	_time.text = "%s / %s" % [_format_time(_position.value), _format_time(duration)]
	_update_subtitle_caption(ready, pos, duration)
	var buffering: bool = ready and bool(_state.get("paused_for_cache", false))
	if not error.is_empty():
		_set_stage_status("无法播放：" + error, true)
	elif buffering and BtManager.is_bt_uri(_path):
		var pct: int = clampi(int(_state.get("cache_buffering_state", 0)), 0, 100)
		var speed_text := _format_bt_speed(int(_bt_stats.get("download_bps", 0)))
		var peers_active := int(_bt_stats.get("peers_active", 0))
		_show_notice("BT 缓冲中 %d%% · %s · %d 节点" % [pct, speed_text, peers_active], false)
	elif ready:
		var has_video: bool = _state.get("video", false)
		_set_stage_status("正在播放音频", not has_video, "" if _private else _display_title_for_path(_path))
	elif ended:
		_set_stage_status("播放结束", _texture == null)
	var hwdec_active: String = str(_state.get("hwdec_active", ""))
	var hwdec_fallback: bool = bool(_state.get("hwdec_fallback", false))
	var hwdec_generation: int = int(_state.get("hwdec_generation", 0))
	if hwdec_active != _hwdec_active or hwdec_fallback != _hwdec_fallback or previous_video != _state.get("video", false) or previous_drops != _state.get("video_drops", 0):
		_hwdec_active = hwdec_active
		_hwdec_fallback = hwdec_fallback
		_update_decode_button()
	if hwdec_fallback and _warned_hwdec_generation != hwdec_generation:
		_warned_hwdec_generation = hwdec_generation
		_hwdec_switched_by_user = false
		_show_notice("当前视频或设备不兼容硬解，已自动回退软解", true)
	elif _hwdec_switched_by_user and _hwdec_enabled and not hwdec_active.is_empty():
		_hwdec_switched_by_user = false
		_show_notice("已启用硬件解码（%s）" % hwdec_active)


func _advance_after_playback(ended: bool, error: String) -> bool:
	if ended:
		if _frame_stepping:
			return false
		if not _private and _queue.current:
			if _queue.repeat == Playlist.RepeatMode.ONE:
				_start_media(_path, true)
				return true
			if _step_queue(1, true):
				return true
		if _texture != null:
			_start_media(_path, false, true)
			return true
		return false
	if _private or not _queue.current:
		return false
	_queue.mark_failed(_queue.current, error)
	_refresh_queue()
	return _advanced_automatically and _step_queue(1, true)


func _update_video_tools() -> void:
	var video: bool = _state.get("video", false)
	_frame_forward.disabled = not video
	_frame_back.disabled = not video or not _state.get("seekable", false)
	_screenshot.disabled = _texture == null
	_update_record_button()


func _step_frame(forward: bool) -> void:
	var button := _frame_forward if forward else _frame_back
	if button.disabled:
		return
	var error: String = _media.step_frame(forward)
	if error.is_empty():
		_frame_stepping = true
	else:
		_show_notice("无法逐帧播放：" + error)


func _take_screenshot(folder: String = "") -> String:
	if _texture == null:
		return ""
	if folder.is_empty():
		var pictures := OS.get_system_dir(OS.SYSTEM_DIR_PICTURES)
		folder = (OS.get_user_data_dir() if pictures.is_empty() else pictures).path_join("iplay")
	if DirAccess.make_dir_recursive_absolute(folder) != OK:
		_show_notice("无法创建截图文件夹")
		return ""
	var timestamp := Time.get_datetime_string_from_system().replace(":", "-").replace("T", "_")
	var filename := "iplay_%s_%d_%d.png" % [timestamp, OS.get_process_id(), Time.get_ticks_usec()]
	var path := folder.path_join(filename)
	var frame := _texture.get_image()
	if frame == null or frame.save_png(path) != OK:
		_show_notice("无法保存截图")
		return ""
	_show_notice("截图已保存到 " + folder)
	return path


func _show_notice(message: String, warning: bool = false) -> void:
	_notice_version += 1
	var version := _notice_version
	_notice.theme_type_variation = &"NoticePillWarning" if warning else &"NoticePill"
	_notice.text = message
	_notice.show()
	await get_tree().create_timer(4.5 if warning else 3.5).timeout
	if _notice_version == version:
		_notice.hide()


func _is_fullscreen() -> bool:
	return get_window().mode in [Window.MODE_FULLSCREEN, Window.MODE_EXCLUSIVE_FULLSCREEN]


func _toggle_fullscreen() -> void:
	var window := get_window()
	if _is_fullscreen():
		window.mode = _windowed_mode
	else:
		_windowed_mode = Window.MODE_MAXIMIZED if window.mode == Window.MODE_MAXIMIZED else Window.MODE_WINDOWED
		window.mode = Window.MODE_FULLSCREEN
	_update_fullscreen_controls()


func _update_fullscreen_controls() -> void:
	var fullscreen := _is_fullscreen()
	var compact: bool = _is_compact_layout()
	if _icons.has("fullscreen"):
		_fullscreen.icon = _icons["fullscreen_exit"] if fullscreen else _icons["fullscreen"]
	if _icons.has("camera"):
		_screenshot.icon = _icons["camera"]
	_margin.add_theme_constant_override("margin_left", 0 if fullscreen else 14)
	_margin.add_theme_constant_override("margin_top", 0 if fullscreen else 12)
	_margin.add_theme_constant_override("margin_right", 0 if fullscreen else 14)
	_margin.add_theme_constant_override("margin_bottom", 0 if fullscreen else 14)
	_layout.add_theme_constant_override("separation", 0 if fullscreen else 10)
	_controls.add_theme_constant_override("separation", 4 if compact else 6)
	_play_button.custom_minimum_size = Vector2(64 if compact else 82, 34)
	_screenshot.custom_minimum_size = Vector2(32 if compact else 0, 32)
	_fullscreen.custom_minimum_size = Vector2(32 if compact else 0, 32)
	%QueueToggle.custom_minimum_size = Vector2(32 if compact else 0, 32)
	_open_button.custom_minimum_size = Vector2(34 if compact else 0, 34)
	_screenshot.text = "" if compact else "截图"
	_fullscreen.text = "" if compact else ("退出全屏" if fullscreen else "全屏")
	%Private.text = "" if compact else ("隐私模式已开启" if _private else "隐私模式")
	%QueueToggle.text = "" if compact else "列表"
	_open_button.text = "" if compact else "打开文件"
	%QueueToggle.disabled = fullscreen or _media == null
	_queue_panel.visible = %QueueToggle.button_pressed and not fullscreen
	_update_record_button()
	_update_toolbox_button()
	_update_decode_button()
	_update_enhance_button()
	_update_subtitle_button()
	_update_speed_button()
	_sync_fullscreen_overlay(fullscreen)


func _sync_fullscreen_overlay(fullscreen: bool) -> void:
	if fullscreen == _fullscreen_active:
		return
	_fullscreen_active = fullscreen
	if fullscreen:
		if _fullscreen_deck_style == null:
			_fullscreen_deck_style = UiTheme.flat(
				Color(0.043, 0.063, 0.098, 0.86),
				12,
				Color(1.0, 1.0, 1.0, 0.12),
				1,
				14.0,
				10.0,
				14.0,
				10.0,
				16,
				0.55
			)
		_control_deck.add_theme_stylebox_override("panel", _fullscreen_deck_style)
		if _control_deck.get_parent() != _fullscreen_deck_slot:
			_control_deck.reparent(_fullscreen_deck_slot, false)
		_fullscreen_idle_elapsed = 0.0
		_last_mouse_pos = get_viewport().get_mouse_position()
		_set_fullscreen_ui_visible(true, false)
	else:
		if _fullscreen_ui_tween != null:
			_fullscreen_ui_tween.kill()
			_fullscreen_ui_tween = null
		_set_cursor_hidden(false)
		_fullscreen_ui_visible = true
		_fullscreen_idle_elapsed = 0.0
		_control_deck.remove_theme_stylebox_override("panel")
		_control_deck.modulate = Color(1.0, 1.0, 1.0, 1.0)
		_control_deck.visible = true
		if _control_deck.get_parent() != _layout:
			_control_deck.reparent(_layout, false)
		_fullscreen_deck_slot.visible = false
	_sync_video_viewport_size.call_deferred()


func _set_cursor_hidden(hidden: bool) -> void:
	if DisplayServer.get_name() == "headless":
		return
	var desired := Input.MOUSE_MODE_HIDDEN if hidden else Input.MOUSE_MODE_VISIBLE
	if Input.mouse_mode != desired:
		Input.mouse_mode = desired


func _should_keep_fullscreen_ui_visible() -> bool:
	if _dragging or _subtitle_dragging or _has_modal_dialog_open() or _path.is_empty():
		return true
	if _subtitle_menu != null and _subtitle_menu.visible:
		return true
	if _speed_menu != null and _speed_menu.visible:
		return true
	if _context_menu != null and _context_menu.visible:
		return true
	if _fullscreen_ui_visible and _control_deck.visible:
		var mouse_pos: Vector2 = get_global_mouse_position()
		if _control_deck.get_global_rect().has_point(mouse_pos):
			return true
	return false


func _set_fullscreen_ui_visible(show_ui: bool, animate: bool = true) -> void:
	_fullscreen_ui_visible = show_ui
	_set_cursor_hidden(not show_ui)
	if _fullscreen_ui_tween != null:
		_fullscreen_ui_tween.kill()
		_fullscreen_ui_tween = null
	var use_anim: bool = animate and DisplayServer.get_name() != "headless"
	if show_ui:
		_fullscreen_deck_slot.visible = true
		_control_deck.visible = true
		if use_anim:
			_fullscreen_ui_tween = create_tween()
			_fullscreen_ui_tween.tween_property(_control_deck, "modulate:a", 1.0, FULLSCREEN_UI_FADE_DURATION)
		else:
			_control_deck.modulate.a = 1.0
	else:
		if use_anim:
			_fullscreen_ui_tween = create_tween()
			_fullscreen_ui_tween.tween_property(_control_deck, "modulate:a", 0.0, FULLSCREEN_UI_FADE_DURATION)
			_fullscreen_ui_tween.tween_callback(func() -> void:
				if _fullscreen_active and not _fullscreen_ui_visible:
					_control_deck.visible = false
					_fullscreen_deck_slot.visible = false
			)
		else:
			_control_deck.modulate.a = 0.0
			_control_deck.visible = false
			_fullscreen_deck_slot.visible = false


func _wake_fullscreen_ui() -> void:
	if not _fullscreen_active:
		return
	_fullscreen_idle_elapsed = 0.0
	if not _fullscreen_ui_visible:
		_set_fullscreen_ui_visible(true, true)


func _is_compact_layout() -> bool:
	return DisplayScale.is_compact_width(DisplayScale.logical_viewport_size(get_window()).x)


func _sync_display_scale() -> void:
	if _applying_scale:
		return
	var detected: float = DisplayScale.detect_scale(get_window())
	if not is_equal_approx(detected, _ui_scale):
		_apply_display_scale(detected, false)


func _on_window_size_changed() -> void:
	if not _applying_scale:
		_update_fullscreen_controls()


func _apply_display_scale(target_scale: float, initial: bool = false) -> void:
	var window := get_window()
	if window == null:
		return
	var new_scale: float = DisplayScale.normalize_scale(target_scale)
	var old_scale: float = maxf(_ui_scale, 1.0)
	if not initial and is_equal_approx(new_scale, _ui_scale):
		return

	var prev_logical := Vector2(DisplayScale.BASE_WINDOW_SIZE)
	if not initial:
		var current_logical: Vector2 = DisplayScale.logical_viewport_size(window)
		if current_logical.x > 0.0 and current_logical.y > 0.0:
			prev_logical = current_logical
		elif window.size.x > 0 and window.size.y > 0:
			prev_logical = Vector2(window.size) / old_scale

	_applying_scale = true
	var headless: bool = DisplayServer.get_name() == "headless" or DisplayServer.get_screen_count() <= 0
	var screen: int = -1 if headless else DisplayScale.resolve_screen(window)
	var usable_rect: Rect2i = DisplayServer.screen_get_usable_rect(screen) if screen >= 0 else Rect2i()
	var decor_size := Vector2i.ZERO
	var decor_offset := Vector2i.ZERO
	if not headless and window.mode == Window.MODE_WINDOWED:
		decor_size = (window.get_size_with_decorations() - window.size).max(Vector2i.ZERO)
		decor_offset = (window.position - window.get_position_with_decorations()).max(Vector2i.ZERO)

	var min_limit: Vector2i = DisplayScale.scaled_min_size(new_scale, usable_rect.size, decor_size)
	_ui_scale = new_scale
	window.content_scale_factor = new_scale

	if not headless and window.mode == Window.MODE_WINDOWED:
		var overflows_work_area: bool = usable_rect.size.x > 0 and usable_rect.size.y > 0 and (
			window.size.x + decor_size.x > usable_rect.size.x
			or window.size.y + decor_size.y > usable_rect.size.y
		)
		var should_resize: bool = (not initial) or (not is_equal_approx(new_scale, 1.0)) or overflows_work_area
		if should_resize:
			var target_size: Vector2i = DisplayScale.scaled_window_size(prev_logical, new_scale, usable_rect.size, decor_size)
			window.min_size = window.min_size.min(min_limit)
			if target_size != window.size:
				window.size = target_size
			window.min_size = min_limit
			if usable_rect.size.x > 0 and usable_rect.size.y > 0:
				if initial:
					window.position = DisplayScale.centered_client_position(usable_rect, window.size, decor_size, decor_offset)
				else:
					window.position = DisplayScale.clamp_client_position(window.position, usable_rect, window.size, decor_size, decor_offset)
		else:
			window.min_size = min_limit
	else:
		window.min_size = min_limit

	_refresh_embedded_dialogs()
	_applying_scale = false
	_update_fullscreen_controls()
	_sync_video_viewport_size()
	_sync_video_viewport_size.call_deferred()


func _sync_video_viewport_size() -> void:
	if _media == null:
		return
	var window := get_window()
	if window == null:
		return
	var headless: bool = DisplayServer.get_name() == "headless"
	if not headless and window.mode == Window.MODE_MINIMIZED:
		return
	var scale: float = maxf(window.content_scale_factor, 1.0)
	var phys_w: int = roundi(_picture.size.x * scale)
	var phys_h: int = roundi(_picture.size.y * scale)
	if phys_w >= 64 and phys_h >= 64:
		_media.set_viewport_size(phys_w, phys_h)


func _has_modal_dialog_open() -> bool:
	return _files.visible or _private_files.visible \
			or (_subtitle_dialog != null and _subtitle_dialog.visible) \
			or (_subtitle_style_dialog != null and _subtitle_style_dialog.visible) \
			or (_media_info_dialog != null and _media_info_dialog.visible) \
			or (_subtitle_file_dialog != null and _subtitle_file_dialog.visible) \
			or (_recorder_dialog != null and _recorder_dialog.visible) \
			or (_toolbox_dialog != null and _toolbox_dialog.visible) \
			or (_bt_dialog != null and _bt_dialog.visible) \
			or _region_selecting


func _refresh_embedded_dialogs() -> void:
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	for picker in [_files, _private_files]:
		if picker.visible:
			picker.content_scale_factor = 1.0
			picker.fit_to(available)
	for dlg_obj in [_subtitle_dialog, _toolbox_dialog]:
		var dialog := dlg_obj as Window
		if dialog != null and dialog.visible:
			dialog.content_scale_factor = 1.0
			if dialog.size.x > available.x or dialog.size.y > available.y:
				dialog.size = dialog.size.min(available).max(Vector2i.ONE)


func _video_input(event: InputEvent) -> void:
	if not event is InputEventMouseButton or not event.pressed:
		return
	var mb: InputEventMouseButton = event
	if _has_modal_dialog_open():
		return
	if mb.button_index == MOUSE_BUTTON_RIGHT:
		get_viewport().set_input_as_handled()
		_video_click_version += 1
		_open_context_menu(get_viewport().get_mouse_position())
		return
	if mb.button_index != MOUSE_BUTTON_LEFT:
		return
	get_viewport().set_input_as_handled()
	_video_click_version += 1
	if mb.double_click:
		_toggle_fullscreen()
		return
	if _media == null or _play_button.disabled:
		return
	var version: int = _video_click_version
	_schedule_video_click_toggle(version)


func _schedule_video_click_toggle(version: int) -> void:
	await get_tree().create_timer(VIDEO_CLICK_DELAY).timeout
	if _video_click_version != version:
		return
	if _media == null or _play_button.disabled or _has_modal_dialog_open():
		return
	_toggle_play()


func _input(event: InputEvent) -> void:
	if _fullscreen_active:
		if event is InputEventMouseMotion:
			var mm: InputEventMouseMotion = event
			if mm.relative.length_squared() >= 1.0 \
					or (_last_mouse_pos.x >= 0.0 and mm.position.distance_squared_to(_last_mouse_pos) >= 1.0):
				_last_mouse_pos = mm.position
				_wake_fullscreen_ui()
		elif event is InputEventMouseButton and event.pressed:
			_fullscreen_idle_elapsed = 0.0
	if not event is InputEventKey:
		return
	var key_event: InputEventKey = event
	if key_event.keycode == KEY_RIGHT:
		if not key_event.pressed:
			if _right_key_down or _temp_speed_boost:
				_end_temp_speed_boost()
				get_viewport().set_input_as_handled()
			return
		if _media == null or _has_modal_dialog_open() or key_event.ctrl_pressed or key_event.alt_pressed or key_event.meta_pressed:
			return
		var focused: Control = get_viewport().gui_get_focus_owner()
		if focused != null and (focused is Range or focused is LineEdit or focused is TextEdit):
			return
		if _right_key_down:
			get_viewport().set_input_as_handled()
			return
		if not key_event.echo and bool(_state.get("loaded", false)) and not bool(_state.get("paused", true)):
			_right_key_down = true
			_right_hold_elapsed = 0.0
			get_viewport().set_input_as_handled()
		return
	if key_event.keycode != KEY_SPACE:
		return
	if not key_event.pressed:
		_space_down = false
	if _media == null or _has_modal_dialog_open():
		return

	# Keep both halves of the keystroke away from the focused button.
	get_viewport().set_input_as_handled()
	if not key_event.pressed or key_event.echo or _space_down:
		return
	_space_down = true
	if not _play_button.disabled:
		_toggle_play()


func _unhandled_key_input(event: InputEvent) -> void:
	if not event is InputEventKey or not event.pressed or event.echo or _has_modal_dialog_open():
		return
	if event.keycode == KEY_O and event.ctrl_pressed and event.shift_pressed and _media != null:
		_open_bt_dialog()
	elif event.keycode == KEY_O and event.ctrl_pressed and _media != null:
		_choose_file()
	elif event.keycode == KEY_V and event.ctrl_pressed and not event.shift_pressed and not event.alt_pressed and _media != null:
		var clip := DisplayServer.clipboard_get().strip_edges()
		if clip.to_lower().begins_with("magnet:"):
			_open_bt_source(clip)
	elif event.keycode == KEY_R and event.ctrl_pressed and event.shift_pressed and not event.alt_pressed:
		_trigger_record_action()
	elif event.keycode == KEY_F11 or (event.keycode == KEY_ESCAPE and _is_fullscreen()):
		_toggle_fullscreen()
	elif not event.ctrl_pressed and not event.alt_pressed and not event.meta_pressed:
		match event.keycode:
			KEY_COMMA:
				_step_frame(false)
			KEY_PERIOD:
				_step_frame(true)
			KEY_S:
				_take_screenshot()
			KEY_E:
				if _media != null:
					_cycle_enhance_mode()
			KEY_T:
				if _media != null:
					_open_subtitle_menu()
			KEY_BRACKETLEFT:
				if _media != null:
					_step_playback_speed(-1)
			KEY_BRACKETRIGHT:
				if _media != null:
					_step_playback_speed(1)
			KEY_BACKSLASH, KEY_BACKSPACE:
				if _media != null:
					_set_playback_speed(1.0)
			_:
				return
	else:
		return
	get_viewport().set_input_as_handled()


func _format_time(time: float) -> String:
	var seconds := int(maxf(time, 0.0))
	@warning_ignore("integer_division")
	var hours := seconds / 3600
	@warning_ignore("integer_division")
	var minutes := (seconds / 60) % 60
	if hours > 0:
		return "%d:%02d:%02d" % [hours, minutes, seconds % 60]
	return "%02d:%02d" % [minutes, seconds % 60]


# ==================== Screen Recording ====================

func _setup_recorder(headless: bool) -> void:
	_recorder = ScreenRecorder.new()
	_recorder.setup(_media, _runtime_dir)
	_recorder.state_changed.connect(_on_recorder_state_changed)
	_recorder.countdown_tick.connect(_on_recorder_countdown_tick)
	_recorder.recording_finished.connect(_on_recording_finished)
	_recorder.recording_failed.connect(_on_recording_failed)
	add_child(_recorder)

	_recorder_config = ScreenRecorder.default_config() if headless else ScreenRecorder.load_config()

	_recorder_dialog = RecorderDialog.new()
	_recorder_dialog.start_requested.connect(_on_recorder_dialog_start)
	add_child(_recorder_dialog)

	_build_record_done_bar()
	_update_record_button()


func _build_record_done_bar() -> void:
	_record_done_bar = PanelContainer.new()
	_record_done_bar.visible = false
	_record_done_bar.add_theme_stylebox_override("panel", UiTheme.flat(
		Color(0.067, 0.090, 0.137, 0.92), 10, UiTheme.ACCENT_BORDER, 1, 12.0, 8.0, 12.0, 8.0, 14, 0.55
	))
	_record_done_bar.size_flags_horizontal = Control.SIZE_SHRINK_CENTER
	_record_done_bar.size_flags_vertical = Control.SIZE_SHRINK_END

	var row := HBoxContainer.new()
	row.add_theme_constant_override("separation", 10)
	_record_done_bar.add_child(row)

	_record_done_label = Label.new()
	_record_done_label.add_theme_color_override("font_color", UiTheme.TEXT_PRIMARY)
	row.add_child(_record_done_label)

	var reveal_btn := Button.new()
	reveal_btn.text = "定位文件"
	reveal_btn.custom_minimum_size = Vector2(0, 26)
	reveal_btn.pressed.connect(func() -> void:
		_record_done_bar.hide()
		_reveal_file_path(_last_recorded_path)
	)
	row.add_child(reveal_btn)

	var again_btn := Button.new()
	again_btn.text = "再录一段"
	again_btn.custom_minimum_size = Vector2(0, 26)
	again_btn.pressed.connect(func() -> void:
		_record_done_bar.hide()
		_open_recorder_dialog()
	)
	row.add_child(again_btn)

	var overlays: Control = _notice.get_parent() as Control
	if overlays != null:
		overlays.add_child(_record_done_bar)


func _update_record_button() -> void:
	if _record_button == null:
		return
	var compact: bool = _is_compact_layout()
	var rec_busy: bool = _recorder != null and _recorder.is_busy()
	var rec_avail: bool = _recorder != null and _recorder.is_available()
	_record_button.disabled = _private or not rec_avail
	_record_button.custom_minimum_size = Vector2(32 if compact else 0, 32)
	_record_button.text = "" if compact else ("停止录屏" if rec_busy else "录屏")
	if _icons.has("record") and _icons.has("record_disabled"):
		_record_button.icon = _icons["record_disabled"] if _record_button.disabled else _icons["record"]
	if _private:
		_record_button.tooltip_text = "隐私模式下已禁用录屏"
	elif rec_busy:
		_record_button.tooltip_text = "停止录屏（Ctrl+Shift+R）"
	else:
		_record_button.tooltip_text = "Windows 屏幕录制（Ctrl+Shift+R）"


func _trigger_record_action() -> bool:
	if _recorder == null:
		return false
	if _recorder.is_busy():
		_stop_screen_recording()
		return true
	return _open_recorder_dialog()


func _open_recorder_dialog() -> bool:
	if _private:
		_show_notice("隐私模式下已禁用录屏", true)
		return false
	if _recorder == null or not _recorder.is_available():
		_show_notice("未找到录屏组件或内置 FFmpeg", true)
		return false
	if _recorder.is_busy():
		return false
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	_recorder_dialog.open_dialog(_recorder, _recorder_config, available)
	return true


func _on_recorder_dialog_start(cfg: Dictionary, target_hwnd: int) -> void:
	if _private:
		_show_notice("隐私模式下已禁用录屏", true)
		return
	_recorder_config = ScreenRecorder.normalize_config(cfg)
	if DisplayServer.get_name() != "headless":
		ScreenRecorder.save_config(_recorder_config)
	if str(_recorder_config.get("mode", "")) == ScreenRecorder.MODE_REGION:
		_pending_record_config = _recorder_config.duplicate(true)
		var mon_info: Dictionary = _recorder.find_monitor(int(_recorder_config.get("monitor_index", 0)))
		if DisplayServer.get_name() != "headless":
			_pre_record_window_mode = get_window().mode
			get_window().mode = Window.MODE_MINIMIZED
		OS.low_processor_usage_mode = false
		if _recorder.open_native_region_selector(mon_info):
			_region_selecting = true
		else:
			_pending_record_config = {}
			_restore_after_recording()
			_show_notice("无法打开系统桌面区域选框", true)
		return
	_begin_screen_recording(_recorder_config, Rect2i(), target_hwnd, Rect2i())


func _on_region_confirmed(global_rect: Rect2i, local_rect: Rect2i) -> void:
	if _private:
		_restore_after_recording()
		return
	var cfg: Dictionary = _pending_record_config if not _pending_record_config.is_empty() else _recorder_config
	_pending_record_config = {}
	_begin_screen_recording(cfg, global_rect, 0, local_rect)


func _on_region_cancelled() -> void:
	_pending_record_config = {}
	_restore_after_recording()


func _begin_screen_recording(cfg: Dictionary, region_rect: Rect2i, target_hwnd: int, local_region_rect: Rect2i = Rect2i()) -> void:
	if _private or _recorder == null:
		return
	if _media != null and bool(_state.get("loaded", false)) and not bool(_state.get("paused", true)):
		_media.toggle_pause()
	var err: String = _recorder.start_recording(cfg, region_rect, target_hwnd, local_region_rect)
	if not err.is_empty():
		_restore_after_recording()
		_show_notice(err, true)
		return
	if DisplayServer.get_name() != "headless":
		var win := get_window()
		if win.mode != Window.MODE_MINIMIZED:
			_pre_record_window_mode = win.mode
			win.mode = Window.MODE_MINIMIZED
	var is_cd: bool = _recorder.get_state() == ScreenRecorder.STATE_COUNTDOWN
	var has_mic: bool = bool(cfg.get("mic_audio", false))
	var mon_info: Dictionary = _recorder.find_monitor(int(cfg.get("monitor_index", 0)))
	_native_pill_active = true
	_recorder.show_native_pill(mon_info, has_mic, is_cd)
	if is_cd:
		_recorder.set_native_pill_countdown(3)


func _stop_screen_recording() -> void:
	if _recorder == null or not _recorder.is_busy():
		return
	_recorder.stop_recording()


func _restore_after_recording() -> void:
	_native_pill_active = false
	if _recorder != null:
		_recorder.hide_native_pill()
		_recorder.hide_native_region_border()
	if DisplayServer.get_name() != "headless":
		var win := get_window()
		if win.mode == Window.MODE_MINIMIZED:
			win.mode = _pre_record_window_mode if _pre_record_window_mode != Window.MODE_MINIMIZED else Window.MODE_WINDOWED
		win.grab_focus()


func _on_recorder_state_changed(state_name: String) -> void:
	if state_name == ScreenRecorder.STATE_RECORDING and _native_pill_active and _recorder != null:
		_recorder.switch_native_pill_to_recording(bool(_recorder_config.get("mic_audio", false)))
	elif state_name == ScreenRecorder.STATE_IDLE:
		_restore_after_recording()
	_update_record_button()
	_update_fullscreen_controls()


func _on_recorder_countdown_tick(seconds_left: int) -> void:
	if _native_pill_active and _recorder != null:
		_recorder.set_native_pill_countdown(seconds_left)


func _on_recording_finished(file_path: String, duration_sec: float, file_size: int, encoder_name: String) -> void:
	_restore_after_recording()
	_last_recorded_path = file_path
	var mb: float = float(file_size) / 1048576.0
	var summary := "录屏已保存（%s · %.1f MB · %s）" % [ScreenRecorder.format_duration(duration_sec), mb, encoder_name]
	_show_record_done_bar(summary)
	var should_auto_play: bool = bool(_recorder.get_active_config().get("auto_play", _recorder_config.get("auto_play", true))) if _recorder != null else bool(_recorder_config.get("auto_play", true))
	if not _private and should_auto_play and FileAccess.file_exists(file_path):
		_receive_files(PackedStringArray([file_path]))


func _on_recording_failed(message: String) -> void:
	_restore_after_recording()
	_show_notice(message, true)


func _show_record_done_bar(text: String) -> void:
	if _record_done_bar == null or _record_done_label == null:
		_show_notice(text)
		return
	_record_done_version += 1
	var ver: int = _record_done_version
	_record_done_label.text = text
	_record_done_bar.show()
	await get_tree().create_timer(7.0).timeout
	if _record_done_version == ver and _record_done_bar != null:
		_record_done_bar.hide()


func _reveal_file_path(path: String, allow_in_private: bool = false) -> bool:
	if (not allow_in_private and _private) or path.is_empty():
		return false
	var is_dir: bool = DirAccess.dir_exists_absolute(path)
	var is_file: bool = FileAccess.file_exists(path)
	if not is_dir and not is_file:
		return false
	if DisplayServer.get_name() == "headless":
		return true
	if is_dir:
		return OS.shell_open(path) == OK
	if _recorder != null and _recorder.reveal_file_in_explorer(path):
		return true
	var win_path: String = path.replace("/", "\\")
	return OS.create_process("explorer.exe", PackedStringArray(["/select,", win_path])) > 0


# ==================== FFmpeg Toolbox ====================

func _setup_toolbox(headless: bool) -> void:
	_toolbox = FfmpegToolbox.new()
	_toolbox.setup(_recorder, _runtime_dir)
	_toolbox.batch_started.connect(func(_total: int) -> void:
		_update_toolbox_button()
	)
	_toolbox.batch_finished.connect(_on_toolbox_batch_finished)
	add_child(_toolbox)

	if not headless:
		_toolbox_output_dir = _load_toolbox_output_dir()

	_toolbox_dialog = ToolboxDialog.new()
	_toolbox_dialog.setup(
		_toolbox,
		func() -> String: return "" if _private else _path,
		func() -> float: return float(_state.get("position", 0.0)) if bool(_state.get("loaded", false)) else 0.0
	)
	_toolbox_dialog.play_output_requested.connect(_on_toolbox_play_output)
	_toolbox_dialog.reveal_output_requested.connect(func(out_path: String) -> void:
		_reveal_file_path(out_path, true)
	)
	_toolbox_dialog.output_dir_changed.connect(func(dir_path: String) -> void:
		if not _private:
			_toolbox_output_dir = dir_path
			if DisplayServer.get_name() != "headless":
				_save_toolbox_output_dir(dir_path)
	)
	add_child(_toolbox_dialog)
	_update_toolbox_button()


func _load_toolbox_output_dir() -> String:
	if not FileAccess.file_exists(TOOLBOX_CONFIG_PATH):
		return ""
	var raw: String = FileAccess.get_file_as_string(TOOLBOX_CONFIG_PATH)
	var parsed: Variant = JSON.parse_string(raw)
	if parsed is Dictionary:
		return str(parsed.get("output_dir", "")).strip_edges()
	return ""


func _save_toolbox_output_dir(dir_path: String) -> void:
	var file := FileAccess.open(TOOLBOX_CONFIG_PATH, FileAccess.WRITE)
	if file == null:
		return
	file.store_string(JSON.stringify({"output_dir": dir_path}, "\t"))
	file.close()


func _update_toolbox_button() -> void:
	if _toolbox_button == null:
		return
	var compact: bool = _is_compact_layout()
	var avail: bool = _toolbox != null and _toolbox.is_available()
	var running: bool = _toolbox != null and _toolbox.is_running()
	_toolbox_button.disabled = not avail
	_toolbox_button.custom_minimum_size = Vector2(32 if compact else 0, 32)
	_toolbox_button.text = "" if compact else ("处理中…" if running else "工具箱")
	if running:
		_toolbox_button.tooltip_text = "FFmpeg 工具箱正在后台处理，点击查看进度"
	elif not avail:
		_toolbox_button.tooltip_text = "未找到内置 FFmpeg 工具组件"
	else:
		_toolbox_button.tooltip_text = "FFmpeg 影音工具箱（批处理转换 / 裁剪 / 音频提取 / 合并 / GIF 与抽帧）"


func _open_toolbox_dialog() -> bool:
	if _toolbox == null or not _toolbox.is_available():
		_show_notice("未找到内置 FFmpeg 或工具箱执行组件", true)
		return false
	if _toolbox_dialog == null:
		return false
	var available: Vector2i = DisplayScale.available_dialog_size(DisplayScale.logical_viewport_size(get_window()))
	_toolbox_dialog.open_dialog(available, _private, "" if _private else _toolbox_output_dir)
	return true


func _on_toolbox_play_output(out_path: String) -> void:
	if out_path.is_empty() or not FileAccess.file_exists(out_path):
		return
	if _toolbox_dialog != null and _toolbox_dialog.visible:
		_toolbox_dialog.hide()
	if _private:
		_open_private_file(out_path)
	else:
		_adding = false
		_receive_files(PackedStringArray([out_path]))


func _on_toolbox_batch_finished(success_count: int, fail_count: int, cancelled: bool, _outputs: PackedStringArray, _last_error: String) -> void:
	_update_toolbox_button()
	if _toolbox_dialog == null or not _toolbox_dialog.visible:
		if cancelled:
			_show_notice("工具箱任务已取消")
		elif fail_count == 0:
			_show_notice("工具箱批处理完成（成功 %d 项）" % success_count)
		else:
			_show_notice("工具箱批处理结束：成功 %d 项，失败 %d 项" % [success_count, fail_count], true)


func _setup_bt(headless: bool) -> void:
	if headless:
		return
	_bt_manager = BtManager.new()
	add_child(_bt_manager)
	_bt_manager.setup(_media, _runtime_dir)
	_bt_manager.torrent_loading.connect(_on_bt_loading)
	_bt_manager.torrent_ready.connect(_on_bt_ready)
	_bt_manager.torrent_failed.connect(_on_bt_failed)
	_bt_manager.stats_updated.connect(_on_bt_stats)
	_bt_manager.subtitle_ready.connect(_on_bt_subtitle_ready)


func _display_title_for_path(path: String) -> String:
	if BtManager.is_bt_uri(path):
		var parsed := BtManager.parse_bt_uri(path)
		var name := str(parsed.get("name", ""))
		if not name.is_empty():
			return name
	return path.get_file()


func _open_bt_dialog() -> void:
	if _bt_manager == null or not _bt_manager.has_binary():
		_show_notice("未找到 BT 流媒体组件 iplay-bt.exe", true)
		return
	if _bt_dialog == null:
		_bt_dialog = ConfirmationDialog.new()
		_bt_dialog.title = "打开磁力链接或种子"
		_bt_dialog.ok_button_text = "立即播放"
		_bt_dialog.cancel_button_text = "取消"
		_bt_dialog.min_size = Vector2i(520, 150)
		var box := VBoxContainer.new()
		box.add_theme_constant_override("separation", 8)
		var hint := Label.new()
		hint.text = "粘贴 magnet:? 磁力链接或输入本地 .torrent 文件路径（也可直接拖入 .torrent 文件）"
		hint.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
		box.add_child(hint)
		_bt_input = LineEdit.new()
		_bt_input.placeholder_text = "magnet:?xt=urn:btih:..."
		_bt_input.clear_button_enabled = true
		_bt_input.text_submitted.connect(func(_t: String) -> void:
			_bt_dialog.hide()
			_open_bt_source(_bt_input.text)
		)
		box.add_child(_bt_input)
		_bt_dialog.add_child(box)
		_bt_dialog.confirmed.connect(func() -> void:
			_open_bt_source(_bt_input.text)
		)
		add_child(_bt_dialog)
	var clip := DisplayServer.clipboard_get().strip_edges()
	if clip.to_lower().begins_with("magnet:"):
		_bt_input.text = clip
	else:
		_bt_input.text = ""
	_bt_dialog.popup_centered()
	_bt_input.grab_focus()
	_bt_input.select_all()


func _open_bt_source(source: String) -> void:
	var cleaned := source.strip_edges()
	if cleaned.is_empty():
		return
	if _bt_manager == null or not _bt_manager.has_binary():
		_show_notice("未找到 BT 流媒体组件 iplay-bt.exe", true)
		return
	if _private and not _bt_private_warned:
		_bt_private_warned = true
		_show_notice("隐私模式 BT 播放采用纯内存缓存（零落盘），但 P2P 连接会向节点暴露您的公网 IP", true)
	_set_stage_status("正在解析 BT 资源…", true, cleaned.get_file() if not cleaned.to_lower().begins_with("magnet:") else "磁力链接")
	_bt_manager.open_source(cleaned, _private)


func _on_bt_loading(message: String) -> void:
	if _texture == null or _state.get("loading", false):
		_set_stage_status(message, true)
	else:
		_show_notice(message, false)


func _on_bt_ready(_torrent_id: String, items: Array, _subtitles: Array) -> void:
	if items.is_empty():
		_show_notice("种子中没有可播放的音视频文件", true)
		return
	if _private:
		var best: Dictionary = items[0]
		for item in items:
			if int(item.get("length", 0)) > int(best.get("length", 0)):
				best = item
		_start_media(str(best.get("uri", "")))
		return

	var uris := PackedStringArray()
	var names := PackedStringArray()
	for item in items:
		uris.append(str(item.get("uri", "")))
		names.append(str(item.get("name", "")))
	if _adding and not _queue.entries.is_empty():
		_queue.append_with_names(uris, names)
		_refresh_queue()
		return
	_queue.replace(PackedStringArray())
	_queue.append_with_names(uris, names)
	_selected = _queue.entries[0]
	_play_selected(_selected)


func _on_bt_failed(message: String) -> void:
	_set_stage_status("BT 加载失败：" + message, _texture == null)
	_show_notice("BT 加载失败：" + message, true)


func _on_bt_stats(_torrent_id: String, stats: Dictionary) -> void:
	_bt_stats = stats


func _on_bt_subtitle_ready(_torrent_id: String, local_path: String) -> void:
	if _media == null or local_path.is_empty() or not FileAccess.file_exists(local_path):
		return
	if not BtManager.is_bt_uri(_path):
		return
	var err: String = str(_media.add_subtitle_file(local_path))
	if err.is_empty():
		_show_notice("已自动加载种子内置外挂字幕：" + local_path.get_file(), false)


func _format_bt_speed(bps: int) -> String:
	if bps >= 1048576:
		return "%.1f MB/s" % (float(bps) / 1048576.0)
	if bps >= 1024:
		return "%d KB/s" % int(round(float(bps) / 1024.0))
	return "%d B/s" % maxi(bps, 0)


