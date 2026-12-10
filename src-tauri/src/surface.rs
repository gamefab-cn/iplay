use raw_window_handle::{HasWindowHandle, RawWindowHandle};
use serde::Deserialize;

#[derive(Clone, Copy, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct Bounds {
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub visible: bool,
}

impl Bounds {
    pub fn valid(self) -> bool {
        (0..=32767).contains(&self.x)
            && (0..=32767).contains(&self.y)
            && self.width <= 16384
            && self.height <= 16384
    }

    fn shown(self) -> bool {
        self.visible && self.width >= 2 && self.height >= 2
    }
}

#[cfg(windows)]
mod platform {
    use super::*;
    use std::{ffi::c_void, ptr};
    use windows_sys::Win32::UI::WindowsAndMessaging::{
        CreateWindowExW, DestroyWindow, SetWindowPos, ShowWindow, HWND_TOP, SWP_NOACTIVATE,
        SW_HIDE, SW_SHOWNOACTIVATE, WS_CHILD, WS_CLIPCHILDREN, WS_CLIPSIBLINGS, WS_EX_NOACTIVATE,
    };

    pub struct Surface {
        hwnd: usize,
    }

    impl Surface {
        pub fn create(window: &tauri::WebviewWindow) -> Result<Self, String> {
            let handle = window
                .window_handle()
                .map_err(|error| error.to_string())?
                .as_raw();
            let RawWindowHandle::Win32(handle) = handle else {
                return Err("需要 Windows 桌面窗口".into());
            };
            let class: Vec<u16> = "STATIC\0".encode_utf16().collect();
            // The child is initially hidden and all window operations run on the UI thread.
            let child = unsafe {
                CreateWindowExW(
                    WS_EX_NOACTIVATE,
                    class.as_ptr(),
                    ptr::null(),
                    WS_CHILD | WS_CLIPSIBLINGS | WS_CLIPCHILDREN,
                    0,
                    0,
                    1,
                    1,
                    handle.hwnd.get() as *mut c_void,
                    ptr::null_mut(),
                    ptr::null_mut(),
                    ptr::null(),
                )
            };
            if child.is_null() {
                return Err(std::io::Error::last_os_error().to_string());
            }
            Ok(Self {
                hwnd: child as usize,
            })
        }

        pub fn id(&self) -> u64 {
            self.hwnd as u64
        }

        pub fn set_bounds(&self, bounds: Bounds) {
            let hwnd = self.hwnd as *mut c_void;
            unsafe {
                if bounds.shown() {
                    SetWindowPos(
                        hwnd,
                        HWND_TOP,
                        bounds.x,
                        bounds.y,
                        bounds.width as i32,
                        bounds.height as i32,
                        SWP_NOACTIVATE,
                    );
                    ShowWindow(hwnd, SW_SHOWNOACTIVATE);
                } else {
                    ShowWindow(hwnd, SW_HIDE);
                }
            }
        }
    }

    impl Drop for Surface {
        fn drop(&mut self) {
            unsafe { DestroyWindow(self.hwnd as *mut c_void) };
        }
    }
}

#[cfg(target_os = "linux")]
mod platform {
    use super::*;
    use std::ptr;
    use x11_dl::xlib;

    pub struct Surface {
        xlib: xlib::Xlib,
        display: usize,
        window: xlib::Window,
    }

    impl Surface {
        pub fn create(window: &tauri::WebviewWindow) -> Result<Self, String> {
            let handle = window
                .window_handle()
                .map_err(|error| error.to_string())?
                .as_raw();
            let parent = match handle {
                RawWindowHandle::Xlib(handle) => handle.window,
                RawWindowHandle::Xcb(handle) => handle.window.get().into(),
                _ => return Err("视频嵌入目前需要 Linux X11 或 XWayland 会话".into()),
            };
            let xlib = xlib::Xlib::open().map_err(|error| error.to_string())?;
            // This X connection belongs to the UI thread and is separate from GTK's.
            let display = unsafe { (xlib.XOpenDisplay)(ptr::null()) };
            if display.is_null() {
                return Err("无法连接 X11".into());
            }
            let child = unsafe { (xlib.XCreateSimpleWindow)(display, parent, 0, 0, 1, 1, 0, 0, 0) };
            if child == 0 {
                unsafe { (xlib.XCloseDisplay)(display) };
                return Err("无法创建 X11 视频窗口".into());
            }
            unsafe { (xlib.XSync)(display, 0) };
            Ok(Self {
                xlib,
                display: display as usize,
                window: child,
            })
        }

        pub fn id(&self) -> u64 {
            self.window
        }

        pub fn set_bounds(&self, bounds: Bounds) {
            let display = self.display as *mut xlib::Display;
            unsafe {
                if bounds.shown() {
                    (self.xlib.XMoveResizeWindow)(
                        display,
                        self.window,
                        bounds.x,
                        bounds.y,
                        bounds.width,
                        bounds.height,
                    );
                    (self.xlib.XMapRaised)(display, self.window);
                } else {
                    (self.xlib.XUnmapWindow)(display, self.window);
                }
                (self.xlib.XFlush)(display);
            }
        }
    }

    impl Drop for Surface {
        fn drop(&mut self) {
            // Closing the private display releases the child window and its resources.
            unsafe { (self.xlib.XCloseDisplay)(self.display as *mut xlib::Display) };
        }
    }
}

#[cfg(not(any(windows, target_os = "linux")))]
compile_error!("Prism supports Windows and Linux X11.");

pub use platform::Surface;
