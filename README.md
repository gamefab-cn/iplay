# iplay

用 [iGodot 桌面应用发行版 desktop-v0.1.0-rc4](https://github.com/gamefab-cn/igodot/releases/tag/desktop-v0.1.0-rc4) 制作的极简本地播放器。支持打开或拖入文件、播放和暂停、拖动进度，以及播放结束后重播。可用 Ctrl+O 打开文件、空格切换播放状态。

界面是可在 iGodot 编辑器中打开的 Godot 场景。桌面发行版关闭了内置视频解码，项目通过一个小型 GDExtension 让 libmpv 解码并播放音频，再把视频帧交给界面。常见的 MP4、MKV、WebM 和 MP3 等格式由 libmpv 提供支持。首版使用软件渲染，画面输出上限为 960×540。

## 开发

1. 下载并解压上面的 **桌面应用版编辑器**。开发使用名称以 `iGodot_DesktopApp` 开头的编辑器，导出使用名称含 `desktop_app_release` 的精简模板。
2. 安装 Python 3.12+、SCons 和 C++ 编译器（Linux 上的 GCC 或 Windows 上的 MSVC x64）。Linux 运行需要 `libmpv.so.2`，在 Debian/Ubuntu 可安装 `libmpv2`。Windows 开发时将 64 位 `mpv-2.dll`（或 `libmpv-2.dll`）及其依赖放到 `project/bin/`。
3. 在仓库根目录运行 `python scripts/build.py`。脚本会下载和校验固定版本的 godot-cpp 与 libmpv API 头文件，再编译本机扩展。
4. 用 iGodot 打开 `project/project.godot`，按 F6 运行当前场景或 F5 运行项目。也可以在命令行启动并传入一个本地文件。

~~~sh
iGodot_DesktopApp --path project -- /absolute/path/video.mkv
~~~

## 导出

将同一发行版的 `linux_desktop_app_release_x86_64` 或 `windows_desktop_app_release_x86_64.exe` 放在 `.build/igodot/`。用编辑器打开 **项目 → 导出**，选取本机编译的目标平台对应的预设，然后导出 Release。

分发时保留可执行文件、旁边的 `iplay.pck` 和导出的播放扩展。Windows 的 libmpv 运行时 DLL 放在可执行文件同一目录。Linux 使用系统的 libmpv。
