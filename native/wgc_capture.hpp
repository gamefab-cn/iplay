#pragma once

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

#ifndef PW_RENDERFULLCONTENT
#define PW_RENDERFULLCONTENT 0x00000002
#endif

#ifndef CAPTUREBLT
#define CAPTUREBLT 0x40000000
#endif

namespace iplay_wgc {

// Dynamic WinRT / D3D11 interop function loader to avoid hard link dependencies on older Windows builds.
struct RuntimeApi {
    HMODULE combase = nullptr;
    HMODULE d3d11 = nullptr;

    using RoInitializeFn = HRESULT(WINAPI *)(RO_INIT_TYPE);
    using RoUninitializeFn = void(WINAPI *)();
    using WindowsCreateStringFn = HRESULT(WINAPI *)(PCNZWCH, UINT32, HSTRING *);
    using WindowsDeleteStringFn = HRESULT(WINAPI *)(HSTRING);
    using RoGetActivationFactoryFn = HRESULT(WINAPI *)(HSTRING, REFIID, void **);
    using D3D11CreateDeviceFn = HRESULT(WINAPI *)(
            IDXGIAdapter *, D3D_DRIVER_TYPE, HMODULE, UINT,
            const D3D_FEATURE_LEVEL *, UINT, UINT,
            ID3D11Device **, D3D_FEATURE_LEVEL *, ID3D11DeviceContext **);
    using CreateD3D11DeviceFromDXGIFn = HRESULT(WINAPI *)(IDXGIDevice *, IInspectable **);

    RoInitializeFn RoInitialize_fn = nullptr;
    RoUninitializeFn RoUninitialize_fn = nullptr;
    WindowsCreateStringFn WindowsCreateString_fn = nullptr;
    WindowsDeleteStringFn WindowsDeleteString_fn = nullptr;
    RoGetActivationFactoryFn RoGetActivationFactory_fn = nullptr;
    D3D11CreateDeviceFn D3D11CreateDevice_fn = nullptr;
    CreateD3D11DeviceFromDXGIFn CreateDirect3D11DeviceFromDXGIDevice_fn = nullptr;

    bool load() {
        combase = LoadLibraryW(L"combase.dll");
        d3d11 = LoadLibraryW(L"d3d11.dll");
        if (!combase || !d3d11) {
            unload();
            return false;
        }
        RoInitialize_fn = reinterpret_cast<RoInitializeFn>(GetProcAddress(combase, "RoInitialize"));
        RoUninitialize_fn = reinterpret_cast<RoUninitializeFn>(GetProcAddress(combase, "RoUninitialize"));
        WindowsCreateString_fn = reinterpret_cast<WindowsCreateStringFn>(GetProcAddress(combase, "WindowsCreateString"));
        WindowsDeleteString_fn = reinterpret_cast<WindowsDeleteStringFn>(GetProcAddress(combase, "WindowsDeleteString"));
        RoGetActivationFactory_fn = reinterpret_cast<RoGetActivationFactoryFn>(GetProcAddress(combase, "RoGetActivationFactory"));
        D3D11CreateDevice_fn = reinterpret_cast<D3D11CreateDeviceFn>(GetProcAddress(d3d11, "D3D11CreateDevice"));
        CreateDirect3D11DeviceFromDXGIDevice_fn = reinterpret_cast<CreateD3D11DeviceFromDXGIFn>(
                GetProcAddress(d3d11, "CreateDirect3D11DeviceFromDXGIDevice"));
        if (!RoInitialize_fn || !RoUninitialize_fn || !WindowsCreateString_fn || !WindowsDeleteString_fn ||
                !RoGetActivationFactory_fn || !D3D11CreateDevice_fn || !CreateDirect3D11DeviceFromDXGIDevice_fn) {
            unload();
            return false;
        }
        return true;
    }

    void unload() {
        if (d3d11) {
            FreeLibrary(d3d11);
            d3d11 = nullptr;
        }
        if (combase) {
            FreeLibrary(combase);
            combase = nullptr;
        }
    }

    ~RuntimeApi() { unload(); }
};

template <class T>
inline void safe_release(T *&ptr) {
    if (ptr) {
        ptr->Release();
        ptr = nullptr;
    }
}

template <class T>
inline void safe_close_and_release(T *&ptr) {
    if (!ptr) {
        return;
    }
    ABI::Windows::Foundation::IClosable *closable = nullptr;
    if (SUCCEEDED(ptr->QueryInterface(__uuidof(ABI::Windows::Foundation::IClosable),
                reinterpret_cast<void **>(&closable))) && closable) {
        closable->Close();
        closable->Release();
    }
    ptr->Release();
    ptr = nullptr;
}

inline void enable_thread_dpi_awareness() {
    using SetThreadDpiAwarenessContextFn = HANDLE(WINAPI *)(HANDLE);
    HMODULE user32 = GetModuleHandleW(L"user32.dll");
    if (!user32) {
        return;
    }
    auto fn = reinterpret_cast<SetThreadDpiAwarenessContextFn>(
            GetProcAddress(user32, "SetThreadDpiAwarenessContext"));
    if (fn) {
        // DPI_AWARENESS_CONTEXT_PER_MONITOR_AWARE_V2 = (DPI_AWARENESS_CONTEXT)-4
        fn(reinterpret_cast<HANDLE>(static_cast<intptr_t>(-4)));
    }
}

// Unified constant-framerate BGRA video pipe capture for Windows:
// - Fullscreen / Region: prefers Windows Graphics Capture (CreateForMonitor), falls back to GDI BitBlt.
// - Application Window: prefers Windows Graphics Capture (CreateForWindow), falls back to PrintWindow.
// Closing the pipe sends clean EOF directly to FFmpeg for instant, corruption-free MP4 finalization.
class VideoPipeCapture {
public:
    bool start_monitor(HMONITOR hmon, int global_x, int global_y,
            int local_x, int local_y, int width, int height,
            int fps, bool draw_mouse,
            std::wstring &out_pipe_name, int &out_w, int &out_h, std::string &out_backend) {
        stop();
        const int aligned_w = std::max(2, (width / 2) * 2);
        const int aligned_h = std::max(2, (height / 2) * 2);
        if (aligned_w < 2 || aligned_h < 2) {
            return false;
        }
        mode = MODE_MONITOR;
        target_monitor = hmon;
        target_hwnd = nullptr;
        crop_global_x = global_x;
        crop_global_y = global_y;
        crop_local_x = std::max(0, local_x);
        crop_local_y = std::max(0, local_y);
        requested_w = aligned_w;
        requested_h = aligned_h;
        target_fps = std::clamp(fps, 10, 120);
        capture_cursor = draw_mouse;
        return launch_worker(out_pipe_name, out_w, out_h, out_backend);
    }

    bool start_window(HWND hwnd, int fps, bool draw_mouse,
            std::wstring &out_pipe_name, int &out_w, int &out_h, std::string &out_backend) {
        stop();
        if (!hwnd || !IsWindow(hwnd)) {
            return false;
        }
        mode = MODE_WINDOW;
        target_monitor = nullptr;
        target_hwnd = hwnd;
        crop_global_x = 0;
        crop_global_y = 0;
        crop_local_x = 0;
        crop_local_y = 0;
        requested_w = 0;
        requested_h = 0;
        target_fps = std::clamp(fps, 10, 120);
        capture_cursor = draw_mouse;
        return launch_worker(out_pipe_name, out_w, out_h, out_backend);
    }

    void set_paused(bool value) {
        paused.store(value);
    }

    bool is_paused() const {
        return paused.load();
    }

    bool is_running() const {
        return running.load() && !worker_exited.load();
    }

    void stop() {
        running.store(false);
        paused.store(false);
        if (pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            if (!pipe_connected.load()) {
                // Wake ConnectNamedPipe if FFmpeg never connected.
                HANDLE dummy = CreateFileW(pipe_name.c_str(), GENERIC_READ, 0, nullptr, OPEN_EXISTING, 0, nullptr);
                if (dummy != INVALID_HANDLE_VALUE) {
                    CloseHandle(dummy);
                }
            }
        }
        // Allow worker to finish writing its current frame cleanly before cancelling I/O.
        const auto wait_deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(500);
        while (!worker_exited.load() && std::chrono::steady_clock::now() < wait_deadline) {
            Sleep(5);
        }
        if (!worker_exited.load() && pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            CancelIoEx(pipe_handle, nullptr);
        }
        if (worker.joinable()) {
            worker.join();
        }
        if (pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            // Closing handle without DisconnectNamedPipe lets FFmpeg drain buffered bytes then hit clean EOF.
            CloseHandle(pipe_handle);
        }
        pipe_handle = nullptr;
        pipe_connected.store(false);
        worker_exited.store(true);
    }

    ~VideoPipeCapture() { stop(); }

private:
    enum CaptureMode {
        MODE_MONITOR = 0,
        MODE_WINDOW = 1,
    };

    CaptureMode mode = MODE_MONITOR;
    HMONITOR target_monitor = nullptr;
    HWND target_hwnd = nullptr;
    int crop_global_x = 0;
    int crop_global_y = 0;
    int crop_local_x = 0;
    int crop_local_y = 0;
    int requested_w = 0;
    int requested_h = 0;
    int target_fps = 60;
    bool capture_cursor = true;

    std::wstring pipe_name;
    HANDLE pipe_handle = nullptr;
    std::atomic<bool> running{false};
    std::atomic<bool> paused{false};
    std::atomic<bool> pipe_connected{false};
    std::atomic<bool> init_done{false};
    std::atomic<bool> init_ok{false};
    std::atomic<bool> worker_exited{true};
    std::atomic<int> out_width{0};
    std::atomic<int> out_height{0};
    std::string backend_name;
    std::thread worker;

    bool launch_worker(std::wstring &out_pipe_name, int &out_w, int &out_h, std::string &out_backend) {
        static std::atomic<uint32_t> pipe_seq{1};
        const uint32_t seq = pipe_seq.fetch_add(1);
        pipe_name = L"\\\\.\\pipe\\iplay_rec_vid_" + std::to_wstring(GetCurrentProcessId()) + L"_" + std::to_wstring(seq);
        pipe_handle = CreateNamedPipeW(
                pipe_name.c_str(),
                PIPE_ACCESS_OUTBOUND,
                PIPE_TYPE_BYTE | PIPE_WAIT,
                1,
                8 * 1024 * 1024,
                0,
                0,
                nullptr);
        if (pipe_handle == INVALID_HANDLE_VALUE) {
            pipe_handle = nullptr;
            return false;
        }

        running.store(true);
        paused.store(false);
        pipe_connected.store(false);
        init_done.store(false);
        init_ok.store(false);
        worker_exited.store(false);
        out_width.store(0);
        out_height.store(0);
        backend_name.clear();

        worker = std::thread(&VideoPipeCapture::thread_main, this);
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(2500);
        while (!init_done.load() && std::chrono::steady_clock::now() < deadline) {
            Sleep(5);
        }
        if (!init_ok.load() || out_width.load() < 2 || out_height.load() < 2) {
            stop();
            return false;
        }
        out_pipe_name = pipe_name;
        out_w = out_width.load();
        out_h = out_height.load();
        out_backend = backend_name;
        return true;
    }

    static HRESULT get_factory(const RuntimeApi &api, const wchar_t *class_name, REFIID riid, void **out_factory) {
        HSTRING hstr = nullptr;
        HRESULT hr = api.WindowsCreateString_fn(class_name, static_cast<UINT32>(wcslen(class_name)), &hstr);
        if (FAILED(hr)) {
            return hr;
        }
        hr = api.RoGetActivationFactory_fn(hstr, riid, out_factory);
        api.WindowsDeleteString_fn(hstr);
        return hr;
    }

    static bool write_all(HANDLE pipe, const uint8_t *data, size_t total) {
        size_t offset = 0;
        while (offset < total) {
            const DWORD chunk = static_cast<DWORD>(std::min<size_t>(total - offset, 1024 * 1024));
            DWORD written = 0;
            if (!WriteFile(pipe, data + offset, chunk, &written, nullptr) || written == 0) {
                return false;
            }
            offset += static_cast<size_t>(written);
        }
        return true;
    }

    static void draw_cursor_on_dc(HDC mem_dc, int origin_x, int origin_y) {
        CURSORINFO ci{};
        ci.cbSize = sizeof(ci);
        if (!GetCursorInfo(&ci) || (ci.flags & CURSOR_SHOWING) == 0 || !ci.hCursor) {
            return;
        }
        ICONINFO ii{};
        int hot_x = 0;
        int hot_y = 0;
        if (GetIconInfo(ci.hCursor, &ii)) {
            hot_x = static_cast<int>(ii.xHotspot);
            hot_y = static_cast<int>(ii.yHotspot);
            if (ii.hbmMask) DeleteObject(ii.hbmMask);
            if (ii.hbmColor) DeleteObject(ii.hbmColor);
        }
        DrawIconEx(mem_dc, ci.ptScreenPos.x - origin_x - hot_x, ci.ptScreenPos.y - origin_y - hot_y,
                ci.hCursor, 0, 0, 0, nullptr, DI_NORMAL);
    }

    bool wait_pipe_connect() {
        const BOOL connected = ConnectNamedPipe(pipe_handle, nullptr)
                ? TRUE
                : (GetLastError() == ERROR_PIPE_CONNECTED ? TRUE : FALSE);
        if (connected && running.load()) {
            pipe_connected.store(true);
            return true;
        }
        return false;
    }

    bool try_run_wgc() {
        RuntimeApi api;
        if (!api.load()) {
            return false;
        }
        if (mode == MODE_MONITOR && !target_monitor) {
            POINT pt{crop_global_x + std::max(1, requested_w / 2), crop_global_y + std::max(1, requested_h / 2)};
            target_monitor = MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY);
            if (!target_monitor) {
                return false;
            }
        }
        const HRESULT ro_hr = api.RoInitialize_fn(RO_INIT_MULTITHREADED);
        const bool ro_inited = SUCCEEDED(ro_hr);

        ID3D11Device *d3d_dev = nullptr;
        ID3D11DeviceContext *d3d_ctx = nullptr;
        IDXGIDevice *dxgi_dev = nullptr;
        IInspectable *rt_dev_insp = nullptr;
        ABI::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice *rt_dev = nullptr;
        IGraphicsCaptureItemInterop *item_interop = nullptr;
        ABI::Windows::Graphics::Capture::IGraphicsCaptureItem *item = nullptr;
        ABI::Windows::Graphics::Capture::IDirect3D11CaptureFramePoolStatics2 *pool_statics = nullptr;
        ABI::Windows::Graphics::Capture::IDirect3D11CaptureFramePool *frame_pool = nullptr;
        ABI::Windows::Graphics::Capture::IGraphicsCaptureSession *session = nullptr;
        ID3D11Texture2D *staging = nullptr;
        UINT staging_w = 0;
        UINT staging_h = 0;

        D3D_FEATURE_LEVEL feature_levels[] = {D3D_FEATURE_LEVEL_11_1, D3D_FEATURE_LEVEL_11_0};
        D3D_FEATURE_LEVEL obtained_level = D3D_FEATURE_LEVEL_11_0;
        HRESULT hr = api.D3D11CreateDevice_fn(
                nullptr, D3D_DRIVER_TYPE_HARDWARE, nullptr,
                D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                feature_levels, 2, D3D11_SDK_VERSION,
                &d3d_dev, &obtained_level, &d3d_ctx);

        if (SUCCEEDED(hr) && d3d_dev) {
            hr = d3d_dev->QueryInterface(__uuidof(IDXGIDevice), reinterpret_cast<void **>(&dxgi_dev));
        }
        if (SUCCEEDED(hr) && dxgi_dev) {
            hr = api.CreateDirect3D11DeviceFromDXGIDevice_fn(dxgi_dev, &rt_dev_insp);
        }
        if (SUCCEEDED(hr) && rt_dev_insp) {
            hr = rt_dev_insp->QueryInterface(
                    __uuidof(ABI::Windows::Graphics::DirectX::Direct3D11::IDirect3DDevice),
                    reinterpret_cast<void **>(&rt_dev));
        }
        if (SUCCEEDED(hr) && rt_dev) {
            hr = get_factory(api, RuntimeClass_Windows_Graphics_Capture_GraphicsCaptureItem,
                    __uuidof(IGraphicsCaptureItemInterop), reinterpret_cast<void **>(&item_interop));
        }
        if (SUCCEEDED(hr) && item_interop) {
            if (mode == MODE_MONITOR) {
                hr = item_interop->CreateForMonitor(
                        target_monitor,
                        __uuidof(ABI::Windows::Graphics::Capture::IGraphicsCaptureItem),
                        reinterpret_cast<void **>(&item));
            } else {
                hr = item_interop->CreateForWindow(
                        target_hwnd,
                        __uuidof(ABI::Windows::Graphics::Capture::IGraphicsCaptureItem),
                        reinterpret_cast<void **>(&item));
            }
        }

        ABI::Windows::Graphics::SizeInt32 item_size{0, 0};
        if (SUCCEEDED(hr) && item) {
            hr = item->get_Size(&item_size);
        }
        int cap_w = 0;
        int cap_h = 0;
        int src_x = 0;
        int src_y = 0;
        if (SUCCEEDED(hr)) {
            if (mode == MODE_MONITOR) {
                src_x = std::clamp(crop_local_x, 0, std::max(0, static_cast<int>(item_size.Width) - 2));
                src_y = std::clamp(crop_local_y, 0, std::max(0, static_cast<int>(item_size.Height) - 2));
                const int avail_w = std::max(2, static_cast<int>(item_size.Width) - src_x);
                const int avail_h = std::max(2, static_cast<int>(item_size.Height) - src_y);
                cap_w = (std::min(requested_w, avail_w) / 2) * 2;
                cap_h = (std::min(requested_h, avail_h) / 2) * 2;
            } else {
                cap_w = (static_cast<int>(item_size.Width) / 2) * 2;
                cap_h = (static_cast<int>(item_size.Height) / 2) * 2;
            }
            if (cap_w < 2 || cap_h < 2) {
                hr = E_FAIL;
            }
        }
        if (SUCCEEDED(hr)) {
            hr = get_factory(api, RuntimeClass_Windows_Graphics_Capture_Direct3D11CaptureFramePool,
                    __uuidof(ABI::Windows::Graphics::Capture::IDirect3D11CaptureFramePoolStatics2),
                    reinterpret_cast<void **>(&pool_statics));
        }
        if (SUCCEEDED(hr) && pool_statics) {
            hr = pool_statics->CreateFreeThreaded(
                    rt_dev,
                    ABI::Windows::Graphics::DirectX::DirectXPixelFormat_B8G8R8A8UIntNormalized,
                    2,
                    item_size,
                    &frame_pool);
        }
        if (SUCCEEDED(hr) && frame_pool) {
            hr = frame_pool->CreateCaptureSession(item, &session);
        }
        if (SUCCEEDED(hr) && session) {
#if defined(__x_ABI_CWindows_CGraphics_CCapture_CIGraphicsCaptureSession2_INTERFACE_DEFINED__)
            ABI::Windows::Graphics::Capture::IGraphicsCaptureSession2 *session2 = nullptr;
            if (SUCCEEDED(session->QueryInterface(
                        __uuidof(ABI::Windows::Graphics::Capture::IGraphicsCaptureSession2),
                        reinterpret_cast<void **>(&session2))) && session2) {
                session2->put_IsCursorCaptureEnabled(capture_cursor ? TRUE : FALSE);
                session2->Release();
            }
#endif
#if defined(__x_ABI_CWindows_CGraphics_CCapture_CIGraphicsCaptureSession3_INTERFACE_DEFINED__)
            ABI::Windows::Graphics::Capture::IGraphicsCaptureSession3 *session3 = nullptr;
            if (SUCCEEDED(session->QueryInterface(
                        __uuidof(ABI::Windows::Graphics::Capture::IGraphicsCaptureSession3),
                        reinterpret_cast<void **>(&session3))) && session3) {
                session3->put_IsBorderRequired(FALSE);
                session3->Release();
            }
#endif
            hr = session->StartCapture();
        }

        const bool ready = SUCCEEDED(hr) && session != nullptr && frame_pool != nullptr;
        if (!ready) {
            safe_release(staging);
            safe_close_and_release(session);
            safe_close_and_release(frame_pool);
            safe_release(pool_statics);
            safe_release(item);
            safe_release(item_interop);
            safe_close_and_release(rt_dev);
            safe_release(rt_dev_insp);
            safe_release(dxgi_dev);
            safe_release(d3d_ctx);
            safe_release(d3d_dev);
            if (ro_inited) {
                api.RoUninitialize_fn();
            }
            return false;
        }

        backend_name = "WGC";
        out_width.store(cap_w);
        out_height.store(cap_h);
        init_ok.store(true);
        init_done.store(true);

        if (wait_pipe_connect()) {
            const size_t row_bytes = static_cast<size_t>(cap_w) * 4;
            const size_t frame_bytes = row_bytes * static_cast<size_t>(cap_h);
            std::vector<uint8_t> latest_frame(frame_bytes, 0);
            bool has_frame = false;
            ABI::Windows::Graphics::SizeInt32 pool_size = item_size;

            const auto frame_period = std::chrono::microseconds(1000000 / target_fps);
            auto next_tick = std::chrono::steady_clock::now();
            const auto first_wait_deadline = next_tick + std::chrono::milliseconds(400);

            while (running.load()) {
                if (mode == MODE_WINDOW && !IsWindow(target_hwnd)) {
                    break;
                }

                // Always drain frame pool to keep freshest frame and prevent pool stall while paused.
                ABI::Windows::Graphics::Capture::IDirect3D11CaptureFrame *latest = nullptr;
                for (;;) {
                    ABI::Windows::Graphics::Capture::IDirect3D11CaptureFrame *candidate = nullptr;
                    if (FAILED(frame_pool->TryGetNextFrame(&candidate)) || !candidate) {
                        break;
                    }
                    safe_close_and_release(latest);
                    latest = candidate;
                }

                if (latest) {
                    ABI::Windows::Graphics::SizeInt32 content_size{0, 0};
                    latest->get_ContentSize(&content_size);
                    ABI::Windows::Graphics::DirectX::Direct3D11::IDirect3DSurface *surface = nullptr;
                    if (SUCCEEDED(latest->get_Surface(&surface)) && surface) {
                        ::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess *access = nullptr;
                        if (SUCCEEDED(surface->QueryInterface(
                                    __uuidof(::Windows::Graphics::DirectX::Direct3D11::IDirect3DDxgiInterfaceAccess),
                                    reinterpret_cast<void **>(&access))) && access) {
                            ID3D11Texture2D *tex = nullptr;
                            if (SUCCEEDED(access->GetInterface(__uuidof(ID3D11Texture2D),
                                        reinterpret_cast<void **>(&tex))) && tex) {
                                D3D11_TEXTURE2D_DESC desc{};
                                tex->GetDesc(&desc);
                                if (!staging || staging_w != desc.Width || staging_h != desc.Height) {
                                    safe_release(staging);
                                    D3D11_TEXTURE2D_DESC st_desc = desc;
                                    st_desc.MipLevels = 1;
                                    st_desc.ArraySize = 1;
                                    st_desc.SampleDesc.Count = 1;
                                    st_desc.Usage = D3D11_USAGE_STAGING;
                                    st_desc.BindFlags = 0;
                                    st_desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ;
                                    st_desc.MiscFlags = 0;
                                    if (SUCCEEDED(d3d_dev->CreateTexture2D(&st_desc, nullptr, &staging)) && staging) {
                                        staging_w = desc.Width;
                                        staging_h = desc.Height;
                                    }
                                }
                                if (staging) {
                                    d3d_ctx->CopyResource(staging, tex);
                                    D3D11_MAPPED_SUBRESOURCE mapped{};
                                    if (SUCCEEDED(d3d_ctx->Map(staging, 0, D3D11_MAP_READ, 0, &mapped))) {
                                        const int safe_sx = std::clamp(src_x, 0, std::max(0, static_cast<int>(staging_w) - 1));
                                        const int safe_sy = std::clamp(src_y, 0, std::max(0, static_cast<int>(staging_h) - 1));
                                        const int copy_w = std::min<int>(cap_w, static_cast<int>(staging_w) - safe_sx);
                                        const int copy_h = std::min<int>(cap_h, static_cast<int>(staging_h) - safe_sy);
                                        const size_t copy_bytes = static_cast<size_t>(std::max(0, copy_w)) * 4;
                                        if (copy_w < cap_w || copy_h < cap_h) {
                                            std::fill(latest_frame.begin(), latest_frame.end(), 0);
                                        }
                                        const auto *src_base = static_cast<const uint8_t *>(mapped.pData);
                                        for (int y = 0; y < copy_h; ++y) {
                                            std::memcpy(
                                                    latest_frame.data() + static_cast<size_t>(y) * row_bytes,
                                                    src_base + static_cast<size_t>(safe_sy + y) * mapped.RowPitch + static_cast<size_t>(safe_sx) * 4,
                                                    copy_bytes);
                                        }
                                        d3d_ctx->Unmap(staging, 0);
                                        has_frame = true;
                                    }
                                }
                                tex->Release();
                            }
                            access->Release();
                        }
                        surface->Release();
                    }
                    safe_close_and_release(latest);

                    if (content_size.Width > 0 && content_size.Height > 0 &&
                            (content_size.Width != pool_size.Width || content_size.Height != pool_size.Height)) {
                        pool_size = content_size;
                        frame_pool->Recreate(
                                rt_dev,
                                ABI::Windows::Graphics::DirectX::DirectXPixelFormat_B8G8R8A8UIntNormalized,
                                2,
                                pool_size);
                    }
                }

                if (paused.load()) {
                    Sleep(15);
                    next_tick = std::chrono::steady_clock::now();
                    continue;
                }

                const auto now = std::chrono::steady_clock::now();
                if (!has_frame && now < first_wait_deadline) {
                    Sleep(5);
                    continue;
                }

                if (!write_all(pipe_handle, latest_frame.data(), frame_bytes)) {
                    break;
                }

                next_tick += frame_period;
                const auto after = std::chrono::steady_clock::now();
                if (next_tick > after) {
                    std::this_thread::sleep_until(next_tick);
                } else if (after - next_tick > std::chrono::milliseconds(150)) {
                    next_tick = after;
                }
            }
        }

        safe_release(staging);
        safe_close_and_release(session);
        safe_close_and_release(frame_pool);
        safe_release(pool_statics);
        safe_release(item);
        safe_release(item_interop);
        safe_close_and_release(rt_dev);
        safe_release(rt_dev_insp);
        safe_release(dxgi_dev);
        safe_release(d3d_ctx);
        safe_release(d3d_dev);
        if (ro_inited) {
            api.RoUninitialize_fn();
        }
        return true;
    }

    void run_gdi_fallback() {
        int cap_w = requested_w;
        int cap_h = requested_h;
        if (mode == MODE_WINDOW) {
            RECT rc{};
            if (!target_hwnd || !IsWindow(target_hwnd) || !GetWindowRect(target_hwnd, &rc)) {
                init_done.store(true);
                return;
            }
            cap_w = std::max<int>(2, static_cast<int>(((rc.right - rc.left) / 2) * 2));
            cap_h = std::max<int>(2, static_cast<int>(((rc.bottom - rc.top) / 2) * 2));
        }
        if (cap_w < 2 || cap_h < 2) {
            init_done.store(true);
            return;
        }

        HDC screen_dc = GetDC(nullptr);
        HDC mem_dc = CreateCompatibleDC(screen_dc);
        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = cap_w;
        bmi.bmiHeader.biHeight = -cap_h; // top-down BGRA
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        void *dib_bits = nullptr;
        HBITMAP dib = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &dib_bits, nullptr, 0);
        if (!dib || !dib_bits) {
            if (dib) DeleteObject(dib);
            DeleteDC(mem_dc);
            ReleaseDC(nullptr, screen_dc);
            init_done.store(true);
            return;
        }
        HGDIOBJ old_bmp = SelectObject(mem_dc, dib);

        backend_name = "GDI";
        out_width.store(cap_w);
        out_height.store(cap_h);
        init_ok.store(true);
        init_done.store(true);

        if (wait_pipe_connect()) {
            const size_t frame_bytes = static_cast<size_t>(cap_w) * static_cast<size_t>(cap_h) * 4;
            const auto frame_period = std::chrono::microseconds(1000000 / target_fps);
            auto next_tick = std::chrono::steady_clock::now();

            while (running.load()) {
                if (mode == MODE_WINDOW && !IsWindow(target_hwnd)) {
                    break;
                }
                if (paused.load()) {
                    Sleep(15);
                    next_tick = std::chrono::steady_clock::now();
                    continue;
                }
                if (mode == MODE_WINDOW) {
                    std::memset(dib_bits, 0, frame_bytes);
                    if (!PrintWindow(target_hwnd, mem_dc, PW_RENDERFULLCONTENT)) {
                        RECT wr{};
                        if (GetWindowRect(target_hwnd, &wr)) {
                            BitBlt(mem_dc, 0, 0, cap_w, cap_h, screen_dc, wr.left, wr.top, SRCCOPY | CAPTUREBLT);
                        }
                    }
                    if (capture_cursor) {
                        RECT wr{};
                        if (GetWindowRect(target_hwnd, &wr)) {
                            draw_cursor_on_dc(mem_dc, wr.left, wr.top);
                        }
                    }
                } else {
                    BitBlt(mem_dc, 0, 0, cap_w, cap_h, screen_dc, crop_global_x, crop_global_y, SRCCOPY | CAPTUREBLT);
                    if (capture_cursor) {
                        draw_cursor_on_dc(mem_dc, crop_global_x, crop_global_y);
                    }
                }

                if (!write_all(pipe_handle, static_cast<const uint8_t *>(dib_bits), frame_bytes)) {
                    break;
                }

                next_tick += frame_period;
                const auto after = std::chrono::steady_clock::now();
                if (next_tick > after) {
                    std::this_thread::sleep_until(next_tick);
                } else if (after - next_tick > std::chrono::milliseconds(150)) {
                    next_tick = after;
                }
            }
        }

        SelectObject(mem_dc, old_bmp);
        DeleteObject(dib);
        DeleteDC(mem_dc);
        ReleaseDC(nullptr, screen_dc);
    }

    void thread_main() {
        enable_thread_dpi_awareness();
        if (!try_run_wgc()) {
            run_gdi_fallback();
        }
        worker_exited.store(true);
    }
};

} // namespace iplay_wgc
