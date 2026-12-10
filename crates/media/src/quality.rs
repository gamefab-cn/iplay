use crate::mpv::Mpv;
use std::{fs, path::Path};
use tempfile::{NamedTempFile, TempDir};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Default, serde::Deserialize, serde::Serialize)]
#[serde(rename_all = "snake_case")]
pub enum Mode {
    #[default]
    Off,
    Detail,
    Neural,
}

pub(crate) struct Quality {
    source: String,
    active: Option<NamedTempFile>,
    temp: TempDir,
}

impl Quality {
    pub fn new(path: &Path) -> Result<Self, String> {
        let source = fs::read_to_string(path).map_err(|error| format!("ArtCNN：{error}"))?;
        let temp = TempDir::new().map_err(|error| error.to_string())?;
        Ok(Self {
            source,
            active: None,
            temp,
        })
    }

    pub fn apply(&mut self, mpv: &Mpv, mode: Mode, compare: Option<f64>) -> Result<(), String> {
        let compare = compare
            .filter(|value| value.is_finite())
            .map(|value| value.clamp(0.08, 0.92));
        let split = compare.unwrap_or(0.0);
        let shader = match mode {
            Mode::Off => None,
            Mode::Detail => Some(DETAIL.replace("PRISM_SPLIT", &format!("{split:.6}"))),
            Mode::Neural => {
                let mut source = self.source.clone();
                if let Some(split) = compare {
                    source =
                        source.replace("//!BIND conv2d_6\n", "//!BIND conv2d_6\n//!BIND LUMA\n");
                    source = source.replace(
                        "    imageStore(out_image, ivec2(gl_GlobalInvocationID),",
                        &format!("    if (LUMA_pos.x < {split:.6}) result.x = LUMA_tex(LUMA_pos).x;\n    imageStore(out_image, ivec2(gl_GlobalInvocationID),"),
                    );
                    source.push_str(&DETAIL.replace("PRISM_SPLIT", &format!("{split:.6}")));
                }
                Some(source)
            }
        };
        let file = if let Some(shader) = shader {
            let mut file = tempfile::Builder::new()
                .suffix(".glsl")
                .tempfile_in(self.temp.path())
                .map_err(|error| error.to_string())?;
            std::io::Write::write_all(&mut file, shader.as_bytes())
                .map_err(|error| error.to_string())?;
            Some(file)
        } else {
            None
        };
        mpv.set(
            "scale",
            if mode != Mode::Off && compare.is_none() {
                "ewa_lanczossharp"
            } else {
                "bilinear"
            },
        )
        .map_err(|error| error.to_string())?;
        if let Some(file) = file {
            let path = file.path().to_str().ok_or("着色器路径无法表示为 UTF-8")?;
            // 'set' uses mpv's list parser, so avoid path separators being read as items.
            mpv.command(&["change-list", "glsl-shaders", "clr", ""])
                .map_err(|error| error.to_string())?;
            mpv.command(&["change-list", "glsl-shaders", "append", path])
                .map_err(|error| error.to_string())?;
            self.active = Some(file);
        } else {
            mpv.command(&["change-list", "glsl-shaders", "clr", ""])
                .map_err(|error| error.to_string())?;
            self.active = None;
        }
        Ok(())
    }
}

const DETAIL: &str = r#"
//!HOOK SCALED
//!BIND HOOKED
//!DESC iplay detail enhancement
vec4 hook() {
    vec4 center = HOOKED_tex(HOOKED_pos);
    if (HOOKED_pos.x < PRISM_SPLIT) return center;
    vec3 low = 0.25 * (HOOKED_texOff(vec2(1, 0)).rgb + HOOKED_texOff(vec2(-1, 0)).rgb +
        HOOKED_texOff(vec2(0, 1)).rgb + HOOKED_texOff(vec2(0, -1)).rgb);
    vec3 detail = center.rgb - low;
    float edge = max(max(abs(detail.r), abs(detail.g)), abs(detail.b));
    float gain = 0.65 * smoothstep(0.008, 0.035, edge) *
        (1.0 - 0.5 * smoothstep(0.14, 0.38, edge));
    return vec4(clamp(center.rgb + clamp(detail * gain, vec3(-0.08), vec3(0.08)),
        vec3(0.0), vec3(1.0)), center.a);
}
"#;
