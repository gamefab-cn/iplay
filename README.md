# iplay

基于 **Rust、Tauri 2 和 libmpv** 的桌面播放器，包含播放队列、AI 画质增强和 AI 实时字幕三个工作区。

- **播放**：本地文件、HTTP/HTTPS/RTSP 串流、音轨切换、外挂字幕、倍速、跳转、拖放和全屏。兼容格式取决于所用的 libmpv 构建。
- **画质**：内置 ArtCNN C4F16 亮度超分、细节增强和同帧分屏。神经超分在画面放大时生效，帧率取决于显卡和源尺寸。
- **字幕**：FFmpeg 抽取当前本地音轨，whisper.cpp 在本机识别。字幕按媒体时间叠加，可定位转写并导出 SRT。多语言模型支持翻译为英语。
- **恢复**：保存本地播放队列和最后播放位置，启动后由用户选择恢复播放。串流 URL 不写入队列存档。

## 安装和开发

| 平台 | 环境 |
| --- | --- |
| Windows x64 | 安装包内置 x64 libmpv 和所需 DLL。开发构建另需 Visual Studio Build Tools 的 C++ 组件及 WebView2。 |
| Linux x64 | X11 或 XWayland。Debian/Ubuntu 构建需要 libwebkit2gtk-4.1-dev、libgtk-3-dev、libayatana-appindicator3-dev 和 librsvg2-dev。播放需要 libmpv2。 |

两个平台均使用 rust-toolchain.toml 指定的 Rust 和 Node.js 24。**安装包内置 FFmpeg、whisper-cli 和多语言 Whisper Tiny 模型**，安装后可直接开启本地媒体的实时字幕。可在字幕面板更换为其他 GGML 模型，再随时恢复内置模型。语音识别约每 5 秒提交一段，延迟随模型和设备变化。网络串流目前支持播放。

~~~sh
npm ci
npm run tauri -- dev
~~~

Windows 和 Linux 分别构建 NSIS 和 Debian 安装包。先在构建机用 Bash 执行 `bash scripts/prepare-runtime.sh`。Linux 需要 GCC、Make、CMake 和 curl。Windows 需在 MSYS2 UCRT64 中使用 gcc、cmake、ninja、meson、pkgconf、libplacebo、libass、shaderc、spirv-cross、make、tar、xz 和 curl 执行此步骤，随后切回正常的 Windows Rust/MSVC 构建环境。若构建机不方便联网，可把已校验的输入文件放到 PRISM_RUNTIME_CACHE 指定目录，脚本会复用。

~~~sh
npm run tauri -- build --bundles nsis
npm run tauri -- build --bundles deb
~~~

也可在启动桌面二进制时传递一个或多个本地媒体路径。

## 验证与发布

- npm run build 检查 TypeScript 并构建 WebView 资源。
- cargo test -p prism-media --locked 检查字幕解析和原子导出。提供双音轨 MKV 后，可设置 PRISM_TEST_MEDIA 并加上 -- --include-ignored 运行 libmpv 集成测试。再设置 PRISM_TEST_MODEL、PRISM_TEST_FFMPEG、PRISM_TEST_WHISPER，即可使用包含 JFK 讲话的样片检验真实转写、切轨取消和队列切换。
- GitHub Actions 构建 Windows 和 Linux 安装包。正式分发需要完成 Windows 签名和显卡、音频设备、长时播放及安装卸载测试，并确认依赖构建的再分发条款。Windows 随包使用 libmpv 的 LGPL 构建，并附带对应源码、许可证和 DLL 依赖清单。仓库保留 [ArtCNN MIT 许可](src-tauri/resources/shaders/ArtCNN-LICENSE.txt)。
- 安装包一并携带与二进制对应的 FFmpeg 和 whisper.cpp 源码、许可证、构建脚本及模型许可。CI 从安装包提取这两个工具，在空 PATH 环境中完成音频解码和真实转写，并在 Windows 另外加载包内 libmpv 验证双音轨播放与跳转。源码开发模式可继续使用 PATH 中的工具和自选模型。

Rust 播放线程独占 libmpv，WebView 通过有限的 Tauri 命令传递操作，字幕工作线程通过带代次标记的有界队列取消旧任务。平台原生窗口接收视频，JavaScript 无需拷贝视频帧。
