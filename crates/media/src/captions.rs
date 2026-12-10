use serde::{Deserialize, Serialize};
use std::{
    fs::{self, File},
    io::Write,
    path::{Path, PathBuf},
    process::{Command, Stdio},
    sync::{
        atomic::{AtomicU64, Ordering},
        mpsc, Arc,
    },
    thread,
    time::{Duration, Instant},
};
use tempfile::{NamedTempFile, TempDir};

pub const WINDOW: f64 = 5.0;

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Cue {
    pub start: f64,
    pub end: f64,
    pub text: String,
}

#[derive(Clone, Debug, Deserialize)]
#[serde(rename_all = "camelCase", deny_unknown_fields)]
pub struct Settings {
    pub model: PathBuf,
    pub language: String,
    pub translate: bool,
}

impl Settings {
    pub fn validate(&self) -> Result<(), String> {
        if self.model.extension().and_then(|value| value.to_str()) != Some("bin")
            || !self.model.is_file()
        {
            return Err("请选择本地 Whisper GGML .bin 模型".into());
        }
        if !matches!(
            self.language.as_str(),
            "auto" | "zh" | "en" | "ja" | "ko" | "fr" | "de" | "es"
        ) {
            return Err("不支持此识别语言".into());
        }
        if self.translate
            && self
                .model
                .file_name()
                .is_some_and(|name| name.to_string_lossy().contains(".en."))
        {
            return Err("英语专用模型无法翻译，请选择多语言模型".into());
        }
        Ok(())
    }
}

#[derive(Clone)]
pub struct Tools {
    pub ffmpeg: PathBuf,
    pub whisper: PathBuf,
}

pub(crate) struct Job {
    pub epoch: u64,
    pub media: PathBuf,
    pub stream: i64,
    pub start: f64,
    pub length: f64,
    pub settings: Settings,
}

pub(crate) struct Outcome {
    pub epoch: u64,
    pub start: f64,
    pub length: f64,
    pub result: Result<Vec<Cue>, String>,
}

pub(crate) struct Worker {
    sender: Option<mpsc::SyncSender<Job>>,
    pub results: mpsc::Receiver<Outcome>,
    epoch: Arc<AtomicU64>,
    thread: Option<thread::JoinHandle<()>>,
}

impl Worker {
    pub fn spawn(tools: Tools) -> Result<Self, String> {
        let (sender, jobs) = mpsc::sync_channel::<Job>(1);
        let (results, receiver) = mpsc::channel();
        let epoch = Arc::new(AtomicU64::new(0));
        let current = Arc::clone(&epoch);
        let thread = thread::Builder::new()
            .name("prism-caption".into())
            .spawn(move || {
                while let Ok(job) = jobs.recv() {
                    if current.load(Ordering::Acquire) != job.epoch {
                        continue;
                    }
                    let result = transcribe(&tools, &job, &current);
                    if current.load(Ordering::Acquire) == job.epoch {
                        let _ = results.send(Outcome {
                            epoch: job.epoch,
                            start: job.start,
                            length: job.length,
                            result,
                        });
                    }
                }
            })
            .map_err(|error| error.to_string())?;
        Ok(Self {
            sender: Some(sender),
            results: receiver,
            epoch,
            thread: Some(thread),
        })
    }

    pub fn invalidate(&self) -> u64 {
        self.epoch.fetch_add(1, Ordering::AcqRel).wrapping_add(1)
    }

    pub fn submit(&self, job: Job) -> bool {
        self.sender
            .as_ref()
            .is_some_and(|sender| sender.try_send(job).is_ok())
    }
}

impl Drop for Worker {
    fn drop(&mut self) {
        self.invalidate();
        self.sender.take();
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn transcribe(tools: &Tools, job: &Job, epoch: &AtomicU64) -> Result<Vec<Cue>, String> {
    let temp = TempDir::new().map_err(|error| error.to_string())?;
    let audio = temp.path().join("segment.wav");
    let output = temp.path().join("transcript");
    let log = temp.path().join("process.log");
    let mut ffmpeg = Command::new(&tools.ffmpeg);
    ffmpeg
        .args(["-nostdin", "-hide_banner", "-v", "error", "-ss"])
        .arg(job.start.to_string())
        .arg("-i")
        .arg(&job.media)
        .arg("-map")
        .arg(format!("0:{}", job.stream))
        .arg("-t")
        .arg(job.length.to_string())
        .args([
            "-vn",
            "-sn",
            "-dn",
            "-ac",
            "1",
            "-ar",
            "16000",
            "-c:a",
            "pcm_s16le",
        ])
        .arg(&audio);
    run(&mut ffmpeg, &log, job.epoch, epoch, Duration::from_secs(20))
        .map_err(|error| format!("FFmpeg {error}"))?;
    let threads = thread::available_parallelism().map_or(2, |value| value.get().clamp(1, 6));
    let mut whisper = Command::new(&tools.whisper);
    whisper
        .arg("-m")
        .arg(&job.settings.model)
        .arg("-f")
        .arg(&audio)
        .args(["-l", &job.settings.language, "-oj", "-of"])
        .arg(&output)
        .args(["-t", &threads.to_string()]);
    if job.settings.translate {
        whisper.arg("-tr");
    }
    run(
        &mut whisper,
        &log,
        job.epoch,
        epoch,
        Duration::from_secs(45),
    )
    .map_err(|error| format!("Whisper {error}"))?;
    let data = fs::read(output.with_extension("json")).map_err(|error| error.to_string())?;
    parse(&data, job.start, job.length)
}

fn run(
    command: &mut Command,
    log: &Path,
    job_epoch: u64,
    epoch: &AtomicU64,
    limit: Duration,
) -> Result<(), String> {
    let log_file = File::create(log).map_err(|error| error.to_string())?;
    command
        .stdin(Stdio::null())
        .stdout(Stdio::null())
        .stderr(log_file);
    #[cfg(windows)]
    {
        use std::os::windows::process::CommandExt;
        command.creation_flags(0x0800_0000); // CREATE_NO_WINDOW
    }
    let mut child = command.spawn().map_err(|error| error.to_string())?;
    let deadline = Instant::now() + limit;
    loop {
        if epoch.load(Ordering::Acquire) != job_epoch || Instant::now() >= deadline {
            let _ = child.kill();
            let _ = child.wait();
            return Err("任务已取消或超时".into());
        }
        match child.try_wait() {
            Ok(Some(status)) if status.success() => return Ok(()),
            Ok(Some(status)) => {
                let detail = fs::read_to_string(log).unwrap_or_default();
                let detail = detail
                    .lines()
                    .rev()
                    .find(|line| !line.trim().is_empty())
                    .unwrap_or_default()
                    .chars()
                    .take(256)
                    .collect::<String>();
                return Err(format!("{status} {detail}"));
            }
            Ok(None) => thread::sleep(Duration::from_millis(30)),
            Err(error) => {
                let _ = child.kill();
                let _ = child.wait();
                return Err(error.to_string());
            }
        }
    }
}

#[derive(Deserialize)]
struct Document {
    transcription: Vec<Segment>,
}
#[derive(Deserialize)]
struct Segment {
    text: String,
    offsets: Offsets,
}
#[derive(Deserialize)]
struct Offsets {
    from: i64,
    to: i64,
}

pub fn parse(data: &[u8], start: f64, length: f64) -> Result<Vec<Cue>, String> {
    if !start.is_finite() || start < 0.0 || !length.is_finite() || length <= 0.0 {
        return Err("字幕时间范围无效".into());
    }
    let document: Document = serde_json::from_slice(data).map_err(|error| error.to_string())?;
    let mut cues = document
        .transcription
        .into_iter()
        .filter_map(|segment| {
            let text = segment.text.trim();
            let left = (segment.offsets.from as f64 / 1000.0).max(0.0);
            let right = (segment.offsets.to as f64 / 1000.0).min(length);
            (!text.is_empty() && left < right).then(|| Cue {
                start: start + left,
                end: start + right,
                text: text.chars().take(512).collect(),
            })
        })
        .collect::<Vec<_>>();
    cues.sort_by(|a, b| a.start.total_cmp(&b.start));
    Ok(cues)
}

pub fn format_srt(cues: &[Cue]) -> String {
    let mut cues: Vec<_> = cues.iter().collect();
    cues.sort_by(|a, b| a.start.total_cmp(&b.start));
    cues.into_iter()
        .enumerate()
        .map(|(index, cue)| {
            format!(
                "{}\n{} --> {}\n{}\n\n",
                index + 1,
                stamp(cue.start),
                stamp(cue.end),
                cue.text.replace(['\r', '\n'], " ")
            )
        })
        .collect()
}

fn stamp(seconds: f64) -> String {
    let ms = (seconds * 1000.0).round() as u64;
    format!(
        "{:02}:{:02}:{:02},{:03}",
        ms / 3_600_000,
        ms / 60_000 % 60,
        ms / 1000 % 60,
        ms % 1000
    )
}

pub fn export(path: &Path, cues: &[Cue]) -> Result<(), String> {
    if cues.is_empty() {
        return Err("暂无可以导出的字幕".into());
    }
    if path.extension().and_then(|value| value.to_str()) != Some("srt") {
        return Err("请选择 .srt 文件".into());
    }
    let parent = path.parent().ok_or("导出路径无效")?;
    let mut file = NamedTempFile::new_in(parent).map_err(|error| error.to_string())?;
    file.write_all(format_srt(cues).as_bytes())
        .map_err(|error| error.to_string())?;
    file.as_file()
        .sync_all()
        .map_err(|error| error.to_string())?;
    file.persist(path).map_err(|error| error.to_string())?;
    Ok(())
}
