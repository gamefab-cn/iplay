# iplay

基于 [iGodot 桌面应用发行版 desktop-v0.1.0-rc4](https://github.com/gamefab-cn/igodot/releases/tag/desktop-v0.1.0-rc4) 的 Windows 10 / 11 x64 极简本地播放器。支持打开或拖入文件、播放、暂停、拖动进度和重播。快捷键为 Ctrl+O 和空格。

## 运行

从 [Windows x64 构建](https://github.com/gamefab-cn/iplay/actions/workflows/windows.yml) 的 Artifacts 下载 `iplay-windows-x64.zip`，完整解压后双击 `iplay.exe`。压缩包自带 libmpv、FFmpeg 和所需的 DLL，可离线播放本地媒体。可播放的格式取决于随包提供的解码器。

iGodot 负责桌面界面，libmpv 负责解码和播放。支持 Windows 高分屏（DPI 缩放 125%–250% 等比例）自适应，自动按显示器缩放窗口尺寸、矢量图标与字体，并将窗口限制在屏幕可用工作区内；支持的显卡和编码格式会尝试硬件解码，失败时由 libmpv 自动回退到软件解码。视频渲染默认通过 `MPV_RENDER_API_TYPE_OPENGL` 与 iGodot OpenGL 3.3 渲染器直连（GPU 输出纹理直连，支持最高 3840×2160 4K 物理像素、GPU Deband、HDR→SDR `bt.2390` 动态色调映射与 `spline36`/`ewa_lanczossharp` 高质量缩放，无黑边自适应横屏与竖屏），无 GL 环境（如 `--headless` 测试）自动回退至软件渲染。

Windows 上，OpenGL 渲染优先尝试 NVIDIA NVDEC，以避免将解码帧复制到系统内存。设备、驱动或视频格式不支持时，播放器继续尝试回拷式硬解和软件解码。播放时悬停解码按钮可查看后端、渲染方式和丢帧数。

## 视频控制

- **播放 / 暂停**：点击「播放 / 暂停」、按空格键或单击画面切换。
- **全屏**：点击「全屏」、按 F11 或双击画面切换，按 Esc 退出。
- **逐帧**：点击「前一帧」「后一帧」或按键盘上的 `,` 和 `.`，移动一帧后暂停。
- **截图**：点击「截图」或按 S，把当前显示的视频帧（含画质增强与超分效果）保存为 PNG。默认目录是系统「图片」下的 `iplay` 文件夹，保存时会显示路径。隐私模式下，手动截图也会创建图片文件。
- **硬解 / 软解**：点击底部控制栏的「硬解 / 软解」按钮可实时切换硬件加速解码与纯软件解码，切换结果会在重启后保留；若当前视频编码或设备驱动不兼容硬解，iplay 会自动回退为软件解码并用琥珀色提示与胶囊通知告知。
- **画质增强**：点击底部控制栏的画质按钮或按 `E` 键，可在「原画」「清晰（GPU 去色带 + AMD CAS 自适应锐化）」「影院（去色带 + CAS 锐化 + 对比度与色彩增强）」「超分（RAVU-Lite-AR 2× 梯度自适应超分 + GPU 去色带）」「护眼（去色带 + 柔和调色）」五档之间实时切换，设置会在重启后保留。
- **实时离线翻译字幕**：点击底部控制栏的「字幕」按钮或按 `T` 键，选择目标语种（简体中文、繁体中文、英语、日语、韩语、法语、德语、西班牙语、俄语或仅原语言转写），设置会在重启后保留。内置 `whisper.cpp` 与 `llama.cpp` 离线引擎，首次使用在弹窗中一键下载（或导入本地）Whisper 语音模型（约 148 MB）与 Qwen2.5-0.5B 翻译模型（约 491 MB）后，全程完全断网本地实时转译显示，无任何音频上传。

## 播放列表与隐私模式

- 「打开文件」会替换队列并播放第一项。「列表 → 添加文件」可追加。拖到画面会替换队列，拖到列表会追加，列表内拖动可排序。
- 列表支持顺序播放、列表循环和单曲循环。随机是独立开关，上一项按实际播放顺序返回。队列保存在本次会话中。
- 「隐私模式」开关在重启后保留。开启后，文件单独播放，选择器每次从用户目录打开，iplay 不保留私密文件的选择目录或播放进度。关闭时停止私密播放，并恢复普通队列，等待手动继续。

## 开发与打包

Windows 打包工作流仅在确认需要打包后，从 GitHub Actions 手动触发。 工作流从固定的 iGodot 桌面版源码提交构建并缓存编辑器及模板。

1. 安装 Python 3.12 x64、Visual Studio Build Tools 的 C++ 桌面组件，以及 MSYS2 UCRT64 工具链。构建运行库所需的 MSYS2 包列在 [.github/workflows/windows.yml](.github/workflows/windows.yml)。
2. 在 MSYS2 UCRT64 终端执行 `bash scripts/prepare-windows-runtime.sh`，生成 `.build/windows-runtime/`。
3. 在 Windows PowerShell 运行 `python -m pip install scons==4.11.1` 和 `python scripts/build.py`。
4. 运行 `python scripts/package-windows.py`。脚本校验并使用官方 iGodot Windows 编辑器和精简导出模板，验证启动及本地视频播放后生成 `dist/iplay-windows-x64.zip`。

如需在编辑器里调试，将 `.build/windows-runtime/` 下的 DLL 复制到 `project/bin/`，用官方桌面版 Windows 编辑器打开 `project/project.godot`，按 F5。
