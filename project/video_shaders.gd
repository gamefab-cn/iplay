extends RefCounted

const SHADER_FILES := {
	"cas": "res://shaders/cas.glsl",
	"fsr_easu": "res://shaders/fsr_easu.glsl",
}


static func prepare_shader_dir() -> String:
	var target_dir: String = OS.get_user_data_dir().path_join("shaders")
	if DirAccess.make_dir_recursive_absolute(target_dir) != OK:
		return ""
	for key in SHADER_FILES.keys():
		var res_path: String = SHADER_FILES[key]
		if not FileAccess.file_exists(res_path):
			continue
		var source: String = FileAccess.get_file_as_string(res_path)
		if source.is_empty():
			continue
		var dst_path: String = target_dir.path_join(res_path.get_file())
		var existing: String = FileAccess.get_file_as_string(dst_path) if FileAccess.file_exists(dst_path) else ""
		if existing != source:
			var out := FileAccess.open(dst_path, FileAccess.WRITE)
			if out != null:
				out.store_string(source)
				out.close()
	return target_dir
