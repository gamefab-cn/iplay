#pragma once

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <cstdio>
#include <cstring>
#include <cwchar>
#include <mutex>
#include <string>
#include <thread>
#include <vector>

#ifndef NOMINMAX
#define NOMINMAX
#endif
#include <windows.h>

#ifndef WDA_EXCLUDEFROMCAPTURE
#define WDA_EXCLUDEFROMCAPTURE 0x00000011
#endif

namespace iplay_overlay {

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

inline float query_point_dpi_scale(int x, int y) {
    HMONITOR hmon = MonitorFromPoint(POINT{x, y}, MONITOR_DEFAULTTOPRIMARY);
    if (hmon) {
        HMODULE shcore = LoadLibraryW(L"shcore.dll");
        if (shcore) {
            using GetDpiForMonitorFn = HRESULT(WINAPI *)(HMONITOR, int, UINT *, UINT *);
            auto fn = reinterpret_cast<GetDpiForMonitorFn>(GetProcAddress(shcore, "GetDpiForMonitor"));
            UINT dpi_x = 96;
            UINT dpi_y = 96;
            const bool ok = fn && SUCCEEDED(fn(hmon, 0 /* MDT_EFFECTIVE_DPI */, &dpi_x, &dpi_y)) && dpi_y >= 96;
            FreeLibrary(shcore);
            if (ok) {
                return std::clamp(static_cast<float>(dpi_y) / 96.0f, 1.0f, 2.5f);
            }
        }
    }
    HDC dc = GetDC(nullptr);
    const int log_y = dc ? GetDeviceCaps(dc, LOGPIXELSY) : 96;
    if (dc) {
        ReleaseDC(nullptr, dc);
    }
    return std::clamp(static_cast<float>(log_y) / 96.0f, 1.0f, 2.5f);
}

struct RegionResult {
    int status = 0; // 0 = idle/pending, 1 = confirmed, 2 = cancelled
    int global_x = 0;
    int global_y = 0;
    int local_x = 0;
    int local_y = 0;
    int width = 0;
    int height = 0;
};

// Lightweight software raster helpers on premultiplied BGRA32 DIB surfaces.
struct Surface32 {
    int width = 0;
    int height = 0;
    HBITMAP bmp = nullptr;
    uint8_t *pixels = nullptr;

    bool create(HDC ref_dc, int w, int h) {
        destroy();
        if (w <= 0 || h <= 0) {
            return false;
        }
        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = w;
        bmi.bmiHeader.biHeight = -h; // top-down
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;
        void *bits = nullptr;
        bmp = CreateDIBSection(ref_dc, &bmi, DIB_RGB_COLORS, &bits, nullptr, 0);
        if (!bmp || !bits) {
            destroy();
            return false;
        }
        width = w;
        height = h;
        pixels = static_cast<uint8_t *>(bits);
        std::memset(pixels, 0, static_cast<size_t>(w) * static_cast<size_t>(h) * 4);
        return true;
    }

    void destroy() {
        if (bmp) {
            DeleteObject(bmp);
            bmp = nullptr;
        }
        pixels = nullptr;
        width = 0;
        height = 0;
    }

    ~Surface32() { destroy(); }

    void blend_pixel(int x, int y, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
        if (!pixels || x < 0 || y < 0 || x >= width || y >= height || a == 0) {
            return;
        }
        uint8_t *dst = pixels + (static_cast<size_t>(y) * static_cast<size_t>(width) + static_cast<size_t>(x)) * 4;
        if (a == 255) {
            dst[0] = b;
            dst[1] = g;
            dst[2] = r;
            dst[3] = 255;
            return;
        }
        const uint32_t sa = a;
        const uint32_t inv_a = 255 - sa;
        const uint32_t sb = (static_cast<uint32_t>(b) * sa + 127) / 255;
        const uint32_t sg = (static_cast<uint32_t>(g) * sa + 127) / 255;
        const uint32_t sr = (static_cast<uint32_t>(r) * sa + 127) / 255;
        dst[0] = static_cast<uint8_t>(std::min<uint32_t>(255, sb + (dst[0] * inv_a + 127) / 255));
        dst[1] = static_cast<uint8_t>(std::min<uint32_t>(255, sg + (dst[1] * inv_a + 127) / 255));
        dst[2] = static_cast<uint8_t>(std::min<uint32_t>(255, sr + (dst[2] * inv_a + 127) / 255));
        dst[3] = static_cast<uint8_t>(std::min<uint32_t>(255, sa + (dst[3] * inv_a + 127) / 255));
    }

    void fill_rect(int x, int y, int w, int h, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
        const int x0 = std::max(0, x);
        const int y0 = std::max(0, y);
        const int x1 = std::min(width, x + w);
        const int y1 = std::min(height, y + h);
        for (int py = y0; py < y1; ++py) {
            for (int px = x0; px < x1; ++px) {
                blend_pixel(px, py, r, g, b, a);
            }
        }
    }

    void fill_round_rect(int x, int y, int w, int h, int radius,
            uint8_t r, uint8_t g, uint8_t b, uint8_t a,
            bool draw_border = false, uint8_t br = 0, uint8_t bg = 0, uint8_t bb = 0, uint8_t ba = 0) {
        if (w <= 0 || h <= 0) {
            return;
        }
        const float rad = static_cast<float>(std::min(radius, std::min(w, h) / 2));
        const float cx0 = static_cast<float>(x) + rad;
        const float cy0 = static_cast<float>(y) + rad;
        const float cx1 = static_cast<float>(x + w) - rad;
        const float cy1 = static_cast<float>(y + h) - rad;
        const int y_start = std::max(0, y);
        const int y_end = std::min(height, y + h);
        const int x_start = std::max(0, x);
        const int x_end = std::min(width, x + w);

        for (int py = y_start; py < y_end; ++py) {
            const float fy = static_cast<float>(py) + 0.5f;
            float dy = 0.0f;
            if (fy < cy0) {
                dy = cy0 - fy;
            } else if (fy > cy1) {
                dy = fy - cy1;
            }
            for (int px = x_start; px < x_end; ++px) {
                const float fx = static_cast<float>(px) + 0.5f;
                float dx = 0.0f;
                if (fx < cx0) {
                    dx = cx0 - fx;
                } else if (fx > cx1) {
                    dx = fx - cx1;
                }
                const float dist = (dx > 0.0f && dy > 0.0f)
                        ? std::sqrt(dx * dx + dy * dy) - rad
                        : std::max(dx, dy) - rad;
                if (dist >= 0.5f) {
                    continue;
                }
                const float cov = std::clamp(0.5f - dist, 0.0f, 1.0f);
                const uint8_t fa = static_cast<uint8_t>(std::round(static_cast<float>(a) * cov));
                blend_pixel(px, py, r, g, b, fa);
                if (draw_border && dist > -1.4f) {
                    const float bcov = std::clamp(1.4f + dist, 0.0f, 1.0f) * cov;
                    const uint8_t bfa = static_cast<uint8_t>(std::round(static_cast<float>(ba) * bcov));
                    blend_pixel(px, py, br, bg, bb, bfa);
                }
            }
        }
    }

    void fill_circle(float cx, float cy, float radius, uint8_t r, uint8_t g, uint8_t b, uint8_t a) {
        const int x0 = std::max(0, static_cast<int>(std::floor(cx - radius - 1.0f)));
        const int x1 = std::min(width, static_cast<int>(std::ceil(cx + radius + 1.0f)));
        const int y0 = std::max(0, static_cast<int>(std::floor(cy - radius - 1.0f)));
        const int y1 = std::min(height, static_cast<int>(std::ceil(cy + radius + 1.0f)));
        for (int py = y0; py < y1; ++py) {
            const float dy = static_cast<float>(py) + 0.5f - cy;
            for (int px = x0; px < x1; ++px) {
                const float dx = static_cast<float>(px) + 0.5f - cx;
                const float dist = std::sqrt(dx * dx + dy * dy) - radius;
                if (dist >= 0.5f) {
                    continue;
                }
                const float cov = std::clamp(0.5f - dist, 0.0f, 1.0f);
                blend_pixel(px, py, r, g, b, static_cast<uint8_t>(std::round(static_cast<float>(a) * cov)));
            }
        }
    }

    // Draws GDI text onto the DIB and restores alpha channel for touched glyph pixels.
    void draw_text(HDC mem_dc, HFONT font, const RECT &rc, const wchar_t *text,
            COLORREF color, UINT fmt = DT_CENTER | DT_VCENTER | DT_SINGLELINE) {
        if (!pixels || !text) {
            return;
        }
        const int x0 = std::max(0, static_cast<int>(rc.left));
        const int y0 = std::max(0, static_cast<int>(rc.top));
        const int x1 = std::min(width, static_cast<int>(rc.right));
        const int y1 = std::min(height, static_cast<int>(rc.bottom));
        if (x1 <= x0 || y1 <= y0) {
            return;
        }
        const int rw = x1 - x0;
        const int rh = y1 - y0;
        std::vector<uint8_t> saved_a(static_cast<size_t>(rw) * static_cast<size_t>(rh));
        for (int y = 0; y < rh; ++y) {
            const uint8_t *row = pixels + (static_cast<size_t>(y0 + y) * static_cast<size_t>(width) + static_cast<size_t>(x0)) * 4;
            for (int x = 0; x < rw; ++x) {
                saved_a[static_cast<size_t>(y) * static_cast<size_t>(rw) + static_cast<size_t>(x)] = row[x * 4 + 3];
            }
        }

        HGDIOBJ old_font = SelectObject(mem_dc, font);
        SetBkMode(mem_dc, TRANSPARENT);
        SetTextColor(mem_dc, color);
        RECT mutable_rc = rc;
        DrawTextW(mem_dc, text, -1, &mutable_rc, fmt);
        SelectObject(mem_dc, old_font);

        for (int y = 0; y < rh; ++y) {
            uint8_t *row = pixels + (static_cast<size_t>(y0 + y) * static_cast<size_t>(width) + static_cast<size_t>(x0)) * 4;
            for (int x = 0; x < rw; ++x) {
                const uint8_t prev = saved_a[static_cast<size_t>(y) * static_cast<size_t>(rw) + static_cast<size_t>(x)];
                if (row[x * 4 + 3] == 0 && prev > 0) {
                    row[x * 4 + 3] = 255;
                }
            }
        }
    }
};

// ============================================================================
// 1. Native Windows Desktop Full-Monitor Region Selector (Snipaste-style)
// ============================================================================
class NativeRegionSelector {
public:
    bool open(int x, int y, int w, int h) {
        close();
        if (w < 64 || h < 64) {
            return false;
        }
        mon_x = x;
        mon_y = y;
        mon_w = w;
        mon_h = h;
        {
            std::lock_guard<std::mutex> lock(res_mutex);
            result = RegionResult{};
        }
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            cancel_requested = false;
            hwnd = nullptr;
        }
        active.store(true);
        worker = std::thread(&NativeRegionSelector::thread_main, this);
        return true;
    }

    void close() {
        HWND w = nullptr;
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            cancel_requested = true;
            w = hwnd;
        }
        if (w && IsWindow(w)) {
            PostMessageW(w, WM_CLOSE, 0, 0);
        }
        if (worker.joinable()) {
            worker.join();
        }
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            hwnd = nullptr;
            cancel_requested = false;
        }
        active.store(false);
    }

    bool is_open() const {
        return active.load();
    }

    RegionResult poll_result() {
        std::lock_guard<std::mutex> lock(res_mutex);
        RegionResult copy = result;
        if (copy.status != 0) {
            result = RegionResult{};
        }
        return copy;
    }

    ~NativeRegionSelector() { close(); }

private:
    enum DragMode {
        DRAG_NONE = 0,
        DRAG_NEW,
        DRAG_MOVE,
        DRAG_NW, DRAG_N, DRAG_NE,
        DRAG_W,          DRAG_E,
        DRAG_SW, DRAG_S, DRAG_SE,
    };

    int mon_x = 0;
    int mon_y = 0;
    int mon_w = 1920;
    int mon_h = 1080;
    float dpi_scale = 1.0f;
    std::atomic<bool> active{false};
    std::mutex hwnd_mutex;
    HWND hwnd = nullptr;
    bool cancel_requested = false;
    std::thread worker;
    std::mutex res_mutex;
    RegionResult result;

    // UI state (owned exclusively by UI thread)
    RECT sel{};
    float aspect_ratio = 0.0f; // 0 = free
    int ratio_index = 0;       // 0=free, 1=16:9, 2=9:16, 3=1:1
    DragMode drag_mode = DRAG_NONE;
    POINT drag_anchor{};
    RECT drag_start_sel{};
    RECT ratio_btns[4]{};
    RECT btn_ok{};
    RECT btn_cancel{};
    RECT toolbar_rc{};
    RECT ratio_bar_rc{};
    int hover_id = 0; // 1..4 ratios, 10=ok, 11=cancel
    bool finished = false;

    HBITMAP bright_bmp = nullptr;
    HBITMAP dim_bmp = nullptr;
    HBITMAP back_bmp = nullptr;
    HFONT ui_font = nullptr;
    HFONT bold_font = nullptr;

    int sc(int px) const {
        return std::max(1, static_cast<int>(std::round(static_cast<float>(px) * dpi_scale)));
    }

    static int align_even(int v) {
        return std::max(2, (v / 2) * 2);
    }

    void clamp_selection() {
        const int min_sz = 64;
        int x0 = std::clamp<int>(sel.left, 0, std::max(0, mon_w - min_sz));
        int y0 = std::clamp<int>(sel.top, 0, std::max(0, mon_h - min_sz));
        int x1 = std::clamp<int>(sel.right, x0 + min_sz, mon_w);
        int y1 = std::clamp<int>(sel.bottom, y0 + min_sz, mon_h);
        sel = {x0, y0, x1, y1};
    }

    void apply_ratio(int idx) {
        ratio_index = idx;
        static constexpr float kRatios[4] = {0.0f, 16.0f / 9.0f, 9.0f / 16.0f, 1.0f};
        aspect_ratio = kRatios[std::clamp(idx, 0, 3)];
        if (aspect_ratio > 0.0f) {
            const int cx = (sel.left + sel.right) / 2;
            const int cy = (sel.top + sel.bottom) / 2;
            int w = sel.right - sel.left;
            int h = static_cast<int>(std::round(static_cast<float>(w) / aspect_ratio));
            const int max_h = static_cast<int>(mon_h * 0.78f);
            const int max_w = static_cast<int>(mon_w * 0.90f);
            if (h > max_h) {
                h = max_h;
                w = static_cast<int>(std::round(static_cast<float>(h) * aspect_ratio));
            }
            if (w > max_w) {
                w = max_w;
                h = static_cast<int>(std::round(static_cast<float>(w) / aspect_ratio));
            }
            w = std::max(64, align_even(w));
            h = std::max(64, align_even(h));
            const int left = std::clamp(cx - w / 2, 0, std::max(0, mon_w - w));
            const int top = std::clamp(cy - h / 2, 0, std::max(0, mon_h - h));
            sel = {left, top, left + w, top + h};
        }
        update_ui_rects();
    }

    void update_ui_rects() {
        const int bar_w = sc(520);
        const int bar_h = sc(38);
        const int bx = (mon_w - bar_w) / 2;
        const int by = sc(16);
        ratio_bar_rc = {bx, by, bx + bar_w, by + bar_h};
        const int bw = sc(58);
        const int gap = sc(4);
        const int start_x = bx + sc(66);
        for (int i = 0; i < 4; ++i) {
            ratio_btns[i] = {start_x + i * (bw + gap), by + sc(5), start_x + i * (bw + gap) + bw, by + bar_h - sc(5)};
        }

        const int tb_w = sc(312);
        const int tb_h = sc(40);
        const int margin = sc(12);
        int tx = std::clamp<int>(sel.right - tb_w, margin, std::max(margin, mon_w - tb_w - margin));
        int ty = sel.bottom + sc(10);
        if (ty + tb_h > mon_h - margin) {
            ty = sel.top - tb_h - sc(10);
        }
        if (ty < ratio_bar_rc.bottom + sc(8)) {
            ty = std::min<int>(mon_h - tb_h - margin, sel.top + margin);
        }
        toolbar_rc = {tx, ty, tx + tb_w, ty + tb_h};
        btn_ok = {tx + sc(116), ty + sc(5), tx + sc(214), ty + tb_h - sc(5)};
        btn_cancel = {tx + sc(220), ty + sc(5), tx + tb_w - sc(8), ty + tb_h - sc(5)};
    }

    DragMode hit_test_handles(POINT pt) const {
        const int tol = sc(10);
        const int mx = (sel.left + sel.right) / 2;
        const int my = (sel.top + sel.bottom) / 2;
        auto near_pt = [&](int x, int y) {
            return std::abs(pt.x - x) <= tol && std::abs(pt.y - y) <= tol;
        };
        if (near_pt(sel.left, sel.top)) return DRAG_NW;
        if (near_pt(sel.right, sel.top)) return DRAG_NE;
        if (near_pt(sel.left, sel.bottom)) return DRAG_SW;
        if (near_pt(sel.right, sel.bottom)) return DRAG_SE;
        if (near_pt(mx, sel.top)) return DRAG_N;
        if (near_pt(mx, sel.bottom)) return DRAG_S;
        if (near_pt(sel.left, my)) return DRAG_W;
        if (near_pt(sel.right, my)) return DRAG_E;
        if (PtInRect(&sel, pt)) return DRAG_MOVE;
        return DRAG_NEW;
    }

    int hit_test_buttons(POINT pt) const {
        for (int i = 0; i < 4; ++i) {
            if (PtInRect(&ratio_btns[i], pt)) {
                return i + 1;
            }
        }
        if (PtInRect(&btn_ok, pt)) {
            return 10;
        }
        if (PtInRect(&btn_cancel, pt)) {
            return 11;
        }
        return 0;
    }

    void finish(bool confirmed) {
        if (finished) {
            return;
        }
        finished = true;
        {
            std::lock_guard<std::mutex> lock(res_mutex);
            if (confirmed) {
                const int lw = align_even(sel.right - sel.left);
                const int lh = align_even(sel.bottom - sel.top);
                const int lx = std::clamp<int>(sel.left, 0, std::max(0, mon_w - lw));
                const int ly = std::clamp<int>(sel.top, 0, std::max(0, mon_h - lh));
                result.status = 1;
                result.local_x = lx;
                result.local_y = ly;
                result.global_x = mon_x + lx;
                result.global_y = mon_y + ly;
                result.width = lw;
                result.height = lh;
            } else {
                result.status = 2;
            }
        }
        HWND w = nullptr;
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            w = hwnd;
        }
        if (w) {
            DestroyWindow(w);
        }
    }

    void capture_desktop_bitmaps() {
        HDC screen_dc = GetDC(nullptr);
        HDC bright_dc = CreateCompatibleDC(screen_dc);
        HDC dim_dc = CreateCompatibleDC(screen_dc);

        BITMAPINFO bmi{};
        bmi.bmiHeader.biSize = sizeof(BITMAPINFOHEADER);
        bmi.bmiHeader.biWidth = mon_w;
        bmi.bmiHeader.biHeight = -mon_h;
        bmi.bmiHeader.biPlanes = 1;
        bmi.bmiHeader.biBitCount = 32;
        bmi.bmiHeader.biCompression = BI_RGB;

        void *bright_bits = nullptr;
        void *dim_bits = nullptr;
        bright_bmp = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &bright_bits, nullptr, 0);
        dim_bmp = CreateDIBSection(screen_dc, &bmi, DIB_RGB_COLORS, &dim_bits, nullptr, 0);
        back_bmp = CreateCompatibleBitmap(screen_dc, mon_w, mon_h);

        if (bright_bmp && bright_bits && dim_bmp && dim_bits) {
            HGDIOBJ old_b = SelectObject(bright_dc, bright_bmp);
            BitBlt(bright_dc, 0, 0, mon_w, mon_h, screen_dc, mon_x, mon_y, SRCCOPY);
            SelectObject(bright_dc, old_b);

            const size_t total_px = static_cast<size_t>(mon_w) * static_cast<size_t>(mon_h);
            const auto *src = static_cast<const uint8_t *>(bright_bits);
            auto *dst = static_cast<uint8_t *>(dim_bits);
            for (size_t i = 0; i < total_px; ++i) {
                dst[i * 4 + 0] = static_cast<uint8_t>((src[i * 4 + 0] * 115) >> 8);
                dst[i * 4 + 1] = static_cast<uint8_t>((src[i * 4 + 1] * 115) >> 8);
                dst[i * 4 + 2] = static_cast<uint8_t>((src[i * 4 + 2] * 115) >> 8);
                dst[i * 4 + 3] = 255;
            }
        }

        DeleteDC(dim_dc);
        DeleteDC(bright_dc);
        ReleaseDC(nullptr, screen_dc);
    }

    void draw_round_box(HDC dc, const RECT &rc, int rad, COLORREF fill, COLORREF border) {
        HBRUSH br = CreateSolidBrush(fill);
        HPEN pen = CreatePen(PS_SOLID, std::max(1, sc(1)), border);
        HGDIOBJ old_br = SelectObject(dc, br);
        HGDIOBJ old_pen = SelectObject(dc, pen);
        RoundRect(dc, rc.left, rc.top, rc.right, rc.bottom, rad, rad);
        SelectObject(dc, old_br);
        SelectObject(dc, old_pen);
        DeleteObject(br);
        DeleteObject(pen);
    }

    void paint(HWND w) {
        PAINTSTRUCT ps{};
        HDC hdc = BeginPaint(w, &ps);
        HDC mem_dc = CreateCompatibleDC(hdc);
        HGDIOBJ old_back = SelectObject(mem_dc, back_bmp);

        // 1. Draw dimmed desktop background
        HDC src_dc = CreateCompatibleDC(hdc);
        if (dim_bmp) {
            HGDIOBJ old_src = SelectObject(src_dc, dim_bmp);
            BitBlt(mem_dc, 0, 0, mon_w, mon_h, src_dc, 0, 0, SRCCOPY);
            SelectObject(src_dc, old_src);
        }
        // 2. Draw crisp bright desktop inside selection rect
        if (bright_bmp) {
            HGDIOBJ old_src = SelectObject(src_dc, bright_bmp);
            BitBlt(mem_dc, sel.left, sel.top, sel.right - sel.left, sel.bottom - sel.top,
                    src_dc, sel.left, sel.top, SRCCOPY);
            SelectObject(src_dc, old_src);
        }
        DeleteDC(src_dc);

        // 3. Draw ice-blue selection outline + 8 handle dots
        HPEN sel_pen = CreatePen(PS_SOLID, std::max(2, sc(2)), RGB(56, 189, 248));
        HGDIOBJ old_pen = SelectObject(mem_dc, sel_pen);
        HGDIOBJ old_br = SelectObject(mem_dc, GetStockObject(NULL_BRUSH));
        Rectangle(mem_dc, sel.left, sel.top, sel.right, sel.bottom);
        SelectObject(mem_dc, old_pen);
        SelectObject(mem_dc, old_br);
        DeleteObject(sel_pen);

        const int dot_r = sc(5);
        HBRUSH dot_br = CreateSolidBrush(RGB(56, 189, 248));
        HPEN dot_pen = CreatePen(PS_SOLID, 1, RGB(11, 15, 23));
        old_br = SelectObject(mem_dc, dot_br);
        old_pen = SelectObject(mem_dc, dot_pen);
        const int mx = (sel.left + sel.right) / 2;
        const int my = (sel.top + sel.bottom) / 2;
        const POINT pts[8] = {
            {sel.left, sel.top}, {mx, sel.top}, {sel.right, sel.top},
            {sel.left, my}, {sel.right, my},
            {sel.left, sel.bottom}, {mx, sel.bottom}, {sel.right, sel.bottom},
        };
        for (const POINT &p : pts) {
            Ellipse(mem_dc, p.x - dot_r, p.y - dot_r, p.x + dot_r, p.y + dot_r);
        }
        SelectObject(mem_dc, old_br);
        SelectObject(mem_dc, old_pen);
        DeleteObject(dot_br);
        DeleteObject(dot_pen);

        // 4. Top aspect ratio & shortcut hint bar
        SetBkMode(mem_dc, TRANSPARENT);
        draw_round_box(mem_dc, ratio_bar_rc, sc(18), RGB(17, 23, 35), RGB(46, 61, 86));
        HGDIOBJ old_font = SelectObject(mem_dc, ui_font);
        SetTextColor(mem_dc, RGB(148, 163, 184));
        RECT lbl_rc = {ratio_bar_rc.left + sc(14), ratio_bar_rc.top, ratio_bar_rc.left + sc(66), ratio_bar_rc.bottom};
        DrawTextW(mem_dc, L"比例：", -1, &lbl_rc, DT_LEFT | DT_VCENTER | DT_SINGLELINE);

        static const wchar_t *kRatioNames[4] = {L"自由", L"16:9", L"9:16", L"1:1"};
        for (int i = 0; i < 4; ++i) {
            const bool is_active = (i == ratio_index);
            const bool is_hover = (hover_id == i + 1);
            const COLORREF bg = is_active ? RGB(24, 52, 74) : (is_hover ? RGB(31, 43, 64) : RGB(17, 23, 35));
            const COLORREF bd = is_active ? RGB(56, 189, 248) : bg;
            draw_round_box(mem_dc, ratio_btns[i], sc(12), bg, bd);
            SetTextColor(mem_dc, is_active ? RGB(125, 211, 252) : RGB(203, 213, 225));
            RECT tr = ratio_btns[i];
            DrawTextW(mem_dc, kRatioNames[i], -1, &tr, DT_CENTER | DT_VCENTER | DT_SINGLELINE);
        }
        SetTextColor(mem_dc, RGB(148, 163, 184));
        RECT hint_rc = {ratio_btns[3].right + sc(10), ratio_bar_rc.top, ratio_bar_rc.right - sc(12), ratio_bar_rc.bottom};
        DrawTextW(mem_dc, L"拖拽框选 · 双击开始 · Esc取消", -1, &hint_rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);

        // 5. Floating action toolbar
        draw_round_box(mem_dc, toolbar_rc, sc(12), RGB(17, 23, 35), RGB(46, 61, 86));
        wchar_t size_buf[64]{};
        swprintf_s(size_buf, L"%d × %d", align_even(sel.right - sel.left), align_even(sel.bottom - sel.top));
        SetTextColor(mem_dc, RGB(125, 211, 252));
        RECT size_rc = {toolbar_rc.left + sc(10), toolbar_rc.top, toolbar_rc.left + sc(112), toolbar_rc.bottom};
        DrawTextW(mem_dc, size_buf, -1, &size_rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);

        SelectObject(mem_dc, bold_font);
        draw_round_box(mem_dc, btn_ok, sc(10), hover_id == 10 ? RGB(220, 38, 38) : RGB(239, 68, 68),
                hover_id == 10 ? RGB(220, 38, 38) : RGB(239, 68, 68));
        SetTextColor(mem_dc, RGB(255, 255, 255));
        RECT ok_rc = btn_ok;
        DrawTextW(mem_dc, L"开始录制", -1, &ok_rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);

        SelectObject(mem_dc, ui_font);
        draw_round_box(mem_dc, btn_cancel, sc(10), hover_id == 11 ? RGB(41, 53, 76) : RGB(24, 33, 50), RGB(46, 61, 86));
        SetTextColor(mem_dc, RGB(203, 213, 225));
        RECT cancel_rc = btn_cancel;
        DrawTextW(mem_dc, L"取消 (Esc)", -1, &cancel_rc, DT_CENTER | DT_VCENTER | DT_SINGLELINE);

        SelectObject(mem_dc, old_font);

        BitBlt(hdc, 0, 0, mon_w, mon_h, mem_dc, 0, 0, SRCCOPY);
        SelectObject(mem_dc, old_back);
        DeleteDC(mem_dc);
        EndPaint(w, &ps);
    }

    static LRESULT CALLBACK wnd_proc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        auto *self = reinterpret_cast<NativeRegionSelector *>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (msg == WM_NCCREATE) {
            auto *cs = reinterpret_cast<CREATESTRUCTW *>(lp);
            self = static_cast<NativeRegionSelector *>(cs->lpCreateParams);
            SetWindowLongPtrW(w, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
            return TRUE;
        }
        if (!self) {
            return DefWindowProcW(w, msg, wp, lp);
        }
        switch (msg) {
            case WM_ERASEBKGND:
                return 1;
            case WM_PAINT:
                self->paint(w);
                return 0;
            case WM_KEYDOWN:
                if (wp == VK_ESCAPE) {
                    self->finish(false);
                    return 0;
                }
                if (wp == VK_RETURN) {
                    self->finish(true);
                    return 0;
                }
                break;
            case WM_RBUTTONDOWN:
                self->finish(false);
                return 0;
            case WM_LBUTTONDBLCLK: {
                POINT pt{static_cast<int>(static_cast<int16_t>(LOWORD(lp))),
                        static_cast<int>(static_cast<int16_t>(HIWORD(lp)))};
                if (PtInRect(&self->sel, pt) && self->hit_test_buttons(pt) == 0) {
                    self->finish(true);
                    return 0;
                }
                break;
            }
            case WM_LBUTTONDOWN: {
                POINT pt{static_cast<int>(static_cast<int16_t>(LOWORD(lp))),
                        static_cast<int>(static_cast<int16_t>(HIWORD(lp)))};
                const int btn = self->hit_test_buttons(pt);
                if (btn >= 1 && btn <= 4) {
                    self->apply_ratio(btn - 1);
                    InvalidateRect(w, nullptr, FALSE);
                    return 0;
                }
                if (btn == 10) {
                    self->finish(true);
                    return 0;
                }
                if (btn == 11) {
                    self->finish(false);
                    return 0;
                }
                self->drag_mode = self->hit_test_handles(pt);
                self->drag_anchor = pt;
                self->drag_start_sel = self->sel;
                if (self->drag_mode == DRAG_NEW) {
                    self->sel = {pt.x, pt.y, pt.x + 2, pt.y + 2};
                }
                SetCapture(w);
                InvalidateRect(w, nullptr, FALSE);
                return 0;
            }
            case WM_MOUSEMOVE: {
                POINT pt{static_cast<int>(static_cast<int16_t>(LOWORD(lp))),
                        static_cast<int>(static_cast<int16_t>(HIWORD(lp)))};
                if (self->drag_mode == DRAG_NONE) {
                    const int nh = self->hit_test_buttons(pt);
                    if (nh != self->hover_id) {
                        self->hover_id = nh;
                        InvalidateRect(w, nullptr, FALSE);
                    }
                    if (nh != 0) {
                        SetCursor(LoadCursor(nullptr, IDC_HAND));
                    } else {
                        const DragMode hm = self->hit_test_handles(pt);
                        LPCTSTR cur = IDC_CROSS;
                        if (hm == DRAG_MOVE) cur = IDC_SIZEALL;
                        else if (hm == DRAG_NW || hm == DRAG_SE) cur = IDC_SIZENWSE;
                        else if (hm == DRAG_NE || hm == DRAG_SW) cur = IDC_SIZENESW;
                        else if (hm == DRAG_N || hm == DRAG_S) cur = IDC_SIZENS;
                        else if (hm == DRAG_W || hm == DRAG_E) cur = IDC_SIZEWE;
                        SetCursor(LoadCursor(nullptr, cur));
                    }
                    return 0;
                }
                const int dx = pt.x - self->drag_anchor.x;
                const int dy = pt.y - self->drag_anchor.y;
                RECT r = self->drag_start_sel;
                if (self->drag_mode == DRAG_MOVE) {
                    const int rw = r.right - r.left;
                    const int rh = r.bottom - r.top;
                    const int nl = std::clamp<int>(r.left + dx, 0, std::max(0, self->mon_w - rw));
                    const int nt = std::clamp<int>(r.top + dy, 0, std::max(0, self->mon_h - rh));
                    self->sel = {nl, nt, nl + rw, nt + rh};
                } else if (self->drag_mode == DRAG_NEW) {
                    int ex = std::clamp<int>(pt.x, 0, self->mon_w);
                    int ey = std::clamp<int>(pt.y, 0, self->mon_h);
                    int w_dx = ex - self->drag_anchor.x;
                    int h_dy = ey - self->drag_anchor.y;
                    if (self->aspect_ratio > 0.0f) {
                        const float aw = std::max(std::abs(static_cast<float>(w_dx)),
                                std::abs(static_cast<float>(h_dy)) * self->aspect_ratio);
                        const float ah = aw / self->aspect_ratio;
                        w_dx = (w_dx >= 0) ? static_cast<int>(aw) : -static_cast<int>(aw);
                        h_dy = (h_dy >= 0) ? static_cast<int>(ah) : -static_cast<int>(ah);
                    }
                    const int x0 = std::clamp<int>(std::min<int>(self->drag_anchor.x, self->drag_anchor.x + w_dx), 0, self->mon_w);
                    const int y0 = std::clamp<int>(std::min<int>(self->drag_anchor.y, self->drag_anchor.y + h_dy), 0, self->mon_h);
                    const int x1 = std::clamp<int>(std::max<int>(self->drag_anchor.x, self->drag_anchor.x + w_dx), 0, self->mon_w);
                    const int y1 = std::clamp<int>(std::max<int>(self->drag_anchor.y, self->drag_anchor.y + h_dy), 0, self->mon_h);
                    self->sel = {x0, y0, std::max(x0 + 64, x1), std::max(y0 + 64, y1)};
                    self->clamp_selection();
                } else {
                    if (self->drag_mode == DRAG_NW || self->drag_mode == DRAG_W || self->drag_mode == DRAG_SW) {
                        r.left = std::clamp<int>(r.left + dx, 0, r.right - 64);
                    }
                    if (self->drag_mode == DRAG_NE || self->drag_mode == DRAG_E || self->drag_mode == DRAG_SE) {
                        r.right = std::clamp<int>(r.right + dx, r.left + 64, self->mon_w);
                    }
                    if (self->drag_mode == DRAG_NW || self->drag_mode == DRAG_N || self->drag_mode == DRAG_NE) {
                        r.top = std::clamp<int>(r.top + dy, 0, r.bottom - 64);
                    }
                    if (self->drag_mode == DRAG_SW || self->drag_mode == DRAG_S || self->drag_mode == DRAG_SE) {
                        r.bottom = std::clamp<int>(r.bottom + dy, r.top + 64, self->mon_h);
                    }
                    if (self->aspect_ratio > 0.0f) {
                        const int rw = r.right - r.left;
                        const int target_h = std::max(64, static_cast<int>(std::round(static_cast<float>(rw) / self->aspect_ratio)));
                        r.bottom = std::clamp<int>(r.top + target_h, r.top + 64, self->mon_h);
                    }
                    self->sel = r;
                    self->clamp_selection();
                }
                self->update_ui_rects();
                InvalidateRect(w, nullptr, FALSE);
                return 0;
            }
            case WM_LBUTTONUP:
                if (self->drag_mode != DRAG_NONE) {
                    self->drag_mode = DRAG_NONE;
                    ReleaseCapture();
                    self->clamp_selection();
                    self->update_ui_rects();
                    InvalidateRect(w, nullptr, FALSE);
                }
                return 0;
            case WM_SETCURSOR:
                if (LOWORD(lp) == HTCLIENT) {
                    POINT pt{};
                    GetCursorPos(&pt);
                    ScreenToClient(w, &pt);
                    if (self->hit_test_buttons(pt) != 0) {
                        SetCursor(LoadCursor(nullptr, IDC_HAND));
                    } else {
                        const DragMode hm = self->hit_test_handles(pt);
                        LPCTSTR cur = IDC_CROSS;
                        if (hm == DRAG_MOVE) cur = IDC_SIZEALL;
                        else if (hm == DRAG_NW || hm == DRAG_SE) cur = IDC_SIZENWSE;
                        else if (hm == DRAG_NE || hm == DRAG_SW) cur = IDC_SIZENESW;
                        else if (hm == DRAG_N || hm == DRAG_S) cur = IDC_SIZENS;
                        else if (hm == DRAG_W || hm == DRAG_E) cur = IDC_SIZEWE;
                        SetCursor(LoadCursor(nullptr, cur));
                    }
                    return TRUE;
                }
                break;
            case WM_CLOSE:
                self->finish(false);
                return 0;
            case WM_DESTROY:
                PostQuitMessage(0);
                return 0;
        }
        return DefWindowProcW(w, msg, wp, lp);
    }

    bool is_cancel_requested() {
        std::lock_guard<std::mutex> lock(hwnd_mutex);
        return cancel_requested;
    }

    void thread_main() {
        enable_thread_dpi_awareness();
        dpi_scale = query_point_dpi_scale(mon_x + mon_w / 2, mon_y + mon_h / 2);
        finished = false;
        aspect_ratio = 0.0f;
        ratio_index = 0;
        drag_mode = DRAG_NONE;
        hover_id = 0;

        // Wait briefly so Windows minimize animation completes before capturing desktop snapshot.
        for (int i = 0; i < 12; ++i) {
            if (is_cancel_requested()) {
                active.store(false);
                return;
            }
            Sleep(20);
        }
        if (is_cancel_requested()) {
            active.store(false);
            return;
        }
        capture_desktop_bitmaps();

        const int def_w = align_even(std::clamp<int>(static_cast<int>(mon_w * 0.62f), 320, std::max(320, mon_w - 64)));
        const int def_h = align_even(std::clamp<int>(def_w * 9 / 16, 240, std::max(240, mon_h - 140)));
        sel = {(mon_w - def_w) / 2, (mon_h - def_h) / 2, (mon_w + def_w) / 2, (mon_h + def_h) / 2};
        update_ui_rects();

        ui_font = CreateFontW(-sc(14), 0, 0, 0, FW_NORMAL, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Microsoft YaHei UI");
        bold_font = CreateFontW(-sc(14), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, DEFAULT_PITCH, L"Microsoft YaHei UI");

        static const wchar_t *kClassName = L"IplayRegionOverlayClass";
        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.style = CS_DBLCLKS;
        wc.lpfnWndProc = &NativeRegionSelector::wnd_proc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.hCursor = nullptr;
        wc.lpszClassName = kClassName;
        RegisterClassExW(&wc);

        HWND w = nullptr;
        bool aborted = false;
        if (!is_cancel_requested()) {
            w = CreateWindowExW(
                    WS_EX_TOPMOST | WS_EX_TOOLWINDOW,
                    kClassName, L"",
                    WS_POPUP | WS_VISIBLE,
                    mon_x, mon_y, mon_w, mon_h,
                    nullptr, nullptr, GetModuleHandleW(nullptr), this);
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            if (cancel_requested) {
                aborted = true;
            } else {
                hwnd = w;
            }
        } else {
            aborted = true;
        }
        if (aborted) {
            if (w) {
                DestroyWindow(w);
            }
        } else if (w) {
            SetWindowPos(w, HWND_TOPMOST, mon_x, mon_y, mon_w, mon_h, SWP_SHOWWINDOW);
            SetForegroundWindow(w);
            SetFocus(w);
            MSG msg{};
            while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        } else {
            finish(false);
        }

        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            hwnd = nullptr;
        }
        if (bright_bmp) { DeleteObject(bright_bmp); bright_bmp = nullptr; }
        if (dim_bmp) { DeleteObject(dim_bmp); dim_bmp = nullptr; }
        if (back_bmp) { DeleteObject(back_bmp); back_bmp = nullptr; }
        if (ui_font) { DeleteObject(ui_font); ui_font = nullptr; }
        if (bold_font) { DeleteObject(bold_font); bold_font = nullptr; }
        active.store(false);
    }
};

// ============================================================================
// 2. Native Windows Topmost Capture-Excluded Floating Recording Pill
// ============================================================================
class NativeRecordingPill {
public:
    void show(int screen_x, int screen_y, int screen_w, bool show_mic, bool is_countdown) {
        hide();
        target_screen_x = screen_x;
        target_screen_y = screen_y;
        target_screen_w = screen_w;
        has_mic.store(show_mic);
        countdown_mode.store(is_countdown);
        countdown_secs.store(3);
        paused.store(false);
        mic_muted.store(false);
        elapsed_ms.store(0);
        audio_level.store(0.0f);
        pending_action.store(0);
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            stop_requested = false;
            hwnd = nullptr;
        }
        running.store(true);
        worker = std::thread(&NativeRecordingPill::thread_main, this);
    }

    void hide() {
        running.store(false);
        HWND w = nullptr;
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            stop_requested = true;
            w = hwnd;
        }
        if (w && IsWindow(w)) {
            PostMessageW(w, WM_CLOSE, 0, 0);
        }
        if (worker.joinable()) {
            worker.join();
        }
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            hwnd = nullptr;
            stop_requested = false;
        }
    }

    void set_countdown(int secs) {
        countdown_mode.store(true);
        countdown_secs.store(secs);
    }

    void switch_to_recording(bool show_mic) {
        has_mic.store(show_mic);
        countdown_mode.store(false);
    }

    void update(double elapsed_sec, bool is_paused, float level, bool muted) {
        elapsed_ms.store(static_cast<int64_t>(std::max(0.0, elapsed_sec) * 1000.0));
        paused.store(is_paused);
        audio_level.store(std::clamp(level, 0.0f, 1.0f));
        mic_muted.store(muted);
    }

    // Returns 0=none, 1=pause_toggle, 2=stop, 3=mic_toggle, 4=cancel_countdown
    int poll_action() {
        return pending_action.exchange(0);
    }

    bool is_visible() const {
        return running.load();
    }

    ~NativeRecordingPill() { hide(); }

private:
    int target_screen_x = 0;
    int target_screen_y = 0;
    int target_screen_w = 1920;
    float dpi_scale = 1.0f;
    std::atomic<bool> running{false};
    std::mutex hwnd_mutex;
    HWND hwnd = nullptr;
    bool stop_requested = false;
    std::atomic<bool> has_mic{false};
    std::atomic<bool> countdown_mode{false};
    std::atomic<int> countdown_secs{3};
    std::atomic<bool> paused{false};
    std::atomic<bool> mic_muted{false};
    std::atomic<int64_t> elapsed_ms{0};
    std::atomic<float> audio_level{0.0f};
    std::atomic<int> pending_action{0};
    std::thread worker;

    // UI thread state
    Surface32 surface;
    HFONT ui_font = nullptr;
    HFONT mono_font = nullptr;
    RECT rc_mic{};
    RECT rc_pause{};
    RECT rc_stop{};
    RECT rc_cancel{};
    int hover_btn = 0;
    bool tracking_leave = false;
    bool dragging = false;
    POINT drag_offset{};
    int cur_w = 344;
    int pill_h = 44;
    float pulse_phase = 0.0f;

    int sc(int px) const {
        return std::max(1, static_cast<int>(std::round(static_cast<float>(px) * dpi_scale)));
    }

    int hit_test(POINT pt) const {
        if (countdown_mode.load()) {
            return PtInRect(&rc_cancel, pt) ? 4 : 0;
        }
        if (has_mic.load() && PtInRect(&rc_mic, pt)) return 3;
        if (PtInRect(&rc_pause, pt)) return 1;
        if (PtInRect(&rc_stop, pt)) return 2;
        return 0;
    }

    void render(HWND w) {
        const bool is_cd = countdown_mode.load();
        const bool show_mic = has_mic.load() && !is_cd;
        const int target_w = sc(is_cd ? 236 : (show_mic ? 364 : 322));
        if (target_w != cur_w) {
            RECT wr{};
            GetWindowRect(w, &wr);
            const int center_x = (wr.left + wr.right) / 2;
            cur_w = target_w;
            SetWindowPos(w, HWND_TOPMOST, center_x - cur_w / 2, wr.top, cur_w, pill_h,
                    SWP_NOACTIVATE | SWP_NOZORDER);
        }

        HDC screen_dc = GetDC(nullptr);
        HDC mem_dc = CreateCompatibleDC(screen_dc);
        if (surface.width != cur_w || surface.height != pill_h) {
            surface.create(screen_dc, cur_w, pill_h);
        } else if (surface.pixels) {
            std::memset(surface.pixels, 0, static_cast<size_t>(cur_w) * static_cast<size_t>(pill_h) * 4);
        }
        HGDIOBJ old_bmp = SelectObject(mem_dc, surface.bmp);

        // Background rounded capsule with ice-blue border
        surface.fill_round_rect(1, 1, cur_w - 2, pill_h - 2, pill_h / 2 - 1,
                17, 23, 35, 240, true, 56, 189, 248, 140);

        pulse_phase += 0.14f;
        const bool is_paused = paused.load();
        const float dot_x = static_cast<float>(sc(22));
        const float dot_y = static_cast<float>(pill_h) * 0.5f;
        const float dot_r = 5.5f * dpi_scale;
        const int btn_pad_y = sc(8);
        const int btn_rad = sc(13);

        if (is_cd) {
            surface.fill_circle(dot_x, dot_y, dot_r, 251, 191, 36, 255);
            wchar_t buf[48]{};
            swprintf_s(buf, L"准备录制 %d…", std::max(1, countdown_secs.load()));
            RECT tr = {sc(36), 0, sc(152), pill_h};
            surface.draw_text(mem_dc, ui_font, tr, buf, RGB(237, 241, 247), DT_LEFT | DT_VCENTER | DT_SINGLELINE);

            rc_cancel = {cur_w - sc(76), btn_pad_y, cur_w - sc(12), pill_h - btn_pad_y};
            const bool hov = hover_btn == 4;
            surface.fill_round_rect(rc_cancel.left, rc_cancel.top,
                    rc_cancel.right - rc_cancel.left, rc_cancel.bottom - rc_cancel.top, btn_rad,
                    hov ? 41 : 24, hov ? 53 : 33, hov ? 76 : 50, 255, true, 46, 61, 86, 255);
            surface.draw_text(mem_dc, ui_font, rc_cancel, L"取消", RGB(237, 241, 247));
        } else {
            // Breathing dot
            if (is_paused) {
                surface.fill_circle(dot_x, dot_y, dot_r, 251, 191, 36, 255);
            } else {
                const uint8_t da = static_cast<uint8_t>(115.0f + 140.0f * std::abs(std::sin(pulse_phase)));
                surface.fill_circle(dot_x, dot_y, dot_r, 239, 68, 68, da);
            }

            // Timer HH:MM:SS
            const int64_t total_s = elapsed_ms.load() / 1000;
            const int hh = static_cast<int>(total_s / 3600);
            const int mm = static_cast<int>((total_s / 60) % 60);
            const int ss = static_cast<int>(total_s % 60);
            wchar_t tbuf[32]{};
            swprintf_s(tbuf, L"%02d:%02d:%02d", hh, mm, ss);
            RECT tr = {sc(34), 0, sc(120), pill_h};
            surface.draw_text(mem_dc, mono_font, tr, tbuf, RGB(237, 241, 247), DT_CENTER | DT_VCENTER | DT_SINGLELINE);

            // 4 live VU bars
            const float lvl = is_paused ? 0.0f : audio_level.load();
            static constexpr float kW[4] = {0.65f, 1.0f, 0.82f, 0.55f};
            for (int i = 0; i < 4; ++i) {
                const int bh = std::clamp(sc(static_cast<int>(3.0f + lvl * kW[i] * 14.0f)), sc(3), sc(17));
                const int bx = sc(126) + i * sc(5);
                const int by = sc(30) - bh;
                surface.fill_round_rect(bx, by, sc(3), bh, 1, 56, 189, 248, is_paused ? 90 : 230);
            }

            int rx = cur_w - sc(12);
            // Stop button
            rc_stop = {rx - sc(64), btn_pad_y, rx, pill_h - btn_pad_y};
            rx -= sc(70);
            const bool hov_stop = hover_btn == 2;
            surface.fill_round_rect(rc_stop.left, rc_stop.top,
                    rc_stop.right - rc_stop.left, rc_stop.bottom - rc_stop.top, btn_rad,
                    hov_stop ? 220 : 239, hov_stop ? 38 : 68, hov_stop ? 38 : 68, 255);
            surface.draw_text(mem_dc, ui_font, rc_stop, L"停止", RGB(255, 255, 255));

            // Pause / Resume button
            rc_pause = {rx - sc(58), btn_pad_y, rx, pill_h - btn_pad_y};
            rx -= sc(64);
            const bool hov_pause = hover_btn == 1;
            surface.fill_round_rect(rc_pause.left, rc_pause.top,
                    rc_pause.right - rc_pause.left, rc_pause.bottom - rc_pause.top, btn_rad,
                    hov_pause ? 41 : 24, hov_pause ? 53 : 33, hov_pause ? 76 : 50, 255, true, 46, 61, 86, 255);
            surface.draw_text(mem_dc, ui_font, rc_pause, is_paused ? L"继续" : L"暂停", RGB(237, 241, 247));

            // Mic mute button (when enabled)
            if (show_mic) {
                rc_mic = {rx - sc(40), btn_pad_y, rx, pill_h - btn_pad_y};
                const bool muted = mic_muted.load();
                const bool hov_mic = hover_btn == 3;
                surface.fill_round_rect(rc_mic.left, rc_mic.top,
                        rc_mic.right - rc_mic.left, rc_mic.bottom - rc_mic.top, btn_rad,
                        muted ? 70 : (hov_mic ? 41 : 24),
                        muted ? 28 : (hov_mic ? 53 : 33),
                        muted ? 36 : (hov_mic ? 76 : 50),
                        255, true, muted ? 248 : 46, muted ? 113 : 61, muted ? 113 : 86, 255);
                surface.draw_text(mem_dc, ui_font, rc_mic, muted ? L"静音" : L"麦",
                        muted ? RGB(252, 165, 165) : RGB(148, 163, 184));
            } else {
                rc_mic = {0, 0, 0, 0};
            }
        }

        POINT pt_src{0, 0};
        SIZE sz{cur_w, pill_h};
        BLENDFUNCTION bf{};
        bf.BlendOp = AC_SRC_OVER;
        bf.SourceConstantAlpha = 255;
        bf.AlphaFormat = AC_SRC_ALPHA;
        UpdateLayeredWindow(w, screen_dc, nullptr, &sz, mem_dc, &pt_src, 0, &bf, ULW_ALPHA);

        SelectObject(mem_dc, old_bmp);
        DeleteDC(mem_dc);
        ReleaseDC(nullptr, screen_dc);
    }

    static LRESULT CALLBACK wnd_proc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        auto *self = reinterpret_cast<NativeRecordingPill *>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (msg == WM_NCCREATE) {
            auto *cs = reinterpret_cast<CREATESTRUCTW *>(lp);
            self = static_cast<NativeRecordingPill *>(cs->lpCreateParams);
            SetWindowLongPtrW(w, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
            return TRUE;
        }
        if (!self) {
            return DefWindowProcW(w, msg, wp, lp);
        }
        switch (msg) {
            case WM_MOUSEACTIVATE:
                return MA_NOACTIVATE;
            case WM_TIMER:
                self->render(w);
                return 0;
            case WM_LBUTTONDOWN: {
                POINT pt{static_cast<int>(static_cast<int16_t>(LOWORD(lp))),
                        static_cast<int>(static_cast<int16_t>(HIWORD(lp)))};
                const int hit = self->hit_test(pt);
                if (hit != 0) {
                    self->pending_action.store(hit);
                    return 0;
                }
                POINT screen_pt{};
                GetCursorPos(&screen_pt);
                RECT wr{};
                GetWindowRect(w, &wr);
                self->dragging = true;
                self->drag_offset = {screen_pt.x - wr.left, screen_pt.y - wr.top};
                SetCapture(w);
                return 0;
            }
            case WM_MOUSEMOVE: {
                if (self->dragging) {
                    POINT screen_pt{};
                    GetCursorPos(&screen_pt);
                    SetWindowPos(w, HWND_TOPMOST,
                            screen_pt.x - self->drag_offset.x,
                            screen_pt.y - self->drag_offset.y,
                            0, 0, SWP_NOSIZE | SWP_NOACTIVATE);
                    return 0;
                }
                if (!self->tracking_leave) {
                    TRACKMOUSEEVENT tme{};
                    tme.cbSize = sizeof(tme);
                    tme.dwFlags = TME_LEAVE;
                    tme.hwndTrack = w;
                    TrackMouseEvent(&tme);
                    self->tracking_leave = true;
                }
                POINT pt{static_cast<int>(static_cast<int16_t>(LOWORD(lp))),
                        static_cast<int>(static_cast<int16_t>(HIWORD(lp)))};
                const int nh = self->hit_test(pt);
                if (nh != self->hover_btn) {
                    self->hover_btn = nh;
                    self->render(w);
                }
                SetCursor(LoadCursor(nullptr, nh != 0 ? IDC_HAND : IDC_ARROW));
                return 0;
            }
            case WM_MOUSELEAVE:
                self->tracking_leave = false;
                if (self->hover_btn != 0) {
                    self->hover_btn = 0;
                    self->render(w);
                }
                return 0;
            case WM_SETCURSOR:
                if (LOWORD(lp) == HTCLIENT) {
                    POINT pt{};
                    GetCursorPos(&pt);
                    ScreenToClient(w, &pt);
                    SetCursor(LoadCursor(nullptr, self->hit_test(pt) != 0 ? IDC_HAND : IDC_ARROW));
                    return TRUE;
                }
                break;
            case WM_LBUTTONUP:
                if (self->dragging) {
                    self->dragging = false;
                    ReleaseCapture();
                }
                return 0;
            case WM_CLOSE:
                DestroyWindow(w);
                return 0;
            case WM_DESTROY:
                KillTimer(w, 1);
                PostQuitMessage(0);
                return 0;
        }
        return DefWindowProcW(w, msg, wp, lp);
    }

    void thread_main() {
        enable_thread_dpi_awareness();
        dpi_scale = query_point_dpi_scale(target_screen_x + target_screen_w / 2, target_screen_y + 100);
        hover_btn = 0;
        tracking_leave = false;
        dragging = false;
        pulse_phase = 0.0f;
        pill_h = sc(44);
        cur_w = sc(countdown_mode.load() ? 236 : (has_mic.load() ? 364 : 322));
        const int init_x = target_screen_x + (target_screen_w - cur_w) / 2;
        const int init_y = target_screen_y + sc(18);

        ui_font = CreateFontW(-sc(13), 0, 0, 0, FW_MEDIUM, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, DEFAULT_PITCH, L"Microsoft YaHei UI");
        mono_font = CreateFontW(-sc(14), 0, 0, 0, FW_SEMIBOLD, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, ANTIALIASED_QUALITY, FIXED_PITCH, L"Consolas");

        static const wchar_t *kClassName = L"IplayRecordingPillClass";
        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = &NativeRecordingPill::wnd_proc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.hCursor = nullptr;
        wc.lpszClassName = kClassName;
        RegisterClassExW(&wc);

        HWND w = nullptr;
        bool aborted = false;
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            aborted = stop_requested;
        }
        if (!aborted) {
            w = CreateWindowExW(
                    WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_LAYERED,
                    kClassName, L"",
                    WS_POPUP | WS_VISIBLE,
                    init_x, init_y, cur_w, pill_h,
                    nullptr, nullptr, GetModuleHandleW(nullptr), this);
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            if (stop_requested) {
                aborted = true;
            } else {
                hwnd = w;
            }
        }
        if (aborted) {
            if (w) {
                DestroyWindow(w);
            }
        } else if (w) {
            // Exclude the floating capsule from screen capture so it never appears in the recorded video.
            SetWindowDisplayAffinity(w, WDA_EXCLUDEFROMCAPTURE);
            render(w);
            SetTimer(w, 1, 45, nullptr);
            MSG msg{};
            while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }

        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            hwnd = nullptr;
        }
        surface.destroy();
        if (ui_font) { DeleteObject(ui_font); ui_font = nullptr; }
        if (mono_font) { DeleteObject(mono_font); mono_font = nullptr; }
        running.store(false);
    }
};

// ============================================================================
// 3. Live Click-Through Capture-Excluded Region Recording Frame Border
// ============================================================================
class NativeRegionBorder {
public:
    void show(int global_x, int global_y, int width, int height) {
        hide();
        if (width < 4 || height < 4) {
            return;
        }
        reg_x = global_x;
        reg_y = global_y;
        reg_w = width;
        reg_h = height;
        paused.store(false);
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            stop_requested = false;
            hwnd = nullptr;
        }
        running.store(true);
        worker = std::thread(&NativeRegionBorder::thread_main, this);
    }

    void set_paused(bool value) {
        paused.store(value);
    }

    void hide() {
        running.store(false);
        HWND w = nullptr;
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            stop_requested = true;
            w = hwnd;
        }
        if (w && IsWindow(w)) {
            PostMessageW(w, WM_CLOSE, 0, 0);
        }
        if (worker.joinable()) {
            worker.join();
        }
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            hwnd = nullptr;
            stop_requested = false;
        }
    }

    ~NativeRegionBorder() { hide(); }

private:
    static constexpr int kPad = 4;

    int reg_x = 0;
    int reg_y = 0;
    int reg_w = 0;
    int reg_h = 0;
    std::atomic<bool> running{false};
    std::atomic<bool> paused{false};
    std::mutex hwnd_mutex;
    HWND hwnd = nullptr;
    bool stop_requested = false;
    std::thread worker;

    Surface32 surface;
    float pulse = 0.0f;

    void render(HWND w) {
        const int win_w = reg_w + kPad * 2;
        const int win_h = reg_h + kPad * 2;
        HDC screen_dc = GetDC(nullptr);
        HDC mem_dc = CreateCompatibleDC(screen_dc);
        if (surface.width != win_w || surface.height != win_h) {
            surface.create(screen_dc, win_w, win_h);
        } else if (surface.pixels) {
            std::memset(surface.pixels, 0, static_cast<size_t>(win_w) * static_cast<size_t>(win_h) * 4);
        }
        HGDIOBJ old_bmp = SelectObject(mem_dc, surface.bmp);

        pulse += 0.12f;
        const bool is_paused = paused.load();
        const uint8_t r = is_paused ? 251 : 239;
        const uint8_t g = is_paused ? 191 : 68;
        const uint8_t b = is_paused ? 36 : 68;
        const uint8_t a = is_paused ? 220 : static_cast<uint8_t>(165.0f + 85.0f * std::abs(std::sin(pulse)));

        // Outer 3px frame sitting outside the captured rectangle (interior stays 100% transparent).
        const int t = 3;
        surface.fill_rect(0, 0, win_w, t, r, g, b, a);
        surface.fill_rect(0, win_h - t, win_w, t, r, g, b, a);
        surface.fill_rect(0, t, t, win_h - t * 2, r, g, b, a);
        surface.fill_rect(win_w - t, t, t, win_h - t * 2, r, g, b, a);

        POINT pt_src{0, 0};
        SIZE sz{win_w, win_h};
        BLENDFUNCTION bf{};
        bf.BlendOp = AC_SRC_OVER;
        bf.SourceConstantAlpha = 255;
        bf.AlphaFormat = AC_SRC_ALPHA;
        UpdateLayeredWindow(w, screen_dc, nullptr, &sz, mem_dc, &pt_src, 0, &bf, ULW_ALPHA);

        SelectObject(mem_dc, old_bmp);
        DeleteDC(mem_dc);
        ReleaseDC(nullptr, screen_dc);
    }

    static LRESULT CALLBACK wnd_proc(HWND w, UINT msg, WPARAM wp, LPARAM lp) {
        auto *self = reinterpret_cast<NativeRegionBorder *>(GetWindowLongPtrW(w, GWLP_USERDATA));
        if (msg == WM_NCCREATE) {
            auto *cs = reinterpret_cast<CREATESTRUCTW *>(lp);
            self = static_cast<NativeRegionBorder *>(cs->lpCreateParams);
            SetWindowLongPtrW(w, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(self));
            return TRUE;
        }
        if (!self) {
            return DefWindowProcW(w, msg, wp, lp);
        }
        switch (msg) {
            case WM_NCHITTEST:
                return HTTRANSPARENT;
            case WM_MOUSEACTIVATE:
                return MA_NOACTIVATE;
            case WM_TIMER:
                self->render(w);
                return 0;
            case WM_CLOSE:
                DestroyWindow(w);
                return 0;
            case WM_DESTROY:
                KillTimer(w, 1);
                PostQuitMessage(0);
                return 0;
        }
        return DefWindowProcW(w, msg, wp, lp);
    }

    void thread_main() {
        enable_thread_dpi_awareness();
        pulse = 0.0f;

        static const wchar_t *kClassName = L"IplayRegionBorderClass";
        WNDCLASSEXW wc{};
        wc.cbSize = sizeof(wc);
        wc.lpfnWndProc = &NativeRegionBorder::wnd_proc;
        wc.hInstance = GetModuleHandleW(nullptr);
        wc.lpszClassName = kClassName;
        RegisterClassExW(&wc);

        HWND w = nullptr;
        bool aborted = false;
        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            aborted = stop_requested;
        }
        if (!aborted) {
            w = CreateWindowExW(
                    WS_EX_TOPMOST | WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TRANSPARENT | WS_EX_LAYERED,
                    kClassName, L"",
                    WS_POPUP | WS_VISIBLE,
                    reg_x - kPad, reg_y - kPad, reg_w + kPad * 2, reg_h + kPad * 2,
                    nullptr, nullptr, GetModuleHandleW(nullptr), this);
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            if (stop_requested) {
                aborted = true;
            } else {
                hwnd = w;
            }
        }
        if (aborted) {
            if (w) {
                DestroyWindow(w);
            }
        } else if (w) {
            SetWindowDisplayAffinity(w, WDA_EXCLUDEFROMCAPTURE);
            render(w);
            SetTimer(w, 1, 60, nullptr);
            MSG msg{};
            while (GetMessageW(&msg, nullptr, 0, 0) > 0) {
                TranslateMessage(&msg);
                DispatchMessageW(&msg);
            }
        }

        {
            std::lock_guard<std::mutex> lock(hwnd_mutex);
            hwnd = nullptr;
        }
        surface.destroy();
        running.store(false);
    }
};

} // namespace iplay_overlay
