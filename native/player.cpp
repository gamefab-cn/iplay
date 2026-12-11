#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <mpv/client.h>
#include <mpv/render.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <vector>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

using namespace godot;

class IplayMedia : public RefCounted {
    GDCLASS(IplayMedia, RefCounted)

    HMODULE library = nullptr;
    mpv_handle *player = nullptr;
    mpv_render_context *renderer = nullptr;
    int64_t requested_entry = 0;
    int64_t started_entry = 0;
    bool loading = false;
    bool loaded = false;
    bool finished = false;
    bool hwdec_enabled = true;
    uint64_t decode_generation = 0;
    String error;

    // Resolve the client API as a single unit so a missing runtime becomes a UI error.
#define IPLAY_MPV_API(X) \
    X(mpv_client_api_version) X(mpv_create) X(mpv_initialize) \
    X(mpv_set_option_string) X(mpv_set_property_string) X(mpv_command) X(mpv_command_ret) \
    X(mpv_free) X(mpv_free_node_contents) X(mpv_get_property) X(mpv_get_property_string) \
    X(mpv_wait_event) X(mpv_terminate_destroy) X(mpv_error_string) \
    X(mpv_render_context_create) X(mpv_render_context_update) \
    X(mpv_render_context_render) X(mpv_render_context_free)
#define DECLARE(name) decltype(&name) name##_fn = nullptr;
    IPLAY_MPV_API(DECLARE)
#undef DECLARE

    static constexpr int max_render_edge = 1920;
    static constexpr double max_render_pixels = 1920.0 * 1080.0;
    int viewport_width = 960;
    int viewport_height = 540;
    int render_width = 0;
    int render_height = 0;
    bool size_dirty = false;
    bool frame_dirty = false;
    String enhance_mode = "off";
    std::vector<uint8_t> pixels;
    PackedByteArray rgba;

    template <class Pointer>
    bool resolve(Pointer &target, const char *name) {
        target = reinterpret_cast<Pointer>(GetProcAddress(library, name));
        return target != nullptr;
    }

    void close() {
        if (renderer) {
            mpv_render_context_free_fn(renderer);
            renderer = nullptr;
        }
        if (player) {
            mpv_terminate_destroy_fn(player);
            player = nullptr;
        }
        if (library) {
            FreeLibrary(library);
            library = nullptr;
        }
        pixels.clear();
        rgba.resize(0);
        render_width = 0;
        render_height = 0;
        size_dirty = false;
        frame_dirty = false;
        enhance_mode = "off";
    }

    String describe(int code) const {
        return String::utf8(mpv_error_string_fn(code));
    }

    double number(const char *name) const {
        double value = 0.0;
        return mpv_get_property_fn(player, name, MPV_FORMAT_DOUBLE, &value) >= 0 &&
                std::isfinite(value) ? value : 0.0;
    }

    int64_t integer(const char *name) const {
        int64_t value = 0;
        return mpv_get_property_fn(player, name, MPV_FORMAT_INT64, &value) >= 0 ? value : 0;
    }

    bool flag(const char *name) const {
        int value = 0;
        return mpv_get_property_fn(player, name, MPV_FORMAT_FLAG, &value) >= 0 && value != 0;
    }

    String text(const char *name) const {
        char *value = mpv_get_property_string_fn(player, name);
        if (!value) {
            return {};
        }
        const String result = String::utf8(value);
        mpv_free_fn(value);
        return result;
    }

    bool compute_render_size(int &out_w, int &out_h) const {
        double dw = number("video-out-params/dw");
        double dh = number("video-out-params/dh");
        if (dw <= 0.0 || dh <= 0.0) {
            dw = number("dwidth");
            dh = number("dheight");
        }
        if (dw <= 0.0 || dh <= 0.0) {
            dw = number("width");
            dh = number("height");
        }
        if (dw <= 0.0 || dh <= 0.0) {
            return false;
        }
        const int64_t rotate = integer("video-out-params/rotate");
        if (std::llabs(rotate) % 180 == 90) {
            std::swap(dw, dh);
        }
        double scale = 1.0;
        if (viewport_width > 0 && viewport_height > 0) {
            scale = std::min(scale, std::min(static_cast<double>(viewport_width) / dw,
                                             static_cast<double>(viewport_height) / dh));
        }
        scale = std::min(scale, std::min(static_cast<double>(max_render_edge) / dw,
                                         static_cast<double>(max_render_edge) / dh));
        const double total_pixels = (dw * scale) * (dh * scale);
        if (total_pixels > max_render_pixels) {
            scale *= std::sqrt(max_render_pixels / total_pixels);
        }
        // Round to nearest even integers >= 2 for fast SIMD swscale, never exceeding max_render_edge.
        auto align_even = [](double v) -> int {
            const int rounded = static_cast<int>(std::lround(v * 0.5)) * 2;
            return std::clamp(rounded, 2, max_render_edge);
        };
        out_w = align_even(dw * scale);
        out_h = align_even(dh * scale);
        return true;
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("start", "app_directory", "silent"), &IplayMedia::start);
        ClassDB::bind_method(D_METHOD("open_file", "path"), &IplayMedia::open_file);
        ClassDB::bind_method(D_METHOD("stop"), &IplayMedia::stop);
        ClassDB::bind_method(D_METHOD("toggle_pause"), &IplayMedia::toggle_pause);
        ClassDB::bind_method(D_METHOD("seek", "seconds"), &IplayMedia::seek);
        ClassDB::bind_method(D_METHOD("step_frame", "forward"), &IplayMedia::step_frame);
        ClassDB::bind_method(D_METHOD("set_hardware_decoding", "enabled"), &IplayMedia::set_hardware_decoding);
        ClassDB::bind_method(D_METHOD("set_enhance_mode", "mode"), &IplayMedia::set_enhance_mode);
        ClassDB::bind_method(D_METHOD("set_viewport_size", "width", "height"), &IplayMedia::set_viewport_size);
        ClassDB::bind_method(D_METHOD("snapshot"), &IplayMedia::snapshot);
        ClassDB::bind_method(D_METHOD("next_frame"), &IplayMedia::next_frame);
    }

public:
    ~IplayMedia() override { close(); }

    void set_viewport_size(int width, int height) {
        if (width < 64 || height < 64) {
            return;
        }
        const int clamped_w = std::clamp(width, 64, 16384);
        const int clamped_h = std::clamp(height, 64, 16384);
        if (clamped_w != viewport_width || clamped_h != viewport_height) {
            viewport_width = clamped_w;
            viewport_height = clamped_h;
            size_dirty = true;
        }
    }

    String start(const String &app_directory, bool silent) {
        if (renderer) {
            return {};
        }
        for (const String &name : {String("mpv-2.dll"), String("libmpv-2.dll")}) {
            const Char16String path = app_directory.path_join(name).utf16();
            library = LoadLibraryExW(reinterpret_cast<const wchar_t *>(path.get_data()),
                    nullptr, LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS);
            if (library) {
                break;
            }
        }
        if (!library) {
            return "无法加载 libmpv。请完整解压 Windows x64 播放器压缩包。";
        }
#define RESOLVE(name) if (!resolve(name##_fn, #name)) { close(); return "libmpv 缺少 " #name; }
        IPLAY_MPV_API(RESOLVE)
#undef RESOLVE
        if (mpv_client_api_version_fn() >> 16 != 2) {
            close();
            return "需要 libmpv Client API 2.x。";
        }
        player = mpv_create_fn();
        if (!player) {
            close();
            return "无法创建播放实例。";
        }
        const char *options[][2] = {
            {"config", "no"}, {"terminal", "no"}, {"idle", "yes"}, {"vo", "libmpv"},
            {"sws-scaler", "lanczos"},
            {"hwdec", silent ? "no" : "auto-copy"}, {"load-unsafe-playlists", "no"},
            {"save-position-on-quit", "no"}, {"resume-playback", "no"}, {"autoload-files", "no"},
            {"load-scripts", "no"}, {"osc", "no"}, {"ytdl", "no"},
        };
        for (const auto &option : options) {
            const int code = mpv_set_option_string_fn(player, option[0], option[1]);
            const bool missing_script_switch = code == MPV_ERROR_OPTION_NOT_FOUND &&
                    (String(option[0]) == "load-scripts" || String(option[0]) == "osc" ||
                            String(option[0]) == "ytdl");
            if (code < 0 && !missing_script_switch) {
                const String reason = String(option[0]) + ": " + describe(code);
                close();
                return reason;
            }
        }
        if (silent) {
            mpv_set_option_string_fn(player, "ao", "null");
        }
        int code = mpv_initialize_fn(player);
        if (code >= 0) {
            char api[] = MPV_RENDER_API_TYPE_SW;
            mpv_render_param params[] = {{MPV_RENDER_PARAM_API_TYPE, api}, {MPV_RENDER_PARAM_INVALID, nullptr}};
            code = mpv_render_context_create_fn(&renderer, player, params);
        }
        if (code < 0) {
            const String reason = describe(code);
            close();
            return reason;
        }
        hwdec_enabled = !silent;
        decode_generation = 0;
        render_width = 0;
        render_height = 0;
        size_dirty = false;
        frame_dirty = false;
        enhance_mode = "off";
        return {};
    }

    String open_file(const String &path) {
        if (!player) {
            return "播放内核未就绪。";
        }
        const CharString filename = path.utf8();
        const char *resume[] = {"set", "pause", "no", nullptr};
        mpv_command_fn(player, resume);
        const char *args[] = {"loadfile", filename.get_data(), "replace", nullptr};
        mpv_node result{};
        const int code = mpv_command_ret_fn(player, args, &result);
        if (code < 0) {
            return describe(code);
        }
        requested_entry = 0;
        if (result.format == MPV_FORMAT_NODE_MAP) {
            const mpv_node_list &map = *result.u.list;
            for (int i = 0; i < map.num; ++i) {
                if (std::strcmp(map.keys[i], "playlist_entry_id") == 0 &&
                        map.values[i].format == MPV_FORMAT_INT64) {
                    requested_entry = map.values[i].u.int64;
                    break;
                }
            }
        }
        mpv_free_node_contents_fn(&result);
        if (!requested_entry) {
            stop();
            return "libmpv 未返回媒体编号。";
        }
        loading = true;
        loaded = false;
        finished = false;
        error = String();
        decode_generation += 1;
        render_width = 0;
        render_height = 0;
        size_dirty = false;
        return {};
    }

    void stop() {
        if (player) {
            const char *args[] = {"stop", nullptr};
            mpv_command_fn(player, args);
        }
        requested_entry = 0;
        started_entry = 0;
        loading = false;
        loaded = false;
        finished = false;
        error = String();
        decode_generation += 1;
        render_width = 0;
        render_height = 0;
        size_dirty = false;
    }

    void toggle_pause() {
        if (player && loaded) {
            const char *args[] = {"cycle", "pause", nullptr};
            mpv_command_fn(player, args);
        }
    }

    void seek(double seconds) {
        if (player && loaded && std::isfinite(seconds) && seconds >= 0) {
            const CharString position = String::num(seconds, 3).utf8();
            const char *args[] = {"seek", position.get_data(), "absolute", nullptr};
            mpv_command_fn(player, args);
        }
    }

    String step_frame(bool forward) {
        if (!player || !loaded || number("width") <= 0.0) {
            return "当前没有可逐帧播放的视频。";
        }
        if (!forward && !flag("seekable")) {
            return "当前视频无法定位到上一帧。";
        }
        const char *next[] = {"frame-step", "1", "mute", nullptr};
        const char *previous[] = {"frame-back-step", nullptr};
        const int code = mpv_command_fn(player, forward ? next : previous);
        return code < 0 ? describe(code) : String();
    }

    String set_hardware_decoding(bool enabled) {
        if (!player) {
            return "播放内核未就绪。";
        }
        const int code = mpv_set_property_string_fn(player, "hwdec", enabled ? "auto-copy" : "no");
        if (code < 0) {
            return describe(code);
        }
        hwdec_enabled = enabled;
        decode_generation += 1;
        return {};
    }

    String set_enhance_mode(const String &mode) {
        if (!player) {
            return "播放内核未就绪。";
        }
        const char *vf_spec = nullptr;
        if (mode == "off") {
            vf_spec = "";
        } else if (mode == "clear") {
            vf_spec = "lavfi=[deband=1thr=0.018:2thr=0.018:3thr=0.018:range=16:blur=1,cas=strength=0.45:planes=1]";
        } else if (mode == "cinema") {
            vf_spec = "lavfi=[deband=1thr=0.018:2thr=0.018:3thr=0.018:range=16:blur=1,lutyuv=y=clip((val-(minval+maxval)/2)*1.08+(minval+maxval)/2),hue=s=1.12,cas=strength=0.50:planes=1]";
        } else if (mode == "soft") {
            vf_spec = "lavfi=[deband=1thr=0.024:2thr=0.024:3thr=0.024:range=16:blur=1,hue=s=0.92:b=-0.15]";
        } else {
            return "不支持的画质增强模式。";
        }
        const int code = mpv_set_property_string_fn(player, "vf", vf_spec);
        if (code < 0) {
            return describe(code);
        }
        enhance_mode = mode;
        frame_dirty = true;
        return {};
    }

    Dictionary snapshot() {
        Dictionary state;
        if (!player) {
            return state;
        }
        for (int count = 0; count < 64; ++count) {
            mpv_event *event = mpv_wait_event_fn(player, 0);
            if (!event || event->event_id == MPV_EVENT_NONE) {
                break;
            }
            if (event->event_id == MPV_EVENT_START_FILE && event->data) {
                started_entry = static_cast<mpv_event_start_file *>(event->data)->playlist_entry_id;
            } else if (event->event_id == MPV_EVENT_FILE_LOADED) {
                if (requested_entry && started_entry == requested_entry) {
                    loaded = true;
                    loading = false;
                }
            } else if (event->event_id == MPV_EVENT_END_FILE && event->data) {
                const auto &ended = *static_cast<mpv_event_end_file *>(event->data);
                if (!requested_entry || ended.playlist_entry_id != requested_entry) {
                    continue;
                }
                loaded = false;
                loading = false;
                finished = ended.reason == MPV_END_FILE_REASON_EOF;
                if (ended.reason == MPV_END_FILE_REASON_ERROR) {
                    error = describe(ended.error);
                } else if (ended.reason == MPV_END_FILE_REASON_REDIRECT) {
                    stop();
                    error = "不支持播放列表文件，请选择媒体文件。";
                }
            }
        }
        state["loaded"] = loaded;
        state["loading"] = loading;
        state["finished"] = finished;
        state["error"] = error;
        state["paused"] = !loaded || flag("pause");
        state["seekable"] = loaded && flag("seekable");
        state["position"] = loaded ? number("time-pos") : 0.0;
        state["duration"] = loaded ? number("duration") : 0.0;
        const bool has_video = loaded && (number("dwidth") > 0.0 || number("width") > 0.0);
        const bool albumart = has_video && flag("current-tracks/video/albumart");
        const String hwdec_current = (has_video && !albumart) ? text("hwdec-current") : String();
        const bool hwdec_active = !hwdec_current.is_empty() && hwdec_current != "no";
        const bool hwdec_fallback = hwdec_enabled && has_video && !albumart && hwdec_current == "no";
        state["video"] = has_video;
        state["hwdec_requested"] = hwdec_enabled;
        state["hwdec_active"] = hwdec_active ? hwdec_current : String();
        state["hwdec_fallback"] = hwdec_fallback;
        state["hwdec_generation"] = static_cast<int64_t>(decode_generation);
        state["enhance_mode"] = enhance_mode;
        return state;
    }

    Ref<Image> next_frame() {
        if (!renderer || !loaded) {
            return {};
        }
        const uint64_t update_flags = mpv_render_context_update_fn(renderer);
        const bool has_new_frame = (update_flags & MPV_RENDER_UPDATE_FRAME) != 0;
        if (!has_new_frame && !size_dirty && !frame_dirty) {
            return {};
        }
        int target_w = 0;
        int target_h = 0;
        if (!compute_render_size(target_w, target_h)) {
            return {};
        }
        if (!has_new_frame && !frame_dirty && target_w == render_width && target_h == render_height) {
            size_dirty = false;
            return {};
        }
        const size_t sw_stride = (static_cast<size_t>(target_w) * 4 + 63) & ~size_t(63);
        const size_t needed_pixels = sw_stride * static_cast<size_t>(target_h) + 63;
        if (pixels.size() < needed_pixels) {
            pixels.resize(needed_pixels);
        }
        const int64_t rgba_size = static_cast<int64_t>(target_w) * static_cast<int64_t>(target_h) * 4;
        if (rgba.size() != rgba_size) {
            rgba.resize(rgba_size);
        }
        int size[] = {target_w, target_h};
        char format[] = "rgb0";
        size_t line = sw_stride;
        int no_wait = 0;
        const auto address = (reinterpret_cast<uintptr_t>(pixels.data()) + 63) & ~uintptr_t(63);
        auto *frame = reinterpret_cast<uint8_t *>(address);
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_SW_SIZE, size}, {MPV_RENDER_PARAM_SW_FORMAT, format},
            {MPV_RENDER_PARAM_SW_STRIDE, &line}, {MPV_RENDER_PARAM_SW_POINTER, frame},
            {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &no_wait}, {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        if (mpv_render_context_render_fn(renderer, params) < 0) {
            return {};
        }
        const size_t row_bytes = static_cast<size_t>(target_w) * 4;
        auto *data = rgba.ptrw();
        for (int y = 0; y < target_h; ++y) {
            const uint8_t *src_row = frame + static_cast<size_t>(y) * sw_stride;
            uint8_t *dst_row = data + static_cast<size_t>(y) * row_bytes;
            for (size_t x = 0; x < row_bytes; x += 4) {
                dst_row[x] = src_row[x];
                dst_row[x + 1] = src_row[x + 1];
                dst_row[x + 2] = src_row[x + 2];
                dst_row[x + 3] = 255;
            }
        }
        render_width = target_w;
        render_height = target_h;
        size_dirty = false;
        frame_dirty = false;
        return Image::create_from_data(target_w, target_h, false, Image::FORMAT_RGBA8, rgba);
    }
};

static void register_media(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(IplayMedia);
    }
}

extern "C" GDExtensionBool GDE_EXPORT iplay_media_init(
        GDExtensionInterfaceGetProcAddress get_proc_address,
        GDExtensionClassLibraryPtr library,
        GDExtensionInitialization *initialization) {
    GDExtensionBinding::InitObject init(get_proc_address, library, initialization);
    init.register_initializer(register_media);
    init.set_minimum_library_initialization_level(MODULE_INITIALIZATION_LEVEL_SCENE);
    return init.init();
}
