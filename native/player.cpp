#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/dictionary.hpp>
#include <godot_cpp/variant/packed_byte_array.hpp>
#include <godot_cpp/variant/packed_string_array.hpp>
#include <godot_cpp/variant/vector2i.hpp>
#include <mpv/client.h>
#include <mpv/render.h>
#include <mpv/render_gl.h>

#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <mutex>
#include <string>
#include <unordered_map>
#include <vector>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

using namespace godot;

namespace {

std::wstring utf8_to_wide(const String &text) {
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

std::wstring quote_win32_arg(const std::wstring &arg) {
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

std::wstring build_win32_cmdline(const std::wstring &exe, const PackedStringArray &args) {
    std::wstring cmd = quote_win32_arg(exe);
    for (int64_t i = 0; i < args.size(); ++i) {
        cmd.push_back(L' ');
        cmd.append(quote_win32_arg(utf8_to_wide(args[i])));
    }
    return cmd;
}

using GLenum = unsigned int;
using GLuint = unsigned int;
using GLint = int;
using GLsizei = int;
using GLboolean = unsigned char;

constexpr GLboolean IPLAY_GL_FALSE = 0;
constexpr GLboolean IPLAY_GL_TRUE = 1;
constexpr GLenum IPLAY_GL_TEXTURE_2D = 0x0DE1;
constexpr GLenum IPLAY_GL_TEXTURE0 = 0x84C0;
constexpr GLenum IPLAY_GL_RGBA8 = 0x8058;
constexpr GLenum IPLAY_GL_FRAMEBUFFER = 0x8D40;
constexpr GLenum IPLAY_GL_DRAW_FRAMEBUFFER = 0x8CA9;
constexpr GLenum IPLAY_GL_READ_FRAMEBUFFER = 0x8CA8;
constexpr GLenum IPLAY_GL_DRAW_FRAMEBUFFER_BINDING = 0x8CA6;
constexpr GLenum IPLAY_GL_READ_FRAMEBUFFER_BINDING = 0x8CAA;
constexpr GLenum IPLAY_GL_COLOR_ATTACHMENT0 = 0x8CE0;
constexpr GLenum IPLAY_GL_FRAMEBUFFER_COMPLETE = 0x8CD5;
constexpr GLenum IPLAY_GL_VIEWPORT = 0x0BA2;
constexpr GLenum IPLAY_GL_SCISSOR_BOX = 0x0C10;
constexpr GLenum IPLAY_GL_SCISSOR_TEST = 0x0C11;
constexpr GLenum IPLAY_GL_BLEND = 0x0BE2;
constexpr GLenum IPLAY_GL_BLEND_SRC_RGB = 0x80C9;
constexpr GLenum IPLAY_GL_BLEND_DST_RGB = 0x80C8;
constexpr GLenum IPLAY_GL_BLEND_SRC_ALPHA = 0x80CB;
constexpr GLenum IPLAY_GL_BLEND_DST_ALPHA = 0x80CA;
constexpr GLenum IPLAY_GL_COLOR_WRITEMASK = 0x0C23;
constexpr GLenum IPLAY_GL_CURRENT_PROGRAM = 0x8B8D;
constexpr GLenum IPLAY_GL_VERTEX_ARRAY_BINDING = 0x85B5;
constexpr GLenum IPLAY_GL_ACTIVE_TEXTURE = 0x84E0;
constexpr GLenum IPLAY_GL_TEXTURE_BINDING_2D = 0x8069;
constexpr GLenum IPLAY_GL_ARRAY_BUFFER = 0x8892;
constexpr GLenum IPLAY_GL_ARRAY_BUFFER_BINDING = 0x8894;
constexpr GLenum IPLAY_GL_ELEMENT_ARRAY_BUFFER = 0x8893;
constexpr GLenum IPLAY_GL_ELEMENT_ARRAY_BUFFER_BINDING = 0x8895;
constexpr GLenum IPLAY_GL_PIXEL_UNPACK_BUFFER = 0x88EC;
constexpr GLenum IPLAY_GL_PIXEL_UNPACK_BUFFER_BINDING = 0x88EF;
constexpr GLenum IPLAY_GL_PIXEL_PACK_BUFFER = 0x88EB;
constexpr GLenum IPLAY_GL_PIXEL_PACK_BUFFER_BINDING = 0x88ED;
constexpr GLenum IPLAY_GL_UNPACK_ALIGNMENT = 0x0CF5;
constexpr GLenum IPLAY_GL_PACK_ALIGNMENT = 0x0D05;
constexpr GLenum IPLAY_GL_DEPTH_TEST = 0x0B71;
constexpr GLenum IPLAY_GL_STENCIL_TEST = 0x0B90;
constexpr GLenum IPLAY_GL_CULL_FACE = 0x0B44;
constexpr GLenum IPLAY_GL_DITHER = 0x0BD0;

struct GlProcs {
    HMODULE opengl32 = nullptr;

    HGLRC(WINAPI *wglGetCurrentContext)() = nullptr;
    PROC(WINAPI *wglGetProcAddress)(LPCSTR) = nullptr;

    void(APIENTRY *GetIntegerv)(GLenum, GLint *) = nullptr;
    void(APIENTRY *GetBooleanv)(GLenum, GLboolean *) = nullptr;
    GLboolean(APIENTRY *IsEnabled)(GLenum) = nullptr;
    void(APIENTRY *Enable)(GLenum) = nullptr;
    void(APIENTRY *Disable)(GLenum) = nullptr;
    void(APIENTRY *Viewport)(GLint, GLint, GLsizei, GLsizei) = nullptr;
    void(APIENTRY *Scissor)(GLint, GLint, GLsizei, GLsizei) = nullptr;
    void(APIENTRY *BlendFuncSeparate)(GLenum, GLenum, GLenum, GLenum) = nullptr;
    void(APIENTRY *ColorMask)(GLboolean, GLboolean, GLboolean, GLboolean) = nullptr;
    void(APIENTRY *ActiveTexture)(GLenum) = nullptr;
    void(APIENTRY *BindTexture)(GLenum, GLuint) = nullptr;
    void(APIENTRY *PixelStorei)(GLenum, GLint) = nullptr;
    void(APIENTRY *UseProgram)(GLuint) = nullptr;
    void(APIENTRY *BindVertexArray)(GLuint) = nullptr;
    void(APIENTRY *BindBuffer)(GLenum, GLuint) = nullptr;
    void(APIENTRY *GenFramebuffers)(GLsizei, GLuint *) = nullptr;
    void(APIENTRY *DeleteFramebuffers)(GLsizei, const GLuint *) = nullptr;
    void(APIENTRY *BindFramebuffer)(GLenum, GLuint) = nullptr;
    void(APIENTRY *FramebufferTexture2D)(GLenum, GLenum, GLenum, GLuint, GLint) = nullptr;
    GLenum(APIENTRY *CheckFramebufferStatus)(GLenum) = nullptr;

    void *lookup(const char *name) const {
        if (!name) {
            return nullptr;
        }
        void *proc = nullptr;
        if (wglGetProcAddress) {
            proc = reinterpret_cast<void *>(wglGetProcAddress(name));
            const uintptr_t addr = reinterpret_cast<uintptr_t>(proc);
            if (addr == 0 || addr == 1 || addr == 2 || addr == 3 || addr == static_cast<uintptr_t>(-1)) {
                proc = nullptr;
            }
        }
        if (!proc && opengl32) {
            proc = reinterpret_cast<void *>(GetProcAddress(opengl32, name));
        }
        return proc;
    }

    template <class Fn>
    bool load_fn(Fn &dst, const char *name) {
        dst = reinterpret_cast<Fn>(lookup(name));
        return dst != nullptr;
    }

    bool init() {
        opengl32 = GetModuleHandleW(L"opengl32.dll");
        if (!opengl32) {
            return false;
        }
        wglGetCurrentContext = reinterpret_cast<decltype(wglGetCurrentContext)>(
                GetProcAddress(opengl32, "wglGetCurrentContext"));
        wglGetProcAddress = reinterpret_cast<decltype(wglGetProcAddress)>(
                GetProcAddress(opengl32, "wglGetProcAddress"));
        if (!wglGetCurrentContext || !wglGetProcAddress || wglGetCurrentContext() == nullptr) {
            return false;
        }
        return load_fn(GetIntegerv, "glGetIntegerv") &&
                load_fn(GetBooleanv, "glGetBooleanv") &&
                load_fn(IsEnabled, "glIsEnabled") &&
                load_fn(Enable, "glEnable") &&
                load_fn(Disable, "glDisable") &&
                load_fn(Viewport, "glViewport") &&
                load_fn(Scissor, "glScissor") &&
                load_fn(BlendFuncSeparate, "glBlendFuncSeparate") &&
                load_fn(ColorMask, "glColorMask") &&
                load_fn(ActiveTexture, "glActiveTexture") &&
                load_fn(BindTexture, "glBindTexture") &&
                load_fn(PixelStorei, "glPixelStorei") &&
                load_fn(UseProgram, "glUseProgram") &&
                load_fn(BindVertexArray, "glBindVertexArray") &&
                load_fn(BindBuffer, "glBindBuffer") &&
                load_fn(GenFramebuffers, "glGenFramebuffers") &&
                load_fn(DeleteFramebuffers, "glDeleteFramebuffers") &&
                load_fn(BindFramebuffer, "glBindFramebuffer") &&
                load_fn(FramebufferTexture2D, "glFramebufferTexture2D") &&
                load_fn(CheckFramebufferStatus, "glCheckFramebufferStatus");
    }

    bool has_current_context() const {
        return wglGetCurrentContext && wglGetCurrentContext() != nullptr;
    }
};

// Preserves Godot's GLES3 OpenGL 3.3 state across libmpv OpenGL calls.
struct GlStateGuard {
    const GlProcs &gl;
    GLint draw_fbo = 0;
    GLint read_fbo = 0;
    GLint viewport[4] = {0, 0, 0, 0};
    GLint scissor_box[4] = {0, 0, 0, 0};
    GLint blend_src_rgb = 0;
    GLint blend_dst_rgb = 0;
    GLint blend_src_alpha = 0;
    GLint blend_dst_alpha = 0;
    GLboolean color_mask[4] = {1, 1, 1, 1};
    GLint program = 0;
    GLint vao = 0;
    GLint active_texture = IPLAY_GL_TEXTURE0;
    GLint texture_2d = 0;
    GLint array_buf = 0;
    GLint element_buf = 0;
    GLint unpack_buf = 0;
    GLint pack_buf = 0;
    GLint unpack_align = 4;
    GLint pack_align = 4;
    GLboolean scissor_enabled = 0;
    GLboolean blend_enabled = 0;
    GLboolean depth_enabled = 0;
    GLboolean stencil_enabled = 0;
    GLboolean cull_enabled = 0;
    GLboolean dither_enabled = 1;

    explicit GlStateGuard(const GlProcs &procs) : gl(procs) {
        gl.GetIntegerv(IPLAY_GL_DRAW_FRAMEBUFFER_BINDING, &draw_fbo);
        gl.GetIntegerv(IPLAY_GL_READ_FRAMEBUFFER_BINDING, &read_fbo);
        gl.GetIntegerv(IPLAY_GL_VIEWPORT, viewport);
        gl.GetIntegerv(IPLAY_GL_SCISSOR_BOX, scissor_box);
        gl.GetIntegerv(IPLAY_GL_BLEND_SRC_RGB, &blend_src_rgb);
        gl.GetIntegerv(IPLAY_GL_BLEND_DST_RGB, &blend_dst_rgb);
        gl.GetIntegerv(IPLAY_GL_BLEND_SRC_ALPHA, &blend_src_alpha);
        gl.GetIntegerv(IPLAY_GL_BLEND_DST_ALPHA, &blend_dst_alpha);
        gl.GetBooleanv(IPLAY_GL_COLOR_WRITEMASK, color_mask);
        gl.GetIntegerv(IPLAY_GL_CURRENT_PROGRAM, &program);
        gl.GetIntegerv(IPLAY_GL_VERTEX_ARRAY_BINDING, &vao);
        gl.GetIntegerv(IPLAY_GL_ACTIVE_TEXTURE, &active_texture);
        gl.GetIntegerv(IPLAY_GL_TEXTURE_BINDING_2D, &texture_2d);
        gl.GetIntegerv(IPLAY_GL_ARRAY_BUFFER_BINDING, &array_buf);
        gl.GetIntegerv(IPLAY_GL_ELEMENT_ARRAY_BUFFER_BINDING, &element_buf);
        gl.GetIntegerv(IPLAY_GL_PIXEL_UNPACK_BUFFER_BINDING, &unpack_buf);
        gl.GetIntegerv(IPLAY_GL_PIXEL_PACK_BUFFER_BINDING, &pack_buf);
        gl.GetIntegerv(IPLAY_GL_UNPACK_ALIGNMENT, &unpack_align);
        gl.GetIntegerv(IPLAY_GL_PACK_ALIGNMENT, &pack_align);
        scissor_enabled = gl.IsEnabled(IPLAY_GL_SCISSOR_TEST);
        blend_enabled = gl.IsEnabled(IPLAY_GL_BLEND);
        depth_enabled = gl.IsEnabled(IPLAY_GL_DEPTH_TEST);
        stencil_enabled = gl.IsEnabled(IPLAY_GL_STENCIL_TEST);
        cull_enabled = gl.IsEnabled(IPLAY_GL_CULL_FACE);
        dither_enabled = gl.IsEnabled(IPLAY_GL_DITHER);

        // Give mpv clean OpenGL defaults before rendering.
        gl.Disable(IPLAY_GL_SCISSOR_TEST);
        gl.Disable(IPLAY_GL_DEPTH_TEST);
        gl.Disable(IPLAY_GL_STENCIL_TEST);
        gl.Disable(IPLAY_GL_CULL_FACE);
        gl.Disable(IPLAY_GL_BLEND);
        gl.ColorMask(IPLAY_GL_TRUE, IPLAY_GL_TRUE, IPLAY_GL_TRUE, IPLAY_GL_TRUE);
        gl.BindBuffer(IPLAY_GL_PIXEL_UNPACK_BUFFER, 0);
        gl.BindBuffer(IPLAY_GL_PIXEL_PACK_BUFFER, 0);
        gl.PixelStorei(IPLAY_GL_UNPACK_ALIGNMENT, 4);
    }

    ~GlStateGuard() {
        gl.BindFramebuffer(IPLAY_GL_DRAW_FRAMEBUFFER, static_cast<GLuint>(draw_fbo));
        gl.BindFramebuffer(IPLAY_GL_READ_FRAMEBUFFER, static_cast<GLuint>(read_fbo));
        gl.UseProgram(static_cast<GLuint>(program));
        gl.BindVertexArray(static_cast<GLuint>(vao));
        gl.BindBuffer(IPLAY_GL_ARRAY_BUFFER, static_cast<GLuint>(array_buf));
        gl.BindBuffer(IPLAY_GL_ELEMENT_ARRAY_BUFFER, static_cast<GLuint>(element_buf));
        gl.BindBuffer(IPLAY_GL_PIXEL_UNPACK_BUFFER, static_cast<GLuint>(unpack_buf));
        gl.BindBuffer(IPLAY_GL_PIXEL_PACK_BUFFER, static_cast<GLuint>(pack_buf));
        gl.ActiveTexture(static_cast<GLenum>(active_texture));
        gl.BindTexture(IPLAY_GL_TEXTURE_2D, static_cast<GLuint>(texture_2d));
        gl.Viewport(viewport[0], viewport[1], viewport[2], viewport[3]);
        gl.Scissor(scissor_box[0], scissor_box[1], scissor_box[2], scissor_box[3]);
        gl.BlendFuncSeparate(
                static_cast<GLenum>(blend_src_rgb), static_cast<GLenum>(blend_dst_rgb),
                static_cast<GLenum>(blend_src_alpha), static_cast<GLenum>(blend_dst_alpha));
        gl.ColorMask(color_mask[0], color_mask[1], color_mask[2], color_mask[3]);
        gl.PixelStorei(IPLAY_GL_UNPACK_ALIGNMENT, unpack_align);
        gl.PixelStorei(IPLAY_GL_PACK_ALIGNMENT, pack_align);
        (scissor_enabled ? gl.Enable : gl.Disable)(IPLAY_GL_SCISSOR_TEST);
        (blend_enabled ? gl.Enable : gl.Disable)(IPLAY_GL_BLEND);
        (depth_enabled ? gl.Enable : gl.Disable)(IPLAY_GL_DEPTH_TEST);
        (stencil_enabled ? gl.Enable : gl.Disable)(IPLAY_GL_STENCIL_TEST);
        (cull_enabled ? gl.Enable : gl.Disable)(IPLAY_GL_CULL_FACE);
        (dither_enabled ? gl.Enable : gl.Disable)(IPLAY_GL_DITHER);
    }
};

} // namespace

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
    bool use_opengl = false;
    uint64_t decode_generation = 0;
    String error;
    String shader_dir;

    GlProcs gl;
    GLuint gl_fbo = 0;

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

    static constexpr int sw_max_render_edge = 1920;
    static constexpr double sw_max_render_pixels = 1920.0 * 1080.0;
    static constexpr int gl_max_render_edge = 3840;
    static constexpr double gl_max_render_pixels = 3840.0 * 2160.0;
    int viewport_width = 960;
    int viewport_height = 540;
    int render_width = 0;
    int render_height = 0;
    bool size_dirty = false;
    bool frame_dirty = false;
    String enhance_mode = "off";
    std::vector<uint8_t> pixels;
    PackedByteArray rgba;

    std::mutex proc_mutex;
    HANDLE child_job = nullptr;
    std::unordered_map<int64_t, HANDLE> child_procs;

    void ensure_child_job_locked() {
        if (child_job) {
            return;
        }
        HANDLE job = CreateJobObjectW(nullptr, nullptr);
        if (!job) {
            return;
        }
        JOBOBJECT_EXTENDED_LIMIT_INFORMATION info{};
        info.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
        if (SetInformationJobObject(job, JobObjectExtendedLimitInformation, &info, sizeof(info))) {
            child_job = job;
        } else {
            CloseHandle(job);
        }
    }

    void terminate_all_children() {
        std::lock_guard<std::mutex> lock(proc_mutex);
        for (auto &entry : child_procs) {
            if (entry.second) {
                TerminateProcess(entry.second, 0);
                CloseHandle(entry.second);
            }
        }
        child_procs.clear();
        if (child_job) {
            CloseHandle(child_job);
            child_job = nullptr;
        }
    }

    static bool create_hidden_process(const String &executable, const PackedStringArray &args,
            const String &working_dir, PROCESS_INFORMATION &pi) {
        const std::wstring exe_w = utf8_to_wide(executable);
        if (exe_w.empty()) {
            return false;
        }
        std::wstring cmd_w = build_win32_cmdline(exe_w, args);
        const std::wstring cwd_w = utf8_to_wide(working_dir);
        SECURITY_ATTRIBUTES sa{};
        sa.nLength = sizeof(sa);
        sa.bInheritHandle = TRUE;
        HANDLE nul_in = CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE,
                &sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        HANDLE nul_out = CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE,
                &sa, OPEN_EXISTING, FILE_ATTRIBUTE_NORMAL, nullptr);
        STARTUPINFOW si{};
        si.cb = sizeof(si);
        si.dwFlags = STARTF_USESHOWWINDOW;
        si.wShowWindow = SW_HIDE;
        BOOL inherit = FALSE;
        if (nul_in != INVALID_HANDLE_VALUE && nul_out != INVALID_HANDLE_VALUE) {
            si.dwFlags |= STARTF_USESTDHANDLES;
            si.hStdInput = nul_in;
            si.hStdOutput = nul_out;
            si.hStdError = nul_out;
            inherit = TRUE;
        }
        pi = {};
        const BOOL ok = CreateProcessW(
                exe_w.c_str(),
                cmd_w.data(),
                nullptr,
                nullptr,
                inherit,
                CREATE_NO_WINDOW | CREATE_UNICODE_ENVIRONMENT,
                nullptr,
                cwd_w.empty() ? nullptr : cwd_w.c_str(),
                &si,
                &pi);
        if (nul_in != INVALID_HANDLE_VALUE) {
            CloseHandle(nul_in);
        }
        if (nul_out != INVALID_HANDLE_VALUE) {
            CloseHandle(nul_out);
        }
        return ok != FALSE;
    }

    static void *mpv_get_proc_address(void *ctx, const char *name) {
        const auto *self = static_cast<const IplayMedia *>(ctx);
        return self ? self->gl.lookup(name) : nullptr;
    }

    template <class Pointer>
    bool resolve(Pointer &target, const char *name) {
        target = reinterpret_cast<Pointer>(GetProcAddress(library, name));
        return target != nullptr;
    }

    void close() {
        terminate_all_children();
        if (renderer) {
            if (use_opengl) {
                if (gl.has_current_context()) {
                    GlStateGuard guard(gl);
                    mpv_render_context_free_fn(renderer);
                }
            } else {
                mpv_render_context_free_fn(renderer);
            }
            renderer = nullptr;
        }
        if (gl_fbo != 0) {
            if (gl.has_current_context() && gl.DeleteFramebuffers) {
                gl.DeleteFramebuffers(1, &gl_fbo);
            }
            gl_fbo = 0;
        }
        if (player) {
            mpv_terminate_destroy_fn(player);
            player = nullptr;
        }
        if (library) {
            FreeLibrary(library);
            library = nullptr;
        }
        use_opengl = false;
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

    const char *hardware_decoder() const {
        // CUDA can pass NVIDIA frames to OpenGL without a system-memory round trip.
        // Other devices and unsupported files still have the copy-back path.
        return use_opengl ? "nvdec,auto-copy" : "auto-copy";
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
        const int max_edge = use_opengl ? gl_max_render_edge : sw_max_render_edge;
        const double max_pixels = use_opengl ? gl_max_render_pixels : sw_max_render_pixels;

        // In OpenGL mode, render at physical viewport resolution so GPU scalers and
        // spatial super-resolution shaders (Spline36/EWA-Lanczos/FSR/CAS) upscale directly
        // to HiDPI pixels. In SW fallback mode, never upscale past source 1.0x on CPU.
        double scale = 1.0;
        if (viewport_width > 0 && viewport_height > 0) {
            const double fit = std::min(static_cast<double>(viewport_width) / dw,
                                        static_cast<double>(viewport_height) / dh);
            scale = use_opengl ? fit : std::min(1.0, fit);
        }
        scale = std::min(scale, std::min(static_cast<double>(max_edge) / dw,
                                         static_cast<double>(max_edge) / dh));
        const double total_pixels = (dw * scale) * (dh * scale);
        if (total_pixels > max_pixels) {
            scale *= std::sqrt(max_pixels / total_pixels);
        }
        auto align_even = [max_edge](double v) -> int {
            const int rounded = static_cast<int>(std::lround(v * 0.5)) * 2;
            return std::clamp(rounded, 2, max_edge);
        };
        out_w = align_even(dw * scale);
        out_h = align_even(dh * scale);
        return true;
    }

    void set_gl_shaders(const std::vector<const char *> &names) {
        const char *clear_args[] = {"change-list", "glsl-shaders", "clr", "", nullptr};
        mpv_command_fn(player, clear_args);
        if (shader_dir.is_empty()) {
            return;
        }
        for (const char *filename : names) {
            const String full = shader_dir.path_join(String(filename));
            if (!FileAccess::file_exists(full)) {
                continue;
            }
            const CharString utf8 = full.utf8();
            const char *append_args[] = {"change-list", "glsl-shaders", "append", utf8.get_data(), nullptr};
            mpv_command_fn(player, append_args);
        }
    }

    String apply_gl_enhance_mode(const String &mode) {
        auto set_prop = [this](const char *name, const char *val) -> int {
            return mpv_set_property_string_fn(player, name, val);
        };
        if (mode == "off") {
            set_prop("scale", "spline36");
            set_prop("deband", "no");
            set_prop("contrast", "0");
            set_prop("saturation", "0");
            set_prop("gamma", "0");
            set_prop("brightness", "0");
            set_prop("sharpen", "0");
            set_gl_shaders({});
        } else if (mode == "clear") {
            set_prop("scale", "ewa_lanczossharp");
            set_prop("deband", "yes");
            set_prop("deband-iterations", "2");
            set_prop("deband-threshold", "48");
            set_prop("deband-range", "16");
            set_prop("deband-grain", "12");
            set_prop("contrast", "0");
            set_prop("saturation", "0");
            set_prop("gamma", "0");
            set_prop("brightness", "0");
            set_prop("sharpen", "0");
            set_gl_shaders({"cas.glsl"});
        } else if (mode == "cinema") {
            set_prop("scale", "ewa_lanczossharp");
            set_prop("deband", "yes");
            set_prop("deband-iterations", "2");
            set_prop("deband-threshold", "48");
            set_prop("deband-range", "16");
            set_prop("deband-grain", "12");
            set_prop("contrast", "6");
            set_prop("saturation", "10");
            set_prop("gamma", "2");
            set_prop("brightness", "0");
            set_prop("sharpen", "0");
            set_gl_shaders({"cas.glsl"});
        } else if (mode == "super") {
            set_prop("scale", "ewa_lanczossharp");
            set_prop("deband", "yes");
            set_prop("deband-iterations", "2");
            set_prop("deband-threshold", "48");
            set_prop("deband-range", "16");
            set_prop("deband-grain", "10");
            set_prop("contrast", "0");
            set_prop("saturation", "0");
            set_prop("gamma", "0");
            set_prop("brightness", "0");
            set_prop("sharpen", "0");
            set_gl_shaders({"ravu-lite-ar-r3.hook"});
        } else if (mode == "soft") {
            set_prop("scale", "spline36");
            set_prop("deband", "yes");
            set_prop("deband-iterations", "2");
            set_prop("deband-threshold", "64");
            set_prop("deband-range", "16");
            set_prop("deband-grain", "8");
            set_prop("contrast", "-2");
            set_prop("saturation", "-8");
            set_prop("gamma", "-2");
            set_prop("brightness", "-3");
            set_prop("sharpen", "0");
            set_gl_shaders({});
        } else {
            return "不支持的画质增强模式。";
        }
        return {};
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("start", "app_directory", "silent"), &IplayMedia::start);
        ClassDB::bind_method(D_METHOD("shutdown"), &IplayMedia::shutdown);
        ClassDB::bind_method(D_METHOD("is_opengl"), &IplayMedia::is_opengl);
        ClassDB::bind_method(D_METHOD("set_shader_directory", "path"), &IplayMedia::set_shader_directory);
        ClassDB::bind_method(D_METHOD("open_file", "path", "paused"), &IplayMedia::open_file, DEFVAL(false));
        ClassDB::bind_method(D_METHOD("stop"), &IplayMedia::stop);
        ClassDB::bind_method(D_METHOD("toggle_pause"), &IplayMedia::toggle_pause);
        ClassDB::bind_method(D_METHOD("seek", "seconds"), &IplayMedia::seek);
        ClassDB::bind_method(D_METHOD("step_frame", "forward"), &IplayMedia::step_frame);
        ClassDB::bind_method(D_METHOD("set_hardware_decoding", "enabled"), &IplayMedia::set_hardware_decoding);
        ClassDB::bind_method(D_METHOD("set_enhance_mode", "mode"), &IplayMedia::set_enhance_mode);
        ClassDB::bind_method(D_METHOD("set_viewport_size", "width", "height"), &IplayMedia::set_viewport_size);
        ClassDB::bind_method(D_METHOD("prepare_gl_frame"), &IplayMedia::prepare_gl_frame);
        ClassDB::bind_method(D_METHOD("render_gl_frame", "gl_texture_id", "width", "height"), &IplayMedia::render_gl_frame);
        ClassDB::bind_method(D_METHOD("snapshot"), &IplayMedia::snapshot);
        ClassDB::bind_method(D_METHOD("next_frame"), &IplayMedia::next_frame);
        ClassDB::bind_method(D_METHOD("spawn_hidden", "executable", "args", "working_dir"), &IplayMedia::spawn_hidden);
        ClassDB::bind_method(D_METHOD("is_process_alive", "pid"), &IplayMedia::is_process_alive);
        ClassDB::bind_method(D_METHOD("terminate_process", "pid"), &IplayMedia::terminate_process);
        ClassDB::bind_method(D_METHOD("run_hidden_sync", "executable", "args", "working_dir", "timeout_ms"), &IplayMedia::run_hidden_sync);
    }

public:
    ~IplayMedia() override { close(); }

    void shutdown() { close(); }

    int64_t spawn_hidden(const String &executable, const PackedStringArray &args, const String &working_dir) {
        PROCESS_INFORMATION pi{};
        if (!create_hidden_process(executable, args, working_dir, pi)) {
            return 0;
        }
        CloseHandle(pi.hThread);
        const int64_t pid = static_cast<int64_t>(pi.dwProcessId);
        {
            std::lock_guard<std::mutex> lock(proc_mutex);
            ensure_child_job_locked();
            if (child_job) {
                AssignProcessToJobObject(child_job, pi.hProcess);
            }
            auto it = child_procs.find(pid);
            if (it != child_procs.end() && it->second) {
                CloseHandle(it->second);
            }
            child_procs[pid] = pi.hProcess;
        }
        return pid;
    }

    bool is_process_alive(int64_t pid) {
        if (pid <= 0) {
            return false;
        }
        std::lock_guard<std::mutex> lock(proc_mutex);
        auto it = child_procs.find(pid);
        if (it == child_procs.end() || !it->second) {
            return false;
        }
        const DWORD wait_res = WaitForSingleObject(it->second, 0);
        if (wait_res == WAIT_TIMEOUT) {
            return true;
        }
        CloseHandle(it->second);
        child_procs.erase(it);
        return false;
    }

    void terminate_process(int64_t pid) {
        if (pid <= 0) {
            return;
        }
        HANDLE handle = nullptr;
        {
            std::lock_guard<std::mutex> lock(proc_mutex);
            auto it = child_procs.find(pid);
            if (it != child_procs.end()) {
                handle = it->second;
                child_procs.erase(it);
            }
        }
        if (handle) {
            TerminateProcess(handle, 0);
            WaitForSingleObject(handle, 1000);
            CloseHandle(handle);
        }
    }

    int run_hidden_sync(const String &executable, const PackedStringArray &args,
            const String &working_dir, int timeout_ms) {
        PROCESS_INFORMATION pi{};
        if (!create_hidden_process(executable, args, working_dir, pi)) {
            return -1;
        }
        CloseHandle(pi.hThread);
        const DWORD wait_ms = timeout_ms > 0 ? static_cast<DWORD>(timeout_ms) : 15000U;
        const DWORD wait_res = WaitForSingleObject(pi.hProcess, wait_ms);
        if (wait_res == WAIT_TIMEOUT) {
            TerminateProcess(pi.hProcess, 1);
            WaitForSingleObject(pi.hProcess, 1000);
            CloseHandle(pi.hProcess);
            return -2;
        }
        DWORD exit_code = 1;
        GetExitCodeProcess(pi.hProcess, &exit_code);
        CloseHandle(pi.hProcess);
        return static_cast<int>(exit_code);
    }

    bool is_opengl() const { return use_opengl; }

    void set_shader_directory(const String &path) {
        shader_dir = path;
    }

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
            {"scale", "spline36"}, {"cscale", "spline36"}, {"dscale", "mitchell"},
            {"correct-downscaling", "yes"}, {"sigmoid-upscaling", "yes"},
            {"tone-mapping", "bt.2390"}, {"hdr-compute-peak", "yes"}, {"deband", "no"},
            {"hwdec", silent ? "no" : "auto-copy"}, {"load-unsafe-playlists", "no"},
            {"save-position-on-quit", "no"}, {"resume-playback", "no"}, {"autoload-files", "no"},
            {"load-scripts", "no"}, {"osc", "no"}, {"ytdl", "no"},
        };
        for (const auto &option : options) {
            const int code = mpv_set_option_string_fn(player, option[0], option[1]);
            const bool optional_switch = code == MPV_ERROR_OPTION_NOT_FOUND &&
                    (String(option[0]) == "load-scripts" || String(option[0]) == "osc" ||
                            String(option[0]) == "ytdl");
            if (code < 0 && !optional_switch) {
                const String reason = String(option[0]) + ": " + describe(code);
                close();
                return reason;
            }
        }
        if (silent) {
            mpv_set_option_string_fn(player, "ao", "null");
        }
        int code = mpv_initialize_fn(player);
        if (code < 0) {
            const String reason = describe(code);
            close();
            return reason;
        }

        // Prefer OpenGL GPU rendering when an active WGL context is present; fall back to SW in headless/no-GL mode.
        use_opengl = false;
        if (!silent && gl.init()) {
            GlStateGuard guard(gl);
            mpv_opengl_init_params gl_init{};
            gl_init.get_proc_address = &IplayMedia::mpv_get_proc_address;
            gl_init.get_proc_address_ctx = this;
            char api[] = MPV_RENDER_API_TYPE_OPENGL;
            mpv_render_param params[] = {
                {MPV_RENDER_PARAM_API_TYPE, api},
                {MPV_RENDER_PARAM_OPENGL_INIT_PARAMS, &gl_init},
                {MPV_RENDER_PARAM_INVALID, nullptr},
            };
            if (mpv_render_context_create_fn(&renderer, player, params) >= 0 && renderer != nullptr) {
                gl.GenFramebuffers(1, &gl_fbo);
                if (gl_fbo != 0) {
                    use_opengl = true;
                } else {
                    mpv_render_context_free_fn(renderer);
                    renderer = nullptr;
                }
            }
        }

        if (!use_opengl) {
            char api[] = MPV_RENDER_API_TYPE_SW;
            mpv_render_param params[] = {
                {MPV_RENDER_PARAM_API_TYPE, api},
                {MPV_RENDER_PARAM_INVALID, nullptr},
            };
            code = mpv_render_context_create_fn(&renderer, player, params);
            if (code < 0) {
                const String reason = describe(code);
                close();
                return reason;
            }
        }

        hwdec_enabled = !silent;
        if (hwdec_enabled && use_opengl) {
            mpv_set_property_string_fn(player, "hwdec", hardware_decoder());
        }
        decode_generation = 0;
        render_width = 0;
        render_height = 0;
        size_dirty = false;
        frame_dirty = false;
        enhance_mode = "off";
        return {};
    }

    String open_file(const String &path, bool paused = false) {
        if (!player) {
            return "播放内核未就绪。";
        }
        const CharString filename = path.utf8();
        const char *pause[] = {"set", "pause", paused ? "yes" : "no", nullptr};
        const int pause_code = mpv_command_fn(player, pause);
        if (pause_code < 0) {
            return describe(pause_code);
        }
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
        frame_dirty = false;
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
        frame_dirty = false;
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
        const int code = mpv_set_property_string_fn(player, "hwdec", enabled ? hardware_decoder() : "no");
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
        if (use_opengl) {
            const String err = apply_gl_enhance_mode(mode);
            if (!err.is_empty()) {
                return err;
            }
            enhance_mode = mode;
            frame_dirty = true;
            return {};
        }

        const char *vf_spec = nullptr;
        if (mode == "off") {
            vf_spec = "";
        } else if (mode == "clear") {
            vf_spec = "lavfi=[deband=1thr=0.018:2thr=0.018:3thr=0.018:range=16:blur=1,cas=strength=0.45:planes=1]";
        } else if (mode == "cinema") {
            vf_spec = "lavfi=[deband=1thr=0.018:2thr=0.018:3thr=0.018:range=16:blur=1,lutyuv=y=clip((val-(minval+maxval)/2)*1.08+(minval+maxval)/2),hue=s=1.12,cas=strength=0.50:planes=1]";
        } else if (mode == "super") {
            vf_spec = "lavfi=[deband=1thr=0.018:2thr=0.018:3thr=0.018:range=16:blur=1,cas=strength=0.65:planes=1]";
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
        state["renderer"] = use_opengl ? "OpenGL" : "软件渲染";
        state["video_drops"] = has_video ? integer("frame-drop-count") : int64_t(0);
        state["hwdec_fallback"] = hwdec_fallback;
        state["hwdec_generation"] = static_cast<int64_t>(decode_generation);
        state["enhance_mode"] = enhance_mode;
        state["renderer"] = use_opengl ? String("opengl") : String("sw");
        return state;
    }

    Vector2i prepare_gl_frame() {
        if (!use_opengl || !renderer || !loaded) {
            return Vector2i(0, 0);
        }
        const uint64_t update_flags = mpv_render_context_update_fn(renderer);
        const bool has_new_frame = (update_flags & MPV_RENDER_UPDATE_FRAME) != 0;
        if (!has_new_frame && !size_dirty && !frame_dirty) {
            return Vector2i(0, 0);
        }
        int target_w = 0;
        int target_h = 0;
        if (!compute_render_size(target_w, target_h)) {
            return Vector2i(0, 0);
        }
        if (!has_new_frame && !frame_dirty && target_w == render_width && target_h == render_height) {
            size_dirty = false;
            return Vector2i(0, 0);
        }
        return Vector2i(target_w, target_h);
    }

    bool render_gl_frame(int64_t gl_texture_id, int target_w, int target_h) {
        if (!use_opengl || !renderer || !loaded || gl_fbo == 0 || gl_texture_id <= 0 ||
                target_w < 2 || target_h < 2 || !gl.has_current_context()) {
            return false;
        }
        GlStateGuard guard(gl);
        gl.BindFramebuffer(IPLAY_GL_FRAMEBUFFER, gl_fbo);
        gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                IPLAY_GL_TEXTURE_2D, static_cast<GLuint>(gl_texture_id), 0);
        if (gl.CheckFramebufferStatus(IPLAY_GL_FRAMEBUFFER) != IPLAY_GL_FRAMEBUFFER_COMPLETE) {
            gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                    IPLAY_GL_TEXTURE_2D, 0, 0);
            return false;
        }

        mpv_opengl_fbo fbo_param{};
        fbo_param.fbo = static_cast<int>(gl_fbo);
        fbo_param.w = target_w;
        fbo_param.h = target_h;
        fbo_param.internal_format = static_cast<int>(IPLAY_GL_RGBA8);
        int flip_y = 0;
        int no_wait = 0;
        mpv_render_param params[] = {
            {MPV_RENDER_PARAM_OPENGL_FBO, &fbo_param},
            {MPV_RENDER_PARAM_FLIP_Y, &flip_y},
            {MPV_RENDER_PARAM_BLOCK_FOR_TARGET_TIME, &no_wait},
            {MPV_RENDER_PARAM_INVALID, nullptr},
        };
        const int code = mpv_render_context_render_fn(renderer, params);
        gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                IPLAY_GL_TEXTURE_2D, 0, 0);
        if (code < 0) {
            return false;
        }
        render_width = target_w;
        render_height = target_h;
        size_dirty = false;
        frame_dirty = false;
        return true;
    }

    Ref<Image> next_frame() {
        if (use_opengl || !renderer || !loaded) {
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
