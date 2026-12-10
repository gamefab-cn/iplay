use crate::{
    captions::{self, Cue, Job, Settings, Tools, Worker, WINDOW},
    library::Library,
    mpv::{Event, Mpv},
    quality::{Mode, Quality},
};
use serde::{Deserialize, Serialize};
use serde_json::Value;
use std::{
    path::{Path, PathBuf},
    sync::{mpsc, Arc, RwLock},
    thread,
    time::{Duration, Instant},
};

#[derive(Clone, Debug, Serialize)]
pub struct Item {
    pub label: String,
    pub local: bool,
    #[serde(skip_serializing)]
    source: String,
}

impl Item {
    fn file(path: &Path) -> Result<Self, String> {
        let resolved = path.canonicalize().map_err(|error| error.to_string())?;
        if !resolved.is_file() {
            return Err("请选择媒体文件".into());
        }
        // File commands accept UTF-8. Preserve the user-facing Windows path without
        // canonicalize's extended syntax; mpv and FFmpeg both handle ordinary paths.
        #[cfg(windows)]
        let resolved = dunce_path(&resolved);
        let source = resolved
            .to_str()
            .ok_or("媒体路径无法表示为 UTF-8")?
            .to_owned();
        let label = resolved
            .file_name()
            .and_then(|value| value.to_str())
            .unwrap_or(&source)
            .to_owned();
        Ok(Self {
            source,
            label,
            local: true,
        })
    }

    fn stream(raw: &str) -> Result<Self, String> {
        if raw.len() > 8192 {
            return Err("串流地址过长".into());
        }
        let url = url::Url::parse(raw).map_err(|_| "串流地址无效")?;
        if !matches!(url.scheme(), "http" | "https" | "rtsp")
            || url.host_str().is_none()
            || !url.username().is_empty()
            || url.password().is_some()
        {
            return Err("请输入 HTTP、HTTPS 或 RTSP 地址，地址中请勿包含账号密码".into());
        }
        let label = format!("{}{}", url.host_str().unwrap_or_default(), url.path());
        Ok(Self {
            source: url.into(),
            label,
            local: false,
        })
    }
}

#[cfg(windows)]
fn dunce_path(resolved: &Path) -> PathBuf {
    let text = resolved.to_string_lossy();
    if let Some(unc) = text.strip_prefix(r"\\?\UNC\") {
        PathBuf::from(format!(r"\\{unc}"))
    } else if let Some(drive) = text.strip_prefix(r"\\?\") {
        PathBuf::from(drive)
    } else {
        resolved.to_owned()
    }
}

#[derive(Clone, Debug, Serialize)]
pub struct Track {
    pub id: i64,
    pub name: String,
    pub selected: bool,
}

#[derive(Clone, Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Snapshot {
    pub queue: Vec<Item>,
    pub active: Option<usize>,
    pub loading: bool,
    pub has_video: bool,
    pub paused: bool,
    pub seekable: bool,
    pub position: f64,
    pub duration: f64,
    pub volume: f64,
    pub speed: f64,
    pub audio: Vec<Track>,
    pub subtitles: Vec<Track>,
    pub media_details: String,
    pub quality: Mode,
    pub compare: Option<f64>,
    pub quality_status: String,
    pub captions_enabled: bool,
    pub captions_available: bool,
    pub caption_status: String,
    pub cue_count: usize,
    pub transcript_revision: u64,
    pub error: Option<String>,
}

impl Default for Snapshot {
    fn default() -> Self {
        Self {
            queue: Vec::new(),
            active: None,
            loading: false,
            has_video: false,
            paused: true,
            seekable: false,
            position: 0.0,
            duration: 0.0,
            volume: 75.0,
            speed: 1.0,
            audio: Vec::new(),
            subtitles: Vec::new(),
            media_details: String::new(),
            quality: Mode::Off,
            compare: None,
            quality_status: String::new(),
            captions_enabled: false,
            captions_available: false,
            caption_status: "等待启用".into(),
            cue_count: 0,
            transcript_revision: 0,
            error: None,
        }
    }
}

#[derive(Debug, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case", deny_unknown_fields)]
pub enum Action {
    Open { paths: Vec<PathBuf> },
    OpenStream { url: String },
    Play { index: usize },
    Toggle,
    Next,
    Previous,
    Seek { position: f64 },
    Volume { value: f64 },
    Speed { value: f64 },
    Audio { id: i64 },
    Subtitle { id: Option<i64> },
    AddSubtitle { path: PathBuf },
    Quality { mode: Mode, compare: Option<f64> },
    Captions { settings: Option<Settings> },
    Export { path: PathBuf },
}

pub struct Config {
    pub library: Option<PathBuf>,
    pub wid: Option<u64>,
    pub shader: PathBuf,
    pub tools: Option<Tools>,
    pub null_output: bool,
    pub library_state: Option<PathBuf>,
}

struct Request {
    action: Action,
    result: mpsc::SyncSender<Result<(), String>>,
}

#[derive(Clone, Default)]
struct Published {
    player: Snapshot,
    cues: Arc<Vec<Cue>>,
}

pub struct Session {
    sender: Option<mpsc::SyncSender<Request>>,
    published: Arc<RwLock<Published>>,
    worker: Option<thread::JoinHandle<()>>,
}

impl Session {
    pub fn spawn(config: Config) -> Result<Self, String> {
        let published = Arc::new(RwLock::new(Published::default()));
        let state = Arc::clone(&published);
        let (sender, requests) = mpsc::sync_channel::<Request>(32);
        let (started, ready) = mpsc::sync_channel(1);
        let worker = thread::Builder::new()
            .name("prism-playback".into())
            .spawn(move || {
                let mut engine = match Engine::new(config) {
                    Ok(engine) => engine,
                    Err(error) => {
                        let _ = started.send(Err(error));
                        return;
                    }
                };
                engine.publish(&state);
                let _ = started.send(Ok(()));
                let mut last_read = Instant::now() - Duration::from_millis(100);
                let mut last_save = Instant::now();
                loop {
                    match requests.recv_timeout(Duration::from_millis(16)) {
                        Ok(request) => {
                            let result = engine.action(request.action);
                            engine.publish(&state);
                            let _ = request.result.send(result);
                        }
                        Err(mpsc::RecvTimeoutError::Disconnected) => break,
                        Err(mpsc::RecvTimeoutError::Timeout) => {}
                    }
                    for _ in 0..64 {
                        if !engine.event() {
                            break;
                        }
                    }
                    if last_read.elapsed() >= Duration::from_millis(100) {
                        engine.refresh();
                        engine.publish(&state);
                        last_read = Instant::now();
                        if last_save.elapsed() >= Duration::from_secs(5) {
                            engine.store_library();
                            last_save = Instant::now();
                        }
                    }
                }
                engine.store_library();
            })
            .map_err(|error| error.to_string())?;
        ready
            .recv_timeout(Duration::from_secs(8))
            .map_err(|_| "播放器初始化超时")??;
        Ok(Self {
            sender: Some(sender),
            published,
            worker: Some(worker),
        })
    }

    pub fn dispatch(&self, action: Action) -> Result<(), String> {
        let (result, receiver) = mpsc::sync_channel(1);
        self.sender
            .as_ref()
            .ok_or("播放器已关闭")?
            .try_send(Request { action, result })
            .map_err(|_| "播放器忙，请稍后重试")?;
        receiver
            .recv_timeout(Duration::from_secs(8))
            .map_err(|_| "播放器操作超时")?
    }

    pub fn snapshot(&self) -> Snapshot {
        self.published
            .read()
            .unwrap_or_else(|error| error.into_inner())
            .player
            .clone()
    }

    pub fn transcript(&self, offset: usize, limit: usize) -> Vec<Cue> {
        let published = self
            .published
            .read()
            .unwrap_or_else(|error| error.into_inner());
        published
            .cues
            .iter()
            .skip(offset)
            .take(limit.min(512))
            .cloned()
            .collect()
    }
}

impl Drop for Session {
    fn drop(&mut self) {
        self.sender.take();
        if let Some(worker) = self.worker.take() {
            let _ = worker.join();
        }
    }
}

struct Engine {
    mpv: Mpv,
    quality: Quality,
    shader_supported: bool,
    state: Snapshot,
    caption_worker: Option<Worker>,
    settings: Option<Settings>,
    cues: Arc<Vec<Cue>>,
    epoch: u64,
    current_stream: Option<i64>,
    cursor: Option<f64>,
    pending: bool,
    overlay: String,
    seeking: Option<Instant>,
    loaded: bool,
    library_state: Option<PathBuf>,
    resume: Option<(String, f64)>,
    restored_position: Option<f64>,
    dirty_library: bool,
}

impl Engine {
    fn new(config: Config) -> Result<Self, String> {
        let wid = config.wid.map(|value| value.to_string());
        let mut options = vec![];
        if let Some(wid) = &wid {
            options.push(("wid", wid.as_str()));
            #[cfg(target_os = "linux")]
            options.push(("vo", "gpu,x11"));
            #[cfg(not(target_os = "linux"))]
            options.push(("vo", "gpu"));
            #[cfg(windows)]
            options.push(("gpu-api", "d3d11"));
        }
        if config.null_output {
            options.extend([("vo", "null"), ("ao", "null"), ("hwdec", "no")]);
        }
        // Opt-in test audio sink for machines with no desktop sound server.
        if cfg!(debug_assertions)
            && !config.null_output
            && std::env::var_os("PRISM_TEST_NULL_AUDIO").is_some()
        {
            options.push(("ao", "null"));
        }
        if cfg!(debug_assertions) && std::env::var_os("PRISM_TEST_GPU_SW").is_some() {
            options.push(("gpu-sw", "yes"));
        }
        let mpv =
            Mpv::open(config.library.as_deref(), &options).map_err(|error| error.to_string())?;
        mpv.set("volume", "75").map_err(|error| error.to_string())?;
        let quality = Quality::new(&config.shader)?;
        let caption_worker = config.tools.map(Worker::spawn).transpose()?;
        let restored = config
            .library_state
            .as_deref()
            .map(Library::read)
            .unwrap_or_default();
        let queue: Vec<_> = restored
            .files
            .iter()
            .take(2000)
            .filter_map(|path| Item::file(path).ok())
            .collect();
        let active_path = restored
            .active
            .as_deref()
            .and_then(|path| Item::file(path).ok());
        let active = active_path
            .as_ref()
            .and_then(|item| queue.iter().position(|media| media.source == item.source));
        let resume = active_path
            .filter(|_| restored.position.is_finite() && restored.position >= 2.0)
            .map(|item| (item.source, restored.position));
        let state = Snapshot {
            captions_available: caption_worker.is_some(),
            queue,
            active,
            ..Snapshot::default()
        };
        Ok(Self {
            mpv,
            quality,
            shader_supported: true,
            state,
            caption_worker,
            settings: None,
            cues: Arc::default(),
            epoch: 0,
            current_stream: None,
            cursor: None,
            pending: false,
            overlay: String::new(),
            seeking: None,
            loaded: false,
            library_state: config.library_state,
            resume,
            restored_position: None,
            dirty_library: false,
        })
    }

    fn publish(&self, target: &RwLock<Published>) {
        let mut shared = target.write().unwrap_or_else(|error| error.into_inner());
        shared.player = self.state.clone();
        shared.cues = Arc::clone(&self.cues);
    }

    fn action(&mut self, action: Action) -> Result<(), String> {
        match action {
            Action::Open { paths } => {
                if paths.is_empty()
                    || paths.len() > 250
                    || self.state.queue.len() + paths.len() > 2000
                {
                    return Err("每次可添加 1–250 个文件，队列最多 2000 项".into());
                }
                let items = paths
                    .iter()
                    .map(|path| Item::file(path))
                    .collect::<Result<Vec<_>, _>>()?;
                let index = self.state.queue.len();
                self.state.queue.extend(items);
                self.load(index)
            }
            Action::OpenStream { url } => {
                if self.state.queue.len() >= 2000 {
                    return Err("队列已满".into());
                }
                let item = Item::stream(&url)?;
                let index = self.state.queue.len();
                self.state.queue.push(item);
                self.load(index)
            }
            Action::Play { index } => self.load(index),
            Action::Next => self.load(self.state.active.ok_or("队列为空")? + 1),
            Action::Previous => self.load(self.state.active.ok_or("队列为空")?.saturating_sub(1)),
            Action::Toggle if self.loaded => self.command(&["cycle", "pause"]),
            Action::Toggle => self.load(self.state.active.ok_or("请先打开媒体")?),
            Action::Seek { position } => {
                if !position.is_finite() || !self.state.seekable {
                    return Err("当前媒体无法跳转".into());
                }
                let position = position.clamp(0.0, (self.state.duration - 0.05).max(0.0));
                self.command(&["seek", &position.to_string(), "absolute+exact"])?;
                self.invalidate(false);
                self.seeking = Some(Instant::now());
                Ok(())
            }
            Action::Volume { value } => {
                let value = bounded(value, 0.0, 100.0)?;
                self.set("volume", &value.to_string())?;
                self.state.volume = value;
                Ok(())
            }
            Action::Speed { value } => {
                let value = bounded(value, 0.25, 4.0)?;
                self.set("speed", &value.to_string())?;
                self.state.speed = value;
                Ok(())
            }
            Action::Audio { id } => {
                if !self.state.audio.iter().any(|track| track.id == id) {
                    return Err("音轨不存在".into());
                }
                self.set("aid", &id.to_string())?;
                self.invalidate(true);
                Ok(())
            }
            Action::Subtitle { id } => {
                if id.is_some_and(|id| !self.state.subtitles.iter().any(|track| track.id == id)) {
                    return Err("字幕轨不存在".into());
                }
                self.set(
                    "sid",
                    &id.map(|id| id.to_string()).unwrap_or_else(|| "no".into()),
                )
            }
            Action::AddSubtitle { path } => {
                if !self.loaded || !path.is_file() {
                    return Err("请先播放媒体并选择字幕文件".into());
                }
                let extension = path
                    .extension()
                    .and_then(|ext| ext.to_str())
                    .unwrap_or_default();
                if !matches!(
                    extension.to_ascii_lowercase().as_str(),
                    "srt" | "ass" | "ssa" | "vtt"
                ) {
                    return Err("仅支持 SRT、ASS、SSA 和 WebVTT 外挂字幕".into());
                }
                let path = path.to_str().ok_or("字幕文件路径无效")?;
                self.command(&["sub-add", path, "select"])
            }
            Action::Quality { mode, compare } => self.enhance(mode, compare),
            Action::Captions { settings } => {
                if let Some(settings) = &settings {
                    if self.caption_worker.is_none() {
                        return Err("需要安装 FFmpeg 和 whisper-cli".into());
                    }
                    settings.validate()?;
                }
                let clear = settings.as_ref().is_some_and(|next| {
                    self.settings.as_ref().is_none_or(|previous| {
                        next.model != previous.model
                            || next.language != previous.language
                            || next.translate != previous.translate
                    })
                });
                self.invalidate(clear);
                self.state.captions_enabled = settings.is_some();
                self.state.caption_status = if settings.is_some() {
                    "等待当前音轨".into()
                } else {
                    "实时字幕已关闭".into()
                };
                self.settings = settings;
                Ok(())
            }
            Action::Export { path } => captions::export(&path, &self.cues),
        }
    }

    fn load(&mut self, index: usize) -> Result<(), String> {
        let source = self
            .state
            .queue
            .get(index)
            .ok_or("队列中没有该媒体")?
            .source
            .clone();
        self.set("pause", "no")?;
        self.command(&["loadfile", &source, "replace"])?;
        self.invalidate(true);
        self.current_stream = None;
        self.seeking = None;
        self.loaded = false;
        self.restored_position = self
            .resume
            .take()
            .filter(|(path, _)| path == &source)
            .map(|(_, position)| position);
        self.dirty_library = true;
        self.state.active = Some(index);
        self.state.loading = true;
        self.state.has_video = false;
        self.state.position = 0.0;
        self.state.duration = 0.0;
        self.state.seekable = false;
        self.state.error = None;
        self.state.audio.clear();
        self.state.subtitles.clear();
        self.state.media_details.clear();
        Ok(())
    }

    fn command(&self, args: &[&str]) -> Result<(), String> {
        self.mpv.command(args).map_err(|error| error.to_string())
    }

    fn set(&self, key: &str, value: &str) -> Result<(), String> {
        self.mpv.set(key, value).map_err(|error| error.to_string())
    }

    fn enhance(&mut self, requested: Mode, compare: Option<f64>) -> Result<(), String> {
        let compare = if requested == Mode::Off {
            None
        } else {
            compare
                .filter(|value| value.is_finite())
                .map(|value| value.clamp(0.08, 0.92))
        };
        if requested != Mode::Off && self.loaded && self.mpv.get("current-vo") == "x11" {
            return Err("当前使用软件视频输出，GPU 画质增强不可用".into());
        }
        let mode = if requested == Mode::Neural && !self.shader_supported {
            Mode::Detail
        } else {
            requested
        };
        if (mode, compare) != (self.state.quality, self.state.compare) {
            if let Err(error) = self.quality.apply(&self.mpv, mode, compare) {
                let _ = self.quality.apply(&self.mpv, Mode::Off, None);
                self.state.quality = Mode::Off;
                self.state.compare = None;
                return Err(error);
            }
        }
        self.state.quality = mode;
        self.state.compare = compare;
        self.state.quality_status = match mode {
            Mode::Off => "画质增强已关闭",
            Mode::Detail if requested == Mode::Neural => "神经超分不可用，已切换到细节增强",
            Mode::Detail => "内置细节增强",
            Mode::Neural => "ArtCNN 神经超分 · 放大播放时生效",
        }
        .into();
        if compare.is_some() {
            self.draw_overlay();
        }
        Ok(())
    }

    fn event(&mut self) -> bool {
        match self.mpv.event(Duration::ZERO) {
            Event::Loaded => {
                self.loaded = true;
                self.state.loading = false;
                if let Some(position) = self.restored_position.take() {
                    let duration = positive(self.mpv.get("duration"));
                    if position + 3.0 < duration
                        && self
                            .command(&["seek", &position.to_string(), "absolute+exact"])
                            .is_ok()
                    {
                        self.seeking = Some(Instant::now());
                    }
                }
            }
            Event::PlaybackRestart => {
                self.seeking = None;
            }
            Event::Ended if self.loaded => {
                if let Some(next) = self
                    .state
                    .active
                    .map(|index| index + 1)
                    .filter(|index| *index < self.state.queue.len())
                {
                    if let Err(error) = self.load(next) {
                        self.state.error = Some(error);
                    }
                } else {
                    self.finish();
                }
            }
            Event::Failed(code) => {
                self.finish();
                self.state.error = Some(format!("无法播放媒体：{}", self.mpv.explain(code)));
            }
            Event::ShaderError if self.state.quality == Mode::Neural => {
                self.shader_supported = false;
                if let Err(error) = self.enhance(Mode::Neural, self.state.compare) {
                    self.state.error = Some(error);
                }
            }
            Event::Shutdown => self.finish(),
            Event::Other => return false,
            _ => {}
        }
        true
    }

    fn store_library(&mut self) {
        if !self.dirty_library {
            return;
        }
        let Some(path) = self.library_state.as_deref() else {
            return;
        };
        let active = self
            .state
            .active
            .and_then(|index| self.state.queue.get(index))
            .filter(|item| item.local);
        let position = self.restored_position.unwrap_or(self.state.position);
        let library = Library {
            files: self
                .state
                .queue
                .iter()
                .filter(|item| item.local)
                .map(|item| PathBuf::from(&item.source))
                .collect(),
            active: active.map(|item| PathBuf::from(&item.source)),
            position: if active.is_some() { position } else { 0.0 },
        };
        if library.write(path).is_ok() {
            self.dirty_library = false;
        }
    }

    fn finish(&mut self) {
        self.loaded = false;
        self.state.loading = false;
        self.state.has_video = false;
        self.state.paused = true;
        self.state.seekable = false;
        self.invalidate(false);
    }

    fn refresh(&mut self) {
        if !self.loaded {
            return;
        }
        let position = positive(self.mpv.get("time-pos"));
        self.dirty_library |= (self.state.position - position).abs() >= 0.05;
        self.state.position = position;
        self.state.duration = positive(self.mpv.get("duration"));
        self.state.seekable =
            self.state.duration > 0.0 && self.mpv.get("seekable").as_bool().unwrap_or(false);
        self.state.paused = self.mpv.get("pause").as_bool().unwrap_or(true);
        self.state.has_video = self.mpv.get("vid").as_i64().is_some();
        if self.state.quality != Mode::Off && self.mpv.get("current-vo") == "x11" {
            let _ = self.enhance(Mode::Off, None);
            self.state.quality_status = "当前使用软件视频输出，GPU 画质增强不可用".into();
        }
        let height = self.mpv.get("height").as_i64().unwrap_or(0);
        let video = self.mpv.get("video-codec");
        self.state.media_details = if height > 0 {
            format!("{height}p · {}", video.as_str().unwrap_or("视频"))
        } else {
            "音频".into()
        };
        let tracks = self.mpv.get("track-list");
        let entries = tracks.as_array().map_or([].as_slice(), Vec::as_slice);
        self.state.audio = read_tracks(entries, "audio");
        self.state.subtitles = read_tracks(entries, "sub");
        let stream = entries
            .iter()
            .find(|entry| {
                entry["type"] == "audio" && entry["selected"] == true && entry["external"] != true
            })
            .and_then(|entry| entry["ff-index"].as_i64());
        if stream != self.current_stream {
            self.invalidate(true);
            self.current_stream = stream;
        }
        if self
            .seeking
            .is_some_and(|started| started.elapsed() >= Duration::from_secs(2))
        {
            self.seeking = None;
        }
        self.update_captions();
        self.draw_overlay();
    }

    fn invalidate(&mut self, clear: bool) {
        if let Some(worker) = &self.caption_worker {
            self.epoch = worker.invalidate();
        }
        self.cursor = None;
        self.pending = false;
        if clear && !self.cues.is_empty() {
            self.cues = Arc::default();
            self.changed_cues();
        }
        self.draw_empty();
    }

    fn changed_cues(&mut self) {
        self.state.cue_count = self.cues.len();
        self.state.transcript_revision = self.state.transcript_revision.wrapping_add(1);
    }

    fn update_captions(&mut self) {
        let (Some(worker), Some(settings)) = (&self.caption_worker, &self.settings) else {
            return;
        };
        while let Ok(outcome) = worker.results.try_recv() {
            if outcome.epoch != self.epoch {
                continue;
            }
            self.pending = false;
            match outcome.result {
                Ok(cues) => {
                    let list = Arc::make_mut(&mut self.cues);
                    list.retain(|cue| {
                        cue.start < outcome.start || cue.start >= outcome.start + outcome.length
                    });
                    list.extend(cues);
                    list.sort_by(|a, b| a.start.total_cmp(&b.start));
                    self.state.caption_status = "本地转写 · 等待下一段".into();
                    self.state.cue_count = list.len();
                    self.state.transcript_revision = self.state.transcript_revision.wrapping_add(1);
                }
                Err(error) => {
                    self.state.captions_enabled = false;
                    self.state.caption_status = error;
                    self.settings = None;
                    return;
                }
            }
        }
        let Some(item) = self
            .state
            .active
            .and_then(|index| self.state.queue.get(index))
        else {
            return;
        };
        let Some(stream) = self.current_stream.filter(|_| item.local) else {
            self.state.caption_status = "实时字幕需要带内置音轨的本地媒体".into();
            return;
        };
        if self.seeking.is_some() || self.pending {
            return;
        }
        let position = self.state.position;
        let window_start = (position / WINDOW).floor() * WINDOW;
        let start = self
            .cursor
            .filter(|cursor| position - cursor <= WINDOW * 2.0)
            .unwrap_or(window_start);
        if start > position + 3.0 {
            return;
        }
        let length = if self.state.duration > 0.0 {
            WINDOW.min(self.state.duration - start)
        } else {
            WINDOW
        };
        if length < 0.05 {
            return;
        }
        let job = Job {
            epoch: self.epoch,
            media: PathBuf::from(&item.source),
            stream,
            start,
            length,
            settings: settings.clone(),
        };
        if worker.submit(job) {
            self.pending = true;
            self.cursor = Some(start + length);
            self.state.caption_status = "正在转写当前音轨".into();
        }
    }

    fn draw_empty(&mut self) {
        if !self.overlay.is_empty() {
            let _ = self.command(&["osd-overlay", "71", "none", ""]);
            self.overlay.clear();
        }
    }

    fn draw_overlay(&mut self) {
        if !self.loaded || !self.state.has_video {
            self.draw_empty();
            return;
        }
        let mut ass = String::new();
        if let Some(split) = self.state.compare {
            let dimensions = self.mpv.get("osd-dimensions");
            let width = dimensions["w"].as_f64().unwrap_or(1280.0);
            let height = dimensions["h"].as_f64().unwrap_or(720.0);
            let left = dimensions["ml"].as_f64().unwrap_or(0.0);
            let right = dimensions["mr"].as_f64().unwrap_or(0.0);
            let top = dimensions["mt"].as_f64().unwrap_or(0.0);
            let bottom = dimensions["mb"].as_f64().unwrap_or(0.0);
            if width > 0.0 && height > 0.0 {
                let x = ((left + (width - left - right) * split) * 1280.0 / width).round() as i32;
                let y0 = (top * 720.0 / height).round() as i32;
                let y1 = (720.0 - bottom * 720.0 / height).round() as i32;
                ass = format!("{{\\an7\\pos({x},{y0})\\bord0\\shad0\\1c&H78FADA&\\p1}}m 0 0 l 2 0 2 {} 0 {}{{\\p0}}", y1-y0, y1-y0);
            }
        }
        if self.state.captions_enabled && self.seeking.is_none() {
            let position = self.state.position;
            if let Some(cue) = self
                .cues
                .iter()
                .rev()
                .find(|cue| cue.start <= position && position < cue.end)
            {
                let safe = cue
                    .text
                    .replace('\\', "＼")
                    .replace('{', "｛")
                    .replace('}', "｝")
                    .replace(['\r', '\n'], " ");
                if !ass.is_empty() {
                    ass.push('\n');
                }
                ass.push_str(&format!(
                    "{{\\an2\\pos(640,672)\\fs32\\bord2\\shad0\\1c&HFFFFFF&\\3c&H000000&}}{safe}"
                ));
            }
        }
        if ass != self.overlay {
            if ass.is_empty() {
                self.draw_empty();
            } else if self
                .command(&["osd-overlay", "71", "ass-events", &ass, "1280", "720", "10"])
                .is_ok()
            {
                self.overlay = ass;
            }
        }
    }
}

fn positive(value: Value) -> f64 {
    value
        .as_f64()
        .filter(|value| value.is_finite())
        .unwrap_or(0.0)
        .max(0.0)
}

fn bounded(value: f64, min: f64, max: f64) -> Result<f64, String> {
    if value.is_finite() {
        Ok(value.clamp(min, max))
    } else {
        Err("数值无效".into())
    }
}

fn read_tracks(entries: &[Value], kind: &str) -> Vec<Track> {
    entries
        .iter()
        .filter(|entry| entry["type"] == kind)
        .filter_map(|entry| {
            let id = entry["id"].as_i64()?;
            let name = entry["title"]
                .as_str()
                .or_else(|| entry["lang"].as_str())
                .filter(|name| !name.is_empty())
                .map_or_else(|| format!("#{id}"), str::to_owned);
            Some(Track {
                id,
                name,
                selected: entry["selected"].as_bool().unwrap_or(false),
            })
        })
        .collect()
}
