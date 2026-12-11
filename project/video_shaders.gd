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

const FSR_EASU_GLSL := """//!DESC iplay Edge-Adaptive Spatial Upscaling (FSR-EASU)
//!HOOK LUMA
//!BIND HOOKED
//!WIDTH OUTPUT.w
//!HEIGHT OUTPUT.h
//!WHEN OUTPUT.w LUMA.w / 1.05 > OUTPUT.h LUMA.h / 1.05 > *

void dir_accum(inout vec2 dir, inout float len, vec2 pp, bool biS, bool biT, bool biU, bool biV,
               float lA, float lB, float lC, float lD, float lE) {
    float w = 0.0;
    if (biS) w = (1.0 - pp.x) * (1.0 - pp.y);
    if (biT) w = pp.x * (1.0 - pp.y);
    if (biU) w = (1.0 - pp.x) * pp.y;
    if (biV) w = pp.x * pp.y;

    float dc = lD - lC;
    float cb = lC - lB;
    float lenX = max(abs(dc), abs(cb));
    lenX = lenX > 1e-5 ? (1.0 / lenX) : 0.0;
    float dirX = lD - lB;
    dir.x += dirX * w;
    lenX = clamp(abs(dirX) * lenX, 0.0, 1.0);
    lenX *= lenX;
    len += lenX * w;

    float ec = lE - lC;
    float ca = lC - lA;
    float lenY = max(abs(ec), abs(ca));
    lenY = lenY > 1e-5 ? (1.0 / lenY) : 0.0;
    float dirY = lE - lA;
    dir.y += dirY * w;
    lenY = clamp(abs(dirY) * lenY, 0.0, 1.0);
    lenY *= lenY;
    len += lenY * w;
}

void tap_accum(inout float acc, inout float wsum, vec2 off, vec2 dir, vec2 len, float lob, float clp, float sample_v) {
    vec2 v;
    v.x = off.x * dir.x + off.y * dir.y;
    v.y = off.x * (-dir.y) + off.y * dir.x;
    v *= len;
    float d2 = min(dot(v, v), clp);
    float wb = 0.4 * d2 - 1.0;
    float wa = lob * d2 - 1.0;
    wb *= wb;
    wa *= wa;
    wb = 1.5625 * wb - 0.5625;
    float w = wb * wa;
    acc += sample_v * w;
    wsum += w;
}

vec4 hook() {
    vec2 pp = HOOKED_pos * HOOKED_size - vec2(0.5);
    vec2 fp = floor(pp);
    pp -= fp;
    vec2 base = (fp + vec2(0.5)) * HOOKED_pt;

    // 12-tap cross neighborhood around the target pixel.
    float b = HOOKED_tex(base + vec2( 0.0, -1.0) * HOOKED_pt).x;
    float c = HOOKED_tex(base + vec2( 1.0, -1.0) * HOOKED_pt).x;
    float e = HOOKED_tex(base + vec2(-1.0,  0.0) * HOOKED_pt).x;
    float f = HOOKED_tex(base + vec2( 0.0,  0.0) * HOOKED_pt).x;
    float g = HOOKED_tex(base + vec2( 1.0,  0.0) * HOOKED_pt).x;
    float h = HOOKED_tex(base + vec2( 2.0,  0.0) * HOOKED_pt).x;
    float i = HOOKED_tex(base + vec2(-1.0,  1.0) * HOOKED_pt).x;
    float j = HOOKED_tex(base + vec2( 0.0,  1.0) * HOOKED_pt).x;
    float k = HOOKED_tex(base + vec2( 1.0,  1.0) * HOOKED_pt).x;
    float l = HOOKED_tex(base + vec2( 2.0,  1.0) * HOOKED_pt).x;
    float n = HOOKED_tex(base + vec2( 0.0,  2.0) * HOOKED_pt).x;
    float o = HOOKED_tex(base + vec2( 1.0,  2.0) * HOOKED_pt).x;

    vec2 dir = vec2(0.0);
    float len = 0.0;
    dir_accum(dir, len, pp, true,  false, false, false, b, e, f, g, j);
    dir_accum(dir, len, pp, false, true,  false, false, c, f, g, h, k);
    dir_accum(dir, len, pp, false, false, true,  false, f, i, j, k, n);
    dir_accum(dir, len, pp, false, false, false, true,  g, j, k, l, o);

    float dir2 = dot(dir, dir);
    if (dir2 < 1e-5) {
        dir = vec2(1.0, 0.0);
    } else {
        dir *= inversesqrt(dir2);
    }

    len *= 0.5;
    len *= len;
    float stretch = 1.0 / max(abs(dir.x), abs(dir.y));
    vec2 len2 = vec2(1.0 + (stretch - 1.0) * len, 1.0 - 0.5 * len);
    float lob = 0.5 - 0.29 * len;
    float clp = 1.0 / lob;

    float min4 = min(min(f, g), min(j, k));
    float max4 = max(max(f, g), max(j, k));

    float acc = 0.0;
    float wsum = 0.0;
    tap_accum(acc, wsum, vec2( 0.0, -1.0) - pp, dir, len2, lob, clp, b);
    tap_accum(acc, wsum, vec2( 1.0, -1.0) - pp, dir, len2, lob, clp, c);
    tap_accum(acc, wsum, vec2(-1.0,  0.0) - pp, dir, len2, lob, clp, e);
    tap_accum(acc, wsum, vec2( 0.0,  0.0) - pp, dir, len2, lob, clp, f);
    tap_accum(acc, wsum, vec2( 1.0,  0.0) - pp, dir, len2, lob, clp, g);
    tap_accum(acc, wsum, vec2( 2.0,  0.0) - pp, dir, len2, lob, clp, h);
    tap_accum(acc, wsum, vec2(-1.0,  1.0) - pp, dir, len2, lob, clp, i);
    tap_accum(acc, wsum, vec2( 0.0,  1.0) - pp, dir, len2, lob, clp, j);
    tap_accum(acc, wsum, vec2( 1.0,  1.0) - pp, dir, len2, lob, clp, k);
    tap_accum(acc, wsum, vec2( 2.0,  1.0) - pp, dir, len2, lob, clp, l);
    tap_accum(acc, wsum, vec2( 0.0,  2.0) - pp, dir, len2, lob, clp, n);
    tap_accum(acc, wsum, vec2( 1.0,  2.0) - pp, dir, len2, lob, clp, o);

    float out_luma = clamp(acc / max(wsum, 1e-5), min4, max4);
    return vec4(out_luma, 0.0, 0.0, 1.0);
}
"""

const SHADERS := {
	"cas.glsl": CAS_GLSL,
	"fsr_easu.glsl": FSR_EASU_GLSL,
}


static func prepare_shader_dir() -> String:
	var target_dir: String = OS.get_user_data_dir().path_join("shaders")
	if DirAccess.make_dir_recursive_absolute(target_dir) != OK:
		return ""
	for filename in SHADERS.keys():
		var source: String = SHADERS[filename]
		var dst_path: String = target_dir.path_join(str(filename))
		var existing: String = FileAccess.get_file_as_string(dst_path) if FileAccess.file_exists(dst_path) else ""
		if existing != source:
			var out := FileAccess.open(dst_path, FileAccess.WRITE)
			if out != null:
				out.store_string(source)
				out.close()
	return target_dir
