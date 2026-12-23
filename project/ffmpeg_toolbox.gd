class_name FfmpegToolbox
extends Node

signal batch_started(total_jobs: int)
signal job_progress(job_index: int, total_jobs: int, file_name: String, ratio: float, speed_text: String, eta_sec: float, log_text: String)
signal batch_finished(success_count: int, fail_count: int, cancelled: bool, outputs: PackedStringArray, last_error: String)
signal file_probed(path: String, info: Dictionary)
signal encoder_resolved(codec_pref: String, quality: String, encoder: String)

const MODE_CONVERT := "convert"
const MODE_TRIM := "trim"
const MODE_AUDIO := "audio"
const MODE_CONCAT := "concat"
const MODE_GIF := "gif"
const MODE_CUSTOM := "custom"

var _task: Object
var _recorder: Object
var _runtime_dir := ""

var _running := false
var _waiting_encoder_probe := false
var _cancelled := false
var _shutting_down := false
var _jobs: Array = []
var _job_index := -1
var _success_count := 0
var _fail_count := 0
var _outputs := PackedStringArray()
var _last_error := ""
var _active_temp_files := PackedStringArray()
var _poll_accum := 0.0
var _job_start_msec := 0
var _bg_tasks: Array[int] = []
var _probing_encoders: Dictionary = {}
var _pending_batch_files: Array = []
var _pending_batch_cfg: Dictionary = {}


func setup(recorder_ref: Object, runtime_dir: String) -> void:
	_recorder = recorder_ref
	_runtime_dir = runtime_dir
	if _task == null and ClassDB.class_exists(&"IplayFfmpegTask"):
		_task = ClassDB.instantiate(&"IplayFfmpegTask")


func get_runtime_dir() -> String:
	return _runtime_dir


func is_available() -> bool:
	return _task != null and FileAccess.file_exists(_ffmpeg_exe_path())


func is_running() -> bool:
	return _running


func probe_file(file_path: String) -> Dictionary:
	if not is_available() or file_path.is_empty():
		return {"duration": 0.0, "width": 0, "height": 0, "has_video": false, "has_audio": false}
	var res: Variant = _task.probe_media(_ffmpeg_exe_path(), file_path, _runtime_dir)
	return res if res is Dictionary else {"duration": 0.0, "width": 0, "height": 0, "has_video": false, "has_audio": false}


func probe_file_async(file_path: String) -> void:
	if _shutting_down or not is_available() or file_path.is_empty():
		return
	var task_ref: Object = _task
	var exe: String = _ffmpeg_exe_path()
	var work_dir: String = _runtime_dir
	var tid: int = WorkerThreadPool.add_task(func() -> void:
		var res: Variant = task_ref.probe_media(exe, file_path, work_dir)
		var info: Dictionary = res if res is Dictionary else {"duration": 0.0, "width": 0, "height": 0, "has_video": false, "has_audio": false}
		call_deferred("_on_probe_async_done", file_path, info)
	)
	_bg_tasks.append(tid)


func _on_probe_async_done(file_path: String, info: Dictionary) -> void:
	_reap_bg_tasks()
	if _shutting_down:
		return
	file_probed.emit(file_path, info)


static func parse_timecode(text: String) -> float:
	var s: String = text.strip_edges()
	if s.is_empty():
		return -1.0
	if s.is_valid_float():
		return maxf(0.0, float(s))
	var parts: PackedStringArray = s.split(":")
	if parts.size() == 2 and parts[0].is_valid_float() and parts[1].is_valid_float():
		return maxf(0.0, float(parts[0]) * 60.0 + float(parts[1]))
	if parts.size() == 3 and parts[0].is_valid_float() and parts[1].is_valid_float() and parts[2].is_valid_float():
		return maxf(0.0, float(parts[0]) * 3600.0 + float(parts[1]) * 60.0 + float(parts[2]))
	return -1.0


static func format_timecode(sec: float) -> String:
	var clamped: float = maxf(0.0, sec)
	var total: int = int(floor(clamped))
	@warning_ignore("integer_division")
	var hh: int = total / 3600
	@warning_ignore("integer_division")
	var mm: int = (total / 60) % 60
	var ss: int = total % 60
	var frac: int = int(round((clamped - float(total)) * 10.0))
	if frac >= 10:
		frac = 0
		ss += 1
		if ss >= 60:
			ss = 0
			mm += 1
	if frac > 0:
		return "%02d:%02d:%02d.%d" % [hh, mm, ss, frac]
	return "%02d:%02d:%02d" % [hh, mm, ss]


static func split_cli_args(raw: String) -> PackedStringArray:
	var out := PackedStringArray()
	var s: String = raw.strip_edges()
	if s.is_empty():
		return out
	var current := ""
	var in_quote := ""
	var i := 0
	while i < s.length():
		var ch: String = s.substr(i, 1)
		if not in_quote.is_empty():
			if ch == in_quote:
				in_quote = ""
			else:
				current += ch
		elif ch == "\"" or ch == "'":
			in_quote = ch
		elif ch == " " or ch == "\t":
			if not current.is_empty():
				out.append(current)
				current = ""
		else:
			current += ch
		i += 1
	if not current.is_empty():
		out.append(current)
	return out


static func format_command_preview(args: PackedStringArray) -> String:
	var parts := PackedStringArray(["ffmpeg"])
	for raw in args:
		var a: String = str(raw)
		if a == "-progress" or a == "pipe:1" or a == "-nostats":
			continue
		if a.find(" ") != -1 or a.find("\t") != -1 or a.find(";") != -1:
			parts.append("\"%s\"" % a.replace("\"", "\\\""))
		else:
			parts.append(a)
	return " ".join(parts)


static func unique_output_path(dir_path: String, stem: String, suffix: String, ext: String, reserved: Dictionary = {}) -> String:
	var clean_ext: String = ext.trim_prefix(".").to_lower()
	var base_name: String = "%s%s.%s" % [stem, suffix, clean_ext]
	var candidate: String = dir_path.path_join(base_name)
	if not FileAccess.file_exists(candidate) and not reserved.has(candidate.to_lower()):
		reserved[candidate.to_lower()] = true
		return candidate
	for idx in range(2, 1000):
		var alt: String = dir_path.path_join("%s%s_%d.%s" % [stem, suffix, idx, clean_ext])
		if not FileAccess.file_exists(alt) and not reserved.has(alt.to_lower()):
			reserved[alt.to_lower()] = true
			return alt
	var fallback: String = dir_path.path_join("%s%s_%d.%s" % [stem, suffix, Time.get_ticks_msec() % 10000, clean_ext])
	reserved[fallback.to_lower()] = true
	return fallback


static func unique_output_dir(parent_dir: String, folder_name: String, reserved: Dictionary = {}) -> String:
	var candidate: String = parent_dir.path_join(folder_name)
	if not DirAccess.dir_exists_absolute(candidate) and not reserved.has(candidate.to_lower()):
		reserved[candidate.to_lower()] = true
		return candidate
	for idx in range(2, 1000):
		var alt: String = parent_dir.path_join("%s_%d" % [folder_name, idx])
		if not DirAccess.dir_exists_absolute(alt) and not reserved.has(alt.to_lower()):
			reserved[alt.to_lower()] = true
			return alt
	var fallback: String = parent_dir.path_join("%s_%d" % [folder_name, Time.get_ticks_msec() % 10000])
	reserved[fallback.to_lower()] = true
	return fallback


func resolve_encoder(codec_pref: String, quality: String) -> String:
	if _recorder != null and _recorder.has_method("resolve_video_encoder"):
		return str(_recorder.resolve_video_encoder(codec_pref, quality))
	return "mpeg4"


func resolve_encoder_cached(codec_pref: String, quality: String) -> String:
	if _recorder != null and _recorder.has_method("get_cached_video_encoder"):
		return str(_recorder.get_cached_video_encoder(codec_pref, quality))
	return ""


func resolve_encoder_async(codec_pref: String, quality: String) -> void:
	if _shutting_down or _recorder == null or not _recorder.has_method("probe_video_encoder_sync"):
		return
	var cached: String = resolve_encoder_cached(codec_pref, quality)
	if not cached.is_empty():
		encoder_resolved.emit(codec_pref, quality, cached)
		return
	var key: String = "%s:%s" % [codec_pref, quality]
	if _probing_encoders.has(key):
		return
	_probing_encoders[key] = true
	var rec_ref: Object = _recorder
	var tid: int = WorkerThreadPool.add_task(func() -> void:
		var enc: String = str(rec_ref.probe_video_encoder_sync(codec_pref, quality))
		call_deferred("_on_encoder_async_done", codec_pref, quality, enc)
	)
	_bg_tasks.append(tid)


func _on_encoder_async_done(codec_pref: String, quality: String, enc: String) -> void:
	_reap_bg_tasks()
	var key: String = "%s:%s" % [codec_pref, quality]
	_probing_encoders.erase(key)
	if _shutting_down:
		return
	if _recorder != null and _recorder.has_method("cache_video_encoder"):
		_recorder.cache_video_encoder(codec_pref, quality, enc)
	encoder_resolved.emit(codec_pref, quality, enc)
	if _waiting_encoder_probe and not _cancelled:
		var pending_codec: String = str(_pending_batch_cfg.get("codec", "h264"))
		var pending_quality: String = str(_pending_batch_cfg.get("quality", "high"))
		if pending_codec == codec_pref and pending_quality == quality:
			_waiting_encoder_probe = false
			var files_copy: Array = _pending_batch_files
			var cfg_copy: Dictionary = _pending_batch_cfg
			_pending_batch_files = []
			_pending_batch_cfg = {}
			_finalize_and_launch_batch(files_copy, cfg_copy)


static func needs_video_encoder(cfg: Dictionary) -> bool:
	var mode: String = str(cfg.get("mode", MODE_CONVERT))
	if mode == MODE_CONVERT:
		return not bool(cfg.get("remux_only", false))
	if mode == MODE_TRIM:
		return bool(cfg.get("trim_accurate", false))
	if mode == MODE_CONCAT:
		return bool(cfg.get("concat_reencode", false))
	return false


func _resolve_encoder_for_plan(codec_pref: String, quality: String, allow_probe: bool) -> String:
	var cached: String = resolve_encoder_cached(codec_pref, quality)
	if not cached.is_empty():
		return cached
	if not allow_probe:
		return "<自动探测:%s>" % codec_pref
	return resolve_encoder(codec_pref, quality)


func build_job_plan(files: Array, cfg: Dictionary, include_progress_flags: bool = true) -> Dictionary:
	if files.is_empty():
		return {"error": "请先添加至少一个音视频文件。", "jobs": []}

	var mode: String = str(cfg.get("mode", MODE_CONVERT))
	var custom_out_dir: String = str(cfg.get("output_dir", "")).strip_edges()
	var use_source_dir: bool = bool(cfg.get("use_source_dir", true)) or custom_out_dir.is_empty()
	var extra_tokens: PackedStringArray = split_cli_args(str(cfg.get("extra_args", "")))
	var jobs: Array = []
	var reserved: Dictionary = {}

	if mode == MODE_CONCAT:
		if files.size() < 2:
			return {"error": "片段合并至少需要 2 个文件。", "jobs": []}
		var first_item: Dictionary = files[0]
		var first_path: String = str(first_item.get("path", ""))
		var out_dir: String = first_path.get_base_dir() if use_source_dir else custom_out_dir
		var stem: String = first_path.get_file().get_basename()
		var out_path: String = unique_output_path(out_dir, stem, "_merged", "mp4", reserved)
		var total_dur := 0.0
		var all_have_audio := true
		for entry in files:
			var d: Dictionary = entry
			total_dur += maxf(0.0, float(d.get("duration", 0.0)))
			if not bool(d.get("has_audio", true)):
				all_have_audio = false
		var reencode: bool = bool(cfg.get("concat_reencode", false))
		var args := PackedStringArray(["-hide_banner", "-y"])
		if include_progress_flags:
			args.append_array(PackedStringArray(["-progress", "pipe:1", "-nostats"]))
		var temp_list := ""
		if not reencode:
			temp_list = out_dir.path_join(".iplay_concat_%d.txt" % Time.get_ticks_msec())
			args.append_array(PackedStringArray(["-f", "concat", "-safe", "0", "-i", temp_list, "-c", "copy"]))
		else:
			var target_w: int = int(first_item.get("width", 1920))
			var target_h: int = int(first_item.get("height", 1080))
			if target_w < 16 or target_h < 16:
				target_w = 1920
				target_h = 1080
			@warning_ignore("integer_division")
			target_w = maxi(2, (target_w / 2) * 2)
			@warning_ignore("integer_division")
			target_h = maxi(2, (target_h / 2) * 2)
			var filter_parts := PackedStringArray()
			var concat_inputs := ""
			for idx in range(files.size()):
				var entry_d: Dictionary = files[idx]
				args.append_array(PackedStringArray(["-i", str(entry_d.get("path", ""))]))
				filter_parts.append(
					"[%d:v]scale=%d:%d:force_original_aspect_ratio=decrease,pad=%d:%d:(ow-iw)/2:(oh-ih)/2,setsar=1[v%d]"
					% [idx, target_w, target_h, target_w, target_h, idx]
				)
				if all_have_audio:
					concat_inputs += "[v%d][%d:a]" % [idx, idx]
				else:
					concat_inputs += "[v%d]" % idx
			if all_have_audio:
				filter_parts.append("%sconcat=n=%d:v=1:a=1[outv][outa]" % [concat_inputs, files.size()])
			else:
				filter_parts.append("%sconcat=n=%d:v=1:a=0[outv]" % [concat_inputs, files.size()])
			var enc: String = _resolve_encoder_for_plan(str(cfg.get("codec", "h264")), str(cfg.get("quality", "high")), include_progress_flags)
			args.append_array(PackedStringArray(["-filter_complex", ";".join(filter_parts), "-map", "[outv]"]))
			if all_have_audio:
				args.append_array(PackedStringArray(["-map", "[outa]"]))
			args.append_array(_encoder_args(enc, str(cfg.get("quality", "high"))))
			if all_have_audio:
				args.append_array(PackedStringArray(["-c:a", "aac", "-b:a", "192k"]))
		args.append_array(extra_tokens)
		args.append_array(PackedStringArray(["-movflags", "+faststart", out_path]))
		var concat_paths := PackedStringArray()
		for entry in files:
			concat_paths.append(str(entry.get("path", "")))
		jobs.append({
			"input_path": first_path,
			"display_name": "合并 %d 个片段 → %s" % [files.size(), out_path.get_file()],
			"output_path": out_path,
			"is_dir_output": false,
			"args": args,
			"duration": total_dur,
			"concat_list_path": temp_list,
			"concat_paths": concat_paths,
		})
		return {"error": "", "jobs": jobs}

	# Per-file batch modes: convert, trim, audio, gif/frames, custom.
	var cached_enc := ""
	for entry in files:
		var item: Dictionary = entry
		var in_path: String = str(item.get("path", ""))
		if in_path.is_empty():
			continue
		var out_dir: String = in_path.get_base_dir() if use_source_dir else custom_out_dir
		var stem: String = in_path.get_file().get_basename()
		var src_dur: float = maxf(0.0, float(item.get("duration", 0.0)))
		var args := PackedStringArray(["-hide_banner", "-y"])
		if include_progress_flags:
			args.append_array(PackedStringArray(["-progress", "pipe:1", "-nostats"]))
		var out_path := ""
		var is_dir_out := false
		var target_dur: float = src_dur

		if mode == MODE_CONVERT:
			var container: String = str(cfg.get("container", "mp4")).to_lower()
			if not (container in ["mp4", "mkv", "mov", "ts"]):
				container = "mp4"
			var remux_only: bool = bool(cfg.get("remux_only", false))
			out_path = unique_output_path(out_dir, stem, "_remux" if remux_only else "_conv", container, reserved)
			args.append_array(PackedStringArray(["-i", in_path]))
			if remux_only:
				args.append_array(PackedStringArray(["-c", "copy"]))
			else:
				var vf_parts := PackedStringArray()
				var transform_id: String = str(cfg.get("transform", "none"))
				if transform_id == "cw90":
					vf_parts.append("transpose=1")
				elif transform_id == "ccw90":
					vf_parts.append("transpose=2")
				elif transform_id == "rot180":
					vf_parts.append("transpose=1,transpose=1")
				elif transform_id == "hflip":
					vf_parts.append("hflip")
				var res_h: int = int(cfg.get("resolution", 0))
				if res_h > 0:
					vf_parts.append("scale=-2:%d" % res_h)
				else:
					vf_parts.append("scale=trunc(iw/2)*2:trunc(ih/2)*2")
				if not vf_parts.is_empty():
					args.append_array(PackedStringArray(["-vf", ",".join(vf_parts)]))
				var fps_val: int = int(cfg.get("fps", 0))
				if fps_val > 0:
					args.append_array(PackedStringArray(["-r", str(fps_val)]))
				if cached_enc.is_empty():
					cached_enc = _resolve_encoder_for_plan(str(cfg.get("codec", "h264")), str(cfg.get("quality", "high")), include_progress_flags)
				args.append_array(_encoder_args(cached_enc, str(cfg.get("quality", "high"))))
				var audio_mode: String = str(cfg.get("audio_mode", "copy"))
				if audio_mode == "mute":
					args.append("-an")
				elif audio_mode == "aac":
					args.append_array(PackedStringArray(["-c:a", "aac", "-b:a", "192k"]))
				else:
					args.append_array(PackedStringArray(["-c:a", "copy"]))
			args.append_array(extra_tokens)
			if container in ["mp4", "mov"]:
				args.append_array(PackedStringArray(["-movflags", "+faststart"]))
			args.append(out_path)

		elif mode == MODE_TRIM:
			var start_sec: float = maxf(0.0, float(cfg.get("start_sec", 0.0)))
			var end_sec: float = float(cfg.get("end_sec", -1.0))
			if end_sec > 0.0 and end_sec <= start_sec:
				return {"error": "裁剪结束时间必须大于开始时间。", "jobs": []}
			if end_sec > start_sec:
				target_dur = end_sec - start_sec
			elif src_dur > start_sec:
				target_dur = src_dur - start_sec
			var accurate: bool = bool(cfg.get("trim_accurate", false))
			var ext: String = in_path.get_extension().to_lower()
			if ext.is_empty() or not (ext in ["mp4", "mkv", "mov", "ts"]):
				ext = "mp4"
			if accurate:
				ext = "mp4"
			out_path = unique_output_path(out_dir, stem, "_trim", ext, reserved)
			if not accurate:
				if start_sec > 0.0:
					args.append_array(PackedStringArray(["-ss", "%.3f" % start_sec]))
				args.append_array(PackedStringArray(["-i", in_path]))
				if end_sec > start_sec:
					args.append_array(PackedStringArray(["-t", "%.3f" % (end_sec - start_sec)]))
				args.append_array(PackedStringArray(["-c", "copy", "-avoid_negative_ts", "make_zero"]))
			else:
				if start_sec > 0.0:
					args.append_array(PackedStringArray(["-ss", "%.3f" % start_sec]))
				args.append_array(PackedStringArray(["-i", in_path]))
				if end_sec > start_sec:
					args.append_array(PackedStringArray(["-t", "%.3f" % (end_sec - start_sec)]))
				args.append_array(PackedStringArray(["-vf", "scale=trunc(iw/2)*2:trunc(ih/2)*2"]))
				if cached_enc.is_empty():
					cached_enc = _resolve_encoder_for_plan(str(cfg.get("codec", "h264")), str(cfg.get("quality", "high")), include_progress_flags)
				args.append_array(_encoder_args(cached_enc, str(cfg.get("quality", "high"))))
				args.append_array(PackedStringArray(["-c:a", "aac", "-b:a", "192k"]))
			args.append_array(extra_tokens)
			if ext in ["mp4", "mov"]:
				args.append_array(PackedStringArray(["-movflags", "+faststart"]))
			args.append(out_path)

		elif mode == MODE_AUDIO:
			var action: String = str(cfg.get("audio_action", "extract"))
			var use_loudnorm: bool = bool(cfg.get("loudnorm", false))
			if action == "extract":
				var afmt: String = str(cfg.get("audio_format", "aac"))
				var aext: String = "flac" if afmt == "flac" else ("wav" if afmt == "wav" else "m4a")
				out_path = unique_output_path(out_dir, stem, "_audio", aext, reserved)
				args.append_array(PackedStringArray(["-i", in_path, "-vn"]))
				if use_loudnorm:
					args.append_array(PackedStringArray(["-af", "loudnorm"]))
				if afmt == "flac":
					args.append_array(PackedStringArray(["-c:a", "flac"]))
				elif afmt == "wav":
					args.append_array(PackedStringArray(["-c:a", "pcm_s16le", "-ar", "48000", "-ac", "2"]))
				else:
					args.append_array(PackedStringArray(["-c:a", "aac", "-b:a", "256k"]))
				args.append_array(extra_tokens)
				args.append(out_path)
			elif action == "strip":
				var sext: String = in_path.get_extension().to_lower()
				if sext.is_empty() or not (sext in ["mp4", "mkv", "mov"]):
					sext = "mp4"
				out_path = unique_output_path(out_dir, stem, "_muted", sext, reserved)
				args.append_array(PackedStringArray(["-i", in_path, "-c:v", "copy", "-an"]))
				args.append_array(extra_tokens)
				if sext in ["mp4", "mov"]:
					args.append_array(PackedStringArray(["-movflags", "+faststart"]))
				args.append(out_path)
			else:
				var ext_audio: String = str(cfg.get("external_audio", "")).strip_edges()
				if ext_audio.is_empty() or not FileAccess.file_exists(ext_audio):
					return {"error": "请先选择要混流的外挂音频文件。", "jobs": []}
				out_path = unique_output_path(out_dir, stem, "_muxed", "mp4", reserved)
				args.append_array(PackedStringArray([
					"-i", in_path, "-i", ext_audio,
					"-map", "0:v:0", "-map", "1:a:0",
					"-c:v", "copy",
				]))
				if use_loudnorm:
					args.append_array(PackedStringArray(["-af", "loudnorm"]))
				args.append_array(PackedStringArray(["-c:a", "aac", "-b:a", "192k", "-shortest"]))
				args.append_array(extra_tokens)
				args.append_array(PackedStringArray(["-movflags", "+faststart", out_path]))

		elif mode == MODE_GIF:
			var submode: String = str(cfg.get("gif_submode", "gif"))
			var start_sec: float = maxf(0.0, float(cfg.get("start_sec", 0.0)))
			var end_sec: float = float(cfg.get("end_sec", -1.0))
			if end_sec > 0.0 and end_sec <= start_sec:
				return {"error": "结束时间必须大于开始时间。", "jobs": []}
			if end_sec > start_sec:
				target_dur = end_sec - start_sec
			elif src_dur > start_sec:
				target_dur = src_dur - start_sec
			if start_sec > 0.0:
				args.append_array(PackedStringArray(["-ss", "%.3f" % start_sec]))
			args.append_array(PackedStringArray(["-i", in_path]))
			if end_sec > start_sec:
				args.append_array(PackedStringArray(["-t", "%.3f" % (end_sec - start_sec)]))
			if submode == "gif":
				var gfps: int = clampi(int(cfg.get("gif_fps", 12)), 4, 30)
				var gwidth: int = int(cfg.get("gif_width", 480))
				var scale_expr: String = "scale=%d:-1:flags=lanczos" % gwidth if gwidth > 0 else "scale=iw:ih:flags=lanczos"
				var fg: String = "fps=%d,%s,split[s0][s1];[s0]palettegen=stats_mode=diff[p];[s1][p]paletteuse=dither=bayer:bayer_scale=5" % [gfps, scale_expr]
				out_path = unique_output_path(out_dir, stem, "", "gif", reserved)
				args.append_array(PackedStringArray(["-vf", fg, "-loop", "0"]))
				args.append_array(extra_tokens)
				args.append(out_path)
			else:
				var img_fmt: String = str(cfg.get("frame_format", "png")).to_lower()
				if not (img_fmt in ["png", "jpg"]):
					img_fmt = "png"
				var interval_sec: float = maxf(0.1, float(cfg.get("frame_interval", 1.0)))
				var frames_dir: String = unique_output_dir(out_dir, stem + "_frames", reserved)
				out_path = frames_dir
				is_dir_out = true
				var pattern: String = frames_dir.path_join("frame_%%04d.%s" % img_fmt)
				args.append_array(PackedStringArray(["-vf", "fps=1/%s" % str(interval_sec)]))
				if img_fmt == "jpg":
					args.append_array(PackedStringArray(["-q:v", "2"]))
				args.append_array(extra_tokens)
				args.append(pattern)

		elif mode == MODE_CUSTOM:
			var cext: String = str(cfg.get("custom_ext", "mp4")).strip_edges().trim_prefix(".").to_lower()
			if cext.is_empty():
				cext = "mp4"
			var custom_args: PackedStringArray = split_cli_args(str(cfg.get("custom_args", "-c copy")))
			if custom_args.is_empty():
				return {"error": "请填写自定义 FFmpeg 参数（例如 -c copy）。", "jobs": []}
			out_path = unique_output_path(out_dir, stem, "_out", cext, reserved)
			args.append_array(PackedStringArray(["-i", in_path]))
			args.append_array(custom_args)
			args.append(out_path)

		jobs.append({
			"input_path": in_path,
			"display_name": in_path.get_file(),
			"output_path": out_path,
			"is_dir_output": is_dir_out,
			"args": args,
			"duration": target_dur,
			"concat_list_path": "",
			"concat_paths": PackedStringArray(),
		})

	return {"error": "", "jobs": jobs}


func start_batch(files: Array, cfg: Dictionary) -> String:
	if _running:
		return "已有工具箱任务正在运行。"
	if not is_available():
		return "未找到内置 FFmpeg 或任务执行组件。"
	# Validate job parameters immediately without blocking on hardware encoder probing.
	var dry_plan: Dictionary = build_job_plan(files, cfg, false)
	var err: String = str(dry_plan.get("error", ""))
	if not err.is_empty():
		return err
	var dry_jobs: Array = dry_plan.get("jobs", [])
	if dry_jobs.is_empty():
		return "没有可执行的文件任务。"

	_jobs = []
	_job_index = -1
	_success_count = 0
	_fail_count = 0
	_outputs = PackedStringArray()
	_last_error = ""
	_active_temp_files = PackedStringArray()
	_cancelled = false
	_running = true
	_waiting_encoder_probe = false
	_poll_accum = 0.0
	OS.low_processor_usage_mode = false
	batch_started.emit(dry_jobs.size())

	if needs_video_encoder(cfg):
		var codec_pref: String = str(cfg.get("codec", "h264"))
		var quality: String = str(cfg.get("quality", "high"))
		if resolve_encoder_cached(codec_pref, quality).is_empty() and _recorder != null and _recorder.has_method("probe_video_encoder_sync"):
			_waiting_encoder_probe = true
			_pending_batch_files = files.duplicate(true)
			_pending_batch_cfg = cfg.duplicate(true)
			job_progress.emit(0, dry_jobs.size(), "正在探测可用硬件编码器…", 0.0, "", -1.0, "")
			resolve_encoder_async(codec_pref, quality)
			return ""

	_finalize_and_launch_batch(files, cfg)
	return ""


func _finalize_and_launch_batch(files: Array, cfg: Dictionary) -> void:
	if _cancelled or _shutting_down:
		return
	var plan: Dictionary = build_job_plan(files, cfg, true)
	var err: String = str(plan.get("error", ""))
	var planned_jobs: Array = plan.get("jobs", [])
	if not err.is_empty() or planned_jobs.is_empty():
		_running = false
		batch_finished.emit(0, 1, false, PackedStringArray(), err if not err.is_empty() else "没有可执行的文件任务。")
		return
	_jobs = planned_jobs
	_job_index = -1
	_launch_next_job()


func cancel_batch() -> void:
	if not _running:
		return
	_cancelled = true
	_waiting_encoder_probe = false
	_pending_batch_files = []
	_pending_batch_cfg = {}
	if _task != null:
		_task.cancel()
	# Remove partial output file of the cancelled active job.
	if _job_index >= 0 and _job_index < _jobs.size():
		var active_job: Dictionary = _jobs[_job_index]
		if not bool(active_job.get("is_dir_output", false)):
			var partial: String = str(active_job.get("output_path", ""))
			if not partial.is_empty() and FileAccess.file_exists(partial):
				DirAccess.remove_absolute(partial)
	_cleanup_temp_files()
	_running = false
	batch_finished.emit(_success_count, _fail_count, true, _outputs, "已取消任务")


func shutdown() -> void:
	_shutting_down = true
	if _running:
		cancel_batch()
	elif _task != null:
		_task.cancel()
	_reap_bg_tasks()


func _reap_bg_tasks() -> void:
	var remaining: Array[int] = []
	for tid in _bg_tasks:
		if WorkerThreadPool.is_task_completed(tid):
			WorkerThreadPool.wait_for_task_completion(tid)
		else:
			remaining.append(tid)
	_bg_tasks = remaining


func _process(delta: float) -> void:
	if not _running or _waiting_encoder_probe or _task == null or _job_index < 0 or _job_index >= _jobs.size():
		return
	_poll_accum += delta
	if _poll_accum < 0.08:
		return
	_poll_accum = 0.0

	var status: Dictionary = _task.poll_status()
	var active_job: Dictionary = _jobs[_job_index]
	var dur: float = maxf(0.0, float(active_job.get("duration", 0.0)))
	var out_time: float = maxf(0.0, float(status.get("out_time_sec", 0.0)))
	var ratio: float = clampf(out_time / dur, 0.0, 0.99) if dur > 0.05 else 0.0
	var speed_str: String = str(status.get("speed", ""))
	var eta_sec := -1.0
	if dur > 0.1 and out_time > 0.1 and out_time < dur:
		var elapsed_wall: float = float(maxi(1, Time.get_ticks_msec() - _job_start_msec)) / 1000.0
		var rate: float = out_time / elapsed_wall
		if rate > 0.01:
			eta_sec = (dur - out_time) / rate

	var finished: bool = bool(status.get("finished", false))
	var log_txt: String = str(status.get("log", ""))
	if finished:
		var rc: int = int(status.get("exit_code", -1))
		var out_path: String = str(active_job.get("output_path", ""))
		var is_dir: bool = bool(active_job.get("is_dir_output", false))
		var produced: bool = (DirAccess.dir_exists_absolute(out_path) if is_dir else FileAccess.file_exists(out_path))
		if rc == 0 and produced:
			_success_count += 1
			_outputs.append(out_path)
			job_progress.emit(_job_index, _jobs.size(), str(active_job.get("display_name", "")), 1.0, speed_str, 0.0, log_txt)
		else:
			_fail_count += 1
			_last_error = log_txt.strip_edges()
			if _last_error.is_empty():
				_last_error = "FFmpeg 退出码 %d" % rc
			if not is_dir and not out_path.is_empty() and FileAccess.file_exists(out_path):
				DirAccess.remove_absolute(out_path)
		_launch_next_job()
	else:
		job_progress.emit(_job_index, _jobs.size(), str(active_job.get("display_name", "")), ratio, speed_str, eta_sec, log_txt)


func _launch_next_job() -> void:
	_job_index += 1
	if _cancelled or _job_index >= _jobs.size():
		_cleanup_temp_files()
		_running = false
		batch_finished.emit(_success_count, _fail_count, _cancelled, _outputs, _last_error)
		return

	var job: Dictionary = _jobs[_job_index]
	var out_path: String = str(job.get("output_path", ""))
	var is_dir: bool = bool(job.get("is_dir_output", false))
	var target_dir: String = out_path if is_dir else out_path.get_base_dir()
	if not target_dir.is_empty():
		DirAccess.make_dir_recursive_absolute(target_dir)

	var concat_list: String = str(job.get("concat_list_path", ""))
	if not concat_list.is_empty():
		var f := FileAccess.open(concat_list, FileAccess.WRITE)
		if f == null:
			_fail_count += 1
			_last_error = "无法写入合并列表文件。"
			_launch_next_job()
			return
		var paths: PackedStringArray = job.get("concat_paths", PackedStringArray())
		for p in paths:
			var escaped: String = str(p).replace("\\", "/").replace("'", "'\\''")
			f.store_line("file '%s'" % escaped)
		f.close()
		_active_temp_files.append(concat_list)

	_job_start_msec = Time.get_ticks_msec()
	var args: PackedStringArray = job.get("args", PackedStringArray())
	if not bool(_task.start(_ffmpeg_exe_path(), args, _runtime_dir)):
		_fail_count += 1
		_last_error = "无法启动内置 FFmpeg 进程。"
		_launch_next_job()
		return
	job_progress.emit(_job_index, _jobs.size(), str(job.get("display_name", "")), 0.0, "", -1.0, "")


func _cleanup_temp_files() -> void:
	for p in _active_temp_files:
		if FileAccess.file_exists(p):
			DirAccess.remove_absolute(p)
	_active_temp_files = PackedStringArray()


func _encoder_args(encoder: String, quality: String) -> PackedStringArray:
	var args := PackedStringArray()
	if encoder.ends_with("_qsv") or encoder.ends_with("_mf"):
		args.append_array(PackedStringArray(["-pix_fmt", "nv12"]))
	else:
		args.append_array(PackedStringArray(["-pix_fmt", "yuv420p"]))
	args.append_array(PackedStringArray(["-c:v", encoder]))
	if encoder.ends_with("_nvenc"):
		var cq: String = "18" if quality == "ultra" else ("23" if quality == "high" else "28")
		args.append_array(PackedStringArray(["-preset", "p4", "-rc", "vbr", "-cq", cq, "-b:v", "0"]))
	elif encoder.ends_with("_qsv"):
		var gq: String = "18" if quality == "ultra" else ("23" if quality == "high" else "28")
		args.append_array(PackedStringArray(["-preset", "veryfast", "-global_quality", gq]))
	elif encoder.ends_with("_mf"):
		var br: String = "16M" if quality == "ultra" else ("10M" if quality == "high" else "5M")
		var maxr: String = "24M" if quality == "ultra" else ("15M" if quality == "high" else "8M")
		args.append_array(PackedStringArray(["-b:v", br, "-maxrate", maxr]))
	else:
		var qscale: String = "2" if quality == "ultra" else ("4" if quality == "high" else "7")
		args.append_array(PackedStringArray(["-q:v", qscale]))
	return args


func _ffmpeg_exe_path() -> String:
	return _runtime_dir.path_join("ffmpeg.exe")
