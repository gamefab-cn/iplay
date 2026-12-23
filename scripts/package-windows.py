"""Export and verify the portable Windows x64 build with the official iGodot template."""
import hashlib
import os
from pathlib import Path
import re
import shutil
import struct
import subprocess
import sys
from tempfile import TemporaryDirectory
from urllib.request import urlretrieve
from zipfile import ZipFile

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / ".build"
IGODOT = BUILD / "igodot"
AI_RUNTIME = BUILD / "ai-runtime"
BT_RUNTIME = BUILD / "bt-runtime"
PROJECT = ROOT / "project"
RUNTIME = BUILD / "windows-runtime"
ARTIFACT = ROOT / "dist" / "iplay-windows-x64.zip"
INSTALLER = ROOT / "dist" / "iplay-setup-windows-x64.exe"
INSTALLER_SCRIPT = ROOT / "installer" / "iplay.iss"
RELEASE = "https://github.com/gamefab-cn/igodot/releases/download/desktop-v4.7.2"
ENGINE_SOURCE = "https://raw.githubusercontent.com/gamefab-cn/igodot/5d0c19ed47d96b8dbe1abe31b87b9ebc7d67b09d"
EDITOR_ZIP = "iGodot_DesktopApp_desktop-v4.7.2_win64.zip"
EDITOR_SHA256 = "2713cff265b4256926e182cb834fc4290119d086768197ef8421e0cd2ff75b80"
EDITOR_EXE = "iGodot_DesktopApp_desktop-v4.7.2_win64.exe"
TEMPLATE_ZIP = "windows_desktop_app_release_x86_64.zip"
TEMPLATE_SHA256 = "c208cd4f73712bc531b0b7ea92243219636ddf383769e9ac7fb85ea7667133ba"
TEMPLATE_EXE = "windows_desktop_app_release_x86_64.exe"

WHISPER_RELEASE = "https://github.com/ggml-org/whisper.cpp/releases/download/b5907"
WHISPER_ZIP = "whisper-bin-x64.zip"
WHISPER_SHA256 = "ecca07b277d943e9b9f4712856a144b857271a6b333104e511e1988e80db582b"

LLAMA_RELEASE = "https://github.com/ggml-org/llama.cpp/releases/download/b13171"
LLAMA_ZIP = "llama-b13171-bin-win-cpu-x64.zip"
LLAMA_SHA256 = "5d91f747a77f5418ba825ec7f6b7a51c31fdbada720a51ad6ba3c3982525fbef"


def download(name, digest, address=RELEASE, folder=IGODOT):
    folder.mkdir(parents=True, exist_ok=True)
    path = folder / name
    if not path.is_file():
        temporary = path.with_suffix(".partial")
        urlretrieve(f"{address}/{name}", temporary)
        temporary.replace(path)
    with path.open("rb") as archive:
        if hashlib.file_digest(archive, "sha256").hexdigest() != digest:
            raise RuntimeError(f"Checksum mismatch for {path}. Remove the file and retry.")
    return path


def verify_amd64(path):
    with path.open("rb") as binary:
        dos = binary.read(64)
        if len(dos) != 64 or dos[:2] != b"MZ":
            raise RuntimeError(f"Invalid Windows executable: {path}")
        binary.seek(struct.unpack_from("<I", dos, 60)[0])
        if binary.read(6) != b"PE\x00\x00\x64\x86":
            raise RuntimeError(f"Expected a Windows x64 binary: {path}")


def extract_ai_engines(whisper_archive, llama_archive, package, licenses):
    whisper_dir = package / "ai" / "whisper"
    llama_dir = package / "ai" / "llama"
    whisper_dir.mkdir(parents=True, exist_ok=True)
    llama_dir.mkdir(parents=True, exist_ok=True)

    whisper_keep = {"whisper-server.exe", "whisper.dll", "ggml.dll", "ggml-base.dll"}
    with ZipFile(whisper_archive) as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            name = Path(info.filename).name
            low = name.lower()
            if low in whisper_keep or (low.startswith("ggml-cpu-") and low.endswith(".dll")):
                (whisper_dir / name).write_bytes(zf.read(info))

    llama_keep = {
        "llama-server.exe", "llama-server-impl.dll", "llama-common.dll",
        "llama.dll", "mtmd.dll", "libomp.dll", "ggml.dll", "ggml-base.dll",
    }
    with ZipFile(llama_archive) as zf:
        for info in zf.infolist():
            if info.is_dir():
                continue
            name = Path(info.filename).name
            low = name.lower()
            if low in llama_keep or (low.startswith("ggml-cpu-") and low.endswith(".dll")):
                (llama_dir / name).write_bytes(zf.read(info))
            elif name == "LICENSE-LLVM-OpenMP":
                (licenses / "llama.cpp-LICENSE-LLVM-OpenMP.txt").write_bytes(zf.read(info))

    for engine_dir, exe_name in ((whisper_dir, "whisper-server.exe"), (llama_dir, "llama-server.exe")):
        exe_path = engine_dir / exe_name
        if not exe_path.is_file():
            raise RuntimeError(f"Missing bundled offline AI engine: {exe_path}")
        for binary in engine_dir.iterdir():
            if binary.suffix.lower() in {".exe", ".dll"}:
                verify_amd64(binary)
        # Verify the binary loads cleanly with all required DLLs on Windows.
        subprocess.run(
            [exe_path, "--help"],
            cwd=engine_dir,
            stdout=subprocess.DEVNULL,
            stderr=subprocess.DEVNULL,
            check=True,
            timeout=30,
        )


def bundle_bt_engine(package, licenses):
    bt_src_exe = BT_RUNTIME / "iplay-bt.exe"
    if not bt_src_exe.is_file():
        go_bin = shutil.which("go")
        if not go_bin:
            raise RuntimeError(
                f"Missing {bt_src_exe} and Go is not on PATH. Build bt/cmd/iplay-bt first."
            )
        BT_RUNTIME.mkdir(parents=True, exist_ok=True)
        env = os.environ.copy()
        env.update({"CGO_ENABLED": "0", "GOOS": "windows", "GOARCH": "amd64"})
        subprocess.run(
            [go_bin, "build", "-trimpath", "-ldflags=-s -w", "-o", str(bt_src_exe), "./cmd/iplay-bt"],
            cwd=ROOT / "bt",
            env=env,
            check=True,
            timeout=180,
        )
    bt_dir = package / "bt"
    bt_dir.mkdir(parents=True, exist_ok=True)
    bt_dst_exe = bt_dir / "iplay-bt.exe"
    shutil.copy2(bt_src_exe, bt_dst_exe)
    verify_amd64(bt_dst_exe)
    subprocess.run(
        [bt_dst_exe, "--version"],
        cwd=bt_dir,
        stdout=subprocess.DEVNULL,
        stderr=subprocess.DEVNULL,
        check=True,
        timeout=30,
    )
    shutil.copy2(
        ROOT / "third_party" / "anacrolix-torrent-MPL-2.0.txt",
        licenses / "anacrolix-torrent-MPL-2.0.txt",
    )


def extract_igodot_archive(archive, destination, expected_exe, digest):
    marker = destination / ".iplay-igodot"
    exe_path = destination / expected_exe
    if marker.is_file() and marker.read_text(encoding="utf-8") == digest and exe_path.is_file():
        return exe_path
    if destination.exists():
        shutil.rmtree(destination)
    destination.mkdir(parents=True, exist_ok=True)
    with ZipFile(archive) as zf:
        zf.extractall(destination)
    if not exe_path.is_file():
        raise RuntimeError(f"Expected {expected_exe} inside {archive}")
    marker.write_text(digest, encoding="utf-8")
    return exe_path


def run(command, timeout=120):
    subprocess.run(command, check=True, timeout=timeout)


def ensure_d3d12_runtime(template, target_dir):
    for name in ("D3D12Core", "d3d12SDKLayers"):
        dst = target_dir / f"{name}.dll"
        if dst.is_file():
            continue
        for candidate in (template.parent / f"{name}.x86_64.dll", template.parent / f"{name}.dll"):
            if candidate.is_file():
                shutil.copy2(candidate, dst)
                break
    if not (target_dir / "D3D12Core.dll").is_file():
        raise RuntimeError(f"Missing Direct3D 12 Agility SDK runtime in {target_dir}")


def export(editor, template, project, target):
    # Preload the extension on a clean checkout so the headless editor never
    # reaches its interactive extension-discovery restart dialog.
    cache = project / ".godot"
    cache.mkdir(exist_ok=True)
    (cache / "extension_list.cfg").write_text("res://media.gdextension\n", encoding="utf-8")
    run([editor, "--headless", "--path", project, "--import"])
    run([editor, "--headless", "--path", project, "--export-release", "Windows", target])
    if not all(target.with_suffix(suffix).is_file() for suffix in (".exe", ".pck")):
        raise RuntimeError("The Windows export did not produce its executable and PCK.")
    if not (target.parent / "iplay_media.dll").is_file():
        raise RuntimeError("The Windows export did not include the playback extension.")
    ensure_d3d12_runtime(template, target.parent)


def run_player(executable, media, log, arguments):
    trace = Path(media).parent / "e2e_trace.txt"
    try:
        run([executable, "--headless", "--log-file", log, *arguments, "--", media], timeout=35)
    finally:
        if log.is_file():
            text = log.read_text(encoding="utf-8", errors="replace")
            sys.stdout.buffer.write((text + "\n").encode("utf-8", errors="replace"))
            sys.stdout.buffer.flush()
        if trace.is_file():
            ttext = trace.read_text(encoding="utf-8", errors="replace")
            sys.stdout.buffer.write(("[e2e_trace]\n" + ttext + "\n").encode("utf-8", errors="replace"))
            sys.stdout.buffer.flush()
    output = log.read_text(encoding="utf-8", errors="replace")
    if "ERROR:" in output or "Godot Engine " not in output:
        raise RuntimeError(f"Failed to start {executable}")
    return output


def smoke_test(editor, template, package, work):
    media = work / "播放测试.mp4"
    run([package / "ffmpeg.exe", "-v", "error", "-f", "lavfi", "-i",
         "smptebars=size=640x360:rate=30", "-f", "lavfi", "-i", "sine=frequency=440",
         "-t", "6", "-c:v", "mpeg4", "-c:a", "pcm_s16le", "-f", "mov", media])
    portrait_media = work / "竖屏测试.mp4"
    run([package / "ffmpeg.exe", "-v", "error", "-f", "lavfi", "-i",
         "smptebars=size=720x1280:rate=30", "-f", "lavfi", "-i", "sine=frequency=440",
         "-t", "3", "-c:v", "mpeg4", "-c:a", "pcm_s16le", "-f", "mov", portrait_media])
    run_player(package / "iplay.exe", media, work / "iplayer.log", ["--quit-after", "120"])

    # Exercise the real export template and the same DLLs with a test-only main scene.
    project = work / "project"
    shutil.copytree(PROJECT, project, ignore=shutil.ignore_patterns(".godot"))
    shutil.copyfile(ROOT / "tests" / "windows_playback.gd", project / "windows_playback.gd")
    (project / "windows_playback.tscn").write_text(
        '[gd_scene load_steps=2 format=3]\n'
        '[ext_resource type="Script" path="res://windows_playback.gd" id="1"]\n'
        '[node name="WindowsPlayback" type="Node"]\nscript = ExtResource("1")\n',
        encoding="utf-8",
    )
    settings = project / "project.godot"
    settings.write_text(settings.read_text(encoding="utf-8").replace(
        'run/main_scene="res://main.tscn"', 'run/main_scene="res://windows_playback.tscn"'
    ), encoding="utf-8")
    presets = project / "export_presets.cfg"
    presets.write_text(presets.read_text(encoding="utf-8").replace(
        f"../.build/igodot/template/{TEMPLATE_EXE}", template.as_posix()
    ), encoding="utf-8")
    test_package = work / "test-package"
    test_package.mkdir()
    for library in RUNTIME.glob("*.dll"):
        shutil.copy2(library, test_package)
    shutil.copy2(package / "ffmpeg.exe", test_package / "ffmpeg.exe")
    shutil.copytree(package / "ai", test_package / "ai")
    export(editor, template, project, test_package / "iplay.exe")
    output = run_player(test_package / "iplay.exe", media, work / "playback.log", [])
    if "Windows x64 playback passed" not in output:
        raise RuntimeError("The playback assertions did not finish.")


def read_app_version():
    content = (PROJECT / "project.godot").read_text(encoding="utf-8")
    match = re.search(r'^config/version="([^"]+)"', content, re.MULTILINE)
    return match.group(1) if match else "0.1.0"


def find_iscc():
    found = shutil.which("ISCC") or shutil.which("iscc")
    if found:
        return Path(found)
    for candidate in (
        Path(r"C:\Program Files (x86)\Inno Setup 6\ISCC.exe"),
        Path(r"C:\Program Files\Inno Setup 6\ISCC.exe"),
    ):
        if candidate.is_file():
            return candidate
    raise RuntimeError("Inno Setup 6 (ISCC.exe) is required to build the Windows installer.")


def build_and_verify_installer(package, work):
    iscc = find_iscc()
    version = read_app_version()
    INSTALLER.parent.mkdir(parents=True, exist_ok=True)
    if INSTALLER.is_file():
        INSTALLER.unlink()
    run(
        [
            iscc,
            f"/DAppVersion={version}",
            f"/DSourceDir={package}",
            f"/DOutputDir={INSTALLER.parent}",
            INSTALLER_SCRIPT,
        ],
        timeout=300,
    )
    if not INSTALLER.is_file() or INSTALLER.stat().st_size < 10 * 1024 * 1024:
        raise RuntimeError(f"Expected Windows installer was not produced: {INSTALLER}")

    # Verify silent per-user install, launch from installed location, and clean uninstall.
    install_dir = work / "installed-iplay"
    run(
        [
            INSTALLER,
            "/VERYSILENT",
            "/SUPPRESSMSGBOXES",
            "/NORESTART",
            "/CURRENTUSER",
            f"/DIR={install_dir}",
            "/TASKS=!desktopicon",
        ],
        timeout=180,
    )
    expected_files = (
        "iplay.exe",
        "iplay.pck",
        "iplay_media.dll",
        "D3D12Core.dll",
        "mpv-2.dll",
        "ffmpeg.exe",
        "ai/whisper/whisper-server.exe",
        "ai/llama/llama-server.exe",
        "bt/iplay-bt.exe",
        "unins000.exe",
    )
    for rel in expected_files:
        if not (install_dir / rel).is_file():
            raise RuntimeError(f"Installed build is missing expected file: {rel}")

    media = work / "播放测试.mp4"
    run_player(install_dir / "iplay.exe", media, work / "installed-player.log", ["--quit-after", "60"])
    run(
        [
            install_dir / "unins000.exe",
            "/VERYSILENT",
            "/SUPPRESSMSGBOXES",
            "/NORESTART",
        ],
        timeout=120,
    )
    if (install_dir / "iplay.exe").exists():
        raise RuntimeError("Uninstaller did not remove iplay.exe.")


def main():
    if sys.platform != "win32":
        raise SystemExit("Use Windows x64 to export and verify the player.")
    if not (RUNTIME / "mpv-2.dll").is_file():
        raise SystemExit("Build the runtime with scripts/prepare-windows-runtime.sh in MSYS2 UCRT64.")
    IGODOT.mkdir(parents=True, exist_ok=True)
    editor_archive = download(EDITOR_ZIP, EDITOR_SHA256)
    template_archive = download(TEMPLATE_ZIP, TEMPLATE_SHA256)
    editor = extract_igodot_archive(editor_archive, IGODOT / "editor", EDITOR_EXE, EDITOR_SHA256)
    template = extract_igodot_archive(template_archive, IGODOT / "template", TEMPLATE_EXE, TEMPLATE_SHA256)
    engine_license = download(
        "LICENSE.txt", "b0435e3b3e4e55238f05f4b306f30524a1b2e20147810d436eaa554fa6855c80", ENGINE_SOURCE
    )
    engine_copyright = download(
        "COPYRIGHT.txt", "cb1980c88089573bcacd7221d777c689bb8bbd778799f24c27fca0fe5f774d6d", ENGINE_SOURCE
    )
    whisper_archive = download(WHISPER_ZIP, WHISPER_SHA256, WHISPER_RELEASE, AI_RUNTIME)
    llama_archive = download(LLAMA_ZIP, LLAMA_SHA256, LLAMA_RELEASE, AI_RUNTIME)
    verify_amd64(editor)
    verify_amd64(template)

    with TemporaryDirectory(prefix="windows-package-", dir=BUILD) as folder:
        work = Path(folder)
        package = work / "iplay"
        shutil.copytree(RUNTIME, package)
        licenses = package / "licenses"
        shutil.copy2(engine_license, licenses / "iGodot-LICENSE.txt")
        shutil.copy2(engine_copyright, licenses / "iGodot-COPYRIGHT.txt")
        shutil.copy2(BUILD / "godot-cpp" / "LICENSE.md", licenses / "godot-cpp-LICENSE.md")
        shutil.copy2(ROOT / "third_party" / "mpv-prescalers-LGPL-3.0.txt", licenses / "mpv-prescalers-LGPL-3.0.txt")
        shutil.copy2(ROOT / "third_party" / "whisper.cpp-LICENSE.txt", licenses / "whisper.cpp-LICENSE.txt")
        shutil.copy2(ROOT / "third_party" / "llama.cpp-LICENSE.txt", licenses / "llama.cpp-LICENSE.txt")
        extract_ai_engines(whisper_archive, llama_archive, package, licenses)
        bundle_bt_engine(package, licenses)
        export(editor, template, PROJECT, package / "iplay.exe")
        for binary in package.iterdir():
            if binary.suffix.lower() in {".exe", ".dll"}:
                verify_amd64(binary)
        smoke_test(editor, template, package, work)
        (package / "启动说明.txt").write_text(
            "iplay · Windows 10 / 11 x64\n\n完整解压后双击 iplay.exe（或使用安装包一键安装）。"
            "点击“打开文件”，或将本地媒体文件拖入窗口。\n"
            "Ctrl+O 打开文件，空格播放或暂停，E 切换画质增强，T 开启实时离线翻译字幕。\n",
            encoding="utf-8-sig",
        )

        ARTIFACT.parent.mkdir(exist_ok=True)
        temporary = ARTIFACT.with_suffix(".partial")
        shutil.make_archive(str(temporary), "zip", work, package.name)
        archive = temporary.with_suffix(".partial.zip")
        with ZipFile(archive) as zipped:
            error = zipped.testzip()
            if error is not None:
                raise RuntimeError(f"Package verification failed: {error}")
        archive.replace(ARTIFACT)
        build_and_verify_installer(package, work)
    print(ARTIFACT)
    print(INSTALLER)


if __name__ == "__main__":
    main()
