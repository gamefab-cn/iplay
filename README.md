# 棱镜 Prism

基于 libmpv 的桌面播放器。Qt 界面包含播放队列、AI 画质增强和 AI 实时字幕三块面板。

## 启动

需要 Python 3.10+、可用的 libmpv 和 OpenGL 驱动。Debian 13 可安装 `libmpv2` 和 `ffmpeg`。Windows 需要将与 Python 架构一致的 `mpv-2.dll` 及其依赖放在绝对路径下，并将该目录加入 PATH。

```sh
python -m venv .venv
# Linux：source .venv/bin/activate
# Windows PowerShell：.venv\Scripts\Activate.ps1
python -m pip install -r requirements.txt
python -m prism
```

也可用 `python -m prism 文件1.mkv 文件2.mp4` 打开本地文件。支持的媒体格式和网络协议取决于安装的 libmpv 构建。Ctrl+O 打开文件，F11 切换全屏，Esc 退出全屏。

## AI 画质增强

在「AI 画质」中启用增强。默认使用内置的 [ArtCNN C4F16](https://github.com/Artoriuz/ArtCNN/tree/0837e5326e710f49e2ab0a8d995da0708047442e)，在渲染输出较源视频放大时运行神经网络亮度超分。这个效果应用于播放画面，输出尺寸由播放器窗口和显示器决定。开启对比后可以拖动画面上的分隔线。

ArtCNN 需要支持计算着色器的驱动，实际性能取决于视频尺寸和 GPU。也可以选用内置细节增强，或导入其他 mpv GLSL shader。任意外部 shader 的原画对比需要知道它的处理阶段，因此使用外部 shader 时，对比模式会切换到内置细节增强。ArtCNN 着色器针对 libmpv OpenGL 调整为 FP32 和单通道亮度输出，保留上游 MIT 许可，见 [ArtCNN-LICENSE.txt](prism/shaders/ArtCNN-LICENSE.txt)。

## AI 实时字幕

1. 安装 `ffmpeg` 和 [whisper.cpp](https://github.com/ggml-org/whisper.cpp) 的 `whisper-cli`，将两个程序所在目录加入 PATH。
2. 下载一个 [Whisper GGML 模型](https://huggingface.co/ggerganov/whisper.cpp/tree/main)。例如 `ggml-base.bin` 支持多语言。
3. 打开带音轨的本地视频或音频文件。在「AI 字幕」选择模型、识别语言并开启字幕。可以双击转写项跳到对应时间，也可以导出已识别片段为 SRT。

转写全程在本地进行。FFmpeg 按需解码当前音轨，Whisper 以约 5 秒一段处理，延迟取决于模型和设备。切换音轨会重建转写，拖动进度会取消旧识别任务。「翻译为英语」使用多语言 Whisper 模型的语音翻译。字幕功能当前面向本地媒体，网络串流可用 mpv 播放。
