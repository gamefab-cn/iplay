#pragma once

#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/string.hpp>

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <thread>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

namespace iplay_ff {

using namespace godot;

inline std::string trim_ascii(const std::string &s) {
    size_t start = 0;
    while (start < s.size() && (s[start] == ' ' || s[start] == '\t' || s[start] == '\r' || s[start] == '\n')) {
        ++start;
    }
    size_t end = s.size();
    while (end > start && (s[end - 1] == ' ' || s[end - 1] == '\t' || s[end - 1] == '\r' || s[end - 1] == '\n')) {
        --end;
    }
    return s.substr(start, end - start);
}

inline double parse_duration_seconds(const std::string &text) {
    const size_t pos = text.find("Duration:");
    if (pos == std::string::npos) {
        return 0.0;
    }
    size_t i = pos + 9;
    while (i < text.size() && text[i] == ' ') {
        ++i;
    }
    if (i + 8 > text.size() || text.compare(i, 3, "N/A") == 0) {
        return 0.0;
    }
    char *end1 = nullptr;
    const long hh = std::strtol(text.c_str() + i, &end1, 10);
    if (!end1 || *end1 != ':') {
        return 0.0;
    }
    char *end2 = nullptr;
    const long mm = std::strtol(end1 + 1, &end2, 10);
    if (!end2 || *end2 != ':') {
        return 0.0;
    }
    char *end3 = nullptr;
    const double ss = std::strtod(end2 + 1, &end3);
    if (!end3 || end3 == end2 + 1) {
        return 0.0;
    }
    return std::max(0.0, static_cast<double>(hh) * 3600.0 + static_cast<double>(mm) * 60.0 + ss);
}

inline void parse_stream_summary(const std::string &text, bool &has_video, bool &has_audio, int &width, int &height) {
    has_video = false;
    has_audio = false;
    width = 0;
    height = 0;
    size_t start = 0;
    while (start < text.size()) {
        size_t nl = text.find('\n', start);
        if (nl == std::string::npos) {
            nl = text.size();
        }
        const std::string line = text.substr(start, nl - start);
        start = nl + 1;
        if (line.find("Stream #") == std::string::npos) {
            continue;
        }
        if (line.find("Audio:") != std::string::npos) {
            has_audio = true;
        }
        const size_t vpos = line.find("Video:");
        if (vpos != std::string::npos) {
            has_video = true;
            if (width == 0 && height == 0) {
                // Scan comma-separated tokens for WxH (e.g. "1920x1080" or "1920x1080 [SAR 1:1 DAR 16:9]").
                size_t scan = vpos + 6;
                while (scan < line.size()) {
                    const size_t comma = line.find(',', scan);
                    const std::string tok = trim_ascii(line.substr(scan, comma == std::string::npos ? std::string::npos : comma - scan));
                    if (!tok.empty() && std::isdigit(static_cast<unsigned char>(tok[0]))) {
                        char *xptr = nullptr;
                        const long w = std::strtol(tok.c_str(), &xptr, 10);
                        if (xptr && *xptr == 'x' && std::isdigit(static_cast<unsigned char>(xptr[1]))) {
                            char *hend = nullptr;
                            const long h = std::strtol(xptr + 1, &hend, 10);
                            if (w >= 16 && w <= 16384 && h >= 16 && h <= 16384 &&
                                    (!hend || *hend == '\0' || *hend == ' ' || *hend == '[')) {
                                width = static_cast<int>(w);
                                height = static_cast<int>(h);
                                break;
                            }
                        }
                    }
                    if (comma == std::string::npos) {
                        break;
                    }
                    scan = comma + 1;
                }
            }
        }
    }
}

} // namespace iplay_ff

class IplayFfmpegTask : public RefCounted {
    GDCLASS(IplayFfmpegTask, RefCounted)

    HANDLE job_handle = nullptr;
    std::mutex proc_mutex;
    HANDLE proc_handle = nullptr;
    std::thread wait_thread;

    std::mutex state_mutex;
    bool running = false;
    bool finished = false;
    bool cancelled = false;
    int exit_code = 0;
    double out_time_sec = 0.0;
    double fps = 0.0;
    std::string speed;
    std::string bitrate;
    int64_t total_size = 0;
    std::string log_text;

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

    void append_log(const char *data, size_t len) {
        if (!data || len == 0) {
            return;
        }
        std::lock_guard<std::mutex> lock(state_mutex);
        log_text.append(data, len);
        constexpr size_t kMaxLogBytes = 24576;
        if (log_text.size() > kMaxLogBytes) {
            log_text.erase(0, log_text.size() - kMaxLogBytes);
        }
    }

    void parse_progress_line(const std::string &raw_line) {
        const std::string line = iplay_ff::trim_ascii(raw_line);
        const size_t eq = line.find('=');
        if (eq == std::string::npos) {
            return;
        }
        const std::string key = line.substr(0, eq);
        const std::string val = iplay_ff::trim_ascii(line.substr(eq + 1));
        if (val.empty() || val == "N/A") {
            return;
        }
        std::lock_guard<std::mutex> lock(state_mutex);
        if (key == "out_time_us" || key == "out_time_ms") {
            const int64_t us = std::strtoll(val.c_str(), nullptr, 10);
            if (us >= 0) {
                out_time_sec = static_cast<double>(us) / 1000000.0;
            }
        } else if (key == "fps") {
            fps = std::strtod(val.c_str(), nullptr);
        } else if (key == "speed") {
            speed = val;
        } else if (key == "bitrate") {
            bitrate = val;
        } else if (key == "total_size") {
            total_size = std::strtoll(val.c_str(), nullptr, 10);
        }
    }

    void join_previous() {
        if (wait_thread.joinable()) {
            wait_thread.join();
        }
        std::lock_guard<std::mutex> lock(proc_mutex);
        if (proc_handle) {
            CloseHandle(proc_handle);
            proc_handle = nullptr;
        }
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("start", "ffmpeg_path", "args", "working_dir"), &IplayFfmpegTask::start);
        ClassDB::bind_method(D_METHOD("cancel"), &IplayFfmpegTask::cancel);
        ClassDB::bind_method(D_METHOD("is_running"), &IplayFfmpegTask::is_running);
        ClassDB::bind_method(D_METHOD("poll_status"), &IplayFfmpegTask::poll_status);
        ClassDB::bind_method(D_METHOD("probe_media", "ffmpeg_path", "file_path", "working_dir"),
                &IplayFfmpegTask::probe_media);
    }

public:
    ~IplayFfmpegTask() override {
        cancel();
        if (job_handle) {
            CloseHandle(job_handle);
            job_handle = nullptr;
        }
    }

    bool start(const String &ffmpeg_path, const PackedStringArray &args, const String &working_dir) {
        cancel();

        const std::wstring exe_w = iplay_rec::utf8_to_wide(ffmpeg_path);
        if (exe_w.empty()) {
            append_log("FFmpeg executable path is empty.\n", 33);
            return false;
        }

        SECURITY_ATTRIBUTES sa{};
        sa.nLength = sizeof(sa);
        sa.bInheritHandle = TRUE;

        HANDLE out_r = nullptr;
        HANDLE out_w = nullptr;
        HANDLE err_r = nullptr;
        HANDLE err_w = nullptr;
        if (!CreatePipe(&out_r, &out_w, &sa, 0)) {
            return false;
        }
        if (!CreatePipe(&err_r, &err_w, &sa, 0)) {
            CloseHandle(out_r);
            CloseHandle(out_w);
            return false;
        }
        SetHandleInformation(out_r, HANDLE_FLAG_INHERIT, 0);
        SetHandleInformation(err_r, HANDLE_FLAG_INHERIT, 0);

        HANDLE nul_in = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                &sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);

        STARTUPINFOW si{};
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESHOWWINDOW | STARTF_USESTDHANDLES;
        si.wShowWindow = SW_HIDE;
        si.hStdInput = nul_in;
        si.hStdOutput = out_w;
        si.hStdError = err_w;

        std::wstring cmd_w = iplay_rec::build_cmdline(exe_w, args);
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

        CloseHandle(out_w);
        CloseHandle(err_w);
        if (nul_in != INVALID_HANDLE_VALUE) {
            CloseHandle(nul_in);
        }

        if (!ok) {
            CloseHandle(out_r);
            CloseHandle(err_r);
            return false;
        }

        CloseHandle(pi.hThread);
        ensure_job();
        if (job_handle) {
            AssignProcessToJobObject(job_handle, pi.hProcess);
        }

        {
            std::lock_guard<std::mutex> lock(state_mutex);
            running = true;
            finished = false;
            cancelled = false;
            exit_code = 0;
            out_time_sec = 0.0;
            fps = 0.0;
            speed.clear();
            bitrate.clear();
            total_size = 0;
            log_text.clear();
        }
        {
            std::lock_guard<std::mutex> lock(proc_mutex);
            proc_handle = pi.hProcess;
        }

        HANDLE hproc = pi.hProcess;
        wait_thread = std::thread([this, hproc, out_r, err_r]() {
            std::thread out_reader([this, out_r]() {
                std::string pending;
                char buf[512];
                DWORD read_bytes = 0;
                while (ReadFile(out_r, buf, sizeof(buf), &read_bytes, nullptr) && read_bytes > 0) {
                    pending.append(buf, read_bytes);
                    size_t nl = 0;
                    while ((nl = pending.find('\n')) != std::string::npos) {
                        parse_progress_line(pending.substr(0, nl));
                        pending.erase(0, nl + 1);
                    }
                }
                if (!pending.empty()) {
                    parse_progress_line(pending);
                }
                CloseHandle(out_r);
            });

            std::thread err_reader([this, err_r]() {
                char buf[1024];
                DWORD read_bytes = 0;
                while (ReadFile(err_r, buf, sizeof(buf), &read_bytes, nullptr) && read_bytes > 0) {
                    append_log(buf, read_bytes);
                }
                CloseHandle(err_r);
            });

            WaitForSingleObject(hproc, INFINITE);
            DWORD code = 0;
            GetExitCodeProcess(hproc, &code);
            if (out_reader.joinable()) {
                out_reader.join();
            }
            if (err_reader.joinable()) {
                err_reader.join();
            }

            {
                std::lock_guard<std::mutex> lock(state_mutex);
                exit_code = static_cast<int>(code);
                running = false;
                finished = true;
            }
        });
        return true;
    }

    void cancel() {
        {
            std::lock_guard<std::mutex> lock(proc_mutex);
            if (proc_handle) {
                {
                    std::lock_guard<std::mutex> slock(state_mutex);
                    cancelled = true;
                }
                TerminateProcess(proc_handle, 1);
            }
        }
        join_previous();
    }

    bool is_running() {
        std::lock_guard<std::mutex> lock(state_mutex);
        return running;
    }

    Dictionary poll_status() {
        std::lock_guard<std::mutex> lock(state_mutex);
        Dictionary out;
        out["running"] = running;
        out["finished"] = finished;
        out["cancelled"] = cancelled;
        out["exit_code"] = exit_code;
        out["out_time_sec"] = out_time_sec;
        out["fps"] = fps;
        out["speed"] = String::utf8(speed.c_str());
        out["bitrate"] = String::utf8(bitrate.c_str());
        out["total_size"] = total_size;
        out["log"] = String::utf8(log_text.c_str());
        return out;
    }

    Dictionary probe_media(const String &ffmpeg_path, const String &file_path, const String &working_dir) {
        Dictionary info;
        info["duration"] = 0.0;
        info["width"] = 0;
        info["height"] = 0;
        info["has_video"] = false;
        info["has_audio"] = false;

        const std::wstring exe_w = iplay_rec::utf8_to_wide(ffmpeg_path);
        if (exe_w.empty() || file_path.is_empty()) {
            return info;
        }

        PackedStringArray args;
        args.append("-hide_banner");
        args.append("-i");
        args.append(file_path);

        SECURITY_ATTRIBUTES sa{};
        sa.nLength = sizeof(sa);
        sa.bInheritHandle = TRUE;

        HANDLE err_r = nullptr;
        HANDLE err_w = nullptr;
        if (!CreatePipe(&err_r, &err_w, &sa, 0)) {
            return info;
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

        std::wstring cmd_w = iplay_rec::build_cmdline(exe_w, args);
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
            return info;
        }

        CloseHandle(pi.hThread);
        std::string stderr_buf;
        std::thread reader([&stderr_buf, err_r]() {
            char buf[1024];
            DWORD read_bytes = 0;
            while (ReadFile(err_r, buf, sizeof(buf), &read_bytes, nullptr) && read_bytes > 0) {
                if (stderr_buf.size() < 32768) {
                    stderr_buf.append(buf, read_bytes);
                }
            }
            CloseHandle(err_r);
        });

        if (WaitForSingleObject(pi.hProcess, 3500) == WAIT_TIMEOUT) {
            TerminateProcess(pi.hProcess, 1);
            WaitForSingleObject(pi.hProcess, 1000);
        }
        CloseHandle(pi.hProcess);
        if (reader.joinable()) {
            reader.join();
        }

        bool has_video = false;
        bool has_audio = false;
        int w = 0;
        int h = 0;
        const double dur = iplay_ff::parse_duration_seconds(stderr_buf);
        iplay_ff::parse_stream_summary(stderr_buf, has_video, has_audio, w, h);
        info["duration"] = dur;
        info["width"] = w;
        info["height"] = h;
        info["has_video"] = has_video;
        info["has_audio"] = has_audio;
        return info;
    }
};
