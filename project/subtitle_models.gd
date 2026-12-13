extends RefCounted

const CONFIG_PATH := "user://subtitle-config.json"

const WHISPER_FILENAME := "ggml-base.bin"
const WHISPER_APPROX_MB := 148
const WHISPER_MIN_BYTES := 20 * 1024 * 1024
const WHISPER_SHA256 := "60ed5bc3dd14eea856493d334349b405782ddcaf0028d4b5df4088345fba2efe"
const WHISPER_URLS := [
	"https://www.modelscope.cn/models/timeless/whispercpp/resolve/master/ggml-base.bin",
	"https://hf-mirror.com/ggerganov/whisper.cpp/resolve/main/ggml-base.bin",
	"https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-base.bin",
]

const TRANSLATOR_FILENAME := "qwen2.5-0.5b-instruct-q4_k_m.gguf"
const TRANSLATOR_APPROX_MB := 491
const TRANSLATOR_MIN_BYTES := 100 * 1024 * 1024
const TRANSLATOR_SHA256 := "74a4da8c9fdbcd15bd1f6d01d621410d31c6fc00986f5eb687824e7b93d7a9db"
const TRANSLATOR_URLS := [
	"https://www.modelscope.cn/models/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/master/qwen2.5-0.5b-instruct-q4_k_m.gguf",
	"https://hf-mirror.com/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf",
	"https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf",
]

const DEFAULT_TEXT_COLOR := "#F8FAFC"
const DEFAULT_TEXT_ALPHA := 1.0
const MIN_TEXT_ALPHA := 0.25
const DEFAULT_BG_ALPHA := 0.80
const DEFAULT_FONT_SIZE := 17
const MIN_FONT_SIZE := 14
const MAX_FONT_SIZE := 32
const DEFAULT_POS_X := 0.50
const DEFAULT_POS_Y := 0.90
const CAPTION_MARGIN := 12.0
const CENTER_SNAP_THRESHOLD := 0.02

const COLOR_PRESETS := [
	{"label": "纯白", "hex": "#F8FAFC"},
	{"label": "暖黄", "hex": "#FDE047"},
	{"label": "冰蓝", "hex": "#38BDF8"},
	{"label": "浅绿", "hex": "#4ADE80"},
	{"label": "柔粉", "hex": "#F9A8D4"},
]

const TARGET_LANGUAGES := [
	{"code": "off", "label": "关闭实时字幕", "short": "字幕", "english": "", "whisper_matches": []},
	{"code": "zh-CN", "label": "简体中文", "short": "字幕·中", "english": "Simplified Chinese", "whisper_matches": ["chinese", "zh"]},
	{"code": "zh-TW", "label": "繁体中文", "short": "字幕·繁", "english": "Traditional Chinese", "whisper_matches": []},
	{"code": "en", "label": "英语", "short": "字幕·英", "english": "English", "whisper_matches": ["english", "en"]},
	{"code": "ja", "label": "日语", "short": "字幕·日", "english": "Japanese", "whisper_matches": ["japanese", "ja"]},
	{"code": "ko", "label": "韩语", "short": "字幕·韩", "english": "Korean", "whisper_matches": ["korean", "ko"]},
	{"code": "fr", "label": "法语", "short": "字幕·法", "english": "French", "whisper_matches": ["french", "fr"]},
	{"code": "de", "label": "德语", "short": "字幕·德", "english": "German", "whisper_matches": ["german", "de"]},
	{"code": "es", "label": "西班牙语", "short": "字幕·西", "english": "Spanish", "whisper_matches": ["spanish", "es"]},
	{"code": "ru", "label": "俄语", "short": "字幕·俄", "english": "Russian", "whisper_matches": ["russian", "ru"]},
	{"code": "orig", "label": "仅原语言转写（不翻译）", "short": "字幕·原", "english": "", "whisper_matches": []},
]


static func get_language_info(code: String) -> Dictionary:
	for entry_var in TARGET_LANGUAGES:
		var entry: Dictionary = entry_var
		if str(entry.get("code", "")) == code:
			return entry
	return TARGET_LANGUAGES[0]


static func is_valid_language(code: String) -> bool:
	for entry_var in TARGET_LANGUAGES:
		var entry: Dictionary = entry_var
		if str(entry.get("code", "")) == code:
			return true
	return false


static func needs_translator(code: String) -> bool:
	return code != "off" and code != "orig"


static func matches_detected_language(target_code: String, detected: String) -> bool:
	if target_code == "orig":
		return true
	var normalized: String = detected.strip_edges().to_lower()
	if normalized.is_empty():
		return false
	var info: Dictionary = get_language_info(target_code)
	var matches: Array = info.get("whisper_matches", [])
	for item in matches:
		if normalized == str(item).to_lower():
			return true
	return false


static func models_dir() -> String:
	return OS.get_user_data_dir().path_join("models")


static func ensure_models_dir() -> String:
	var dir_path: String = models_dir()
	DirAccess.make_dir_recursive_absolute(dir_path)
	return dir_path


static func bundled_models_dir(runtime_dir: String) -> String:
	return runtime_dir.path_join("models")


static func file_size_bytes(path: String) -> int:
	if path.is_empty() or not FileAccess.file_exists(path):
		return 0
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return 0
	var length: int = f.get_length()
	f.close()
	return length


static func resolve_whisper_model(config: Dictionary, runtime_dir: String) -> String:
	var custom: String = str(config.get("whisper_model", "")).strip_edges()
	if file_size_bytes(custom) >= WHISPER_MIN_BYTES:
		return custom
	var user_default: String = models_dir().path_join(WHISPER_FILENAME)
	if file_size_bytes(user_default) >= WHISPER_MIN_BYTES:
		return user_default
	var portable_default: String = bundled_models_dir(runtime_dir).path_join(WHISPER_FILENAME)
	if file_size_bytes(portable_default) >= WHISPER_MIN_BYTES:
		return portable_default
	for dir_path in [models_dir(), bundled_models_dir(runtime_dir)]:
		var found: String = _find_first_model_in_dir(dir_path, ".bin", WHISPER_MIN_BYTES)
		if not found.is_empty():
			return found
	return ""


static func resolve_translator_model(config: Dictionary, runtime_dir: String) -> String:
	var custom: String = str(config.get("translator_model", "")).strip_edges()
	if file_size_bytes(custom) >= TRANSLATOR_MIN_BYTES:
		return custom
	var user_default: String = models_dir().path_join(TRANSLATOR_FILENAME)
	if file_size_bytes(user_default) >= TRANSLATOR_MIN_BYTES:
		return user_default
	var portable_default: String = bundled_models_dir(runtime_dir).path_join(TRANSLATOR_FILENAME)
	if file_size_bytes(portable_default) >= TRANSLATOR_MIN_BYTES:
		return portable_default
	for dir_path in [models_dir(), bundled_models_dir(runtime_dir)]:
		var found: String = _find_first_model_in_dir(dir_path, ".gguf", TRANSLATOR_MIN_BYTES)
		if not found.is_empty():
			return found
	return ""


static func _find_first_model_in_dir(dir_path: String, suffix: String, min_bytes: int) -> String:
	if dir_path.is_empty() or not DirAccess.dir_exists_absolute(dir_path):
		return ""
	var dir := DirAccess.open(dir_path)
	if dir == null:
		return ""
	dir.list_dir_begin()
	var entry: String = dir.get_next()
	while not entry.is_empty():
		if not dir.current_is_dir() and entry.to_lower().ends_with(suffix):
			var candidate: String = dir_path.path_join(entry)
			if file_size_bytes(candidate) >= min_bytes:
				dir.list_dir_end()
				return candidate
		entry = dir.get_next()
	dir.list_dir_end()
	return ""


static func normalize_color_hex(raw: String) -> String:
	var cleaned: String = raw.strip_edges()
	if not cleaned.is_empty() and Color.html_is_valid(cleaned):
		var c := Color.html(cleaned)
		return "#" + c.to_html(false).to_upper()
	return DEFAULT_TEXT_COLOR


static func default_style() -> Dictionary:
	return {
		"text_color": DEFAULT_TEXT_COLOR,
		"text_alpha": DEFAULT_TEXT_ALPHA,
		"bg_alpha": DEFAULT_BG_ALPHA,
		"font_size": DEFAULT_FONT_SIZE,
		"pos_x": DEFAULT_POS_X,
		"pos_y": DEFAULT_POS_Y,
	}


static func normalize_style(config: Dictionary) -> Dictionary:
	var raw_text_alpha: float = float(config.get("text_alpha", DEFAULT_TEXT_ALPHA))
	if not is_finite(raw_text_alpha):
		raw_text_alpha = DEFAULT_TEXT_ALPHA
	var raw_bg_alpha: float = float(config.get("bg_alpha", DEFAULT_BG_ALPHA))
	if not is_finite(raw_bg_alpha):
		raw_bg_alpha = DEFAULT_BG_ALPHA
	var raw_font_size: int = int(round(float(config.get("font_size", DEFAULT_FONT_SIZE))))
	var raw_pos_x: float = float(config.get("pos_x", DEFAULT_POS_X))
	if not is_finite(raw_pos_x):
		raw_pos_x = DEFAULT_POS_X
	var raw_pos_y: float = float(config.get("pos_y", DEFAULT_POS_Y))
	if not is_finite(raw_pos_y):
		raw_pos_y = DEFAULT_POS_Y
	return {
		"text_color": normalize_color_hex(str(config.get("text_color", DEFAULT_TEXT_COLOR))),
		"text_alpha": clampf(snappedf(raw_text_alpha, 0.01), MIN_TEXT_ALPHA, 1.0),
		"bg_alpha": clampf(snappedf(raw_bg_alpha, 0.01), 0.0, 1.0),
		"font_size": clampi(raw_font_size, MIN_FONT_SIZE, MAX_FONT_SIZE),
		"pos_x": clampf(snappedf(raw_pos_x, 0.001), 0.0, 1.0),
		"pos_y": clampf(snappedf(raw_pos_y, 0.001), 0.0, 1.0),
	}


static func compute_caption_top_left(layer_size: Vector2, caption_size: Vector2, pos_x: float, pos_y: float) -> Vector2:
	if layer_size.x <= 0.0 or layer_size.y <= 0.0:
		return Vector2(CAPTION_MARGIN, CAPTION_MARGIN)
	var min_x: float = CAPTION_MARGIN
	var min_y: float = CAPTION_MARGIN
	var max_x: float = maxf(min_x, layer_size.x - caption_size.x - CAPTION_MARGIN)
	var max_y: float = maxf(min_y, layer_size.y - caption_size.y - CAPTION_MARGIN)
	var center_x: float = clampf(pos_x, 0.0, 1.0) * layer_size.x
	var center_y: float = clampf(pos_y, 0.0, 1.0) * layer_size.y
	return Vector2(
		clampf(center_x - caption_size.x * 0.5, min_x, max_x),
		clampf(center_y - caption_size.y * 0.5, min_y, max_y)
	)


static func compute_normalized_pos(layer_size: Vector2, caption_size: Vector2, top_left: Vector2, snap_center: bool = true) -> Vector2:
	if layer_size.x <= 0.0 or layer_size.y <= 0.0:
		return Vector2(DEFAULT_POS_X, DEFAULT_POS_Y)
	var min_x: float = CAPTION_MARGIN
	var min_y: float = CAPTION_MARGIN
	var max_x: float = maxf(min_x, layer_size.x - caption_size.x - CAPTION_MARGIN)
	var max_y: float = maxf(min_y, layer_size.y - caption_size.y - CAPTION_MARGIN)
	var clamped_x: float = clampf(top_left.x, min_x, max_x)
	var clamped_y: float = clampf(top_left.y, min_y, max_y)
	var norm_x: float = clampf((clamped_x + caption_size.x * 0.5) / layer_size.x, 0.0, 1.0)
	var norm_y: float = clampf((clamped_y + caption_size.y * 0.5) / layer_size.y, 0.0, 1.0)
	if snap_center and absf(norm_x - 0.5) <= CENTER_SNAP_THRESHOLD:
		norm_x = 0.5
	return Vector2(snappedf(norm_x, 0.001), snappedf(norm_y, 0.001))


static func load_config(path: String = CONFIG_PATH) -> Dictionary:
	var defaults := {
		"target_lang": "off",
		"whisper_model": "",
		"translator_model": "",
		"text_color": DEFAULT_TEXT_COLOR,
		"text_alpha": DEFAULT_TEXT_ALPHA,
		"bg_alpha": DEFAULT_BG_ALPHA,
		"font_size": DEFAULT_FONT_SIZE,
		"pos_x": DEFAULT_POS_X,
		"pos_y": DEFAULT_POS_Y,
	}
	if not FileAccess.file_exists(path):
		return defaults
	var raw: String = FileAccess.get_file_as_string(path)
	if raw.is_empty():
		return defaults
	var parsed: Variant = JSON.parse_string(raw)
	if not (parsed is Dictionary):
		return defaults
	var data: Dictionary = parsed
	var lang: String = str(data.get("target_lang", "off"))
	defaults["target_lang"] = lang if is_valid_language(lang) else "off"
	defaults["whisper_model"] = str(data.get("whisper_model", ""))
	defaults["translator_model"] = str(data.get("translator_model", ""))
	var style: Dictionary = normalize_style(data)
	for key in style.keys():
		defaults[key] = style[key]
	return defaults


static func save_config(config: Dictionary, path: String = CONFIG_PATH) -> bool:
	var lang: String = str(config.get("target_lang", "off"))
	var style: Dictionary = normalize_style(config)
	var payload := {
		"target_lang": lang if is_valid_language(lang) else "off",
		"whisper_model": str(config.get("whisper_model", "")),
		"translator_model": str(config.get("translator_model", "")),
		"text_color": style["text_color"],
		"text_alpha": style["text_alpha"],
		"bg_alpha": style["bg_alpha"],
		"font_size": style["font_size"],
		"pos_x": style["pos_x"],
		"pos_y": style["pos_y"],
	}
	var f := FileAccess.open(path, FileAccess.WRITE)
	if f == null:
		return false
	f.store_string(JSON.stringify(payload, "\t"))
	f.close()
	return true


static func format_size_mb(bytes: int) -> String:
	if bytes <= 0:
		return "0 MB"
	return "%.1f MB" % (float(bytes) / (1024.0 * 1024.0))


static func url_source_label(url: String) -> String:
	if "modelscope.cn" in url:
		return "魔搭社区"
	if "hf-mirror.com" in url:
		return "HF 镜像源"
	return "HuggingFace 官方源"


static func compute_file_sha256(path: String) -> String:
	if path.is_empty() or not FileAccess.file_exists(path):
		return ""
	var f := FileAccess.open(path, FileAccess.READ)
	if f == null:
		return ""
	var ctx := HashingContext.new()
	if ctx.start(HashingContext.HASH_SHA256) != OK:
		f.close()
		return ""
	while not f.eof_reached():
		var chunk: PackedByteArray = f.get_buffer(1024 * 1024)
		if chunk.is_empty():
			break
		ctx.update(chunk)
	f.close()
	return ctx.finish().hex_encode().to_lower()
