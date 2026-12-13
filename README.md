# iplay

基于 [iGodot 桌面应用发行版 desktop-v4.7.2](https://github.com/gamefab-cn/igodot/releases/tag/desktop-v4.7.2) 与内置 `libmpv` / `FFmpeg` 构建的 Windows 10 / 11 x64 次世代本地影音播放器。极简纯粹、开箱即用，专注于 8K HDR 流畅硬解、实时画质超分、离线 AI 翻译字幕与隐私无痕播放体验。

## 核心特性

- **8K HDR 丝滑硬解直出**：采用 Direct3D 12 零拷贝渲染通道（支持自动回退 OpenGL / 软件渲染）与 `NVDEC` / `D3D11VA` / `DXVA2` 硬件解码；不兼容的编码或驱动会自动回退软解并给出提示，硬解 / 软解偏好跨重启持久化。
- **RAVU 实时画质超分**：内置五档画质预设一键切换——**原画**、**清晰**（GPU 去色带 + AMD CAS 锐化）、**影院**（锐化 + 对比度与色彩增强）、**超分**（RAVU-Lite-AR 2× 梯度自适应超分 + GPU 去色带）、**护眼**（去色带 + 柔和调色），设置跨重启保留。
- **全离线 AI 实时翻译字幕**：内置 `whisper.cpp` 与 `llama.cpp` 引擎，支持多语种本地语音识别与实时翻译，全程断网运行、无音频上传；模型默认优先从**魔搭社区（ModelScope）**高速下载并执行 SHA256 校验；支持自定义字幕颜色、文字 / 背景透明度、字号及画面内自由拖拽定位。
- **倍速播放与长按临时 2.0×**：支持 `0.25×`～`4.0×` 变速不变调播放（预设 `0.5×`～`3.0×` 菜单与滚轮微调），播放中长按 `→` 临时 `2.0×` 加速、松手即恢复原速；重启自动回归 `1.0×`。
- **播放列表与断点续播**：重启后自动恢复普通模式的播放列表、上次播放条目与进度（停在就绪态，按空格或播放即续播）、循环 / 随机模式及文件选择器的上次打开目录、最近目录与收藏目录。
- **隐私无痕播放模式**：独立文件选择器，隐私模式下不读取、不写入播放列表、播放进度与打开目录记录；切入隐私前仅保留普通模式断点，退出后可无缝继续原队列。
- **Windows 安装包与便携版**：提供免 UAC 每用户安装包（支持文件格式关联与右键「使用 iplay 播放」，覆盖升级保留已下载离线模型）与免安装便携压缩包。

---

## 下载与安装

前往 [GitHub Releases](https://github.com/gamefab-cn/iplay/releases) 下载最新版本（或在 [Windows x64 构建](https://github.com/gamefab-cn/iplay/actions/workflows/windows.yml) 的 Artifacts 获取最新构建产物）：

- **`iplay-setup-windows-x64.exe`（推荐）**：Windows x64 安装程序。默认安装到当前用户目录，无需管理员权限，可选关联常见音视频格式、添加到右键菜单「使用 iplay 播放」以及创建桌面快捷方式；覆盖升级或卸载默认保留已下载的离线字幕模型。
- **`iplay-windows-x64.zip`**：免安装便携压缩包。完整解压后双击 `iplay.exe` 即可运行，内置 `libmpv`、`FFmpeg`、`whisper.cpp`、`llama.cpp` 与全部依赖 DLL。

也支持直接通过命令行或双击关联媒体文件启动，例如：`iplay.exe "D:\Movies\demo.mkv"`。

---

## 播放控制与快捷键

默认窗口分辨率为 **1920×1080**，自动适配 Windows 高分屏（DPI 缩放 125%～250%+）与屏幕可用工作区，窄窗口下自动切换为紧凑图标布局。

| 操作 | 快捷键 / 交互方式 |
| --- | --- |
| 打开文件 | `Ctrl+O` / 点击「打开文件」 / 拖入窗口 |
| 播放 / 暂停 / 播完重播 | `Space` / 单击画面 / 点击「播放」 |
| 全屏 / 退出全屏 | `F11` / 双击画面 / `Esc`（退出） |
| 逐帧后退 / 前进 | `,` / `.` 或点击逐帧按钮 |
| 截图（保存 PNG） | `S` 或点击「截图」（默认保存至系统「图片/iplay」） |
| 切换画质增强 | `E` 或点击画质按钮（原画 / 清晰 / 影院 / 超分 / 护眼） |
| 实时翻译字幕与样式 | `T` 或点击「字幕」按钮 |
| 减速 / 加速 | `[` / `]` 或鼠标悬停「倍速」按钮滚轮调节 |
| 重置为 `1.0×` | `\` 或 `Backspace` |
| 临时 `2.0×` 倍速播放 | 播放中长按 `→`，松手立即恢复原倍速 |
| 字幕拖拽定位 / 重置 | 直接拖动字幕到任意位置（水平居中自动磁吸）；双击字幕重置位置 |

---

## 播放列表与隐私模式

- **队列操作**：「打开文件」或将文件拖入主画面会替换当前队列并开始播放；点击「列表 → 添加文件」或将文件拖入右侧列表面板可追加到队列；列表内支持鼠标拖拽排序。
- **播放模式**：支持「顺序播放」「列表循环」「单曲循环」以及独立的「随机」开关；「上一项」按实际播放历史返回。
- **状态持久化**：普通模式下的播放列表、上次播放位置、循环 / 随机状态、列表展开状态及文件选择器目录历史均会自动保存，下次打开自动恢复。
- **隐私模式**：「隐私模式」开关状态在重启后保留。开启后，媒体单独播放，不加入队列，独立文件选择器每次从用户主目录打开，且**严格不保存**隐私播放路径、进度或目录历史；关闭隐私模式后立即停止隐私播放并回到普通队列待续播状态。

---

## 离线 AI 实时翻译字幕

1. 点击底部控制栏「字幕」按钮（或按 `T`），选择目标语种（简体中文、繁体中文、英语、日语、韩语、法语、德语、西班牙语、俄语，或仅原语言转写）。
2. 首次开启时可在弹窗中一键下载离线模型（默认优先使用**魔搭社区 ModelScope** 镜像并自动备选 Hugging Face，下载完成后自动校验 SHA256），也可直接导入本地已有模型文件：
   - 语音识别模型：`ggml-base.bin`（约 148 MB）
   - 离线翻译模型：`qwen2.5-0.5b-instruct-q4_k_m.gguf`（约 491 MB）
3. 点击菜单中的「字幕样式与位置…」可实时预览并调整字幕颜色、文字不透明度、背景不透明度与字号（`14px`～`32px`），也可直接在视频画面上拖动字幕摆放位置。

---

## 渲染架构与硬解说明

- **Direct3D 12 零拷贝渲染**：在 Windows 上基于 iGodot Direct3D 12（Mobile 渲染器），通过 `WGL_NV_DX_interop2` + D3D11/D3D12 共享纹理实现 GPU 零拷贝输出，支持 4K / 8K HDR→SDR `bt.2390` 色调映射与高帧率流畅播放；无 GPU 环境（如 `--headless` 自动化测试）自动回退至软件渲染。
- **硬解策略**：默认优先硬件解码（`nvdec` → `d3d11va` → `dxva2` → `auto-copy`），点击底部「硬解 / 软解」按钮可随时切换并持久化；播放时悬停该按钮可查看当前解码器、渲染后端与丢帧统计。

---

## 本地开发、打包与发布

### 环境准备
1. 安装 Python 3.12 (x64)、Visual Studio Build Tools（含 C++ 桌面开发组件）、Inno Setup 6（构建安装包所需）以及 MSYS2 UCRT64 工具链（所需包列表见 [.github/workflows/windows.yml](.github/workflows/windows.yml)）。
2. 在 MSYS2 UCRT64 终端执行：
   ```bash
   bash scripts/prepare-windows-runtime.sh
   ```
   生成内置运行库 `.build/windows-runtime/`。
3. 在 Windows PowerShell 中编译 GDExtension 并打包验证：
   ```powershell
   python -m pip install scons==4.11.1
   python scripts/build.py
   python scripts/package-windows.py
   ```
   `package-windows.py` 会自动导出 Windows 播放器、运行完整 E2E 播放测试（[tests/windows_playback.gd](tests/windows_playback.gd)）、生成便携包 `dist/iplay-windows-x64.zip` 与安装包 `dist/iplay-setup-windows-x64.exe`，并对安装包执行静默安装、启动与卸载验证。

### 编辑器调试
将 `.build/windows-runtime/` 下的 DLL 复制到 `project/bin/`，使用 iGodot `desktop-v4.7.2` Windows 编辑器打开 `project/project.godot` 按 `F5` 运行。

### CI 构建与 Release 发布
- **编译与 E2E 验证**：在 GitHub Actions 手动触发 [Windows x64](.github/workflows/windows.yml) 工作流，自动产出并验证安装包与便携版。
- **一键发布 Release**：在 GitHub Actions 手动触发 [Release Windows x64](.github/workflows/release.yml)，输入目标版本号（如 `v0.1.1`）与已通过的构建 Run ID，即可自动拉取产物、生成 SHA256 校验值并发布至 GitHub Releases。
