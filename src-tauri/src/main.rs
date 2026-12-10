#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod surface;

use prism_media::{
    captions::{Cue, Tools},
    session::{Action, Config, Session, Snapshot},
};
use serde::Serialize;
use std::{
    path::{Path, PathBuf},
    sync::{Arc, Mutex},
};
use surface::{Bounds, Surface};
use tauri::{path::BaseDirectory, Manager, State};

#[derive(Default)]
struct App {
    playback: Mutex<Option<Arc<Session>>>,
    surface: Mutex<Option<Surface>>,
    startup_error: Mutex<Option<String>>,
    caption_model: Mutex<Option<PathBuf>>,
}

impl App {
    fn session(&self) -> Result<Arc<Session>, String> {
        self.playback
            .lock()
            .map_err(|error| error.to_string())?
            .clone()
            .ok_or_else(|| {
                self.startup_error
                    .lock()
                    .ok()
                    .and_then(|error| error.clone())
                    .unwrap_or_else(|| "播放器尚未初始化".into())
            })
    }
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Status {
    player: Option<Snapshot>,
    bundled_caption_model: bool,
    error: Option<String>,
}

#[tauri::command]
fn player_status(app: State<'_, App>) -> Status {
    let bundled_caption_model = app.caption_model.lock().is_ok_and(|model| model.is_some());
    match app.session() {
        Ok(session) => Status {
            player: Some(session.snapshot()),
            bundled_caption_model,
            error: None,
        },
        Err(error) => Status {
            player: None,
            bundled_caption_model,
            error: Some(error),
        },
    }
}

#[tauri::command]
async fn player_action(app: State<'_, App>, mut action: Action) -> Result<(), String> {
    if let Action::Captions {
        settings: Some(settings),
    } = &mut action
    {
        if settings.model.as_os_str().is_empty() {
            settings.model = app
                .caption_model
                .lock()
                .map_err(|error| error.to_string())?
                .clone()
                .ok_or("请选择 Whisper GGML 模型")?;
        }
    }
    let session = app.session()?;
    tauri::async_runtime::spawn_blocking(move || session.dispatch(action))
        .await
        .map_err(|error| error.to_string())?
}

#[tauri::command]
fn player_transcript(app: State<'_, App>, offset: usize, limit: usize) -> Result<Vec<Cue>, String> {
    Ok(app.session()?.transcript(offset, limit))
}

#[tauri::command]
fn surface_bounds(window: tauri::WebviewWindow, bounds: Bounds) -> Result<(), String> {
    if !bounds.valid() {
        return Err("视频区域尺寸无效".into());
    }
    let handle = window.app_handle().clone();
    window
        .run_on_main_thread(move || {
            let app = handle.state::<App>();
            if let Ok(surface) = app.surface.lock() {
                if let Some(surface) = surface.as_ref() {
                    surface.set_bounds(bounds);
                }
            };
        })
        .map_err(|error| error.to_string())
}

#[tauri::command]
fn toggle_fullscreen(window: tauri::WebviewWindow) -> Result<bool, String> {
    let next = !window.is_fullscreen().map_err(|error| error.to_string())?;
    window
        .set_fullscreen(next)
        .map_err(|error| error.to_string())?;
    Ok(next)
}

fn executable(base: Option<&Path>, name: &str) -> Option<PathBuf> {
    let filename = format!("{name}{}", std::env::consts::EXE_SUFFIX);
    if let Some(path) = base
        .map(|base| base.join(&filename))
        .filter(|path| path.is_file())
    {
        return Some(path);
    }
    // Ignore relative and empty PATH entries to avoid running a tool from a media directory.
    std::env::var_os("PATH")
        .into_iter()
        .flat_map(|value| std::env::split_paths(&value).collect::<Vec<_>>())
        .filter(|directory| directory.is_absolute())
        .map(|directory| directory.join(&filename))
        .find(|path| path.is_file())
}

fn main() {
    #[cfg(target_os = "linux")]
    if std::env::var_os("GDK_BACKEND").is_none() && std::env::var_os("DISPLAY").is_some() {
        // Native embedding uses X11. Prefer XWayland when the session offers both displays.
        std::env::set_var("GDK_BACKEND", "x11");
    }

    let app = tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(App::default())
        .invoke_handler(tauri::generate_handler![
            player_status,
            player_action,
            player_transcript,
            surface_bounds,
            toggle_fullscreen
        ])
        .setup(|app| {
            let window = app.get_webview_window("main").ok_or("播放器窗口不存在")?;
            let handle = app.handle().clone();
            let resources = app.path();
            let bundled = resources
                .resolve("resources/runtime", BaseDirectory::Resource)
                .ok();
            let caption_model = bundled
                .as_deref()
                .map(|dir| dir.join("ggml-tiny-q5_1.bin"))
                .filter(|path| path.is_file());
            *app.state::<App>().caption_model.lock().unwrap() = caption_model;
            let shader = resources.resolve(
                "resources/shaders/ArtCNN_C4F16.glsl",
                BaseDirectory::Resource,
            )?;
            let source_shader =
                Path::new(env!("CARGO_MANIFEST_DIR")).join("resources/shaders/ArtCNN_C4F16.glsl");
            let shader = if cfg!(debug_assertions) && !shader.is_file() {
                source_shader
            } else {
                shader
            };

            match Surface::create(&window) {
                Ok(surface) => {
                    let wid = surface.id();
                    *app.state::<App>().surface.lock().unwrap() = Some(surface);
                    let library = bundled.as_deref().and_then(bundled_library);
                    let library_state = app
                        .path()
                        .app_local_data_dir()
                        .ok()
                        .map(|path| path.join("library.json"));
                    let tools = executable(bundled.as_deref(), "ffmpeg")
                        .zip(executable(bundled.as_deref(), "whisper-cli"))
                        .map(|(ffmpeg, whisper)| Tools { ffmpeg, whisper });
                    let initial_files: Vec<_> =
                        std::env::args_os().skip(1).map(PathBuf::from).collect();
                    tauri::async_runtime::spawn_blocking(move || {
                        let result = Session::spawn(Config {
                            library,
                            wid: Some(wid),
                            shader,
                            tools,
                            null_output: false,
                            library_state,
                        });
                        let app = handle.state::<App>();
                        match result {
                            Ok(session) => {
                                if !initial_files.is_empty() {
                                    if let Err(error) = session.dispatch(Action::Open {
                                        paths: initial_files,
                                    }) {
                                        eprintln!("iplay: {error}");
                                    }
                                }
                                *app.playback.lock().unwrap() = Some(Arc::new(session));
                            }
                            Err(error) => *app.startup_error.lock().unwrap() = Some(error),
                        }
                    });
                }
                Err(error) => *app.state::<App>().startup_error.lock().unwrap() = Some(error),
            }
            Ok(())
        })
        .build(tauri::generate_context!())
        .expect("iplay desktop initialization failed");

    app.run(|handle, event| {
        if let tauri::RunEvent::Exit = event {
            let app = handle.state::<App>();
            let session = app.playback.lock().unwrap().take();
            drop(session);
            app.surface.lock().unwrap().take();
        }
    });
}

fn bundled_library(directory: &Path) -> Option<PathBuf> {
    #[cfg(windows)]
    let names = ["mpv-2.dll", "libmpv-2.dll"];
    #[cfg(target_os = "linux")]
    let names = ["libmpv.so.2", "libmpv.so"];
    names
        .into_iter()
        .map(|name| directory.join(name))
        .find(|path| path.is_file())
}
