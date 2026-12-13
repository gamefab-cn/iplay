extends AcceptDialog

signal models_updated(config: Dictionary)

const SubtitleModels = preload("res://subtitle_models.gd")

var _runtime_dir := ""
var _config: Dictionary = {}

var _whisper_status: Label
var _translator_status: Label
var _progress_label: Label
var _progress_bar: ProgressBar
var _download_button: Button
var _pick_whisper_button: Button
var _pick_translator_button: Button
var _open_dir_button: Button
var _file_picker: FileDialog
var _picking_kind := ""

var _http: HTTPRequest
var _downloading := false
var _download_queue: Array = []
var _current_task: Dictionary = {}
var _current_url_index := 0
var _partial_path := ""


func _ready() -> void:
	title = "离线实时字幕 · 模型管理"
	ok_button_text = "关闭"
	min_size = Vector2i(520, 320)
	unresizable = false

	var root := VBoxContainer.new()
	root.add_theme_constant_override("separation", 12)
	add_child(root)

	var intro := Label.new()
	intro.text = "实时语音翻译完全在本地离线运行（无音频上传）。首次使用请一次性下载模型，或手动导入已有的本地模型文件。"
	intro.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	intro.theme_type_variation = &"StatusSubtitle"
	root.add_child(intro)

	var whisper_row := HBoxContainer.new()
	whisper_row.add_theme_constant_override("separation", 10)
	root.add_child(whisper_row)

	var whisper_box := VBoxContainer.new()
	whisper_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	whisper_row.add_child(whisper_box)
	var whisper_title := Label.new()
	whisper_title.text = "1. 离线语音识别模型（Whisper Base，约 %d MB）" % SubtitleModels.WHISPER_APPROX_MB
	whisper_box.add_child(whisper_title)
	_whisper_status = Label.new()
	_whisper_status.theme_type_variation = &"MutedHint"
	_whisper_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	whisper_box.add_child(_whisper_status)

	_pick_whisper_button = Button.new()
	_pick_whisper_button.text = "导入 .bin…"
	_pick_whisper_button.theme_type_variation = &"SubtleButton"
	_pick_whisper_button.pressed.connect(func() -> void: _open_file_picker("whisper"))
	whisper_row.add_child(_pick_whisper_button)

	var trans_row := HBoxContainer.new()
	trans_row.add_theme_constant_override("separation", 10)
	root.add_child(trans_row)

	var trans_box := VBoxContainer.new()
	trans_box.size_flags_horizontal = Control.SIZE_EXPAND_FILL
	trans_row.add_child(trans_box)
	var trans_title := Label.new()
	trans_title.text = "2. 离线多语种翻译模型（Qwen2.5-0.5B GGUF，约 %d MB）" % SubtitleModels.TRANSLATOR_APPROX_MB
	trans_box.add_child(trans_title)
	_translator_status = Label.new()
	_translator_status.theme_type_variation = &"MutedHint"
	_translator_status.autowrap_mode = TextServer.AUTOWRAP_WORD_SMART
	trans_box.add_child(_translator_status)

	_pick_translator_button = Button.new()
	_pick_translator_button.text = "导入 .gguf…"
	_pick_translator_button.theme_type_variation = &"SubtleButton"
	_pick_translator_button.pressed.connect(func() -> void: _open_file_picker("translator"))
	trans_row.add_child(_pick_translator_button)

	_progress_label = Label.new()
	_progress_label.theme_type_variation = &"MutedHint"
	_progress_label.visible = false
	root.add_child(_progress_label)

	_progress_bar = ProgressBar.new()
	_progress_bar.min_value = 0.0
	_progress_bar.max_value = 100.0
	_progress_bar.value = 0.0
	_progress_bar.custom_minimum_size = Vector2(0, 18)
	_progress_bar.visible = false
	root.add_child(_progress_bar)

	var actions := HBoxContainer.new()
	actions.add_theme_constant_override("separation", 8)
	root.add_child(actions)

	_download_button = Button.new()
	_download_button.text = "一键下载缺失模型"
	_download_button.theme_type_variation = &"PrimaryButton"
	_download_button.pressed.connect(_on_download_pressed)
	actions.add_child(_download_button)

	_open_dir_button = Button.new()
	_open_dir_button.text = "打开模型目录"
	_open_dir_button.theme_type_variation = &"SubtleButton"
	_open_dir_button.pressed.connect(_open_models_dir)
	actions.add_child(_open_dir_button)

	_file_picker = FileDialog.new()
	_file_picker.file_mode = FileDialog.FILE_MODE_OPEN_FILE
	_file_picker.access = FileDialog.ACCESS_FILESYSTEM
	_file_picker.use_native_dialog = false
	_file_picker.file_selected.connect(_on_local_model_selected)
	add_child(_file_picker)

	_http = HTTPRequest.new()
	_http.use_threads = true
	_http.accept_gzip = false
	_http.max_redirects = 8
	_http.request_completed.connect(_on_download_completed)
	add_child(_http)

	close_requested.connect(_on_close_requested)
	confirmed.connect(_on_close_requested)
	set_process(false)


func open_manager(runtime_dir: String, config: Dictionary, available_size: Vector2i) -> void:
	_runtime_dir = runtime_dir
	_config = config.duplicate(true)
	_refresh_status()
	content_scale_factor = 1.0
	popup_centered(Vector2i(560, 340).min(available_size).max(Vector2i(360, 260)))


func is_downloading() -> bool:
	return _downloading


func _refresh_status() -> void:
	var w_path: String = SubtitleModels.resolve_whisper_model(_config, _runtime_dir)
	var t_path: String = SubtitleModels.resolve_translator_model(_config, _runtime_dir)
	if w_path.is_empty():
		_whisper_status.text = "状态：未下载（点击下方「一键下载」或手动导入 .bin 文件）"
	else:
		_whisper_status.text = "状态：已就绪 · %s（%s）" % [w_path.get_file(), SubtitleModels.format_size_mb(SubtitleModels.file_size_bytes(w_path))]

	if t_path.is_empty():
		_translator_status.text = "状态：未下载（点击下方「一键下载」或手动导入 .gguf 文件）"
	else:
		_translator_status.text = "状态：已就绪 · %s（%s）" % [t_path.get_file(), SubtitleModels.format_size_mb(SubtitleModels.file_size_bytes(t_path))]

	var all_ready: bool = not w_path.is_empty() and not t_path.is_empty()
	if _downloading:
		_download_button.text = "取消下载"
		_download_button.disabled = false
	elif all_ready:
		_download_button.text = "全部模型已就绪"
		_download_button.disabled = true
	else:
		_download_button.text = "一键下载缺失模型"
		_download_button.disabled = false
	_pick_whisper_button.disabled = _downloading
	_pick_translator_button.disabled = _downloading


func _on_download_pressed() -> void:
	if _downloading:
		_cancel_download("已取消模型下载")
		return
	var target_dir: String = SubtitleModels.ensure_models_dir()
	_download_queue.clear()
	if SubtitleModels.resolve_whisper_model(_config, _runtime_dir).is_empty():
		_download_queue.append({
			"label": "语音识别模型（Whisper Base）",
			"dest": target_dir.path_join(SubtitleModels.WHISPER_FILENAME),
			"urls": SubtitleModels.WHISPER_URLS,
			"min_bytes": SubtitleModels.WHISPER_MIN_BYTES,
			"sha256": SubtitleModels.WHISPER_SHA256,
		})
	if SubtitleModels.resolve_translator_model(_config, _runtime_dir).is_empty():
		_download_queue.append({
			"label": "离线翻译模型（Qwen2.5-0.5B）",
			"dest": target_dir.path_join(SubtitleModels.TRANSLATOR_FILENAME),
			"urls": SubtitleModels.TRANSLATOR_URLS,
			"min_bytes": SubtitleModels.TRANSLATOR_MIN_BYTES,
			"sha256": SubtitleModels.TRANSLATOR_SHA256,
		})
	if _download_queue.is_empty():
		_refresh_status()
		return
	_downloading = true
	_progress_label.visible = true
	_progress_bar.visible = true
	_progress_bar.value = 0.0
	_refresh_status()
	set_process(true)
	_start_next_task()


func _start_next_task() -> void:
	if _download_queue.is_empty():
		_downloading = false
		set_process(false)
		_progress_bar.value = 100.0
		_progress_label.text = "全部离线模型下载并校验完成，可立即开启离线实时翻译字幕。"
		_refresh_status()
		models_updated.emit(_config.duplicate(true))
		return
	_current_task = _download_queue.pop_front()
	_current_url_index = 0
	_start_current_url()


func _start_current_url() -> void:
	var urls: Array = _current_task.get("urls", [])
	if _current_url_index >= urls.size():
		_cancel_download("下载或校验失败（请检查网络连接，或手动导入本地模型文件）")
		return
	var url: String = str(urls[_current_url_index])
	var dest: String = str(_current_task.get("dest", ""))
	_partial_path = dest + ".partial"
	if FileAccess.file_exists(_partial_path):
		DirAccess.remove_absolute(_partial_path)
	_http.download_file = _partial_path
	var source_hint: String = SubtitleModels.url_source_label(url)
	_progress_label.text = "正在从 %s 下载 %s…" % [source_hint, str(_current_task.get("label", ""))]
	_progress_bar.value = 0.0
	var err: int = _http.request(url)
	if err != OK:
		_current_url_index += 1
		_start_current_url()


func _process(_delta: float) -> void:
	if not _downloading:
		return
	var downloaded: int = _http.get_downloaded_bytes()
	var total: int = _http.get_body_size()
	var label: String = str(_current_task.get("label", ""))
	if total > 0:
		var pct: float = clampf(float(downloaded) * 100.0 / float(total), 0.0, 100.0)
		_progress_bar.value = pct
		_progress_label.text = "正在下载 %s：%s / %s（%.1f%%）" % [
			label,
			SubtitleModels.format_size_mb(downloaded),
			SubtitleModels.format_size_mb(total),
			pct,
		]
	elif downloaded > 0:
		_progress_label.text = "正在下载 %s：%s" % [label, SubtitleModels.format_size_mb(downloaded)]


func _on_download_completed(result: int, response_code: int, _headers: PackedStringArray, _body: PackedByteArray) -> void:
	if not _downloading:
		return
	var dest: String = str(_current_task.get("dest", ""))
	var min_bytes: int = int(_current_task.get("min_bytes", 1024))
	var expected_sha256: String = str(_current_task.get("sha256", "")).strip_edges().to_lower()
	var ok: bool = result == HTTPRequest.RESULT_SUCCESS and response_code >= 200 and response_code < 300 \
			and SubtitleModels.file_size_bytes(_partial_path) >= min_bytes
	if ok and not expected_sha256.is_empty():
		_progress_label.text = "正在校验 %s 的 SHA256…" % str(_current_task.get("label", ""))
		var actual_sha256: String = SubtitleModels.compute_file_sha256(_partial_path)
		if actual_sha256 != expected_sha256:
			ok = false
	if not ok:
		if FileAccess.file_exists(_partial_path):
			DirAccess.remove_absolute(_partial_path)
		_current_url_index += 1
		_start_current_url()
		return
	if FileAccess.file_exists(dest):
		DirAccess.remove_absolute(dest)
	if DirAccess.rename_absolute(_partial_path, dest) != OK:
		_cancel_download("无法写入模型文件到用户目录")
		return
	_refresh_status()
	models_updated.emit(_config.duplicate(true))
	_start_next_task()


func _cancel_download(reason: String) -> void:
	_downloading = false
	set_process(false)
	_http.cancel_request()
	_download_queue.clear()
	if not _partial_path.is_empty() and FileAccess.file_exists(_partial_path):
		DirAccess.remove_absolute(_partial_path)
	_progress_label.visible = true
	_progress_label.text = reason
	_refresh_status()


func _open_file_picker(kind: String) -> void:
	_picking_kind = kind
	_file_picker.current_dir = SubtitleModels.ensure_models_dir()
	if kind == "whisper":
		_file_picker.title = "选择本地 Whisper 模型文件（.bin）"
		_file_picker.filters = PackedStringArray(["*.bin ; Whisper GGML 模型"])
	else:
		_file_picker.title = "选择本地离线翻译模型（.gguf）"
		_file_picker.filters = PackedStringArray(["*.gguf ; GGUF 翻译模型"])
	_file_picker.popup_centered(Vector2i(620, 420))


func _on_local_model_selected(path: String) -> void:
	if _picking_kind == "whisper":
		if SubtitleModels.file_size_bytes(path) < SubtitleModels.WHISPER_MIN_BYTES:
			_progress_label.visible = true
			_progress_label.text = "所选 .bin 文件过小，不是有效的 Whisper 模型。"
			return
		_config["whisper_model"] = path
	elif _picking_kind == "translator":
		if SubtitleModels.file_size_bytes(path) < SubtitleModels.TRANSLATOR_MIN_BYTES:
			_progress_label.visible = true
			_progress_label.text = "所选 .gguf 文件过小，不是有效的离线翻译模型。"
			return
		_config["translator_model"] = path
	SubtitleModels.save_config(_config)
	_progress_label.visible = true
	_progress_label.text = "已导入本地模型：" + path.get_file()
	_refresh_status()
	models_updated.emit(_config.duplicate(true))


func _open_models_dir() -> void:
	var dir_path: String = SubtitleModels.ensure_models_dir()
	OS.shell_open(dir_path)


func _on_close_requested() -> void:
	if _downloading:
		_cancel_download("已取消模型下载")
	hide()
