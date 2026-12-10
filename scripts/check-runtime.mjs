import { accessSync, constants, statSync } from "node:fs";
import { execFileSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const runtime = new URL("../src-tauri/resources/runtime/", import.meta.url);
const suffix = process.platform === "win32" ? ".exe" : "";
const items = [
  `ffmpeg${suffix}`, `whisper-cli${suffix}`, "ggml-tiny-q5_1.bin",
  "FFmpeg-LGPL-2.1.txt", "whisper.cpp-MIT.txt", "Whisper-model-MIT.txt",
  "ffmpeg-7.1.4.tar.xz", "whisper.cpp-1.8.4.tar.gz", "PRISM-BUILD.txt",
];
if (suffix) items.push("mpv-2.dll", "mpv-LGPL.txt", "mpv-0.40.0.tar.gz", "MPV-WINDOWS-DEPENDENCIES.txt");

try {
  for (const name of items) {
    const path = fileURLToPath(new URL(name, runtime));
    if (statSync(path).size < 1) throw new Error(`Empty runtime file: ${name}`);
    accessSync(path, constants.R_OK);
  }
  const isolated = { ...process.env, PATH: "" };
  for (const [tool, flag] of [[`ffmpeg${suffix}`, "-version"], [`whisper-cli${suffix}`, "--help"]]) {
    execFileSync(fileURLToPath(new URL(tool, runtime)), [flag], { env: isolated, stdio: "ignore" });
  }
} catch (error) {
  console.error("Offline runtime is incomplete. Run bash scripts/prepare-runtime.sh on this platform.");
  console.error(error.message);
  process.exitCode = 1;
}
