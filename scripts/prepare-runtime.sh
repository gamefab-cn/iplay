#!/usr/bin/env bash
set -euo pipefail

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
runtime="$repo/src-tauri/resources/runtime"
cache="${PRISM_RUNTIME_CACHE:-${XDG_CACHE_HOME:-$HOME/.cache}/prism-runtime}"
mkdir -p "$cache" "$runtime"

fetch() {
    local name="$1" hash="$2" url="$3" file
    file="$cache/$name"
    if [[ ! -f "$file" ]] || ! printf '%s  %s\n' "$hash" "$file" | sha256sum --check --status; then
        curl --fail --location --retry 3 --output "$file.partial" "$url"
        printf '%s  %s\n' "$hash" "$file.partial" | sha256sum --check --status
        mv -f -- "$file.partial" "$file"
    fi
}

fetch ffmpeg-7.1.4.tar.xz 71f4aac3573ed9060489cb62526a6c7dda815ae10993789611acd7be9fa9fbf4 \
    https://ffmpeg.org/releases/ffmpeg-7.1.4.tar.xz
fetch whisper.cpp-1.8.4.tar.gz b26f30e52c095ccb75da40b168437736605eb280de57381887bf9e2b65f31e66 \
    https://codeload.github.com/ggml-org/whisper.cpp/tar.gz/refs/tags/v1.8.4
fetch ggml-tiny-q5_1.bin 818710568da3ca15689e31a743197b520007872ff9576237bda97bd1b469c3d7 \
    https://huggingface.co/ggerganov/whisper.cpp/resolve/main/ggml-tiny-q5_1.bin

build="$(mktemp -d)"
trap 'rm -rf -- "$build"' EXIT
mkdir -p "$build/ffmpeg" "$build/whisper" "$build/bin"
tar -xJf "$cache/ffmpeg-7.1.4.tar.xz" -C "$build/ffmpeg" --strip-components=1
tar -xzf "$cache/whisper.cpp-1.8.4.tar.gz" -C "$build/whisper" --strip-components=1
suffix=""
ffmpeg_platform=(--enable-pthreads)
whisper_platform=(-G "Unix Makefiles")
case "$(uname -s)" in
    Linux) ;;
    MINGW*|MSYS*|UCRT*)
        [[ "${MSYSTEM:-}" == UCRT64 ]] || { echo "Use the MSYS2 UCRT64 shell." >&2; exit 1; }
        suffix=.exe
        fetch mpv-0.40.0.tar.gz 10a0f4654f62140a6dd4d380dcf0bbdbdcf6e697556863dc499c296182f081a3 \
            https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v0.40.0
        mkdir -p "$build/mpv"
        tar -xzf "$cache/mpv-0.40.0.tar.gz" -C "$build/mpv" --strip-components=1
        ffmpeg_platform=(--enable-w32threads --disable-pthreads --enable-shared --disable-static
            --enable-network --enable-schannel --enable-protocols
            --enable-d3d11va --enable-dxva2
            --enable-muxer=matroska,wav --enable-encoder=mpeg4,pcm_s16le
            "--prefix=$(cygpath -m "$build/ffmpeg-install")")
        whisper_platform=(-G Ninja -DCMAKE_EXE_LINKER_FLAGS=-static)
        ;;
    *) echo "Supported packaging hosts are Linux and Windows x64." >&2; exit 1 ;;
esac
[[ "$(uname -m)" == x86_64 ]] || { echo "Packaging requires an x86-64 host." >&2; exit 1; }
jobs="${PRISM_BUILD_JOBS:-4}"

(
    cd "$build/ffmpeg"
    ./configure \
        --disable-autodetect --disable-network --disable-doc --disable-debug \
        --disable-programs --enable-ffmpeg --disable-shared --enable-static \
        --disable-encoders --enable-encoder=pcm_s16le \
        --disable-muxers --enable-muxer=wav \
        --disable-protocols --enable-protocol=file,pipe \
        --disable-x86asm "${ffmpeg_platform[@]}"
    if [[ -n "$suffix" ]]; then
        make -j "$jobs"
        make install
        cp "$build/ffmpeg-install/bin/ffmpeg.exe" "$build/bin/"
    else
        make -j "$jobs" ffmpeg
        cp ffmpeg "$build/bin/"
    fi
)
cmake -S "$build/whisper" -B "$build/whisper-build" \
    -DCMAKE_BUILD_TYPE=Release -DBUILD_SHARED_LIBS=OFF -DWHISPER_BUILD_TESTS=OFF \
    -DGGML_NATIVE=OFF -DGGML_OPENMP=OFF -DGGML_AVX=OFF -DGGML_AVX2=OFF \
    -DGGML_FMA=OFF -DGGML_F16C=OFF "${whisper_platform[@]}"
cmake --build "$build/whisper-build" --target whisper-cli --parallel "$jobs"
cp "$build/whisper-build/bin/whisper-cli$suffix" "$build/bin/"
strip "$build/bin/ffmpeg$suffix" "$build/bin/whisper-cli$suffix"

# Test the isolated tools before staging any runtime files.
if [[ -z "$suffix" ]]; then "$build/bin/ffmpeg" -version; fi
"$build/bin/whisper-cli$suffix" -m "$cache/ggml-tiny-q5_1.bin" \
    -f "$build/whisper/samples/jfk.wav" -l en -oj -of "$build/smoke"
grep -qi 'fellow americans' "$build/smoke.json"

install -m 755 "$build/bin/ffmpeg$suffix" "$build/bin/whisper-cli$suffix" "$runtime/"
install -m 644 "$cache/ggml-tiny-q5_1.bin" "$cache/ffmpeg-7.1.4.tar.xz" "$cache/whisper.cpp-1.8.4.tar.gz" "$runtime/"
install -m 644 "$build/ffmpeg/COPYING.LGPLv2.1" "$runtime/FFmpeg-LGPL-2.1.txt"
install -m 644 "$build/whisper/LICENSE" "$runtime/whisper.cpp-MIT.txt"
install -m 644 "$repo/scripts/Whisper-model-MIT.txt" "$runtime/Whisper-model-MIT.txt"
install -m 644 "$repo/scripts/prepare-runtime.sh" "$runtime/prepare-runtime.sh"
if [[ -n "$suffix" ]]; then
    bash "$repo/scripts/prepare-windows-mpv.sh" "$build/mpv" "$build/ffmpeg-install" "$build/mpv-build" "$runtime"
    install -m 644 "$cache/mpv-0.40.0.tar.gz" "$repo/scripts/prepare-windows-mpv.sh" "$runtime/"
fi
"$runtime/ffmpeg$suffix" -buildconf > "$runtime/PRISM-BUILD.txt" 2>&1
