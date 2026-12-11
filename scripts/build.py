"""Build the small native extension for the checked-out iGodot project."""
import hashlib
from pathlib import Path
import shutil
import subprocess
import sys
import tarfile
from urllib.request import urlretrieve

ROOT = Path(__file__).resolve().parents[1]
BUILD = ROOT / ".build"
SOURCES = {
    "godot-cpp": (
        "https://codeload.github.com/godotengine/godot-cpp/tar.gz/7d69bf214ce5f4bd2a75ce9047f606bdd536e679",
        "a342b531be78c49af85cbec33103c908821fb12bfff940e80bb4ea1cd57579a0",
    ),
    "mpv": (
        "https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v0.40.0",
        "10a0f4654f62140a6dd4d380dcf0bbdbdcf6e697556863dc499c296182f081a3",
    ),
}


def unpack(name, url, expected):
    archive = BUILD / f"{name}.tar.gz"
    destination = BUILD / name
    marker = destination / ".iplay-source"
    if marker.is_file() and marker.read_text() == expected:
        return
    if not archive.is_file():
        temporary = archive.with_suffix(".partial")
        urlretrieve(url, temporary)
        temporary.replace(archive)
    if hashlib.sha256(archive.read_bytes()).hexdigest() != expected:
        raise SystemExit(f"Checksum mismatch: {archive}. Remove it and retry.")
    temporary = BUILD / f"{name}-extract"
    temporary.mkdir(exist_ok=True)
    with tarfile.open(archive) as source:
        source.extractall(temporary, filter="data")
    directory, = temporary.iterdir()
    if destination.exists():
        shutil.rmtree(destination)
    directory.rename(destination)
    temporary.rmdir()
    marker.write_text(expected)


if __name__ == "__main__":
    BUILD.mkdir(exist_ok=True)
    for dependency, (url, expected) in SOURCES.items():
        unpack(dependency, url, expected)
    platform = {"linux": "linux", "win32": "windows"}.get(sys.platform)
    if platform is None:
        raise SystemExit("This project currently builds on Linux and Windows x86_64.")
    scons = shutil.which("scons")
    if scons is None:
        raise SystemExit("SCons is required. Install it with python -m pip install scons.")
    subprocess.run([
        scons, f"platform={platform}", "arch=x86_64", "target=template_release", "api_version=4.8", "deprecated=no",
        f"build_profile={ROOT / 'native' / 'api-profile.json'}", *sys.argv[1:],
    ], cwd=ROOT / "native", check=True)
