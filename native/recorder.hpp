#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/array.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>
#include <mmreg.h>
#include <audioclient.h>
#include <dwmapi.h>
#include <mmdeviceapi.h>
#include "wgc_capture.hpp"
#include "overlay_ui.hpp"

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace iplay_rec {

using namespace godot;

static constexpr GUID kSubtypeIeeeFloat = {
    0x00000003, 0x0000, 0x0010, {0x80, 0x00, 0x00, 0xaa, 0x00, 0x38, 0x9b, 0x71}
};

inline std::wstring utf8_to_wide(const String &text) {
    const CharString utf8 = text.utf8();
    const char *raw = utf8.get_data();
    const int len = utf8.length();
    if (!raw || len <= 0) {
        return {};
    }
    const int wide_len = MultiByteToWideChar(CP_UTF8, 0, raw, len, nullptr, 0);
    if (wide_len <= 0) {
        return {};
    }
    std::wstring out(static_cast<size_t>(wide_len), L'\0');
    MultiByteToWideChar(CP_UTF8, 0, raw, len, out.data(), wide_len);
    return out;
}

inline String wide_to_godot(const std::wstring &text) {
    if (text.empty()) {
        return {};
    }
    const int utf8_len = WideCharToMultiByte(
            CP_UTF8, 0, text.data(), static_cast<int>(text.size()), nullptr, 0, nullptr, nullptr);
    if (utf8_len <= 0) {
        return {};
    }
    std::string out(static_cast<size_t>(utf8_len), '\0');
    WideCharToMultiByte(
            CP_UTF8, 0, text.data(), static_cast<int>(text.size()), out.data(), utf8_len, nullptr, nullptr);
    return String::utf8(out.c_str(), utf8_len);
}

inline std::wstring quote_arg(const std::wstring &arg) {
    if (!arg.empty() && arg.find_first_of(L" \t\n\v\"") == std::wstring::npos) {
        return arg;
    }
    std::wstring out;
    out.push_back(L'"');
    size_t backslashes = 0;
    for (wchar_t ch : arg) {
        if (ch == L'\\') {
            ++backslashes;
        } else if (ch == L'"') {
            out.append(backslashes * 2 + 1, L'\\');
            out.push_back(L'"');
            backslashes = 0;
        } else {
            if (backslashes > 0) {
                out.append(backslashes, L'\\');
                backslashes = 0;
            }
            out.push_back(ch);
        }
    }
    if (backslashes > 0) {
        out.append(backslashes * 2, L'\\');
    }
    out.push_back(L'"');
    return out;
}

inline std::wstring build_cmdline(const std::wstring &exe, const PackedStringArray &args) {
    std::wstring cmd = quote_arg(exe);
    for (int64_t i = 0; i < args.size(); ++i) {
        cmd.push_back(L' ');
        cmd.append(quote_arg(utf8_to_wide(args[i])));
    }
    return cmd;
}

inline int16_t float_to_s16(float v) {
    const float clamped = std::clamp(v, -1.0f, 1.0f);
    const int32_t scaled = static_cast<int32_t>(std::lround(clamped * 32767.0f));
    return static_cast<int16_t>(std::clamp<int32_t>(scaled, -32768, 32767));
}

// Single-stream WASAPI capture worker using the endpoint's native GetMixFormat()
// (required for reliable Windows loopback capture) and converting to 48kHz stereo S16LE.
class WasapiCaptureStream {
public:
    static constexpr uint32_t kSampleRate = 48000;
    static constexpr uint16_t kChannels = 2;
    static constexpr size_t kMaxRingSamples = kSampleRate * kChannels * 2; // 2s cap

    bool start(bool loopback) {
        stop();
        is_loopback = loopback;
        running.store(true);
        ready_ok.store(false);
        init_done.store(false);
        worker = std::thread(&WasapiCaptureStream::thread_main, this);
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(1500);
        while (!init_done.load() && std::chrono::steady_clock::now() < deadline) {
            Sleep(5);
        }
        if (!ready_ok.load()) {
            stop();
            return false;
        }
        return true;
    }

    void stop() {
        running.store(false);
        if (worker.joinable()) {
            worker.join();
        }
        std::lock_guard<std::mutex> lock(buf_mutex);
        ring.clear();
    }

    void clear_buffer() {
        std::lock_guard<std::mutex> lock(buf_mutex);
        ring.clear();
    }

    // Pop up to `sample_count` int16 samples (interleaved stereo). Missing samples are zero-filled.
    void pop_samples(int16_t *dst, size_t sample_count) {
        std::lock_guard<std::mutex> lock(buf_mutex);
        const size_t avail = std::min(sample_count, ring.size());
        if (avail > 0) {
            std::memcpy(dst, ring.data(), avail * sizeof(int16_t));
            ring.erase(ring.begin(), ring.begin() + static_cast<ptrdiff_t>(avail));
        }
        if (avail < sample_count) {
            std::memset(dst + avail, 0, (sample_count - avail) * sizeof(int16_t));
        }
    }

private:
    bool is_loopback = true;
    std::atomic<bool> running{false};
    std::atomic<bool> init_done{false};
    std::atomic<bool> ready_ok{false};
    std::thread worker;
    std::mutex buf_mutex;
    std::vector<int16_t> ring;

    void push_samples(const int16_t *src, size_t sample_count) {
        std::lock_guard<std::mutex> lock(buf_mutex);
        if (ring.size() + sample_count > kMaxRingSamples) {
            const size_t drop = (ring.size() + sample_count) - kMaxRingSamples;
            if (drop >= ring.size()) {
                ring.clear();
            } else {
                ring.erase(ring.begin(), ring.begin() + static_cast<ptrdiff_t>(drop));
            }
        }
        ring.insert(ring.end(), src, src + sample_count);
    }

    static bool is_ieee_float_format(const WAVEFORMATEX *wfx) {
        if (!wfx) {
            return false;
        }
        if (wfx->wFormatTag == WAVE_FORMAT_IEEE_FLOAT) {
            return true;
        }
        if (wfx->wFormatTag == WAVE_FORMAT_EXTENSIBLE && wfx->cbSize >= 22) {
            const auto *ext = reinterpret_cast<const WAVEFORMATEXTENSIBLE *>(wfx);
            return std::memcmp(&ext->SubFormat, &kSubtypeIeeeFloat, sizeof(GUID)) == 0;
        }
        return false;
    }

    static float read_sample_float(const BYTE *frame_ptr, int ch_idx, bool is_float, int bits) {
        if (is_float && bits == 32) {
            float val = 0.0f;
            std::memcpy(&val, frame_ptr + static_cast<size_t>(ch_idx) * 4, sizeof(float));
            return val;
        }
        if (bits == 16) {
            int16_t val = 0;
            std::memcpy(&val, frame_ptr + static_cast<size_t>(ch_idx) * 2, sizeof(int16_t));
            return static_cast<float>(val) / 32768.0f;
        }
        if (bits == 24) {
            const BYTE *p = frame_ptr + static_cast<size_t>(ch_idx) * 3;
            int32_t val = static_cast<int32_t>(p[0]) | (static_cast<int32_t>(p[1]) << 8) |
                    (static_cast<int32_t>(static_cast<int8_t>(p[2])) << 16);
            return static_cast<float>(val) / 8388608.0f;
        }
        if (bits == 32) {
            int32_t val = 0;
            std::memcpy(&val, frame_ptr + static_cast<size_t>(ch_idx) * 4, sizeof(int32_t));
            return static_cast<float>(val) / 2147483648.0f;
        }
        return 0.0f;
    }

    void convert_and_push(const BYTE *data, UINT32 num_frames, bool silent,
            uint32_t src_rate, int src_ch, int bits, bool is_float, int block_align,
            std::vector<float> &stereo_in, std::vector<int16_t> &out_pcm) {
        if (num_frames == 0 || src_rate == 0 || src_ch <= 0 || block_align <= 0) {
            return;
        }
        if (silent || data == nullptr) {
            const size_t out_frames = (src_rate == kSampleRate)
                    ? static_cast<size_t>(num_frames)
                    : std::max<size_t>(1, static_cast<size_t>(
                              (static_cast<uint64_t>(num_frames) * kSampleRate + src_rate / 2) / src_rate));
            out_pcm.assign(out_frames * kChannels, 0);
            push_samples(out_pcm.data(), out_pcm.size());
            return;
        }

        stereo_in.resize(static_cast<size_t>(num_frames) * 2);
        for (UINT32 i = 0; i < num_frames; ++i) {
            const BYTE *fp = data + static_cast<size_t>(i) * static_cast<size_t>(block_align);
            float l = read_sample_float(fp, 0, is_float, bits);
            float r = (src_ch >= 2) ? read_sample_float(fp, 1, is_float, bits) : l;
            if (src_ch >= 3) {
                const float center = read_sample_float(fp, 2, is_float, bits) * 0.5f;
                l = std::clamp(l + center, -1.0f, 1.0f);
                r = std::clamp(r + center, -1.0f, 1.0f);
            }
            stereo_in[static_cast<size_t>(i) * 2 + 0] = l;
            stereo_in[static_cast<size_t>(i) * 2 + 1] = r;
        }

        if (src_rate == kSampleRate) {
            out_pcm.resize(static_cast<size_t>(num_frames) * 2);
            for (size_t i = 0; i < stereo_in.size(); ++i) {
                out_pcm[i] = float_to_s16(stereo_in[i]);
            }
        } else {
            const size_t out_frames = std::max<size_t>(1, static_cast<size_t>(
                    (static_cast<uint64_t>(num_frames) * kSampleRate + src_rate / 2) / src_rate));
            out_pcm.resize(out_frames * 2);
            const double ratio = static_cast<double>(src_rate) / static_cast<double>(kSampleRate);
            for (size_t i = 0; i < out_frames; ++i) {
                const double pos = static_cast<double>(i) * ratio;
                const size_t idx0 = std::min<size_t>(static_cast<size_t>(pos), num_frames - 1);
                const size_t idx1 = std::min<size_t>(idx0 + 1, num_frames - 1);
                const float frac = static_cast<float>(pos - static_cast<double>(idx0));
                const float l = stereo_in[idx0 * 2 + 0] * (1.0f - frac) + stereo_in[idx1 * 2 + 0] * frac;
                const float r = stereo_in[idx0 * 2 + 1] * (1.0f - frac) + stereo_in[idx1 * 2 + 1] * frac;
                out_pcm[i * 2 + 0] = float_to_s16(l);
                out_pcm[i * 2 + 1] = float_to_s16(r);
            }
        }
        push_samples(out_pcm.data(), out_pcm.size());
    }

    void thread_main() {
        const HRESULT co_hr = CoInitializeEx(nullptr, COINIT_MULTITHREADED);
        const bool co_init = SUCCEEDED(co_hr);

        IMMDeviceEnumerator *enumerator = nullptr;
        IMMDevice *device = nullptr;
        IAudioClient *client = nullptr;
        IAudioCaptureClient *capture = nullptr;
        WAVEFORMATEX *mix_fmt = nullptr;

        HRESULT hr = CoCreateInstance(
                __uuidof(MMDeviceEnumerator), nullptr, CLSCTX_ALL,
                __uuidof(IMMDeviceEnumerator), reinterpret_cast<void **>(&enumerator));
        if (SUCCEEDED(hr) && enumerator) {
            hr = enumerator->GetDefaultAudioEndpoint(
                    is_loopback ? eRender : eCapture, eConsole, &device);
        }
        if (SUCCEEDED(hr) && device) {
            hr = device->Activate(__uuidof(IAudioClient), CLSCTX_ALL, nullptr,
                    reinterpret_cast<void **>(&client));
        }
        if (SUCCEEDED(hr) && client) {
            hr = client->GetMixFormat(&mix_fmt);
        }
        if (SUCCEEDED(hr) && client && mix_fmt) {
            const DWORD flags = is_loopback ? AUDCLNT_STREAMFLAGS_LOOPBACK : 0;
            const REFERENCE_TIME buffer_duration = 500000; // 50ms
            hr = client->Initialize(AUDCLNT_SHAREMODE_SHARED, flags, buffer_duration, 0, mix_fmt, nullptr);
        }
        if (SUCCEEDED(hr) && client) {
            hr = client->GetService(__uuidof(IAudioCaptureClient), reinterpret_cast<void **>(&capture));
        }
        if (SUCCEEDED(hr) && client) {
            hr = client->Start();
        }

        const bool ok = SUCCEEDED(hr) && capture != nullptr && mix_fmt != nullptr;
        ready_ok.store(ok);
        init_done.store(true);

        if (ok) {
            const uint32_t src_rate = mix_fmt->nSamplesPerSec;
            const int src_ch = static_cast<int>(mix_fmt->nChannels);
            const int bits = static_cast<int>(mix_fmt->wBitsPerSample);
            const int block_align = static_cast<int>(mix_fmt->nBlockAlign);
            const bool is_float = is_ieee_float_format(mix_fmt);

            std::vector<float> stereo_in;
            std::vector<int16_t> out_pcm;
            while (running.load()) {
                UINT32 packet_frames = 0;
                if (FAILED(capture->GetNextPacketSize(&packet_frames))) {
                    break;
                }
                if (packet_frames == 0) {
                    Sleep(5);
                    continue;
                }
                while (packet_frames > 0 && running.load()) {
                    BYTE *data = nullptr;
                    UINT32 num_frames = 0;
                    DWORD flags = 0;
                    if (FAILED(capture->GetBuffer(&data, &num_frames, &flags, nullptr, nullptr))) {
                        break;
                    }
                    const bool silent = (flags & AUDCLNT_BUFFERFLAGS_SILENT) != 0;
                    convert_and_push(data, num_frames, silent, src_rate, src_ch, bits, is_float, block_align,
                            stereo_in, out_pcm);
                    capture->ReleaseBuffer(num_frames);
                    if (FAILED(capture->GetNextPacketSize(&packet_frames))) {
                        packet_frames = 0;
                    }
                }
            }
            client->Stop();
        }

        if (mix_fmt) {
            CoTaskMemFree(mix_fmt);
        }
        if (capture) capture->Release();
        if (client) client->Release();
        if (device) device->Release();
        if (enumerator) enumerator->Release();
        if (co_init) {
            CoUninitialize();
        }
    }
};

// Mixes system loopback + microphone PCM at steady 10ms intervals into a Windows Named Pipe.
class AudioPipeMixer {
public:
    bool start(bool enable_sys, bool enable_mic, std::wstring &out_pipe_name) {
        stop();
        if (!enable_sys && !enable_mic) {
            return false;
        }
        static std::atomic<uint32_t> pipe_seq{1};
        const uint32_t seq = pipe_seq.fetch_add(1);
        pipe_name = L"\\\\.\\pipe\\iplay_rec_audio_" + std::to_wstring(GetCurrentProcessId()) + L"_" + std::to_wstring(seq);
        pipe_handle = CreateNamedPipeW(
                pipe_name.c_str(),
                PIPE_ACCESS_OUTBOUND,
                PIPE_TYPE_BYTE | PIPE_WAIT,
                1,
                131072,
                0,
                0,
                nullptr);
        if (pipe_handle == INVALID_HANDLE_VALUE) {
            pipe_handle = nullptr;
            return false;
        }

        sys_active = enable_sys ? sys_stream.start(true) : false;
        mic_active = enable_mic ? mic_stream.start(false) : false;
        if (!sys_active && !mic_active) {
            CloseHandle(pipe_handle);
            pipe_handle = nullptr;
            return false;
        }

        running.store(true);
        paused.store(false);
        pipe_connected.store(false);
        worker_exited.store(false);
        mic_muted.store(false);
        audio_level.store(0.0f);
        out_pipe_name = pipe_name;
        mixer_thread = std::thread(&AudioPipeMixer::mix_loop, this);
        return true;
    }

    void set_paused(bool value) {
        paused.store(value);
    }

    void stop() {
        running.store(false);
        paused.store(false);
        if (pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            if (!pipe_connected.load()) {
                HANDLE dummy = CreateFileW(pipe_name.c_str(), GENERIC_READ, 0, nullptr, OPEN_EXISTING, 0, nullptr);
                if (dummy != INVALID_HANDLE_VALUE) {
                    CloseHandle(dummy);
                }
            }
        }
        const auto wait_deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(400);
        while (!worker_exited.load() && std::chrono::steady_clock::now() < wait_deadline) {
            Sleep(5);
        }
        if (!worker_exited.load() && pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            CancelIoEx(pipe_handle, nullptr);
        }
        if (mixer_thread.joinable()) {
            mixer_thread.join();
        }
        sys_stream.stop();
        mic_stream.stop();
        sys_active = false;
        mic_active = false;
        if (pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            // Close without DisconnectNamedPipe so FFmpeg drains buffered PCM then receives clean EOF.
            CloseHandle(pipe_handle);
        }
        pipe_handle = nullptr;
        pipe_connected.store(false);
        worker_exited.store(true);
        audio_level.store(0.0f);
    }

    void set_mic_muted(bool muted) {
        mic_muted.store(muted);
    }

    float get_level() const {
        return audio_level.load();
    }

    ~AudioPipeMixer() { stop(); }

private:
    std::wstring pipe_name;
    HANDLE pipe_handle = nullptr;
    WasapiCaptureStream sys_stream;
    WasapiCaptureStream mic_stream;
    bool sys_active = false;
    bool mic_active = false;
    std::atomic<bool> running{false};
    std::atomic<bool> paused{false};
    std::atomic<bool> pipe_connected{false};
    std::atomic<bool> worker_exited{true};
    std::atomic<bool> mic_muted{false};
    std::atomic<float> audio_level{0.0f};
    std::thread mixer_thread;

    void mix_loop() {
        const BOOL connected = ConnectNamedPipe(pipe_handle, nullptr)
                ? TRUE
                : (GetLastError() == ERROR_PIPE_CONNECTED ? TRUE : FALSE);
        if (!connected || !running.load()) {
            worker_exited.store(true);
            return;
        }
        pipe_connected.store(true);

        constexpr size_t kChunkFrames = 480; // 10ms @ 48kHz
        constexpr size_t kChunkSamples = kChunkFrames * WasapiCaptureStream::kChannels;
        std::vector<int16_t> sys_buf(kChunkSamples, 0);
        std::vector<int16_t> mic_buf(kChunkSamples, 0);
        std::vector<int16_t> out_buf(kChunkSamples, 0);

        auto next_tick = std::chrono::steady_clock::now();
        while (running.load()) {
            if (paused.load()) {
                sys_stream.clear_buffer();
                mic_stream.clear_buffer();
                audio_level.store(0.0f);
                Sleep(15);
                next_tick = std::chrono::steady_clock::now();
                continue;
            }
            next_tick += std::chrono::milliseconds(10);
            if (sys_active) {
                sys_stream.pop_samples(sys_buf.data(), kChunkSamples);
            } else {
                std::fill(sys_buf.begin(), sys_buf.end(), 0);
            }
            if (mic_active) {
                mic_stream.pop_samples(mic_buf.data(), kChunkSamples);
                if (mic_muted.load()) {
                    std::fill(mic_buf.begin(), mic_buf.end(), 0);
                }
            } else {
                std::fill(mic_buf.begin(), mic_buf.end(), 0);
            }

            double sum_sq = 0.0;
            for (size_t i = 0; i < kChunkSamples; ++i) {
                int32_t mixed = static_cast<int32_t>(sys_buf[i]) + static_cast<int32_t>(mic_buf[i]);
                if (mixed > 32767) {
                    mixed = 32767;
                } else if (mixed < -32768) {
                    mixed = -32768;
                }
                out_buf[i] = static_cast<int16_t>(mixed);
                const double norm = static_cast<double>(mixed) / 32768.0;
                sum_sq += norm * norm;
            }
            const float rms = static_cast<float>(std::sqrt(sum_sq / static_cast<double>(kChunkSamples)));
            audio_level.store(std::min(1.0f, rms * 3.5f));

            DWORD written = 0;
            const DWORD bytes_to_write = static_cast<DWORD>(kChunkSamples * sizeof(int16_t));
            if (!WriteFile(pipe_handle, out_buf.data(), bytes_to_write, &written, nullptr) ||
                    written != bytes_to_write) {
                break;
            }
            const auto now = std::chrono::steady_clock::now();
            if (next_tick > now) {
                std::this_thread::sleep_until(next_tick);
            } else if (now - next_tick > std::chrono::milliseconds(100)) {
                next_tick = now;
            }
        }
        worker_exited.store(true);
    }
};

struct WindowEnumContext {
    DWORD self_pid = 0;
    Array results;
};

inline BOOL CALLBACK enum_windows_proc(HWND hwnd, LPARAM lparam) {
    auto *ctx = reinterpret_cast<WindowEnumContext *>(lparam);
    if (!ctx || !IsWindowVisible(hwnd) || IsIconic(hwnd)) {
        return TRUE;
    }
    DWORD pid = 0;
    GetWindowThreadProcessId(hwnd, &pid);
    if (pid == 0 || pid == ctx->self_pid) {
        return TRUE;
    }
    if (GetWindow(hwnd, GW_OWNER) != nullptr) {
        return TRUE;
    }
    const LONG_PTR ex_style = GetWindowLongPtrW(hwnd, GWL_EXSTYLE);
    if ((ex_style & WS_EX_TOOLWINDOW) != 0) {
        return TRUE;
    }
    BOOL cloaked = FALSE;
    if (SUCCEEDED(DwmGetWindowAttribute(hwnd, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked) {
        return TRUE;
    }
    const int title_len = GetWindowTextLengthW(hwnd);
    if (title_len <= 0) {
        return TRUE;
    }
    std::wstring title_w(static_cast<size_t>(title_len + 1), L'\0');
    const int copied = GetWindowTextW(hwnd, title_w.data(), title_len + 1);
    if (copied <= 0) {
        return TRUE;
    }
    title_w.resize(static_cast<size_t>(copied));

    RECT rc{};
    if (FAILED(DwmGetWindowAttribute(hwnd, DWMWA_EXTENDED_FRAME_BOUNDS, &rc, sizeof(rc)))) {
        if (!GetWindowRect(hwnd, &rc)) {
            return TRUE;
        }
    }
    const int w = rc.right - rc.left;
    const int h = rc.bottom - rc.top;
    if (w < 64 || h < 64) {
        return TRUE;
    }

    std::wstring proc_name;
    HANDLE hproc = OpenProcess(PROCESS_QUERY_LIMITED_INFORMATION, FALSE, pid);
    if (hproc) {
        wchar_t path_buf[MAX_PATH * 2]{};
        DWORD sz = static_cast<DWORD>(sizeof(path_buf) / sizeof(wchar_t));
        if (QueryFullProcessImageNameW(hproc, 0, path_buf, &sz) && sz > 0) {
            std::wstring full(path_buf, sz);
            const size_t slash = full.find_last_of(L"\\/");
            proc_name = (slash == std::wstring::npos) ? full : full.substr(slash + 1);
        }
        CloseHandle(hproc);
    }

    Dictionary item;
    item["hwnd"] = static_cast<int64_t>(reinterpret_cast<uintptr_t>(hwnd));
    item["title"] = wide_to_godot(title_w);
    item["process"] = wide_to_godot(proc_name);
    item["width"] = w;
    item["height"] = h;
    ctx->results.append(item);
    return TRUE;
}

struct MonitorEnumContext {
    Array results;
    int next_index = 0;
};

inline BOOL CALLBACK enum_monitors_proc(HMONITOR hmon, HDC, LPRECT, LPARAM lparam) {
    auto *ctx = reinterpret_cast<MonitorEnumContext *>(lparam);
    if (!ctx) {
        return TRUE;
    }
    MONITORINFOEXW mi{};
    mi.cbSize = sizeof(mi);
    if (!GetMonitorInfoW(hmon, &mi)) {
        return TRUE;
    }
    const int x = mi.rcMonitor.left;
    const int y = mi.rcMonitor.top;
    const int w = mi.rcMonitor.right - mi.rcMonitor.left;
    const int h = mi.rcMonitor.bottom - mi.rcMonitor.top;
    if (w <= 0 || h <= 0) {
        return TRUE;
    }
    const bool primary = (mi.dwFlags & MONITORINFOF_PRIMARY) != 0;
    const int idx = ctx->next_index++;
    Dictionary item;
    item["index"] = idx;
    item["hmonitor"] = static_cast<int64_t>(reinterpret_cast<uintptr_t>(hmon));
    item["name"] = String::utf8("显示器 ") + String::num_int64(idx + 1) + (primary ? String::utf8("（主屏）") : String());
    item["device"] = wide_to_godot(std::wstring(mi.szDevice));
    item["x"] = x;
    item["y"] = y;
    item["width"] = w;
    item["height"] = h;
    item["primary"] = primary;
    ctx->results.append(item);
    return TRUE;
}

inline Array enumerate_dxgi_monitors() {
    Array results;
    HMODULE dxgi_dll = LoadLibraryW(L"dxgi.dll");
    if (dxgi_dll) {
        using CreateDXGIFactory1Fn = HRESULT(WINAPI *)(REFIID, void **);
        auto create_factory = reinterpret_cast<CreateDXGIFactory1Fn>(
                GetProcAddress(dxgi_dll, "CreateDXGIFactory1"));
        IDXGIFactory1 *factory = nullptr;
        if (create_factory && SUCCEEDED(create_factory(__uuidof(IDXGIFactory1),
                    reinterpret_cast<void **>(&factory))) && factory) {
            IDXGIAdapter1 *adapter = nullptr;
            for (UINT a = 0; factory->EnumAdapters1(a, &adapter) != DXGI_ERROR_NOT_FOUND; ++a) {
                if (!adapter) {
                    continue;
                }
                UINT out_idx = 0;
                IDXGIOutput *output = nullptr;
                while (adapter->EnumOutputs(out_idx, &output) != DXGI_ERROR_NOT_FOUND) {
                    if (output) {
                        DXGI_OUTPUT_DESC desc{};
                        if (SUCCEEDED(output->GetDesc(&desc)) && desc.AttachedToDesktop) {
                            const int x = desc.DesktopCoordinates.left;
                            const int y = desc.DesktopCoordinates.top;
                            const int w = desc.DesktopCoordinates.right - desc.DesktopCoordinates.left;
                            const int h = desc.DesktopCoordinates.bottom - desc.DesktopCoordinates.top;
                            if (w > 0 && h > 0) {
                                bool primary = false;
                                MONITORINFO mi{};
                                mi.cbSize = sizeof(mi);
                                if (desc.Monitor && GetMonitorInfoW(desc.Monitor, &mi)) {
                                    primary = (mi.dwFlags & MONITORINFOF_PRIMARY) != 0;
                                }
                                const int disp_num = static_cast<int>(results.size()) + 1;
                                Dictionary item;
                                item["index"] = static_cast<int>(out_idx);
                                item["hmonitor"] = static_cast<int64_t>(reinterpret_cast<uintptr_t>(desc.Monitor));
                                item["name"] = String::utf8("显示器 ") + String::num_int64(disp_num) +
                                        (primary ? String::utf8("（主屏）") : String());
                                item["device"] = wide_to_godot(std::wstring(desc.DeviceName));
                                item["x"] = x;
                                item["y"] = y;
                                item["width"] = w;
                                item["height"] = h;
                                item["primary"] = primary;
                                results.append(item);
                            }
                        }
                        output->Release();
                    }
                    ++out_idx;
                }
                adapter->Release();
                if (!results.is_empty()) {
                    break;
                }
            }
            factory->Release();
        }
        FreeLibrary(dxgi_dll);
    }
    if (results.is_empty()) {
        MonitorEnumContext ctx;
        EnumDisplayMonitors(nullptr, nullptr, &enum_monitors_proc, reinterpret_cast<LPARAM>(&ctx));
        return ctx.results;
    }
    return results;
}

} // namespace iplay_rec

class IplayRecorder : public RefCounted {
    GDCLASS(IplayRecorder, RefCounted)

    HANDLE proc_handle = nullptr;
    HANDLE job_handle = nullptr;
    HANDLE stderr_read = nullptr;
    std::thread stderr_thread;
    std::mutex stderr_mutex;
    std::string last_stderr;

    iplay_rec::AudioPipeMixer audio_mixer;
    iplay_wgc::VideoPipeCapture video_capture;
    iplay_overlay::NativeRegionSelector region_selector;
    iplay_overlay::NativeRecordingPill recording_pill;
    iplay_overlay::NativeRegionBorder region_border;

    bool hotkey_was_down = false;
    bool active_session = false;
    std::string capture_backend;
    std::string last_error;

    void ensure_job() {
        if (job_handle) {
            return;
        }
        job_handle = CreateJobObjectW(nullptr, nullptr);
        if (!job_handle) {
            return;
        }
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        SetInformationJobObject(job_handle, JobObjectExtendedLimitInformation, &info, sizeof(info));
    }

    void join_stderr_reader() {
        if (stderr_thread.joinable()) {
            stderr_thread.join();
        }
        if (stderr_read) {
            CloseHandle(stderr_read);
            stderr_read = nullptr;
        }
    }

    std::string read_captured_stderr() {
        std::lock_guard<std::mutex> lock(stderr_mutex);
        std::string s = last_stderr;
        while (!s.empty() && (s.back() == '\r' || s.back() == '\n' || s.back() == ' ')) {
            s.pop_back();
        }
        return s;
    }

    void cleanup_handles() {
        if (proc_handle) {
            CloseHandle(proc_handle);
            proc_handle = nullptr;
        }
        join_stderr_reader();
        active_session = false;
    }

    bool spawn_ffmpeg_with_pipes(const String &ffmpeg_path, const std::wstring &video_pipe,
            int cap_w, int cap_h, int fps,
            const PackedStringArray &output_args, const String &working_dir,
            bool capture_sys_audio, bool capture_mic) {
        const std::wstring exe_w = iplay_rec::utf8_to_wide(ffmpeg_path);
        if (exe_w.empty()) {
            last_error = "FFmpeg executable path is empty.";
            return false;
        }

        PackedStringArray full_args;
        full_args.append("-hide_banner");
        full_args.append("-v");
        full_args.append("error");
        full_args.append("-y");
        full_args.append("-probesize");
        full_args.append("32");
        full_args.append("-analyzeduration");
        full_args.append("0");
        full_args.append("-thread_queue_size");
        full_args.append("64");
        full_args.append("-f");
        full_args.append("rawvideo");
        full_args.append("-pixel_format");
        full_args.append("bgra");
        full_args.append("-video_size");
        full_args.append(String::num_int64(cap_w) + "x" + String::num_int64(cap_h));
        full_args.append("-framerate");
        full_args.append(String::num_int64(std::clamp(fps, 10, 120)));
        full_args.append("-i");
        full_args.append(iplay_rec::wide_to_godot(video_pipe));

        std::wstring audio_pipe;
        const bool use_audio = (capture_sys_audio || capture_mic) &&
                audio_mixer.start(capture_sys_audio, capture_mic, audio_pipe);
        if (use_audio) {
            full_args.append("-probesize");
            full_args.append("32");
            full_args.append("-analyzeduration");
            full_args.append("0");
            full_args.append("-thread_queue_size");
            full_args.append("512");
            full_args.append("-f");
            full_args.append("s16le");
            full_args.append("-ar");
            full_args.append("48000");
            full_args.append("-ac");
            full_args.append("2");
            full_args.append("-i");
            full_args.append(iplay_rec::wide_to_godot(audio_pipe));
        }

        for (int64_t i = 0; i < output_args.size(); ++i) {
            full_args.append(output_args[i]);
        }
        if (use_audio && full_args.size() >= 1) {
            const String out_path = full_args[full_args.size() - 1];
            full_args.resize(full_args.size() - 1);
            full_args.append("-c:a");
            full_args.append("aac");
            full_args.append("-b:a");
            full_args.append("192k");
            full_args.append("-shortest");
            full_args.append(out_path);
        }

        SECURITY_ATTRIBUTES sa{};
        sa.nLength = sizeof(sa);
        sa.bInheritHandle = TRUE;

        HANDLE err_r = nullptr;
        HANDLE err_w = nullptr;
        if (!CreatePipe(&err_r, &err_w, &sa, 0)) {
            audio_mixer.stop();
            last_error = "Failed to create stderr pipe for FFmpeg.";
            return false;
        }
        SetHandleInformation(err_r, HANDLE_FLAG_INHERIT, 0);

        HANDLE nul_in = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                &sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        HANDLE nul_out = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                &sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);

        STARTUPINFOW si{};
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESHOWWINDOW | STARTF_USESTDHANDLES;
        si.wShowWindow = SW_HIDE;
        si.hStdInput = nul_in;
        si.hStdOutput = nul_out;
        si.hStdError = err_w;

        {
            std::lock_guard<std::mutex> lock(stderr_mutex);
            last_stderr.clear();
        }

        std::wstring cmd_w = iplay_rec::build_cmdline(exe_w, full_args);
        const std::wstring cwd_w = iplay_rec::utf8_to_wide(working_dir);
        PROCESS_INFORMATION pi{};
        const BOOL ok = CreateProcessW(
                exe_w.c_str(),
                cmd_w.data(),
                nullptr,
                nullptr,
                TRUE,
                CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
                nullptr,
                cwd_w.empty() ? nullptr : cwd_w.c_str(),
                &si,
                &pi);

        CloseHandle(err_w);
        if (nul_in != INVALID_HANDLE_VALUE) CloseHandle(nul_in);
        if (nul_out != INVALID_HANDLE_VALUE) CloseHandle(nul_out);

        if (!ok) {
            CloseHandle(err_r);
            audio_mixer.stop();
            last_error = "Failed to spawn FFmpeg recording process.";
            return false;
        }

        CloseHandle(pi.hThread);
        ensure_job();
        if (job_handle) {
            AssignProcessToJobObject(job_handle, pi.hProcess);
        }

        stderr_read = err_r;
        stderr_thread = std::thread([this, err_r]() {
            char buf[512];
            DWORD read_bytes = 0;
            while (ReadFile(err_r, buf, sizeof(buf), &read_bytes, nullptr) && read_bytes > 0) {
                std::lock_guard<std::mutex> lock(stderr_mutex);
                if (last_stderr.size() < 4096) {
                    last_stderr.append(buf, read_bytes);
                }
            }
        });

        proc_handle = pi.hProcess;
        active_session = true;

        // Brief liveness check so immediate FFmpeg argument/encoder errors surface right away.
        const DWORD early = WaitForSingleObject(proc_handle, 120);
        if (early == WAIT_OBJECT_0) {
            DWORD exit_code = 1;
            GetExitCodeProcess(proc_handle, &exit_code);
            video_capture.stop();
            audio_mixer.stop();
            cleanup_handles();
            const std::string err_text = read_captured_stderr();
            last_error = err_text.empty()
                    ? ("FFmpeg exited immediately (code " + std::to_string(exit_code) + ").")
                    : err_text;
            return false;
        }
        return true;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("list_monitors"), &IplayRecorder::list_monitors);
        ClassDB::bind_method(D_METHOD("list_windows"), &IplayRecorder::list_windows);
        ClassDB::bind_method(D_METHOD("set_window_exclude_from_capture", "hwnd", "exclude"),
                &IplayRecorder::set_window_exclude_from_capture);
        ClassDB::bind_method(D_METHOD("poll_stop_hotkey"), &IplayRecorder::poll_stop_hotkey);
        ClassDB::bind_method(D_METHOD("start_desktop_recording", "ffmpeg_path", "hmonitor",
                "global_x", "global_y", "local_x", "local_y", "width", "height",
                "fps", "draw_mouse", "output_args", "working_dir", "capture_sys_audio", "capture_mic"),
                &IplayRecorder::start_desktop_recording);
        ClassDB::bind_method(D_METHOD("start_window_recording", "ffmpeg_path", "hwnd", "fps", "draw_mouse",
                "output_args", "working_dir", "capture_sys_audio", "capture_mic"),
                &IplayRecorder::start_window_recording);
        ClassDB::bind_method(D_METHOD("set_recording_paused", "paused"), &IplayRecorder::set_recording_paused);
        ClassDB::bind_method(D_METHOD("stop_recording_process", "timeout_ms"),
                &IplayRecorder::stop_recording_process, DEFVAL(10000));
        ClassDB::bind_method(D_METHOD("is_recording"), &IplayRecorder::is_recording);
        ClassDB::bind_method(D_METHOD("get_capture_backend"), &IplayRecorder::get_capture_backend);
        ClassDB::bind_method(D_METHOD("set_mic_muted", "muted"), &IplayRecorder::set_mic_muted);
        ClassDB::bind_method(D_METHOD("get_audio_level"), &IplayRecorder::get_audio_level);
        ClassDB::bind_method(D_METHOD("get_last_error"), &IplayRecorder::get_last_error);
        ClassDB::bind_method(D_METHOD("open_region_selector", "mon_x", "mon_y", "mon_w", "mon_h"),
                &IplayRecorder::open_region_selector);
        ClassDB::bind_method(D_METHOD("close_region_selector"), &IplayRecorder::close_region_selector);
        ClassDB::bind_method(D_METHOD("is_region_selector_open"), &IplayRecorder::is_region_selector_open);
        ClassDB::bind_method(D_METHOD("poll_region_result"), &IplayRecorder::poll_region_result);
        ClassDB::bind_method(D_METHOD("show_recording_pill", "screen_x", "screen_y", "screen_w", "show_mic", "is_countdown"),
                &IplayRecorder::show_recording_pill);
        ClassDB::bind_method(D_METHOD("hide_recording_pill"), &IplayRecorder::hide_recording_pill);
        ClassDB::bind_method(D_METHOD("set_pill_countdown", "seconds_left"), &IplayRecorder::set_pill_countdown);
        ClassDB::bind_method(D_METHOD("switch_pill_to_recording", "show_mic"), &IplayRecorder::switch_pill_to_recording);
        ClassDB::bind_method(D_METHOD("update_recording_pill", "elapsed_sec", "paused", "audio_level", "mic_muted"),
                &IplayRecorder::update_recording_pill);
        ClassDB::bind_method(D_METHOD("poll_pill_action"), &IplayRecorder::poll_pill_action);
        ClassDB::bind_method(D_METHOD("show_region_border", "global_x", "global_y", "width", "height"),
                &IplayRecorder::show_region_border);
        ClassDB::bind_method(D_METHOD("set_region_border_paused", "paused"),
                &IplayRecorder::set_region_border_paused);
        ClassDB::bind_method(D_METHOD("hide_region_border"), &IplayRecorder::hide_region_border);
        ClassDB::bind_method(D_METHOD("reveal_file_in_explorer", "path"), &IplayRecorder::reveal_file_in_explorer);
        ClassDB::bind_method(D_METHOD("shutdown"), &IplayRecorder::shutdown);
    }

public:
    ~IplayRecorder() override {
        shutdown();
        if (job_handle) {
            CloseHandle(job_handle);
            job_handle = nullptr;
        }
    }

    void shutdown() {
        region_selector.close();
        recording_pill.hide();
        region_border.hide();
        stop_recording_process(3000);
    }

    bool open_region_selector(int mon_x, int mon_y, int mon_w, int mon_h) {
        return region_selector.open(mon_x, mon_y, mon_w, mon_h);
    }

    void close_region_selector() {
        region_selector.close();
    }

    bool is_region_selector_open() const {
        return region_selector.is_open();
    }

    Dictionary poll_region_result() {
        const iplay_overlay::RegionResult r = region_selector.poll_result();
        Dictionary out;
        out["status"] = r.status;
        out["global_x"] = r.global_x;
        out["global_y"] = r.global_y;
        out["local_x"] = r.local_x;
        out["local_y"] = r.local_y;
        out["width"] = r.width;
        out["height"] = r.height;
        return out;
    }

    void show_recording_pill(int screen_x, int screen_y, int screen_w, bool show_mic, bool is_countdown) {
        recording_pill.show(screen_x, screen_y, screen_w, show_mic, is_countdown);
    }

    void hide_recording_pill() {
        recording_pill.hide();
    }

    void set_pill_countdown(int seconds_left) {
        recording_pill.set_countdown(seconds_left);
    }

    void switch_pill_to_recording(bool show_mic) {
        recording_pill.switch_to_recording(show_mic);
    }

    void update_recording_pill(double elapsed_sec, bool is_paused, float level, bool muted) {
        recording_pill.update(elapsed_sec, is_paused, level, muted);
    }

    int poll_pill_action() {
        return recording_pill.poll_action();
    }

    void show_region_border(int global_x, int global_y, int width, int height) {
        region_border.show(global_x, global_y, width, height);
    }

    void set_region_border_paused(bool is_paused) {
        region_border.set_paused(is_paused);
    }

    void hide_region_border() {
        region_border.hide();
    }

    bool reveal_file_in_explorer(const String &path) {
        std::wstring wide = iplay_rec::utf8_to_wide(path);
        if (wide.empty()) {
            return false;
        }
        for (wchar_t &ch : wide) {
            if (ch == L'/') {
                ch = L'\\';
            }
        }
        wchar_t full_buf[4096]{};
        const DWORD full_len = GetFullPathNameW(wide.c_str(), 4096, full_buf, nullptr);
        std::wstring target = (full_len > 0 && full_len < 4096) ? std::wstring(full_buf, full_len) : wide;
        if (GetFileAttributesW(target.c_str()) == INVALID_FILE_ATTRIBUTES) {
            return false;
        }
        std::thread([target = std::move(target)]() {
            HMODULE shell32 = LoadLibraryW(L"shell32.dll");
            if (!shell32) {
                return;
            }
            using ILCreateFromPathWFn = void *(WINAPI *)(LPCWSTR);
            using SHOpenFolderAndSelectItemsFn = HRESULT(WINAPI *)(const void *, UINT, const void **, DWORD);
            using ILFreeFn = void(WINAPI *)(void *);
            auto il_create = reinterpret_cast<ILCreateFromPathWFn>(GetProcAddress(shell32, "ILCreateFromPathW"));
            auto sh_open = reinterpret_cast<SHOpenFolderAndSelectItemsFn>(GetProcAddress(shell32, "SHOpenFolderAndSelectItems"));
            auto il_free = reinterpret_cast<ILFreeFn>(GetProcAddress(shell32, "ILFree"));
            if (il_create && sh_open && il_free) {
                const HRESULT co_hr = CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
                const bool co_init = SUCCEEDED(co_hr);
                void *pidl = il_create(target.c_str());
                if (pidl) {
                    sh_open(pidl, 0, nullptr, 0);
                    il_free(pidl);
                }
                if (co_init) {
                    CoUninitialize();
                }
            }
            FreeLibrary(shell32);
        }).detach();
        return true;
    }

    Array list_monitors() {
        return iplay_rec::enumerate_dxgi_monitors();
    }

    Array list_windows() {
        iplay_rec::WindowEnumContext ctx;
        ctx.self_pid = GetCurrentProcessId();
        EnumWindows(&iplay_rec::enum_windows_proc, reinterpret_cast<LPARAM>(&ctx));
        return ctx.results;
    }

    bool set_window_exclude_from_capture(int64_t hwnd_val, bool exclude) {
        if (hwnd_val == 0) {
            return false;
        }
        HWND hwnd = reinterpret_cast<HWND>(static_cast<uintptr_t>(hwnd_val));
        if (!IsWindow(hwnd)) {
            return false;
        }
        const DWORD affinity = exclude ? WDA_EXCLUDEFROMCAPTURE : WDA_NONE;
        return SetWindowDisplayAffinity(hwnd, affinity) != FALSE;
    }

    // Edge-triggered global Ctrl+Shift+R check without installing system hooks.
    bool poll_stop_hotkey() {
        const bool ctrl = (GetAsyncKeyState(VK_CONTROL) & 0x8000) != 0;
        const bool shift = (GetAsyncKeyState(VK_SHIFT) & 0x8000) != 0;
        const bool key_r = (GetAsyncKeyState('R') & 0x8000) != 0;
        const bool down = ctrl && shift && key_r;
        const bool triggered = down && !hotkey_was_down;
        hotkey_was_down = down;
        return triggered;
    }

    bool start_desktop_recording(const String &ffmpeg_path, int64_t hmonitor_val,
            int global_x, int global_y, int local_x, int local_y, int width, int height,
            int fps, bool draw_mouse, const PackedStringArray &output_args, const String &working_dir,
            bool capture_sys_audio, bool capture_mic) {
        stop_recording_process(3000);
        last_error.clear();
        capture_backend.clear();

        HMONITOR hmon = reinterpret_cast<HMONITOR>(static_cast<uintptr_t>(hmonitor_val));
        std::wstring video_pipe;
        int cap_w = 0;
        int cap_h = 0;
        if (!video_capture.start_monitor(hmon, global_x, global_y, local_x, local_y, width, height,
                    fps, draw_mouse, video_pipe, cap_w, cap_h, capture_backend)) {
            last_error = "Desktop capture initialization failed.";
            return false;
        }
        if (!spawn_ffmpeg_with_pipes(ffmpeg_path, video_pipe, cap_w, cap_h, fps,
                    output_args, working_dir, capture_sys_audio, capture_mic)) {
            video_capture.stop();
            return false;
        }
        return true;
    }

    bool start_window_recording(const String &ffmpeg_path, int64_t hwnd_val, int fps, bool draw_mouse,
            const PackedStringArray &output_args, const String &working_dir,
            bool capture_sys_audio, bool capture_mic) {
        stop_recording_process(3000);
        last_error.clear();
        capture_backend.clear();

        if (hwnd_val == 0) {
            last_error = "Invalid window handle for window capture.";
            return false;
        }
        HWND hwnd = reinterpret_cast<HWND>(static_cast<uintptr_t>(hwnd_val));
        std::wstring video_pipe;
        int cap_w = 0;
        int cap_h = 0;
        if (!video_capture.start_window(hwnd, fps, draw_mouse, video_pipe, cap_w, cap_h, capture_backend)) {
            last_error = "Window capture initialization failed.";
            return false;
        }
        if (!spawn_ffmpeg_with_pipes(ffmpeg_path, video_pipe, cap_w, cap_h, fps,
                    output_args, working_dir, capture_sys_audio, capture_mic)) {
            video_capture.stop();
            return false;
        }
        return true;
    }

    void set_recording_paused(bool paused) {
        video_capture.set_paused(paused);
        audio_mixer.set_paused(paused);
        region_border.set_paused(paused);
    }

    int stop_recording_process(int timeout_ms = 10000) {
        if (!proc_handle) {
            video_capture.stop();
            audio_mixer.stop();
            cleanup_handles();
            return 0;
        }
        // Closing both pipes sends immediate clean EOF to FFmpeg so it flushes and writes MP4 moov atom.
        video_capture.stop();
        audio_mixer.stop();

        const DWORD wait_ms = timeout_ms > 0 ? static_cast<DWORD>(timeout_ms) : 10000U;
        const DWORD wait_res = WaitForSingleObject(proc_handle, wait_ms);
        if (wait_res == WAIT_TIMEOUT) {
            TerminateProcess(proc_handle, 1);
            WaitForSingleObject(proc_handle, 1500);
        }
        DWORD exit_code = 0;
        GetExitCodeProcess(proc_handle, &exit_code);
        cleanup_handles();
        if (exit_code != 0) {
            const std::string err_text = read_captured_stderr();
            if (!err_text.empty()) {
                last_error = err_text;
            }
        }
        return static_cast<int>(exit_code);
    }

    bool is_recording() {
        if (!proc_handle) {
            return false;
        }
        const DWORD res = WaitForSingleObject(proc_handle, 0);
        if (res == WAIT_TIMEOUT) {
            return true;
        }
        DWORD exit_code = 0;
        GetExitCodeProcess(proc_handle, &exit_code);
        video_capture.stop();
        audio_mixer.stop();
        cleanup_handles();
        if (exit_code != 0) {
            const std::string err_text = read_captured_stderr();
            if (!err_text.empty()) {
                last_error = err_text;
            }
        }
        return false;
    }

    String get_capture_backend() const {
        return String::utf8(capture_backend.c_str());
    }

    void set_mic_muted(bool muted) {
        audio_mixer.set_mic_muted(muted);
    }

    float get_audio_level() const {
        return audio_mixer.get_level();
    }

    String get_last_error() const {
        return String::utf8(last_error.c_str());
    }
};
