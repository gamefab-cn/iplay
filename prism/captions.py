from dataclasses import dataclass
import json
import math
from pathlib import Path
import shutil
from tempfile import TemporaryDirectory

from PySide6.QtCore import QObject, QProcess, Signal


@dataclass(frozen=True)
class Cue:
    start: float
    end: float
    text: str


def parse_cues(document, start, duration):
    cues = []
    for item in document["transcription"]:
        text = item["text"].strip()
        offsets = item["offsets"]
        left = max(0, offsets["from"] / 1000)
        right = min(duration, offsets["to"] / 1000)
        if text and left < right:
            cues.append(Cue(start + left, start + right, text))
    return sorted(cues, key=lambda cue: cue.start)


def srt_time(seconds):
    millis = max(0, round(seconds * 1000))
    total_seconds, ms = divmod(millis, 1000)
    minutes, second = divmod(total_seconds, 60)
    hour, minute = divmod(minutes, 60)
    return f"{hour:02}:{minute:02}:{second:02},{ms:03}"


def format_srt(cues):
    ordered = sorted(cues, key=lambda cue: cue.start)
    return "".join(f"{index}\n{srt_time(cue.start)} --> {srt_time(cue.end)}\n{cue.text}\n\n"
                   for index, cue in enumerate(ordered, 1))


class Captions(QObject):
    changed = Signal()
    status = Signal(str)
    window = 5.0

    def __init__(self, parent=None):
        super().__init__(parent)
        self.enabled = False
        self.model = None
        self.language = "auto"
        self.translate = False
        self.cues = []
        self.cursor = None
        self.stream = None
        self.source = None
        self.duration = None
        self.process = None
        self.temp = None
        self.cli = shutil.which("whisper-cli")
        self.ffmpeg = shutil.which("ffmpeg")

    def reset(self, clear=False):
        process = self.process
        self.process = None
        if process:
            if process.state() != QProcess.ProcessState.NotRunning:
                process.kill()
                process.waitForFinished(300)
            process.deleteLater()
        if self.temp:
            self.temp.cleanup()
            self.temp = None
        self.cursor = None
        if clear:
            self.cues.clear()
        self.changed.emit()

    def advance(self, path, stream, position, duration):
        if not self.enabled or not path or stream is None or not math.isfinite(position):
            return
        if not self.model or not self.cli or not self.ffmpeg:
            self.status.emit("请选择 Whisper 模型，并安装 ffmpeg 与 whisper-cli")
            return
        if (path, stream) != (self.source, self.stream):
            self.reset(clear=True)
            self.source, self.stream = path, stream
        if self.cursor is None:
            self.cursor = math.floor(max(0, position) / self.window) * self.window
        if self.process or self.cursor > position + 3:
            return
        if position > self.cursor + 2 * self.window:
            self.cursor = math.floor(position / self.window) * self.window
        start = self.cursor
        length = min(self.window, duration - start) if duration else self.window
        if length < 0.05:
            return
        self.temp = TemporaryDirectory(prefix="prism-captions-")
        base = Path(self.temp.name) / "chunk"
        wav = str(base.with_suffix(".wav"))
        self.status.emit("正在识别当前音轨")
        self.run(self.ffmpeg, ["-nostdin", "-v", "error", "-ss", str(start),
                              "-i", path, "-map", f"0:{stream}", "-t", str(length),
                              "-ac", "1", "-ar", "16000", "-c:a", "pcm_s16le", wav],
                 lambda: self.transcribe(base, wav, start, length))

    def transcribe(self, base, wav, start, length):
        arguments = ["-m", str(self.model), "-f", wav, "-l", self.language,
                     "-oj", "-of", str(base)]
        if self.translate:
            arguments += ["-tr"]
        self.run(self.cli, arguments, lambda: self.read_result(base, start, length))

    def read_result(self, base, start, length):
        try:
            document = json.loads(base.with_suffix(".json").read_text(encoding="utf-8"))
            cues = parse_cues(document, start, length)
        except (OSError, ValueError, KeyError, TypeError) as error:
            self.failed(str(error))
            return
        self.cues = sorted([cue for cue in self.cues if not start <= cue.start < start + length]
                           + cues, key=lambda cue: cue.start)
        self.cursor = start + length
        self.temp.cleanup()
        self.temp = None
        self.status.emit("本地实时字幕 · 等待下一段")
        self.changed.emit()

    def run(self, program, arguments, on_success):
        process = QProcess(self)
        self.process = process

        def finished(code, _status):
            if self.process is not process:
                return
            self.process = None
            error = bytes(process.readAllStandardError()).decode(errors="replace").strip()
            process.deleteLater()
            if code == 0:
                on_success()
            else:
                self.failed(error.splitlines()[-1] if error else f"退出码 {code}")

        process.finished.connect(finished)
        process.errorOccurred.connect(
            lambda error: self.failed(process.errorString())
            if self.process is process and error == QProcess.ProcessError.FailedToStart else None
        )
        process.start(program, arguments)

    def failed(self, message):
        self.enabled = False
        self.reset()
        self.status.emit(f"字幕处理失败：{message}")
