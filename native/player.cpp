#include <godot_cpp/classes/file_access.hpp>
#include <godot_cpp/classes/image.hpp>
#include <godot_cpp/classes/ref_counted.hpp>
#include <godot_cpp/core/class_db.hpp>
#include <godot_cpp/godot.hpp>
#include <godot_cpp/variant/array.hpp>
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
#include <d3d12.h>
#include <d3d11_4.h>
#include <dxgi1_4.h>
#include <roapi.h>
#include <windows.foundation.h>
#include <windows.graphics.capture.h>
#include <windows.graphics.capture.interop.h>
#include <windows.graphics.directx.direct3d11.h>
#include <windows.graphics.directx.direct3d11.interop.h>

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

constexpr int IPLAY_WGL_CONTEXT_MAJOR_VERSION_ARB = 0x2091;
constexpr int IPLAY_WGL_CONTEXT_MINOR_VERSION_ARB = 0x2092;
constexpr int IPLAY_WGL_CONTEXT_PROFILE_MASK_ARB = 0x9126;
constexpr int IPLAY_WGL_CONTEXT_CORE_PROFILE_BIT_ARB = 0x00000001;
constexpr GLenum IPLAY_WGL_ACCESS_WRITE_DISCARD_NV = 0x0002;

struct GlProcs {
    HMODULE opengl32 = nullptr;
    bool owns_opengl32 = false;

    HGLRC(WINAPI *wglGetCurrentContext)() = nullptr;
    HDC(WINAPI *wglGetCurrentDC)() = nullptr;
    HGLRC(WINAPI *wglCreateContext)(HDC) = nullptr;
    BOOL(WINAPI *wglDeleteContext)(HGLRC) = nullptr;
    BOOL(WINAPI *wglMakeCurrent)(HDC, HGLRC) = nullptr;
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
    void(APIENTRY *GenTextures)(GLsizei, GLuint *) = nullptr;
    void(APIENTRY *DeleteTextures)(GLsizei, const GLuint *) = nullptr;
    void(APIENTRY *PixelStorei)(GLenum, GLint) = nullptr;
    void(APIENTRY *UseProgram)(GLuint) = nullptr;
    void(APIENTRY *BindVertexArray)(GLuint) = nullptr;
    void(APIENTRY *BindBuffer)(GLenum, GLuint) = nullptr;
    void(APIENTRY *GenFramebuffers)(GLsizei, GLuint *) = nullptr;
    void(APIENTRY *DeleteFramebuffers)(GLsizei, const GLuint *) = nullptr;
    void(APIENTRY *BindFramebuffer)(GLenum, GLuint) = nullptr;
    void(APIENTRY *FramebufferTexture2D)(GLenum, GLenum, GLenum, GLuint, GLint) = nullptr;
    GLenum(APIENTRY *CheckFramebufferStatus)(GLenum) = nullptr;
    void(APIENTRY *Flush)() = nullptr;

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

    bool load_wgl(bool allow_load_library) {
        if (!opengl32) {
            opengl32 = GetModuleHandleW(L"opengl32.dll");
            if (!opengl32 && allow_load_library) {
                opengl32 = LoadLibraryW(L"opengl32.dll");
                owns_opengl32 = opengl32 != nullptr;
            }
        }
        if (!opengl32) {
            return false;
        }
        wglGetCurrentContext = reinterpret_cast<decltype(wglGetCurrentContext)>(
                GetProcAddress(opengl32, "wglGetCurrentContext"));
        wglGetCurrentDC = reinterpret_cast<decltype(wglGetCurrentDC)>(
                GetProcAddress(opengl32, "wglGetCurrentDC"));
        wglCreateContext = reinterpret_cast<decltype(wglCreateContext)>(
                GetProcAddress(opengl32, "wglCreateContext"));
        wglDeleteContext = reinterpret_cast<decltype(wglDeleteContext)>(
                GetProcAddress(opengl32, "wglDeleteContext"));
        wglMakeCurrent = reinterpret_cast<decltype(wglMakeCurrent)>(
                GetProcAddress(opengl32, "wglMakeCurrent"));
        wglGetProcAddress = reinterpret_cast<decltype(wglGetProcAddress)>(
                GetProcAddress(opengl32, "wglGetProcAddress"));
        return wglGetCurrentContext && wglGetCurrentDC && wglCreateContext &&
                wglDeleteContext && wglMakeCurrent && wglGetProcAddress;
    }

    bool load_gl_functions() {
        if (!has_current_context()) {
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
                load_fn(GenTextures, "glGenTextures") &&
                load_fn(DeleteTextures, "glDeleteTextures") &&
                load_fn(PixelStorei, "glPixelStorei") &&
                load_fn(UseProgram, "glUseProgram") &&
                load_fn(BindVertexArray, "glBindVertexArray") &&
                load_fn(BindBuffer, "glBindBuffer") &&
                load_fn(GenFramebuffers, "glGenFramebuffers") &&
                load_fn(DeleteFramebuffers, "glDeleteFramebuffers") &&
                load_fn(BindFramebuffer, "glBindFramebuffer") &&
                load_fn(FramebufferTexture2D, "glFramebufferTexture2D") &&
                load_fn(CheckFramebufferStatus, "glCheckFramebufferStatus") &&
                load_fn(Flush, "glFlush");
    }

    bool init() {
        return load_wgl(false) && load_gl_functions();
    }

    void release() {
        if (owns_opengl32 && opengl32) {
            FreeLibrary(opengl32);
        }
        opengl32 = nullptr;
        owns_opengl32 = false;
    }

    bool has_current_context() const {
        return wglGetCurrentContext && wglGetCurrentContext() != nullptr;
    }
};

// Zero-copy D3D12 <-> D3D11 <-> WGL OpenGL bridge for libmpv on Direct3D 12.
struct D3D12Interop {
    using CreateDXGIFactory1Fn = HRESULT(WINAPI *)(REFIID, void **);
    using D3D11CreateDeviceFn = HRESULT(WINAPI *)(
            IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT,
            const D3D_FEATURE_LEVEL *, UINT, UINT,
            ID3D11Device **, D3D_FEATURE_LEVEL *, ID3D11DeviceContext **);
    using WglCreateContextAttribsARBFn = HGLRC(WINAPI *)(HDC, HGLRC, const int *);
    using WglDXOpenDeviceNVFn = HANDLE(WINAPI *)(void *);
    using WglDXCloseDeviceNVFn = BOOL(WINAPI *)(HANDLE);
    using WglDXRegisterObjectNVFn = HANDLE(WINAPI *)(HANDLE, void *, GLuint, GLenum, GLenum);
    using WglDXUnregisterObjectNVFn = BOOL(WINAPI *)(HANDLE, HANDLE);
    using WglDXLockObjectsNVFn = BOOL(WINAPI *)(HANDLE, GLint, HANDLE *);
    using WglDXUnlockObjectsNVFn = BOOL(WINAPI *)(HANDLE, GLint, HANDLE *);

    HMODULE dxgi_dll = nullptr;
    HMODULE d3d11_dll = nullptr;
    ID3D12Device *d3d12_device = nullptr;
    ID3D12CommandQueue *d3d12_queue = nullptr;
    ID3D11Device *d3d11_device = nullptr;
    ID3D11Device1 *d3d11_device1 = nullptr;
    ID3D11Device5 *d3d11_device5 = nullptr;
    ID3D11DeviceContext *d3d11_ctx = nullptr;
    ID3D11DeviceContext4 *d3d11_ctx4 = nullptr;

    ID3D12Fence *d3d12_fence = nullptr;
    HANDLE fence_handle = nullptr;
    ID3D11Fence *d3d11_fence = nullptr;
    uint64_t fence_value = 0;

    HWND hwnd = nullptr;
    HDC hdc = nullptr;
    HGLRC hglrc = nullptr;
    HANDLE gl_dx_device = nullptr;

    WglDXOpenDeviceNVFn wglDXOpenDeviceNV = nullptr;
    WglDXCloseDeviceNVFn wglDXCloseDeviceNV = nullptr;
    WglDXRegisterObjectNVFn wglDXRegisterObjectNV = nullptr;
    WglDXUnregisterObjectNVFn wglDXUnregisterObjectNV = nullptr;
    WglDXLockObjectsNVFn wglDXLockObjectsNV = nullptr;
    WglDXUnlockObjectsNVFn wglDXUnlockObjectsNV = nullptr;

    ID3D12Resource *d3d12_tex = nullptr;
    HANDLE tex_shared_handle = nullptr;
    ID3D11Texture2D *d3d11_tex = nullptr;
    ID3D11Texture2D *d3d11_local_tex = nullptr;
    GLuint gl_tex = 0;
    HANDLE gl_dx_tex = nullptr;
    int tex_w = 0;
    int tex_h = 0;

    // Keep replaced D3D12 resources alive until Godot finishes sampling them.
    std::vector<ID3D12Resource *> retired_resources;

    bool make_current(const GlProcs &gl) const {
        if (!hdc || !hglrc || !gl.wglMakeCurrent || !gl.wglGetCurrentContext) {
            return false;
        }
        if (gl.wglGetCurrentContext() == hglrc) {
            return true;
        }
        return gl.wglMakeCurrent(hdc, hglrc) != FALSE;
    }

    bool init(GlProcs &gl, ID3D12Device *device, ID3D12CommandQueue *queue) {
        if (!device) {
            return false;
        }
        d3d12_device = device;
        d3d12_device->AddRef();
        if (queue) {
            d3d12_queue = queue;
            d3d12_queue->AddRef();
        }

        dxgi_dll = LoadLibraryW(L"dxgi.dll");
        d3d11_dll = LoadLibraryW(L"d3d11.dll");
        if (!dxgi_dll || !d3d11_dll) {
            shutdown(gl);
            return false;
        }
        auto create_factory = reinterpret_cast<CreateDXGIFactory1Fn>(
                GetProcAddress(dxgi_dll, "CreateDXGIFactory1"));
        auto create_d3d11 = reinterpret_cast<D3D11CreateDeviceFn>(
                GetProcAddress(d3d11_dll, "D3D11CreateDevice"));
        if (!create_factory || !create_d3d11) {
            shutdown(gl);
            return false;
        }

        IDXGIAdapter1 *adapter = nullptr;
        IDXGIFactory4 *factory = nullptr;
        if (SUCCEEDED(create_factory(__uuidof(IDXGIFactory4), reinterpret_cast<void **>(&factory))) && factory) {
            const LUID luid = d3d12_device->GetAdapterLuid();
            factory->EnumAdapterByLuid(luid, __uuidof(IDXGIAdapter1), reinterpret_cast<void **>(&adapter));
            factory->Release();
        }

        const D3D_FEATURE_LEVEL levels[] = {D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0};
        const D3D_DRIVER_TYPE driver_type = adapter ? D3D_DRIVER_TYPE_UNKNOWN : D3D_DRIVER_TYPE_HARDWARE;
        HRESULT hr = create_d3d11(
                adapter, driver_type, nullptr, D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                levels, 2, D3D11_SDK_VERSION, &d3d11_device, nullptr, &d3d11_ctx);
        if (adapter) {
            adapter->Release();
        }
        if (FAILED(hr) || !d3d11_device || !d3d11_ctx) {
            shutdown(gl);
            return false;
        }
        if (FAILED(d3d11_device->QueryInterface(__uuidof(ID3D11Device1), reinterpret_cast<void **>(&d3d11_device1))) ||
                !d3d11_device1) {
            shutdown(gl);
            return false;
        }

        // Optional shared fence for zero-CPU-wait GPU synchronization between D3D11 and D3D12.
        if (d3d12_queue &&
                SUCCEEDED(d3d11_device->QueryInterface(__uuidof(ID3D11Device5), reinterpret_cast<void **>(&d3d11_device5))) &&
                SUCCEEDED(d3d11_ctx->QueryInterface(__uuidof(ID3D11DeviceContext4), reinterpret_cast<void **>(&d3d11_ctx4)))) {
            if (SUCCEEDED(d3d12_device->CreateFence(0, D3D12_FENCE_FLAG_SHARED,
                    __uuidof(ID3D12Fence), reinterpret_cast<void **>(&d3d12_fence))) && d3d12_fence) {
                if (SUCCEEDED(d3d12_device->CreateSharedHandle(
                        d3d12_fence, nullptr, GENERIC_ALL, nullptr, &fence_handle)) && fence_handle) {
                    if (FAILED(d3d11_device5->OpenSharedFence(
                            fence_handle, __uuidof(ID3D11Fence), reinterpret_cast<void **>(&d3d11_fence)))) {
                        d3d11_fence = nullptr;
                    }
                }
            }
        }

        if (!gl.load_wgl(true)) {
            shutdown(gl);
            return false;
        }

        hwnd = CreateWindowExW(
                0, L"STATIC", L"iplay_gl_interop", WS_POPUP,
                0, 0, 1, 1, nullptr, nullptr, GetModuleHandleW(nullptr), nullptr);
        if (!hwnd) {
            shutdown(gl);
            return false;
        }
        hdc = GetDC(hwnd);
        if (!hdc) {
            shutdown(gl);
            return false;
        }

        PIXELFORMATDESCRIPTOR pfd{};
        pfd.nSize = sizeof(pfd);
        pfd.nVersion = 1;
        pfd.dwFlags = PFD_DRAW_TO_WINDOW | PFD_SUPPORT_OPENGL | PFD_DOUBLEBUFFER;
        pfd.iPixelType = PFD_TYPE_RGBA;
        pfd.cColorBits = 32;
        pfd.cAlphaBits = 8;
        pfd.iLayerType = PFD_MAIN_PLANE;
        const int pf = ChoosePixelFormat(hdc, &pfd);
        if (pf == 0 || !SetPixelFormat(hdc, pf, &pfd)) {
            shutdown(gl);
            return false;
        }

        HGLRC legacy = gl.wglCreateContext(hdc);
        if (!legacy || !gl.wglMakeCurrent(hdc, legacy)) {
            if (legacy) {
                gl.wglDeleteContext(legacy);
            }
            shutdown(gl);
            return false;
        }

        auto create_attribs = reinterpret_cast<WglCreateContextAttribsARBFn>(
                gl.lookup("wglCreateContextAttribsARB"));
        if (create_attribs) {
            const int attribs[] = {
                IPLAY_WGL_CONTEXT_MAJOR_VERSION_ARB, 3,
                IPLAY_WGL_CONTEXT_MINOR_VERSION_ARB, 3,
                IPLAY_WGL_CONTEXT_PROFILE_MASK_ARB, IPLAY_WGL_CONTEXT_CORE_PROFILE_BIT_ARB,
                0,
            };
            HGLRC core = create_attribs(hdc, nullptr, attribs);
            if (core && gl.wglMakeCurrent(hdc, core)) {
                gl.wglDeleteContext(legacy);
                hglrc = core;
            } else {
                if (core) {
                    gl.wglDeleteContext(core);
                }
                gl.wglMakeCurrent(hdc, legacy);
                hglrc = legacy;
            }
        } else {
            hglrc = legacy;
        }

        if (!gl.load_gl_functions() ||
                !gl.load_fn(wglDXOpenDeviceNV, "wglDXOpenDeviceNV") ||
                !gl.load_fn(wglDXCloseDeviceNV, "wglDXCloseDeviceNV") ||
                !gl.load_fn(wglDXRegisterObjectNV, "wglDXRegisterObjectNV") ||
                !gl.load_fn(wglDXUnregisterObjectNV, "wglDXUnregisterObjectNV") ||
                !gl.load_fn(wglDXLockObjectsNV, "wglDXLockObjectsNV") ||
                !gl.load_fn(wglDXUnlockObjectsNV, "wglDXUnlockObjectsNV")) {
            shutdown(gl);
            return false;
        }

        gl_dx_device = wglDXOpenDeviceNV(d3d11_device);
        if (!gl_dx_device) {
            shutdown(gl);
            return false;
        }
        return true;
    }

    void release_texture(const GlProcs &gl, bool defer_d3d12_release) {
        if (gl_dx_device && gl_dx_tex && wglDXUnregisterObjectNV) {
            if (make_current(gl)) {
                wglDXUnregisterObjectNV(gl_dx_device, gl_dx_tex);
            }
            gl_dx_tex = nullptr;
        }
        if (gl_tex != 0 && gl.DeleteTextures) {
            if (make_current(gl)) {
                gl.DeleteTextures(1, &gl_tex);
            }
            gl_tex = 0;
        }
        if (d3d11_local_tex) {
            d3d11_local_tex->Release();
            d3d11_local_tex = nullptr;
        }
        if (d3d11_tex) {
            d3d11_tex->Release();
            d3d11_tex = nullptr;
        }
        if (tex_shared_handle) {
            CloseHandle(tex_shared_handle);
            tex_shared_handle = nullptr;
        }
        if (d3d12_tex) {
            if (defer_d3d12_release) {
                retired_resources.push_back(d3d12_tex);
                if (retired_resources.size() > 4) {
                    retired_resources.front()->Release();
                    retired_resources.erase(retired_resources.begin());
                }
            } else {
                d3d12_tex->Release();
            }
            d3d12_tex = nullptr;
        }
        tex_w = 0;
        tex_h = 0;
    }

    int64_t ensure_texture(const GlProcs &gl, int width, int height) {
        if (!d3d12_device || !d3d11_device || !d3d11_device1 || !gl_dx_device || width < 2 || height < 2) {
            return 0;
        }
        if (d3d12_tex && d3d11_tex && d3d11_local_tex && gl_dx_tex && tex_w == width && tex_h == height) {
            return reinterpret_cast<int64_t>(d3d12_tex);
        }
        if (!make_current(gl)) {
            return 0;
        }
        release_texture(gl, true);

        D3D12_HEAP_PROPERTIES heap_props{};
        heap_props.Type = D3D12_HEAP_TYPE_DEFAULT;

        D3D12_RESOURCE_DESC desc{};
        desc.Dimension = D3D12_RESOURCE_DIMENSION_TEXTURE2D;
        desc.Width = static_cast<UINT64>(width);
        desc.Height = static_cast<UINT>(height);
        desc.DepthOrArraySize = 1;
        desc.MipLevels = 1;
        desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        desc.SampleDesc.Count = 1;
        desc.Layout = D3D12_TEXTURE_LAYOUT_UNKNOWN;
        desc.Flags = D3D12_RESOURCE_FLAG_ALLOW_RENDER_TARGET |
                D3D12_RESOURCE_FLAG_ALLOW_SIMULTANEOUS_ACCESS;

        if (FAILED(d3d12_device->CreateCommittedResource(
                &heap_props, D3D12_HEAP_FLAG_SHARED, &desc,
                D3D12_RESOURCE_STATE_COMMON, nullptr,
                __uuidof(ID3D12Resource), reinterpret_cast<void **>(&d3d12_tex))) || !d3d12_tex) {
            release_texture(gl, false);
            return 0;
        }
        if (FAILED(d3d12_device->CreateSharedHandle(
                d3d12_tex, nullptr, GENERIC_ALL, nullptr, &tex_shared_handle)) || !tex_shared_handle) {
            release_texture(gl, false);
            return 0;
        }
        if (FAILED(d3d11_device1->OpenSharedResource1(
                tex_shared_handle, __uuidof(ID3D11Texture2D),
                reinterpret_cast<void **>(&d3d11_tex))) || !d3d11_tex) {
            release_texture(gl, false);
            return 0;
        }

        // Register a native local D3D11 texture with WGL_NV_DX_interop2 (widely supported across
        // NVIDIA/AMD/Intel drivers), then GPU-copy it into the D3D12-shared D3D11 texture.
        D3D11_TEXTURE2D_DESC local_desc{};
        local_desc.Width = static_cast<UINT>(width);
        local_desc.Height = static_cast<UINT>(height);
        local_desc.MipLevels = 1;
        local_desc.ArraySize = 1;
        local_desc.Format = DXGI_FORMAT_R8G8B8A8_UNORM;
        local_desc.SampleDesc.Count = 1;
        local_desc.Usage = D3D11_USAGE_DEFAULT;
        local_desc.BindFlags = D3D11_BIND_RENDER_TARGET | D3D11_BIND_SHADER_RESOURCE;
        if (FAILED(d3d11_device->CreateTexture2D(&local_desc, nullptr, &d3d11_local_tex)) || !d3d11_local_tex) {
            release_texture(gl, false);
            return 0;
        }

        gl.GenTextures(1, &gl_tex);
        if (gl_tex == 0) {
            release_texture(gl, false);
            return 0;
        }
        gl_dx_tex = wglDXRegisterObjectNV(
                gl_dx_device, d3d11_local_tex, gl_tex, IPLAY_GL_TEXTURE_2D,
                IPLAY_WGL_ACCESS_WRITE_DISCARD_NV);
        if (!gl_dx_tex) {
            release_texture(gl, false);
            return 0;
        }
        tex_w = width;
        tex_h = height;
        return reinterpret_cast<int64_t>(d3d12_tex);
    }

    bool probe(const GlProcs &gl, GLuint fbo) {
        if (fbo == 0 || ensure_texture(gl, 64, 64) == 0) {
            return false;
        }
        bool ok = false;
        if (make_current(gl) && wglDXLockObjectsNV(gl_dx_device, 1, &gl_dx_tex)) {
            gl.BindFramebuffer(IPLAY_GL_FRAMEBUFFER, fbo);
            gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                    IPLAY_GL_TEXTURE_2D, gl_tex, 0);
            ok = gl.CheckFramebufferStatus(IPLAY_GL_FRAMEBUFFER) == IPLAY_GL_FRAMEBUFFER_COMPLETE;
            gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                    IPLAY_GL_TEXTURE_2D, 0, 0);
            gl.BindFramebuffer(IPLAY_GL_FRAMEBUFFER, 0);
            gl.Flush();
            wglDXUnlockObjectsNV(gl_dx_device, 1, &gl_dx_tex);
            if (ok && d3d11_ctx && d3d11_tex && d3d11_local_tex) {
                d3d11_ctx->CopyResource(d3d11_tex, d3d11_local_tex);
                sync_to_d3d12();
            }
        }
        release_texture(gl, false);
        return ok;
    }

    void copy_and_sync_to_d3d12() {
        if (d3d11_ctx && d3d11_tex && d3d11_local_tex) {
            d3d11_ctx->CopyResource(d3d11_tex, d3d11_local_tex);
        }
        sync_to_d3d12();
    }

    void sync_to_d3d12() {
        if (d3d11_ctx4 && d3d11_fence && d3d12_queue && d3d12_fence) {
            ++fence_value;
            d3d11_ctx4->Signal(d3d11_fence, fence_value);
            d3d11_ctx->Flush();
            d3d12_queue->Wait(d3d12_fence, fence_value);
        } else if (d3d11_ctx) {
            d3d11_ctx->Flush();
        }
    }

    void shutdown(GlProcs &gl) {
        release_texture(gl, false);
        for (ID3D12Resource *res : retired_resources) {
            if (res) {
                res->Release();
            }
        }
        retired_resources.clear();

        if (gl_dx_device && wglDXCloseDeviceNV) {
            if (make_current(gl)) {
                wglDXCloseDeviceNV(gl_dx_device);
            }
            gl_dx_device = nullptr;
        }
        if (hglrc && gl.wglMakeCurrent && gl.wglDeleteContext) {
            if (gl.wglGetCurrentContext && gl.wglGetCurrentContext() == hglrc) {
                gl.wglMakeCurrent(nullptr, nullptr);
            }
            gl.wglDeleteContext(hglrc);
            hglrc = nullptr;
        }
        if (hdc && hwnd) {
            ReleaseDC(hwnd, hdc);
            hdc = nullptr;
        }
        if (hwnd) {
            DestroyWindow(hwnd);
            hwnd = nullptr;
        }
        if (d3d11_fence) {
            d3d11_fence->Release();
            d3d11_fence = nullptr;
        }
        if (fence_handle) {
            CloseHandle(fence_handle);
            fence_handle = nullptr;
        }
        if (d3d12_fence) {
            d3d12_fence->Release();
            d3d12_fence = nullptr;
        }
        if (d3d11_ctx4) {
            d3d11_ctx4->Release();
            d3d11_ctx4 = nullptr;
        }
        if (d3d11_device5) {
            d3d11_device5->Release();
            d3d11_device5 = nullptr;
        }
        if (d3d11_device1) {
            d3d11_device1->Release();
            d3d11_device1 = nullptr;
        }
        if (d3d11_ctx) {
            d3d11_ctx->Release();
            d3d11_ctx = nullptr;
        }
        if (d3d11_device) {
            d3d11_device->Release();
            d3d11_device = nullptr;
        }
        if (d3d12_queue) {
            d3d12_queue->Release();
            d3d12_queue = nullptr;
        }
        if (d3d12_device) {
            d3d12_device->Release();
            d3d12_device = nullptr;
        }
        if (d3d11_dll) {
            FreeLibrary(d3d11_dll);
            d3d11_dll = nullptr;
        }
        if (dxgi_dll) {
            FreeLibrary(dxgi_dll);
            dxgi_dll = nullptr;
        }
        gl.release();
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
    bool use_d3d12 = false;
    uint64_t decode_generation = 0;
    String error;
    String shader_dir;

    GlProcs gl;
    D3D12Interop d3d12;
    GLuint gl_fbo = 0;

    bool is_gpu_renderer() const { return use_d3d12 || use_opengl; }

    const char *desired_hwdec() const {
        if (!hwdec_enabled) {
            return "no";
        }
        return is_gpu_renderer()
                ? "nvdec,d3d11va,dxva2,nvdec-copy,d3d11va-copy,d3d12va-copy,vulkan-copy,qsv-copy,dxva2-copy,auto-copy"
                : "d3d11va-copy,nvdec-copy,d3d12va-copy,vulkan-copy,qsv-copy,dxva2-copy,auto-copy";
    }

    // Resolve the client API as a single unit so a missing runtime becomes a UI error.
#define IPLAY_MPV_API(X) \
    X(mpv_client_api_version) X(mpv_create) X(mpv_initialize) \
    X(mpv_set_option_string) X(mpv_set_property_string) X(mpv_set_property_async) \
    X(mpv_command) X(mpv_command_async) X(mpv_command_ret) \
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
    double playback_speed = 1.0;
    double volume_level = 100.0;
    bool mute_enabled = false;
    String aspect_mode = "auto";
    int video_rotate = 0;
    bool video_flip_h = false;
    double sub_delay = 0.0;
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
            if (use_d3d12) {
                if (d3d12.make_current(gl)) {
                    mpv_render_context_free_fn(renderer);
                }
            } else if (use_opengl) {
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
            if (use_d3d12) {
                if (d3d12.make_current(gl) && gl.DeleteFramebuffers) {
                    gl.DeleteFramebuffers(1, &gl_fbo);
                }
            } else if (gl.has_current_context() && gl.DeleteFramebuffers) {
                gl.DeleteFramebuffers(1, &gl_fbo);
            }
            gl_fbo = 0;
        }
        if (use_d3d12) {
            d3d12.shutdown(gl);
        }
        if (player) {
            mpv_terminate_destroy_fn(player);
            player = nullptr;
        }
        if (library) {
            FreeLibrary(library);
            library = nullptr;
        }
        use_d3d12 = false;
        use_opengl = false;
        pixels.clear();
        rgba.resize(0);
        render_width = 0;
        render_height = 0;
        size_dirty = false;
        frame_dirty = false;
        enhance_mode = "off";
        playback_speed = 1.0;
        volume_level = 100.0;
        mute_enabled = false;
        aspect_mode = "auto";
        video_rotate = 0;
        video_flip_h = false;
        sub_delay = 0.0;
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

    int set_prop_async(const char *name, const char *value) const {
        if (!player || !mpv_set_property_async_fn) {
            return MPV_ERROR_UNINITIALIZED;
        }
        const char *str = value ? value : "";
        return mpv_set_property_async_fn(player, 0, name, MPV_FORMAT_STRING, const_cast<char **>(&str));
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
        const bool gpu = is_gpu_renderer();
        const int max_edge = gpu ? gl_max_render_edge : sw_max_render_edge;
        const double max_pixels = gpu ? gl_max_render_pixels : sw_max_render_pixels;

        // In GPU modes (D3D12/OpenGL), render at physical viewport resolution so GPU scalers and
        // spatial super-resolution shaders (RAVU/CAS/EWA-Lanczos) upscale directly to HiDPI pixels
        // and 8K sources downscale cleanly on GPU. In SW fallback mode, never upscale past 1.0x on CPU.
        double scale = 1.0;
        if (viewport_width > 0 && viewport_height > 0) {
            const double fit = std::min(static_cast<double>(viewport_width) / dw,
                                        static_cast<double>(viewport_height) / dh);
            scale = gpu ? fit : std::min(1.0, fit);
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
            set_prop("scale", "bilinear");
            set_prop("cscale", "bilinear");
            set_prop("dscale", "bilinear");
            set_prop("correct-downscaling", "no");
            set_prop("sigmoid-upscaling", "no");
            set_prop("deband", "no");
            set_prop("contrast", "0");
            set_prop("saturation", "0");
            set_prop("gamma", "0");
            set_prop("brightness", "0");
            set_prop("sharpen", "0");
            set_gl_shaders({});
        } else if (mode == "clear") {
            set_prop("scale", "ewa_lanczossharp");
            set_prop("cscale", "spline36");
            set_prop("dscale", "mitchell");
            set_prop("correct-downscaling", "yes");
            set_prop("sigmoid-upscaling", "yes");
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
            set_prop("cscale", "spline36");
            set_prop("dscale", "mitchell");
            set_prop("correct-downscaling", "yes");
            set_prop("sigmoid-upscaling", "yes");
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
            set_prop("cscale", "spline36");
            set_prop("dscale", "mitchell");
            set_prop("correct-downscaling", "yes");
            set_prop("sigmoid-upscaling", "yes");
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
            set_prop("cscale", "bilinear");
            set_prop("dscale", "bilinear");
            set_prop("correct-downscaling", "no");
            set_prop("sigmoid-upscaling", "no");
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
            return String::utf8("不支持的画质增强模式。");
        }
        return {};
    }

    String start_internal(const String &app_directory, bool silent,
            int64_t d3d12_device_ptr, int64_t d3d12_queue_ptr) {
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
            return String::utf8("无法加载 libmpv。请完整解压 Windows x64 播放器压缩包。");
        }
#define RESOLVE(name) if (!resolve(name##_fn, #name)) { close(); return String::utf8("libmpv 缺少 " #name); }
        IPLAY_MPV_API(RESOLVE)
#undef RESOLVE
        if (mpv_client_api_version_fn() >> 16 != 2) {
            close();
            return String::utf8("需要 libmpv Client API 2.x。");
        }
        player = mpv_create_fn();
        if (!player) {
            close();
            return String::utf8("无法创建播放实例。");
        }
        const char *options[][2] = {
            {"config", "no"}, {"terminal", "no"}, {"idle", "yes"}, {"vo", "libmpv"},
            {"sws-scaler", "lanczos"},
            {"scale", "bilinear"}, {"cscale", "bilinear"}, {"dscale", "bilinear"},
            {"correct-downscaling", "no"}, {"sigmoid-upscaling", "no"},
            {"tone-mapping", "bt.2390"}, {"hdr-compute-peak", "no"}, {"deband", "no"},
            {"vd-lavc-threads", "0"},
            {"ao", silent ? "null" : "wasapi,null"}, {"audio-fallback-to-null", "yes"},
            {"audio-pitch-correction", "yes"}, {"volume-max", "200"},
            {"sub-font-provider", silent ? "none" : "auto"}, {"sub-font", "Microsoft YaHei UI"},
            {"hwdec", silent ? "no" : "auto-copy"}, {"hwdec-codecs", "all"},
            {"load-unsafe-playlists", "no"},
            {"save-position-on-quit", "no"}, {"resume-playback", "no"}, {"autoload-files", "no"},
            {"load-scripts", "no"}, {"osc", "no"}, {"ytdl", "no"},
        };
        for (const auto &option : options) {
            const int code = mpv_set_option_string_fn(player, option[0], option[1]);
            const String opt_name(option[0]);
            const bool optional_switch = (opt_name == "sub-font-provider") ||
                    (code == MPV_ERROR_OPTION_NOT_FOUND &&
                            (opt_name == "load-scripts" || opt_name == "osc" || opt_name == "ytdl"));
            if (code < 0 && !optional_switch) {
                const String reason = String(option[0]) + ": " + describe(code);
                close();
                return reason;
            }
        }
        int code = mpv_initialize_fn(player);
        if (code < 0) {
            const String reason = describe(code);
            close();
            return reason;
        }

        // Prefer D3D12 zero-copy interop when running on iGodot Direct3D 12, then OpenGL 3.3, then SW fallback.
        use_d3d12 = false;
        use_opengl = false;
        if (!silent && d3d12_device_ptr != 0) {
            auto *dev = reinterpret_cast<ID3D12Device *>(static_cast<uintptr_t>(d3d12_device_ptr));
            auto *queue = reinterpret_cast<ID3D12CommandQueue *>(static_cast<uintptr_t>(d3d12_queue_ptr));
            if (d3d12.init(gl, dev, queue) && d3d12.make_current(gl)) {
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
                    if (gl_fbo != 0 && d3d12.probe(gl, gl_fbo)) {
                        use_d3d12 = true;
                    } else {
                        if (gl_fbo != 0) {
                            gl.DeleteFramebuffers(1, &gl_fbo);
                            gl_fbo = 0;
                        }
                        mpv_render_context_free_fn(renderer);
                        renderer = nullptr;
                        d3d12.shutdown(gl);
                    }
                } else {
                    d3d12.shutdown(gl);
                }
            }
        }

        if (!use_d3d12 && !silent && gl.init()) {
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

        if (!is_gpu_renderer()) {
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
        mpv_set_property_string_fn(player, "hwdec", desired_hwdec());
        decode_generation = 0;
        render_width = 0;
        render_height = 0;
        size_dirty = false;
        frame_dirty = false;
        enhance_mode = "off";
        playback_speed = 1.0;
        volume_level = 100.0;
        mute_enabled = false;
        aspect_mode = "auto";
        video_rotate = 0;
        video_flip_h = false;
        sub_delay = 0.0;
        return {};
    }

protected:
    static void _bind_methods() {
        ClassDB::bind_method(D_METHOD("start", "app_directory", "silent"), &IplayMedia::start);
        ClassDB::bind_method(D_METHOD("start_d3d12", "app_directory", "silent", "d3d12_device_ptr", "d3d12_queue_ptr"),
                &IplayMedia::start_d3d12);
        ClassDB::bind_method(D_METHOD("shutdown"), &IplayMedia::shutdown);
        ClassDB::bind_method(D_METHOD("is_gpu"), &IplayMedia::is_gpu);
        ClassDB::bind_method(D_METHOD("is_d3d12"), &IplayMedia::is_d3d12);
        ClassDB::bind_method(D_METHOD("is_opengl"), &IplayMedia::is_opengl);
        ClassDB::bind_method(D_METHOD("set_shader_directory", "path"), &IplayMedia::set_shader_directory);
        ClassDB::bind_method(D_METHOD("open_file", "path", "paused"), &IplayMedia::open_file, DEFVAL(false));
        ClassDB::bind_method(D_METHOD("stop"), &IplayMedia::stop);
        ClassDB::bind_method(D_METHOD("toggle_pause"), &IplayMedia::toggle_pause);
        ClassDB::bind_method(D_METHOD("seek", "seconds"), &IplayMedia::seek);
        ClassDB::bind_method(D_METHOD("set_speed", "rate"), &IplayMedia::set_speed);
        ClassDB::bind_method(D_METHOD("set_volume", "percent"), &IplayMedia::set_volume);
        ClassDB::bind_method(D_METHOD("set_mute", "muted"), &IplayMedia::set_mute);
        ClassDB::bind_method(D_METHOD("set_aspect_mode", "mode"), &IplayMedia::set_aspect_mode);
        ClassDB::bind_method(D_METHOD("set_video_rotate", "degrees"), &IplayMedia::set_video_rotate);
        ClassDB::bind_method(D_METHOD("set_video_flip_h", "enabled"), &IplayMedia::set_video_flip_h);
        ClassDB::bind_method(D_METHOD("get_tracks"), &IplayMedia::get_tracks);
        ClassDB::bind_method(D_METHOD("set_audio_track", "id"), &IplayMedia::set_audio_track);
        ClassDB::bind_method(D_METHOD("set_subtitle_track", "id"), &IplayMedia::set_subtitle_track);
        ClassDB::bind_method(D_METHOD("add_subtitle_file", "path"), &IplayMedia::add_subtitle_file);
        ClassDB::bind_method(D_METHOD("set_subtitle_delay", "seconds"), &IplayMedia::set_subtitle_delay);
        ClassDB::bind_method(D_METHOD("get_media_info"), &IplayMedia::get_media_info);
        ClassDB::bind_method(D_METHOD("step_frame", "forward"), &IplayMedia::step_frame);
        ClassDB::bind_method(D_METHOD("set_hardware_decoding", "enabled"), &IplayMedia::set_hardware_decoding);
        ClassDB::bind_method(D_METHOD("set_enhance_mode", "mode"), &IplayMedia::set_enhance_mode);
        ClassDB::bind_method(D_METHOD("set_viewport_size", "width", "height"), &IplayMedia::set_viewport_size);
        ClassDB::bind_method(D_METHOD("prepare_gl_frame"), &IplayMedia::prepare_gl_frame);
        ClassDB::bind_method(D_METHOD("ensure_d3d12_texture", "width", "height"), &IplayMedia::ensure_d3d12_texture);
        ClassDB::bind_method(D_METHOD("render_d3d12_frame", "width", "height"), &IplayMedia::render_d3d12_frame);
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

    bool is_gpu() const { return is_gpu_renderer(); }

    bool is_d3d12() const { return use_d3d12; }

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
        return start_internal(app_directory, silent, 0, 0);
    }

    String start_d3d12(const String &app_directory, bool silent,
            int64_t d3d12_device_ptr, int64_t d3d12_queue_ptr) {
        return start_internal(app_directory, silent, d3d12_device_ptr, d3d12_queue_ptr);
    }

    String open_file(const String &path, bool paused = false) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const bool is_http_stream = path.begins_with("http://") || path.begins_with("https://");
        if (is_http_stream) {
            mpv_set_property_string_fn(player, "cache", "yes");
            mpv_set_property_string_fn(player, "demuxer-max-bytes", "134217728");
            mpv_set_property_string_fn(player, "demuxer-max-back-bytes", "33554432");
            mpv_set_property_string_fn(player, "demuxer-readahead-secs", "30");
            mpv_set_property_string_fn(player, "network-timeout", "20");
            mpv_set_property_string_fn(player, "stream-lavf-o",
                    "reconnect=1,reconnect_streamed=1,reconnect_delay_max=5");
        } else {
            mpv_set_property_string_fn(player, "cache", "auto");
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
            return String::utf8("libmpv 未返回媒体编号。");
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

    String set_speed(double rate) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        if (!std::isfinite(rate) || rate <= 0.0) {
            return String::utf8("无效的播放速度。");
        }
        const double clamped = std::clamp(rate, 0.25, 4.0);
        const CharString speed_str = String::num(clamped, 2).utf8();
        const int code = mpv_set_property_string_fn(player, "speed", speed_str.get_data());
        if (code < 0) {
            return describe(code);
        }
        playback_speed = clamped;
        return {};
    }

    String set_volume(double percent) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        if (!std::isfinite(percent)) {
            return String::utf8("无效的音量值。");
        }
        const double clamped = std::clamp(percent, 0.0, 200.0);
        const CharString vol_str = String::num(clamped, 1).utf8();
        const int code = mpv_set_property_string_fn(player, "volume", vol_str.get_data());
        if (code < 0) {
            return describe(code);
        }
        volume_level = clamped;
        return {};
    }

    String set_mute(bool muted) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const int code = mpv_set_property_string_fn(player, "mute", muted ? "yes" : "no");
        if (code < 0) {
            return describe(code);
        }
        mute_enabled = muted;
        return {};
    }

    String set_aspect_mode(const String &mode) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const char *aspect_val = "-1";
        const char *panscan_val = "0";
        if (mode == "auto") {
            aspect_val = "-1";
            panscan_val = "0";
        } else if (mode == "16:9") {
            aspect_val = "16:9";
        } else if (mode == "21:9") {
            aspect_val = "21:9";
        } else if (mode == "4:3") {
            aspect_val = "4:3";
        } else if (mode == "fill") {
            aspect_val = "-1";
            panscan_val = "1.0";
        } else {
            return String::utf8("不支持的画面比例模式。");
        }
        int code = set_prop_async("video-aspect-override", aspect_val);
        if (code < 0) {
            return describe(code);
        }
        code = set_prop_async("panscan", panscan_val);
        if (code < 0) {
            return describe(code);
        }
        aspect_mode = mode;
        frame_dirty = true;
        return {};
    }

    String set_video_rotate(int degrees) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const int normalized = ((degrees % 360) + 360) % 360;
        if (normalized != 0 && normalized != 90 && normalized != 180 && normalized != 270) {
            return String::utf8("旋转角度仅支持 0、90、180、270。");
        }
        if (is_gpu_renderer()) {
            const CharString rot_str = String::num_int64(normalized).utf8();
            const int code = set_prop_async("video-rotate", rot_str.get_data());
            if (code < 0) {
                return describe(code);
            }
        }
        video_rotate = normalized;
        frame_dirty = true;
        return {};
    }

    String apply_vf_chain(const String &mode) {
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
            return String::utf8("不支持的画质增强模式。");
        }
        const int code = mpv_set_property_string_fn(player, "vf", vf_spec);
        if (code < 0) {
            return describe(code);
        }
        return {};
    }

    String set_video_flip_h(bool enabled) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        video_flip_h = enabled;
        return {};
    }

    Array get_tracks() {
        Array tracks;
        if (!player || !loaded) {
            return tracks;
        }
        mpv_node node{};
        if (mpv_get_property_fn(player, "track-list", MPV_FORMAT_NODE, &node) < 0) {
            return tracks;
        }
        if (node.format == MPV_FORMAT_NODE_ARRAY && node.u.list) {
            const mpv_node_list &arr = *node.u.list;
            for (int i = 0; i < arr.num; ++i) {
                const mpv_node &item = arr.values[i];
                if (item.format != MPV_FORMAT_NODE_MAP || !item.u.list) {
                    continue;
                }
                const mpv_node_list &map = *item.u.list;
                String type;
                int64_t id = 0;
                String title;
                String lang;
                String codec;
                bool selected = false;
                bool external = false;
                for (int k = 0; k < map.num; ++k) {
                    const char *key = map.keys[k];
                    const mpv_node &val = map.values[k];
                    if (std::strcmp(key, "type") == 0 && val.format == MPV_FORMAT_STRING && val.u.string) {
                        type = String::utf8(val.u.string);
                    } else if (std::strcmp(key, "id") == 0 && val.format == MPV_FORMAT_INT64) {
                        id = val.u.int64;
                    } else if (std::strcmp(key, "title") == 0 && val.format == MPV_FORMAT_STRING && val.u.string) {
                        title = String::utf8(val.u.string);
                    } else if (std::strcmp(key, "lang") == 0 && val.format == MPV_FORMAT_STRING && val.u.string) {
                        lang = String::utf8(val.u.string);
                    } else if (std::strcmp(key, "codec") == 0 && val.format == MPV_FORMAT_STRING && val.u.string) {
                        codec = String::utf8(val.u.string);
                    } else if (std::strcmp(key, "selected") == 0 && val.format == MPV_FORMAT_FLAG) {
                        selected = val.u.flag != 0;
                    } else if (std::strcmp(key, "external") == 0 && val.format == MPV_FORMAT_FLAG) {
                        external = val.u.flag != 0;
                    }
                }
                if (type == "audio" || type == "sub") {
                    Dictionary entry;
                    entry["type"] = type;
                    entry["id"] = id;
                    entry["title"] = title;
                    entry["lang"] = lang;
                    entry["codec"] = codec;
                    entry["selected"] = selected;
                    entry["external"] = external;
                    tracks.append(entry);
                }
            }
        }
        mpv_free_node_contents_fn(&node);
        return tracks;
    }

    String set_audio_track(int64_t id) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const CharString val = (id <= 0 ? String("no") : String::num_int64(id)).utf8();
        const int code = set_prop_async("aid", val.get_data());
        return code < 0 ? describe(code) : String();
    }

    String set_subtitle_track(int64_t id) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const CharString val = (id <= 0 ? String("no") : String::num_int64(id)).utf8();
        const int code = set_prop_async("sid", val.get_data());
        if (code < 0) {
            return describe(code);
        }
        frame_dirty = true;
        return {};
    }

    String add_subtitle_file(const String &path) {
        if (!player || !loaded) {
            return String::utf8("当前没有正在播放的媒体。");
        }
        if (path.is_empty() || !FileAccess::file_exists(path)) {
            return String::utf8("找不到字幕文件。");
        }
        const CharString utf8 = path.utf8();
        const char *args[] = {"sub-add", utf8.get_data(), "select", nullptr};
        const int code = mpv_command_async_fn(player, 0, args);
        if (code < 0) {
            return describe(code);
        }
        frame_dirty = true;
        return {};
    }

    String set_subtitle_delay(double seconds) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        if (!std::isfinite(seconds)) {
            return String::utf8("无效的字幕延迟值。");
        }
        const double clamped = std::clamp(seconds, -30.0, 30.0);
        const CharString delay_str = String::num(clamped, 2).utf8();
        const int code = mpv_set_property_string_fn(player, "sub-delay", delay_str.get_data());
        if (code < 0) {
            return describe(code);
        }
        sub_delay = clamped;
        return {};
    }

    Dictionary get_media_info() {
        Dictionary info;
        if (!player || !loaded) {
            return info;
        }
        info["video_codec"] = text("video-codec");
        info["width"] = static_cast<int64_t>(std::llround(number("width")));
        info["height"] = static_cast<int64_t>(std::llround(number("height")));
        const double container_fps = number("container-fps");
        const double est_fps = number("estimated-vf-fps");
        info["fps"] = container_fps > 0.0 ? container_fps : est_fps;
        info["video_bitrate"] = integer("video-bitrate");
        info["pixel_format"] = text("video-params/pixelformat");
        info["hw_pixel_format"] = text("video-params/hw-pixelformat");
        info["primaries"] = text("video-params/primaries");
        info["gamma"] = text("video-params/gamma");
        info["audio_codec"] = text("audio-codec-name");
        info["audio_samplerate"] = integer("audio-params/samplerate");
        info["audio_channels"] = integer("audio-params/channel-count");
        info["audio_bitrate"] = integer("audio-bitrate");
        info["hwdec_current"] = text("hwdec-current");
        info["hwdec_codecs"] = text("hwdec-codecs");
        info["video_drops"] = integer("frame-drop-count");
        info["duration"] = number("duration");
        info["file_size"] = integer("file-size");
        info["renderer"] = use_d3d12 ? String("Direct3D 12") : (use_opengl ? String("OpenGL") : String::utf8("软件渲染"));
        return info;
    }

    String step_frame(bool forward) {
        if (!player || !loaded || number("width") <= 0.0) {
            return String::utf8("当前没有可逐帧播放的视频。");
        }
        if (!forward && !flag("seekable")) {
            return String::utf8("当前视频无法定位到上一帧。");
        }
        const char *next[] = {"frame-step", "1", "mute", nullptr};
        const char *previous[] = {"frame-back-step", nullptr};
        const int code = mpv_command_fn(player, forward ? next : previous);
        return code < 0 ? describe(code) : String();
    }

    String set_hardware_decoding(bool enabled) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        const bool previous = hwdec_enabled;
        hwdec_enabled = enabled;
        const int code = mpv_set_property_string_fn(player, "hwdec", desired_hwdec());
        if (code < 0) {
            hwdec_enabled = previous;
            return describe(code);
        }
        decode_generation += 1;
        return {};
    }

    String set_enhance_mode(const String &mode) {
        if (!player) {
            return String::utf8("播放内核未就绪。");
        }
        if (is_gpu_renderer()) {
            const String err = apply_gl_enhance_mode(mode);
            if (!err.is_empty()) {
                return err;
            }
            enhance_mode = mode;
            frame_dirty = true;
            return {};
        }

        const String err = apply_vf_chain(mode);
        if (!err.is_empty()) {
            return err;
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
                    error = String::utf8("不支持播放列表文件，请选择媒体文件。");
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
        state["video_drops"] = has_video ? integer("frame-drop-count") : int64_t(0);
        state["hwdec_fallback"] = hwdec_fallback;
        state["hwdec_generation"] = static_cast<int64_t>(decode_generation);
        state["enhance_mode"] = enhance_mode;
        state["speed"] = loaded ? number("speed") : playback_speed;
        state["volume"] = player ? number("volume") : volume_level;
        state["mute"] = player ? flag("mute") : mute_enabled;
        state["aspect_mode"] = aspect_mode;
        state["video_rotate"] = video_rotate;
        state["video_flip_h"] = video_flip_h;
        state["sub_delay"] = loaded ? number("sub-delay") : sub_delay;
        state["paused_for_cache"] = loaded && flag("paused-for-cache");
        state["cache_buffering_state"] = loaded ? integer("cache-buffering-state") : int64_t(0);
        state["demuxer_cache_duration"] = loaded ? number("demuxer-cache-duration") : 0.0;
        state["renderer"] = use_d3d12 ? String("d3d12") : (use_opengl ? String("opengl") : String("sw"));
        return state;
    }

    Vector2i prepare_gl_frame() {
        if (!is_gpu_renderer() || !renderer || !loaded) {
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

    int64_t ensure_d3d12_texture(int width, int height) {
        if (!use_d3d12 || !renderer) {
            return 0;
        }
        return d3d12.ensure_texture(gl, width, height);
    }

    bool render_d3d12_frame(int target_w, int target_h) {
        if (!use_d3d12 || !renderer || !loaded || gl_fbo == 0 ||
                target_w < 2 || target_h < 2 || !d3d12.gl_dx_tex ||
                d3d12.tex_w != target_w || d3d12.tex_h != target_h) {
            return false;
        }
        if (!d3d12.make_current(gl)) {
            return false;
        }
        if (!d3d12.wglDXLockObjectsNV(d3d12.gl_dx_device, 1, &d3d12.gl_dx_tex)) {
            return false;
        }
        gl.BindFramebuffer(IPLAY_GL_FRAMEBUFFER, gl_fbo);
        gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                IPLAY_GL_TEXTURE_2D, d3d12.gl_tex, 0);
        if (gl.CheckFramebufferStatus(IPLAY_GL_FRAMEBUFFER) != IPLAY_GL_FRAMEBUFFER_COMPLETE) {
            gl.FramebufferTexture2D(IPLAY_GL_FRAMEBUFFER, IPLAY_GL_COLOR_ATTACHMENT0,
                    IPLAY_GL_TEXTURE_2D, 0, 0);
            d3d12.wglDXUnlockObjectsNV(d3d12.gl_dx_device, 1, &d3d12.gl_dx_tex);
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
        gl.BindFramebuffer(IPLAY_GL_FRAMEBUFFER, 0);
        gl.Flush();
        d3d12.wglDXUnlockObjectsNV(d3d12.gl_dx_device, 1, &d3d12.gl_dx_tex);
        if (code < 0) {
            return false;
        }
        d3d12.copy_and_sync_to_d3d12();
        render_width = target_w;
        render_height = target_h;
        size_dirty = false;
        frame_dirty = false;
        return true;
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
        if (is_gpu_renderer() || !renderer || !loaded) {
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

#include "recorder.hpp"
#include "ffmpeg_runner.hpp"

static void register_media(ModuleInitializationLevel level) {
    if (level == MODULE_INITIALIZATION_LEVEL_SCENE) {
        GDREGISTER_CLASS(IplayMedia);
        GDREGISTER_CLASS(IplayRecorder);
        GDREGISTER_CLASS(IplayFfmpegTask);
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
