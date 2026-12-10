#!/usr/bin/env bash
set -euo pipefail

source_dir="$1"
ffmpeg_prefix="$2"
build="$3"
runtime="$4"

# Prefer the FFmpeg built with this installer over any MSYS2 FFmpeg package.
PKG_CONFIG_PATH="$(cygpath -m "$ffmpeg_prefix/lib/pkgconfig")" \
    meson setup "$build" "$source_dir" --wrap-mode=nodownload --buildtype=release \
    -Dgpl=false -Dcplayer=false -Dlibmpv=true -Ddefault_library=shared \
    -Dauto_features=disabled -Dwin32-threads=enabled -Dd3d11=enabled -Dshaderc=enabled -Dspirv-cross=enabled \
    -Dgl=enabled -Dgl-win32=enabled -Dwasapi=enabled
meson compile -C "$build" --jobs "${PRISM_BUILD_JOBS:-4}"
mpv="$(find "$build" -maxdepth 1 -type f -iname '*mpv*.dll' -print -quit)"
test -n "$mpv"
install -m 755 "$mpv" "$runtime/mpv-2.dll"
install -m 644 "$source_dir/LICENSE.LGPL" "$runtime/mpv-LGPL.txt"

# Copy the actual dependency tree, including transitive imports. Keep the DLLs
# side by side so LoadLibraryEx can resolve them without a global PATH entry.
suite="$MINGW_PREFIX/bin"
manifest="$runtime/MPV-WINDOWS-DEPENDENCIES.txt"
: > "$manifest"
declare -A checked packages
queue=("$runtime/mpv-2.dll" "$runtime/ffmpeg.exe")
for ((i = 0; i < ${#queue[@]}; i++)); do
    binary="${queue[i]}"
    objdump -p "$binary" > "$build/pe-imports.txt"
    while IFS= read -r dependency; do
        key="${dependency,,}"
        [[ ! ${checked[$key]+seen} ]] || continue
        checked[$key]=true
        if [[ -f "$runtime/$dependency" ]]; then
            queue+=("$runtime/$dependency")
            continue
        fi
        if [[ -f "$ffmpeg_prefix/bin/$dependency" ]]; then
            install -m 755 "$ffmpeg_prefix/bin/$dependency" "$runtime/"
            queue+=("$runtime/$dependency")
            continue
        fi
        if [[ -f "$suite/$dependency" ]]; then
            install -m 755 "$suite/$dependency" "$runtime/"
            queue+=("$runtime/$dependency")
            package="$(pacman -Qoq "$suite/$dependency")"
            [[ ! ${packages[$package]+seen} ]] || continue
            packages[$package]=true
            printf '%s  https://packages.msys2.org/package/%s\n' "$(pacman -Q "$package")" "$package" >> "$manifest"
            while IFS= read -r license; do
                [[ -f "$license" ]] || continue
                cp "$license" "$runtime/$package-$(basename "$license").txt"
            done < <(pacman -Qlq "$package" | grep '/share/licenses/' || true)
        fi
    done < <(sed -n 's/^[[:space:]]*DLL Name: //p' "$build/pe-imports.txt" | tr -d '\r')
done
