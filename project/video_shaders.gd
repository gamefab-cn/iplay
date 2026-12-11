extends RefCounted

const CAS_GLSL := """//!DESC iplay Contrast Adaptive Sharpening (CAS)
//!HOOK MAIN
//!BIND HOOKED

#define SHARPENING 0.45

float luma(vec3 c) {
    return dot(c, vec3(0.299, 0.587, 0.114));
}

vec4 hook() {
    vec4 center = HOOKED_texOff(vec2(0.0, 0.0));
    vec3 a = HOOKED_texOff(vec2(-1.0, -1.0)).rgb;
    vec3 b = HOOKED_texOff(vec2( 0.0, -1.0)).rgb;
    vec3 c = HOOKED_texOff(vec2( 1.0, -1.0)).rgb;
    vec3 d = HOOKED_texOff(vec2(-1.0,  0.0)).rgb;
    vec3 e = center.rgb;
    vec3 f = HOOKED_texOff(vec2( 1.0,  0.0)).rgb;
    vec3 g = HOOKED_texOff(vec2(-1.0,  1.0)).rgb;
    vec3 h = HOOKED_texOff(vec2( 0.0,  1.0)).rgb;
    vec3 i = HOOKED_texOff(vec2( 1.0,  1.0)).rgb;

    // Soft min and max over 3x3 neighborhood (AMD FidelityFX CAS formulation).
    vec3 mn = min(min(min(d, e), min(f, b)), h);
    vec3 mn2 = min(mn, min(min(a, c), min(g, i)));
    mn += mn2;

    vec3 mx = max(max(max(d, e), max(f, b)), h);
    vec3 mx2 = max(mx, max(max(a, c), max(g, i)));
    mx += mx2;

    vec3 rcp_mx = 1.0 / max(mx, vec3(1e-5));
    vec3 amp = clamp(min(mn, 2.0 - mx) * rcp_mx, 0.0, 1.0);
    amp = sqrt(amp);

    float peak = -1.0 / mix(8.0, 5.0, clamp(SHARPENING, 0.0, 1.0));
    vec3 w = amp * peak;
    vec3 rcp_w = 1.0 / (1.0 + 4.0 * w);

    vec3 out_rgb = clamp(((b + d + f + h) * w + e) * rcp_w, 0.0, 1.0);
    // Preserve original chroma stability by blending primarily along luminance delta.
    float dl = luma(out_rgb) - luma(e);
    vec3 final_rgb = clamp(mix(e + vec3(dl), out_rgb, 0.65), 0.0, 1.0);
    return vec4(final_rgb, center.a);
}
"""

const EMBEDDED_SHADERS := {
	"cas.glsl": CAS_GLSL,
}

const BUNDLED_HOOK_FILES := [
	"res://shaders/ravu-lite-ar-r3.hook",
]


static func prepare_shader_dir() -> String:
	var target_dir: String = OS.get_user_data_dir().path_join("shaders")
	if DirAccess.make_dir_recursive_absolute(target_dir) != OK:
		return ""
	for filename in EMBEDDED_SHADERS.keys():
		var source: String = EMBEDDED_SHADERS[filename]
		var dst_path: String = target_dir.path_join(str(filename))
		var existing: String = FileAccess.get_file_as_string(dst_path) if FileAccess.file_exists(dst_path) else ""
		if existing != source:
			var out := FileAccess.open(dst_path, FileAccess.WRITE)
			if out != null:
				out.store_string(source)
				out.close()
	for res_path in BUNDLED_HOOK_FILES:
		var path_str: String = str(res_path)
		if not FileAccess.file_exists(path_str):
			continue
		var data: PackedByteArray = FileAccess.get_file_as_bytes(path_str)
		if data.is_empty():
			continue
		var dst_path: String = target_dir.path_join(path_str.get_file())
		var existing: PackedByteArray = FileAccess.get_file_as_bytes(dst_path) if FileAccess.file_exists(dst_path) else PackedByteArray()
		if existing != data:
			var out := FileAccess.open(dst_path, FileAccess.WRITE)
			if out != null:
				out.store_buffer(data)
				out.close()
	return target_dir
