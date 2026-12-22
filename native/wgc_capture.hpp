#pragma once

#include <algorithm>
#include <atomic>
#include <chrono>
#include <cstdint>
#include <cstring>
#include <string>
#include <thread>
#include <vector>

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

// Captures a single Windows HWND using Windows Graphics Capture (WGC) free-threaded frame pool
// and streams constant-framerate BGRA frames into a Windows Named Pipe for FFmpeg encoding.
class WgcWindowPipeCapture {
public:
    bool start(HWND hwnd, int fps, bool draw_mouse, std::wstring &out_pipe_name, int &out_w, int &out_h) {
        stop();
        if (!hwnd || !IsWindow(hwnd)) {
            return false;
        }
        target_hwnd = hwnd;
        target_fps = std::clamp(fps, 10, 120);
        capture_cursor = draw_mouse;

        static std::atomic<uint32_t> pipe_seq{1};
        const uint32_t seq = pipe_seq.fetch_add(1);
        pipe_name = L"\\\\.\\pipe\\iplay_rec_wgc_" + std::to_wstring(GetCurrentProcessId()) + L"_" + std::to_wstring(seq);
        pipe_handle = CreateNamedPipeW(
                pipe_name.c_str(),
                PIPE_ACCESS_OUTBOUND,
                PIPE_TYPE_BYTE | PIPE_WAIT,
                1,
                4 * 1024 * 1024,
                0,
                0,
                nullptr);
        if (pipe_handle == INVALID_HANDLE_VALUE) {
            pipe_handle = nullptr;
            return false;
        }

        running.store(true);
        init_done.store(false);
        init_ok.store(false);
        out_width.store(0);
        out_height.store(0);

        worker = std::thread(&WgcWindowPipeCapture::thread_main, this);
        const auto deadline = std::chrono::steady_clock::now() + std::chrono::milliseconds(2000);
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
        return true;
    }

    void stop() {
        running.store(false);
        if (pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            HANDLE dummy = CreateFileW(pipe_name.c_str(), GENERIC_READ, 0, nullptr, OPEN_EXISTING, 0, nullptr);
            if (dummy != INVALID_HANDLE_VALUE) {
                CloseHandle(dummy);
            }
            CancelIoEx(pipe_handle, nullptr);
        }
        if (worker.joinable()) {
            worker.join();
        }
        if (pipe_handle && pipe_handle != INVALID_HANDLE_VALUE) {
            DisconnectNamedPipe(pipe_handle);
            CloseHandle(pipe_handle);
        }
        pipe_handle = nullptr;
    }

    ~WgcWindowPipeCapture() { stop(); }

private:
    HWND target_hwnd = nullptr;
    int target_fps = 60;
    bool capture_cursor = true;
    std::wstring pipe_name;
    HANDLE pipe_handle = nullptr;
    std::atomic<bool> running{false};
    std::atomic<bool> init_done{false};
    std::atomic<bool> init_ok{false};
    std::atomic<int> out_width{0};
    std::atomic<int> out_height{0};
    std::thread worker;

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

    void thread_main() {
        RuntimeApi api;
        if (!api.load()) {
            init_done.store(true);
            return;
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
            hr = item_interop->CreateForWindow(
                    target_hwnd,
                    __uuidof(ABI::Windows::Graphics::Capture::IGraphicsCaptureItem),
                    reinterpret_cast<void **>(&item));
        }

        ABI::Windows::Graphics::SizeInt32 item_size{0, 0};
        if (SUCCEEDED(hr) && item) {
            hr = item->get_Size(&item_size);
        }
        const int cap_w = (item_size.Width / 2) * 2;
        const int cap_h = (item_size.Height / 2) * 2;
        if (SUCCEEDED(hr) && (cap_w < 2 || cap_h < 2)) {
            hr = E_FAIL;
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
        if (ready) {
            out_width.store(cap_w);
            out_height.store(cap_h);
            init_ok.store(true);
        }
        init_done.store(true);

        if (ready) {
            const BOOL connected = ConnectNamedPipe(pipe_handle, nullptr)
                    ? TRUE
                    : (GetLastError() == ERROR_PIPE_CONNECTED ? TRUE : FALSE);
            if (connected && running.load()) {
                const size_t row_bytes = static_cast<size_t>(cap_w) * 4;
                const size_t frame_bytes = row_bytes * static_cast<size_t>(cap_h);
                std::vector<uint8_t> latest_frame(frame_bytes, 0);
                bool has_frame = false;
                ABI::Windows::Graphics::SizeInt32 pool_size = item_size;

                const auto frame_period = std::chrono::microseconds(1000000 / target_fps);
                auto next_tick = std::chrono::steady_clock::now();
                const auto first_wait_deadline = next_tick + std::chrono::milliseconds(300);

                while (running.load() && IsWindow(target_hwnd)) {
                    // Drain frame pool to keep the freshest captured frame.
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
                                            const int copy_w = std::min<int>(cap_w, static_cast<int>(staging_w));
                                            const int copy_h = std::min<int>(cap_h, static_cast<int>(staging_h));
                                            const size_t copy_bytes = static_cast<size_t>(copy_w) * 4;
                                            if (copy_w < cap_w || copy_h < cap_h) {
                                                std::fill(latest_frame.begin(), latest_frame.end(), 0);
                                            }
                                            const auto *src_base = static_cast<const uint8_t *>(mapped.pData);
                                            for (int y = 0; y < copy_h; ++y) {
                                                std::memcpy(
                                                        latest_frame.data() + static_cast<size_t>(y) * row_bytes,
                                                        src_base + static_cast<size_t>(y) * mapped.RowPitch,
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
    }
};

} // namespace iplay_wgc
