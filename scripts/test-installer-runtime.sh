#!/usr/bin/env bash
set -euo pipefail

[[ $# == 1 ]] || { echo "Usage: $0 <installer.deb|installer.exe>" >&2; exit 1; }
installer="$1"
temp="$(mktemp -d)"
trap 'rm -rf -- "$temp"' EXIT
suffix=""
case "$installer" in
    *.deb) dpkg-deb -x "$installer" "$temp/package" ;;
    *.exe)
        7z x -y "-o$(cygpath -w "$temp/package")" "$(cygpath -w "$installer")" >/dev/null
        suffix=.exe
        ;;
    *) echo "Unsupported installer: $installer" >&2; exit 1 ;;
esac

ffmpeg="$(find "$temp/package" -type f -path "*/resources/runtime/ffmpeg$suffix" -print -quit)"
[[ -n "$ffmpeg" ]] || { echo "FFmpeg is missing from the installer resources." >&2; exit 1; }
runtime="$(dirname "$ffmpeg")"
test -s "$runtime/FFmpeg-LGPL-2.1.txt"
test -s "$runtime/whisper.cpp-MIT.txt"
test -s "$runtime/Whisper-model-MIT.txt"
test -s "$runtime/ffmpeg-7.1.4.tar.xz"
tar -xOf "$runtime/whisper.cpp-1.8.4.tar.gz" whisper.cpp-1.8.4/samples/jfk.wav > "$temp/sample.wav"

# Resolve both binaries explicitly and simulate a user with no multimedia tools on PATH.
PATH= "$ffmpeg" -nostdin -v error -i "$temp/sample.wav" -map 0:0 \
    -t 8 -ac 1 -ar 16000 -c:a pcm_s16le "$temp/decoded.wav"
PATH= "$runtime/whisper-cli$suffix" -m "$runtime/ggml-tiny-q5_1.bin" \
    -f "$temp/decoded.wav" -l en -oj -of "$temp/transcript"
grep -qi 'fellow americans' "$temp/transcript.json"
echo "Installer contains a working offline subtitle runtime."

if [[ -n "$suffix" ]]; then
    test -s "$runtime/mpv-2.dll"
    test -s "$runtime/mpv-LGPL.txt"
    test -s "$runtime/mpv-0.40.0.tar.gz"
    PATH= "$ffmpeg" -nostdin -v error -f lavfi -i testsrc2=size=160x90:rate=15 \
        -i "$temp/sample.wav" -map 0:v -map 1:a -map 1:a -t 11 \
        -c:v mpeg4 -c:a pcm_s16le "$temp/playback.mkv"
    PRISM_TEST_LIBMPV="$(cygpath -w "$runtime/mpv-2.dll")" \
        PRISM_TEST_MEDIA="$(cygpath -w "$temp/playback.mkv")" \
        cargo test -p prism-media --locked --test integration native_playback_with_whisper -- --ignored
    echo "The installed libmpv loads and plays a dual-audio-track fixture."
fi
