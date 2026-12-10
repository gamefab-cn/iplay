from pathlib import Path
import sys

from PySide6.QtCore import QSettings, Qt, QTimer, Signal
from PySide6.QtGui import QKeySequence, QShortcut, QSurfaceFormat
from PySide6.QtWidgets import (
    QApplication, QCheckBox, QComboBox, QFileDialog, QFrame, QHBoxLayout, QInputDialog,
    QLabel, QListWidget, QMainWindow, QPushButton, QSizePolicy, QSlider, QTabWidget,
    QVBoxLayout, QWidget,
)

from .captions import Captions, format_srt
from .video import ARTCNN, Video, mpv


def clock(value):
    minutes, seconds = divmod(max(0, int(value)), 60)
    hours, minutes = divmod(minutes, 60)
    return f"{hours}:{minutes:02}:{seconds:02}" if hours else f"{minutes:02}:{seconds:02}"


class PlayerWindow(QMainWindow):
    ended = Signal(bool)
    shader_failed = Signal()

    def __init__(self):
        super().__init__()
        self.setWindowTitle("棱镜 Prism")
        self.resize(1320, 820)
        self.setMinimumSize(900, 600)
        self.settings = QSettings("gamefab-cn", "Prism")
        self.shader_failed.connect(self.fallback_shader, Qt.ConnectionType.QueuedConnection)
        self.player = mpv.MPV(vo="libmpv", idle="yes", keep_open="no", hwdec="auto-safe",
                              config="no", input_default_bindings="no", osc="no",
                              log_handler=self.on_mpv_log, loglevel="error")
        self.media = []
        self.active = -1
        self.ready = False
        self.seek_target = None
        self.playback_duration = 0
        self.audio_track_ids = ()
        self.failed_shader = None
        self.neural_shader = self.settings.value("neural_shader", str(ARTCNN), str)
        self.captions = Captions(self)
        model = self.settings.value("whisper_model", "", str)
        if model and Path(model).is_file():
            self.captions.model = Path(model)
        self.video = Video(self.player)
        self.video.render_error.connect(self.statusBar().showMessage)
        self.video.split_changed.connect(self.apply_enhancement)
        self.build_ui()
        self.ended.connect(self.on_ended, Qt.ConnectionType.QueuedConnection)
        self.captions.status.connect(self.caption_status.setText)
        self.captions.changed.connect(self.update_transcript)
        self.player.register_event_callback(self.on_mpv_event)
        self.timer = QTimer(self, interval=100)
        self.timer.timeout.connect(self.refresh)
        self.timer.start()

    def build_ui(self):
        central = QWidget()
        self.setCentralWidget(central)
        column = QVBoxLayout(central)
        column.setContentsMargins(22, 14, 22, 10)
        column.setSpacing(15)

        header = QHBoxLayout()
        mark = QLabel("▶︎")
        mark.setObjectName("Mark")
        mark.setAlignment(Qt.AlignmentFlag.AlignCenter)
        mark.setFixedSize(34, 34)
        header.addWidget(mark)
        brand = QLabel("棱镜  Prism")
        brand.setObjectName("Brand")
        header.addWidget(brand)
        header.addStretch()
        open_button = QPushButton("＋  打开文件")
        open_button.setObjectName("Primary")
        open_button.clicked.connect(self.choose_files)
        header.addWidget(open_button)
        column.addLayout(header)

        body = QHBoxLayout()
        body.setSpacing(18)
        column.addLayout(body, 1)
        playback = QVBoxLayout()
        playback.setSpacing(10)
        body.addLayout(playback, 1)
        self.title = QLabel("打开媒体")
        self.title.setObjectName("Title")
        self.title.setSizePolicy(QSizePolicy.Policy.Ignored, QSizePolicy.Policy.Preferred)
        self.title.setTextFormat(Qt.TextFormat.PlainText)
        self.meta = QLabel("选择本地视频、音频或网络地址")
        self.meta.setObjectName("Subtle")
        playback.addWidget(self.title)
        playback.addWidget(self.meta)
        playback.addWidget(self.video, 1)

        controls = QFrame()
        controls.setObjectName("Controls")
        transport = QVBoxLayout(controls)
        timeline = QHBoxLayout()
        self.elapsed = QLabel("00:00")
        self.progress = QSlider(Qt.Orientation.Horizontal)
        self.progress.setRange(0, 1000)
        self.progress.sliderReleased.connect(self.seek_slider)
        self.progress.sliderMoved.connect(lambda value: self.elapsed.setText(
            clock(self.playback_duration * value / 1000)))
        self.total = QLabel("00:00")
        timeline.addWidget(self.elapsed)
        timeline.addWidget(self.progress, 1)
        timeline.addWidget(self.total)
        transport.addLayout(timeline)
        buttons = QHBoxLayout()
        buttons.addWidget(QLabel("音量"))
        volume = QSlider(Qt.Orientation.Horizontal)
        volume.setRange(0, 100)
        volume.setValue(75)
        volume.setMaximumWidth(82)
        volume.valueChanged.connect(lambda value: setattr(self.player, "volume", value))
        self.player.volume = 75
        buttons.addWidget(volume)
        buttons.addStretch()
        self.button(buttons, "−10 秒", lambda: self.seek_relative(-10))
        self.play_button = self.button(buttons, "播放", self.toggle_pause)
        self.play_button.setObjectName("Primary")
        self.button(buttons, "+10 秒", lambda: self.seek_relative(10))
        buttons.addStretch()
        speed = QComboBox()
        speed.addItems(["0.5×", "0.75×", "1×", "1.25×", "1.5×", "2×"])
        speed.setCurrentText("1×")
        speed.currentTextChanged.connect(lambda rate: setattr(self.player, "speed", float(rate[:-1])))
        buttons.addWidget(speed)
        self.button(buttons, "全屏", self.toggle_fullscreen)
        transport.addLayout(buttons)
        playback.addWidget(controls)

        self.tabs = QTabWidget()
        self.tabs.setFixedWidth(318)
        body.addWidget(self.tabs)
        self.build_queue()
        self.build_quality()
        self.build_captions()
        QShortcut(QKeySequence("Ctrl+O"), self, activated=self.choose_files)
        QShortcut(QKeySequence("F11"), self, activated=self.toggle_fullscreen)
        QShortcut(QKeySequence("Escape"), self, activated=self.exit_fullscreen)
        self.statusBar().showMessage("就绪")

    @staticmethod
    def button(layout, text, callback):
        widget = QPushButton(text)
        widget.clicked.connect(callback)
        layout.addWidget(widget)
        return widget

    def panel(self, tab, title, description):
        page = QWidget()
        layout = QVBoxLayout(page)
        layout.setContentsMargins(13, 16, 13, 14)
        layout.setSpacing(10)
        heading = QLabel(title)
        heading.setObjectName("PanelHeading")
        subtitle = QLabel(description)
        subtitle.setObjectName("Subtle")
        subtitle.setWordWrap(True)
        layout.addWidget(heading)
        layout.addWidget(subtitle)
        self.tabs.addTab(page, tab)
        return layout

    def build_queue(self):
        panel = self.panel("队列", "播放队列", "打开本地媒体或添加网络串流")
        self.queue = QListWidget()
        self.queue.itemActivated.connect(lambda item: self.load(self.queue.row(item)))
        panel.addWidget(self.queue, 1)
        self.button(panel, "添加串流地址", self.open_url)
        self.button(panel, "加载外挂字幕", self.add_subtitle)
        panel.addWidget(QLabel("音轨"))
        self.audio = QComboBox()
        self.audio.currentIndexChanged.connect(self.select_audio)
        panel.addWidget(self.audio)

    def build_quality(self):
        panel = self.panel("AI 画质", "AI 画质增强", "使用 mpv GPU 渲染管线处理视频")
        self.enhance = QCheckBox("启用画质增强")
        self.compare = QCheckBox("原画 / 增强对比")
        self.compare.setEnabled(False)
        self.enhance.toggled.connect(self.apply_enhancement)
        self.compare.toggled.connect(self.apply_enhancement)
        panel.addWidget(self.enhance)
        panel.addWidget(self.compare)
        self.button(panel, "使用 ArtCNN 神经超分", self.use_artcnn)
        self.button(panel, "选择其他 GLSL", self.choose_shader)
        self.button(panel, "使用内置细节增强", self.clear_shader)
        self.quality_status = QLabel()
        self.quality_status.setObjectName("Subtle")
        self.quality_status.setWordWrap(True)
        panel.addWidget(self.quality_status)
        panel.addStretch()
        self.apply_enhancement()

    def build_captions(self):
        panel = self.panel("AI 字幕", "AI 实时字幕", "本地 Whisper 转写，跟随当前音轨")
        self.caption_toggle = QCheckBox("启用实时字幕")
        self.caption_toggle.toggled.connect(self.toggle_captions)
        panel.addWidget(self.caption_toggle)
        self.model_button = self.button(panel, "选择 Whisper 模型", self.choose_model)
        if self.captions.model:
            self.model_button.setText(self.captions.model.name)
        languages = QComboBox()
        for label, code in (("自动检测", "auto"), ("中文", "zh"), ("英语", "en"),
                            ("日语", "ja"), ("韩语", "ko")):
            languages.addItem(label, code)
        languages.currentIndexChanged.connect(lambda _: self.change_language(languages.currentData()))
        panel.addWidget(languages)
        translate = QCheckBox("翻译为英语")
        translate.toggled.connect(self.change_translation)
        panel.addWidget(translate)
        self.caption_status = QLabel("等待启用")
        self.caption_status.setObjectName("Subtle")
        self.caption_status.setWordWrap(True)
        panel.addWidget(self.caption_status)
        self.transcript = QListWidget()
        self.transcript.setWordWrap(True)
        self.transcript.setHorizontalScrollBarPolicy(Qt.ScrollBarPolicy.ScrollBarAlwaysOff)
        panel.addWidget(self.transcript, 1)
        self.transcript.itemActivated.connect(
            lambda item: self.seek(item.data(Qt.ItemDataRole.UserRole)))
        self.button(panel, "导出 SRT", self.export_srt)

    def choose_files(self):
        paths, _ = QFileDialog.getOpenFileNames(self, "打开媒体")
        self.add_media(paths)

    def add_media(self, paths):
        first = len(self.media)
        for path in paths:
            self.media.append(path)
            self.queue.addItem(self.media_name(path))
        if paths:
            self.load(first)

    @staticmethod
    def media_name(path):
        return path if "://" in path else Path(path).name

    def open_url(self):
        value, accepted = QInputDialog.getText(self, "添加串流", "HTTP、HTTPS 或 RTSP 地址")
        value = value.strip()
        if accepted and value.startswith(("https://", "http://", "rtsp://")):
            self.add_media([value])
        elif accepted:
            self.statusBar().showMessage("请输入有效的串流地址", 5000)

    def load(self, index):
        self.active = index
        self.ready = False
        self.seek_target = None
        self.captions.reset(clear=True)
        self.set_caption("")
        path = self.media[index]
        self.queue.setCurrentRow(index)
        self.title.setText(self.media_name(path))
        self.meta.setText("正在打开媒体…")
        self.player.command("loadfile", path, "replace")

    def on_mpv_log(self, _level, prefix, message):
        if prefix == "libmpv_render" and "shader compile log (status=0)" in message:
            self.shader_failed.emit()

    def fallback_shader(self):
        if self.enhance.isChecked() and self.neural_shader and self.failed_shader != self.neural_shader:
            self.failed_shader = self.neural_shader
            self.apply_enhancement()

    def on_mpv_event(self, event):
        name = event.event_id.value
        if name == mpv.MpvEventID.END_FILE:
            reason = event.data.reason
            if reason in (mpv.MpvEventEndFile.EOF, mpv.MpvEventEndFile.ERROR):
                self.ended.emit(reason == mpv.MpvEventEndFile.ERROR)

    def on_ended(self, error):
        if error:
            self.meta.setText("无法打开媒体，请检查文件或串流地址")
        elif self.active + 1 < len(self.media):
            self.load(self.active + 1)
        else:
            self.meta.setText("播放结束")

    def add_subtitle(self):
        if not self.ready:
            self.statusBar().showMessage("请先打开媒体", 4000)
            return
        path, _ = QFileDialog.getOpenFileName(self, "加载外挂字幕", filter="字幕 (*.srt *.ass *.ssa *.vtt)")
        if path:
            self.player.command("sub-add", path, "select")

    def select_audio(self, index):
        if index >= 0 and self.audio.itemData(index) is not None:
            self.captions.reset(clear=True)
            self.player.aid = self.audio.itemData(index)

    def update_tracks(self):
        tracks = [track for track in self.player.track_list or []
                  if track.get("type") == "audio"]
        ids = tuple((track["id"], track.get("title"), track.get("lang")) for track in tracks)
        if ids != self.audio_track_ids:
            self.audio_track_ids = ids
            self.audio.blockSignals(True)
            self.audio.clear()
            for track_id, title, lang in ids:
                self.audio.addItem(title or lang or f"音轨 {track_id}", track_id)
            self.audio.blockSignals(False)
        selected = next((track for track in tracks if track.get("selected")), {})
        if selected:
            self.audio.blockSignals(True)
            self.audio.setCurrentIndex(self.audio.findData(selected["id"]))
            self.audio.blockSignals(False)
        return selected.get("ff-index") if not selected.get("external") else None

    def seek_slider(self):
        if self.playback_duration:
            self.seek(self.progress.value() * self.playback_duration / 1000)

    def seek_relative(self, seconds):
        if self.ready:
            self.seek((self.player.time_pos or 0) + seconds)

    def seek(self, position):
        if self.ready:
            target = max(0, position)
            if self.playback_duration:
                target = min(target, max(0, self.playback_duration - 0.1))
            self.captions.reset()
            self.seek_target = target
            self.player.command("seek", target, "absolute+exact")

    def toggle_pause(self):
        if self.active >= 0:
            if self.player.idle_active:
                self.load(self.active)
                self.player.pause = False
            else:
                self.player.pause = not self.player.pause

    def toggle_fullscreen(self):
        if self.isFullScreen():
            self.exit_fullscreen()
        else:
            self.tabs.hide()
            self.showFullScreen()

    def exit_fullscreen(self):
        if self.isFullScreen():
            self.tabs.show()
            self.showNormal()

    def choose_shader(self):
        path, _ = QFileDialog.getOpenFileName(self, "选择兼容 mpv 的神经网络 shader",
                                                filter="GLSL (*.glsl *.hook)")
        if path:
            self.neural_shader = path
            self.failed_shader = None
            self.settings.setValue("neural_shader", path)
            self.apply_enhancement()

    def use_artcnn(self):
        self.neural_shader = str(ARTCNN)
        self.failed_shader = None
        self.settings.remove("neural_shader")
        self.apply_enhancement()

    def clear_shader(self):
        self.neural_shader = ""
        self.settings.setValue("neural_shader", "")
        self.apply_enhancement()

    def apply_enhancement(self, *_):
        enabled, compare = self.enhance.isChecked(), self.compare.isChecked()
        shader = Path(self.neural_shader) if Path(self.neural_shader).is_file() else None
        fallback = enabled and shader is not None and self.failed_shader == self.neural_shader
        context = self.video.context()
        if enabled and shader == ARTCNN and context and context.format().version() < (4, 3):
            fallback = True
        if fallback:
            shader = None
        self.compare.setEnabled(enabled)
        try:
            self.video.set_enhancement(enabled, compare, shader)
        except (ValueError, RuntimeError, OSError) as error:
            self.quality_status.setText(f"无法设置增强：{error}")
            return
        if not enabled:
            status = "画质增强已关闭"
        elif fallback:
            status = "当前渲染环境无法运行神经网络，已切换到内置细节增强"
        elif compare:
            status = ("ArtCNN 与细节增强对比" if shader == ARTCNN else "内置细节增强对比")
            status += " · 拖动画面分隔线"
        elif shader:
            status = f"神经网络 shader · {Path(shader).name}"
        else:
            status = "内置细节增强与高质量缩放"
        self.quality_status.setText(status)

    def choose_model(self):
        path, _ = QFileDialog.getOpenFileName(self, "选择 whisper.cpp GGML 模型", filter="模型 (*.bin)")
        if path:
            self.captions.model = Path(path)
            self.settings.setValue("whisper_model", path)
            self.model_button.setText(Path(path).name)
            self.captions.reset(clear=True)

    def toggle_captions(self, checked):
        self.captions.enabled = checked
        self.captions.reset()
        self.caption_status.setText("等待媒体与模型" if checked else "实时字幕已关闭")

    def change_language(self, language):
        self.captions.language = language
        self.captions.reset(clear=True)

    def change_translation(self, translate):
        self.captions.translate = translate
        self.captions.reset(clear=True)

    def update_transcript(self):
        self.transcript.clear()
        for cue in self.captions.cues:
            self.transcript.addItem(f"{clock(cue.start)}   {cue.text}")
            item = self.transcript.item(self.transcript.count() - 1)
            item.setData(Qt.ItemDataRole.UserRole, cue.start)

    def export_srt(self):
        if not self.captions.cues:
            self.caption_status.setText("暂无可导出的字幕")
            return
        path, _ = QFileDialog.getSaveFileName(self, "导出字幕", "Prism.srt", "SRT (*.srt)")
        if path:
            try:
                Path(path).write_text(format_srt(self.captions.cues), encoding="utf-8")
                self.caption_status.setText("已导出 SRT")
            except OSError as error:
                self.caption_status.setText(f"导出失败：{error}")

    def refresh(self):
        position = self.player.time_pos
        self.ready = position is not None and not self.player.idle_active
        self.play_button.setText("暂停" if self.ready and not self.player.pause else "播放")
        self.progress.setEnabled(self.ready and bool(self.player.duration))
        if not self.ready:
            self.set_caption("")
            return
        self.playback_duration = self.player.duration or 0
        self.total.setText(clock(self.playback_duration))
        stream = self.update_tracks()
        path = self.media[self.active]
        suffix = Path(path).suffix.lstrip(".").upper() if "://" not in path else "串流"
        video_params = self.player.video_out_params or {}
        width, height = video_params.get("dw"), video_params.get("dh")
        self.video.aspect = width / height if width and height else 0
        video_height = self.player.height
        self.meta.setText("  ·  ".join(filter(None, (suffix, f"{video_height}p" if video_height else "音频"))))
        if not self.progress.isSliderDown():
            self.elapsed.setText(clock(position))
            self.progress.setValue(round(position * 1000 / self.playback_duration)
                                   if self.playback_duration else 0)
        if self.seek_target is not None:
            if self.player.seeking or abs(position - self.seek_target) > 1:
                self.set_caption("")
                return
            self.seek_target = None
        if self.caption_toggle.isChecked() and not self.captions.enabled:
            self.caption_toggle.blockSignals(True)
            self.caption_toggle.setChecked(False)
            self.caption_toggle.blockSignals(False)
        if not self.captions.enabled:
            self.set_caption("")
            return
        if "://" in path or stream is None:
            self.caption_status.setText("实时字幕需要带内置音轨的本地媒体")
            self.set_caption("")
            return
        self.captions.advance(path, stream, position, self.playback_duration)
        text = next((cue.text for cue in reversed(self.captions.cues)
                     if cue.start <= position < cue.end), "")
        self.set_caption(text)

    def set_caption(self, text):
        if text != self.video.caption:
            self.video.caption = text
            self.video.update()

    def closeEvent(self, event):
        self.timer.stop()
        self.captions.reset()
        self.video.shutdown()
        self.player.terminate()
        super().closeEvent(event)


STYLE = """
QWidget { background: #111316; color: #f2f5f6; font-size: 14px; }
QLabel { background: transparent; }
#Brand, #PanelHeading { font-size: 20px; font-weight: 700; }
#Title { font-size: 26px; font-weight: 700; }
#Subtle, QStatusBar { color: #a3acb7; }
#Mark, #Primary { background: #dafa78; color: #11170a; font-weight: 700; border-radius: 8px; }
#Primary { padding: 8px 16px; }
#Primary:hover { background: #e8ffad; }
#Controls, QTabWidget::pane { background: #171a1f; border: 1px solid #2c3138; border-radius: 9px; }
QPushButton, QComboBox { background: #232830; border: 1px solid #2c3138; border-radius: 7px; padding: 7px 10px; }
QPushButton:hover, QComboBox:hover { background: #303740; }
QTabBar::tab { background: #171a1f; color: #a3acb7; padding: 10px 12px; border-radius: 6px; }
QTabBar::tab:selected { background: #293320; color: #dafa78; }
QListWidget { background: #171a1f; border: 1px solid #2c3138; border-radius: 8px; }
QListWidget::item { padding: 9px; border-bottom: 1px solid #2c3138; }
QListWidget::item:selected { background: #293320; color: #dafa78; }
QCheckBox { spacing: 10px; padding: 5px; }
QSlider::groove:horizontal { height: 4px; border-radius: 2px; background: #323944; }
QSlider::sub-page:horizontal { background: #92a955; }
QSlider::handle:horizontal { background: #dafa78; width: 12px; margin: -4px 0; border-radius: 6px; }
"""


def main():
    fmt = QSurfaceFormat()
    fmt.setRenderableType(QSurfaceFormat.RenderableType.OpenGL)
    fmt.setVersion(3, 3)
    fmt.setProfile(QSurfaceFormat.OpenGLContextProfile.CoreProfile)
    QSurfaceFormat.setDefaultFormat(fmt)
    app = QApplication(sys.argv)
    app.setStyle("Fusion")
    app.setStyleSheet(STYLE)
    window = PlayerWindow()
    window.show()
    if len(sys.argv) > 1:
        paths = [str(Path(arg).resolve()) for arg in sys.argv[1:]]
        QTimer.singleShot(0, lambda: window.add_media(paths))
    return app.exec()


if __name__ == "__main__":
    sys.exit(main())
