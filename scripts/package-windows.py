"""Export and verify the portable Windows x64 build with the official iGodot template."""
import hashlib
from pathlib import Path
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
PROJECT = ROOT / "project"
RUNTIME = BUILD / "windows-runtime"
ARTIFACT = ROOT / "dist" / "iplay-windows-x64.zip"
RELEASE = "https://github.com/gamefab-cn/igodot/releases/download/desktop-v0.1.0-rc4"
ENGINE_SOURCE = "https://raw.githubusercontent.com/gamefab-cn/igodot/a76729fa37ca7783f81fe190e6dbaf49b2d34cf2"
EDITOR = "iGodot_DesktopApp_desktop-v0.1.0-rc4_win64.exe"
TEMPLATE = "windows_desktop_app_release_x86_64.exe"


def download(name, digest, address=RELEASE):
    path = IGODOT / name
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


def run(command, timeout=120):
    subprocess.run(command, check=True, timeout=timeout)


def export(editor, project, target):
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


def run_player(executable, media, log, arguments):
    try:
        run([executable, "--headless", "--log-file", log, *arguments, "--", media], timeout=30)
    finally:
        if log.is_file():
            print(log.read_text(encoding="utf-8", errors="replace"))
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
        f"../.build/igodot/{TEMPLATE}", template.as_posix()
    ), encoding="utf-8")
    test_package = work / "test-package"
    test_package.mkdir()
    for library in RUNTIME.glob("*.dll"):
        shutil.copy2(library, test_package)
    export(editor, project, test_package / "iplay.exe")
    output = run_player(test_package / "iplay.exe", media, work / "playback.log", [])
    if "Windows x64 playback passed" not in output:
        raise RuntimeError("The playback assertions did not finish.")


def main():
    if sys.platform != "win32":
        raise SystemExit("Use Windows x64 to export and verify the player.")
    if not (RUNTIME / "mpv-2.dll").is_file():
        raise SystemExit("Build the runtime with scripts/prepare-windows-runtime.sh in MSYS2 UCRT64.")
    IGODOT.mkdir(parents=True, exist_ok=True)
    editor = download(EDITOR, "dbcfeb9e4e41ce9c6ab1c6ef1720ecf590bd5b3c9cc15ad7bdd60a7e45c4b0c3")
    template = download(TEMPLATE, "f130cdbeb1bbde276c6e47f1947b762234adead31079abf68829a5a8fc0e5ffb")
    engine_license = download(
        "LICENSE.txt", "b0435e3b3e4e55238f05f4b306f30524a1b2e20147810d436eaa554fa6855c80", ENGINE_SOURCE
    )
    engine_copyright = download(
        "COPYRIGHT.txt", "6acd88cfabbcdca0e435cb90b2f90145e06bdd84231b63a420a9ee3585f1a07a", ENGINE_SOURCE
    )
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
        export(editor, PROJECT, package / "iplay.exe")
        for binary in package.iterdir():
            if binary.suffix.lower() in {".exe", ".dll"}:
                verify_amd64(binary)
        smoke_test(editor, template, package, work)
        (package / "启动说明.txt").write_text(
            "iplay · Windows 10 / 11 x64\n\n完整解压后双击 iplay.exe。"
            "点击“打开文件”，或将本地媒体文件拖入窗口。\n"
            "Ctrl+O 打开文件，空格播放或暂停。\n",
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
    print(ARTIFACT)


if __name__ == "__main__":
    main()
