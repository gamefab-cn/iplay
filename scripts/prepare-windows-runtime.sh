#!/usr/bin/env bash
set -euo pipefail

if [[ ${MSYSTEM:-} != UCRT64 ]]; then
    echo "Build the Windows runtime in the MSYS2 UCRT64 shell." >&2
    exit 1
fi

repo="$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")/.." && pwd)"
runtime="$repo/.build/windows-runtime"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
mkdir -p "$repo/.build" "$work/ffmpeg" "$work/mpv" "$work/nvcodec" "$work/runtime/licenses/source"
stage="$work/runtime"
sources="$stage/licenses/source"
jobs="${IPL_BUILD_JOBS:-4}"

fetch() {
    local name="$1" hash="$2" url="$3"
    curl --fail --location --retry 3 --output "$sources/$name" "$url"
    printf '%s  %s\n' "$hash" "$sources/$name" | sha256sum --check
}

fetch ffmpeg-7.1.4.tar.xz 71f4aac3573ed9060489cb62526a6c7dda815ae10993789611acd7be9fa9fbf4 \
    https://ffmpeg.org/releases/ffmpeg-7.1.4.tar.xz
fetch mpv-0.40.0.tar.gz 10a0f4654f62140a6dd4d380dcf0bbdbdcf6e697556863dc499c296182f081a3 \
    https://codeload.github.com/mpv-player/mpv/tar.gz/refs/tags/v0.40.0
fetch nv-codec-headers-12.2.72.0.tar.gz dbeaec433d93b850714760282f1d0992b1254fc3b5a6cb7d76fc1340a1e47563 \
    https://codeload.github.com/FFmpeg/nv-codec-headers/tar.gz/refs/tags/n12.2.72.0
tar -xJf "$sources/ffmpeg-7.1.4.tar.xz" -C "$work/ffmpeg" --strip-components=1
tar -xzf "$sources/mpv-0.40.0.tar.gz" -C "$work/mpv" --strip-components=1

tar -xzf "$sources/nv-codec-headers-12.2.72.0.tar.gz" -C "$work/nvcodec" --strip-components=1

prefix="$work/ffmpeg-install"
make -C "$work/nvcodec" install OS=Windows_NT PREFIX="$prefix"
pkgconfig="$(cygpath -m "$prefix/lib/pkgconfig")"
(
    cd "$work/ffmpeg"
    PKG_CONFIG_PATH="$pkgconfig" ./configure --prefix="$(cygpath -m "$prefix")" \
        --disable-autodetect --disable-doc --disable-debug \
        --disable-programs --enable-ffmpeg --enable-shared --disable-static \
        --enable-w32threads --disable-pthreads --enable-d3d11va --enable-dxva2 \
        --enable-ffnvcodec --enable-nvdec \
        --enable-network --enable-schannel \
        --disable-encoders --enable-encoder=mpeg4,pcm_s16le
    for codec in H264 HEVC AV1; do
        grep -Fxq "#define CONFIG_${codec}_NVDEC_HWACCEL 1" config_components.h || {
            echo "FFmpeg did not enable ${codec} NVDEC." >&2
            exit 1
        }
    done
    make -j "$jobs"
    make install
)
PKG_CONFIG_PATH="$pkgconfig" \
    meson setup "$work/mpv-build" "$work/mpv" --wrap-mode=nodownload --buildtype=release \
    -Dgpl=false -Dcplayer=false -Dlibmpv=true -Ddefault_library=shared \
    -Dauto_features=disabled -Dwin32-threads=enabled -Dd3d11=enabled \
    -Dcuda-hwaccel=enabled -Dcuda-interop=enabled \
    -Dd3d-hwaccel=enabled -Dd3d9-hwaccel=enabled \
    -Dgl-dxinterop=enabled -Dgl-dxinterop-d3d9=enabled -Dplain-gl=enabled \
    -Dshaderc=enabled -Dspirv-cross=enabled -Dgl=enabled -Dgl-win32=enabled -Dwasapi=enabled
meson compile -C "$work/mpv-build" --jobs "$jobs"
mpv="$(find "$work/mpv-build" -maxdepth 1 -type f -iname '*mpv*.dll' -print -quit)"
test -n "$mpv"
install -m 755 "$mpv" "$stage/mpv-2.dll"
install -m 755 "$prefix/bin/ffmpeg.exe" "$stage/ffmpeg.exe"
install -m 644 "$work/ffmpeg/COPYING.LGPLv2.1" "$stage/licenses/FFmpeg-LGPL-2.1.txt"
install -m 644 "$work/mpv/LICENSE.LGPL" "$stage/licenses/mpv-LGPL.txt"
install -m 644 "${BASH_SOURCE[0]}" "$sources/prepare-windows-runtime.sh"

# Follow PE imports recursively and place every non-system DLL next to libmpv.
declare -A checked packages
queue=("$stage/mpv-2.dll" "$stage/ffmpeg.exe")
: > "$stage/licenses/MSYS2-packages.txt"
for ((i = 0; i < ${#queue[@]}; i++)); do
    objdump -p "${queue[i]}" > "$work/imports.txt"
    while IFS= read -r dependency; do
        key="${dependency,,}"
        [[ ! ${checked[$key]+seen} ]] || continue
        checked[$key]=true
        if [[ -f "$prefix/bin/$dependency" ]]; then
            install -m 755 "$prefix/bin/$dependency" "$stage/"
        elif [[ -f "$MINGW_PREFIX/bin/$dependency" ]]; then
            file="$MINGW_PREFIX/bin/$dependency"
            install -m 755 "$file" "$stage/"
            package="$(pacman -Qoq "$file")"
            if [[ ! ${packages[$package]+seen} ]]; then
                packages[$package]=true
                printf '%s  https://packages.msys2.org/package/%s\n' "$(pacman -Q "$package")" "$package" >> "$stage/licenses/MSYS2-packages.txt"
                while IFS= read -r license; do
                    [[ ! -f "$license" ]] || cp "$license" "$stage/licenses/$package-$(basename "$license")"
                done < <(pacman -Qlq "$package" | grep '/share/licenses/' || true)
            fi
        else
            continue
        fi
        queue+=("$stage/$dependency")
    done < <(sed -n 's/^[[:space:]]*DLL Name: //p' "$work/imports.txt" | tr -d '\r')
done

rm -rf -- "$runtime"
mv -- "$stage" "$runtime"
