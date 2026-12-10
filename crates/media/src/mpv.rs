use libloading::Library;
use serde_json::{Map, Value};
use std::{
    ffi::{c_char, c_int, c_void, CStr, CString},
    path::Path,
    ptr::{self, NonNull},
    time::Duration,
};
use thiserror::Error;

#[derive(Debug, Error)]
pub enum Error {
    #[error("无法加载 libmpv：{0}")]
    Library(String),
    #[error("libmpv：{0}")]
    Engine(String),
    #[error("参数包含无效字符")]
    InvalidString(#[from] std::ffi::NulError),
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum Event {
    Loaded,
    PlaybackRestart,
    Ended,
    Failed(i32),
    ShaderError,
    Shutdown,
    Other,
}

const OPTION_NOT_FOUND: c_int = -5;
const NODE_FLAG: c_int = 3;
const NODE_INT: c_int = 4;
const NODE_DOUBLE: c_int = 5;
const NODE_VALUE: c_int = 6;
const NODE_ARRAY: c_int = 7;
const NODE_MAP: c_int = 8;
const NODE_STRING: c_int = 1;

#[repr(C)]
union NodeValue {
    string: *const c_char,
    flag: c_int,
    int: i64,
    double: f64,
    list: *const NodeList,
}

#[repr(C)]
struct Node {
    value: NodeValue,
    format: c_int,
}

#[repr(C)]
struct NodeList {
    count: c_int,
    values: *const Node,
    keys: *const *const c_char,
}

#[repr(C)]
struct RawEvent {
    id: c_int,
    error: c_int,
    userdata: u64,
    data: *const c_void,
}

#[repr(C)]
struct EndFile {
    reason: c_int,
    error: c_int,
}

#[repr(C)]
struct LogMessage {
    prefix: *const c_char,
    level: *const c_char,
    text: *const c_char,
}

type Handle = *mut c_void;

struct Api {
    initialize: unsafe extern "C" fn(Handle) -> c_int,
    destroy: unsafe extern "C" fn(Handle),
    option: unsafe extern "C" fn(Handle, *const c_char, *const c_char) -> c_int,
    set: unsafe extern "C" fn(Handle, *const c_char, *const c_char) -> c_int,
    get: unsafe extern "C" fn(Handle, *const c_char, c_int, *mut Node) -> c_int,
    free_node: unsafe extern "C" fn(*mut Node),
    command: unsafe extern "C" fn(Handle, *const *const c_char) -> c_int,
    wait: unsafe extern "C" fn(Handle, f64) -> *const RawEvent,
    error: unsafe extern "C" fn(c_int) -> *const c_char,
    logs: unsafe extern "C" fn(Handle, *const c_char) -> c_int,
    _library: Library,
}

pub struct Mpv {
    api: Api,
    handle: NonNull<c_void>,
}

impl Mpv {
    /// Construct and use the player on its owning thread.
    pub fn open(library: Option<&Path>, initial: &[(&str, &str)]) -> Result<Self, Error> {
        let library = match library {
            Some(path) => open_library(path).map_err(|err| Error::Library(err.to_string()))?,
            None => load_system()?,
        };
        // The exact libmpv C signatures are copied into typed pointers. Api owns the library
        // until the handle has been terminated, so the function pointers remain valid.
        let (api, create, version) = unsafe {
            let create = symbol::<unsafe extern "C" fn() -> Handle>(&library, b"mpv_create\0")?;
            let version = symbol::<unsafe extern "C" fn() -> std::os::raw::c_ulong>(
                &library,
                b"mpv_client_api_version\0",
            )?;
            (
                Api {
                    initialize: symbol(&library, b"mpv_initialize\0")?,
                    destroy: symbol(&library, b"mpv_terminate_destroy\0")?,
                    option: symbol(&library, b"mpv_set_option_string\0")?,
                    set: symbol(&library, b"mpv_set_property_string\0")?,
                    get: symbol(&library, b"mpv_get_property\0")?,
                    free_node: symbol(&library, b"mpv_free_node_contents\0")?,
                    command: symbol(&library, b"mpv_command\0")?,
                    wait: symbol(&library, b"mpv_wait_event\0")?,
                    error: symbol(&library, b"mpv_error_string\0")?,
                    logs: symbol(&library, b"mpv_request_log_messages\0")?,
                    _library: library,
                },
                create,
                version,
            )
        };
        if unsafe { version() } >> 16 != 2 {
            return Err(Error::Library("需要 mpv Client API 2.x".into()));
        }
        let handle = NonNull::new(unsafe { create() })
            .ok_or_else(|| Error::Engine("无法创建播放实例".into()))?;
        let player = Self { api, handle };
        for (key, value) in [
            ("config", "no"),
            ("load-scripts", "no"),
            ("ytdl", "no"),
            ("idle", "yes"),
            ("osc", "no"),
            ("input-default-bindings", "no"),
            ("input-vo-keyboard", "no"),
            ("hwdec", "auto-safe"),
            ("load-unsafe-playlists", "no"),
            ("keep-open", "no"),
            ("terminal", "no"),
        ]
        .into_iter()
        .chain(initial.iter().copied())
        {
            // Minimal LGPL builds omit Lua, JavaScript and native plugins.
            // If a corresponding option is missing, the feature is already unavailable.
            let optional = value == "no" && matches!(key, "load-scripts" | "osc" | "ytdl");
            player.set_with(player.api.option, key, value, optional)?;
        }
        player.check(unsafe { (player.api.initialize)(handle.as_ptr()) })?;
        let level = CString::new("error")?;
        player.check(unsafe { (player.api.logs)(handle.as_ptr(), level.as_ptr()) })?;
        Ok(player)
    }

    fn set_with(
        &self,
        function: unsafe extern "C" fn(Handle, *const c_char, *const c_char) -> c_int,
        name: &str,
        value: &str,
        allow_missing: bool,
    ) -> Result<(), Error> {
        let (encoded_name, value) = (CString::new(name)?, CString::new(value)?);
        let code = unsafe { function(self.handle.as_ptr(), encoded_name.as_ptr(), value.as_ptr()) };
        if code == OPTION_NOT_FOUND && allow_missing {
            return Ok(());
        }
        if code < 0 {
            return Err(Error::Engine(format!("{name}: {}", self.explain(code))));
        }
        Ok(())
    }

    pub fn set(&self, name: &str, value: &str) -> Result<(), Error> {
        self.set_with(self.api.set, name, value, false)
    }

    pub fn command(&self, args: &[&str]) -> Result<(), Error> {
        let encoded = args
            .iter()
            .map(|arg| CString::new(*arg))
            .collect::<Result<Vec<_>, _>>()?;
        let pointers = encoded
            .iter()
            .map(|arg| arg.as_ptr())
            .chain([ptr::null()])
            .collect::<Vec<_>>();
        self.check(unsafe { (self.api.command)(self.handle.as_ptr(), pointers.as_ptr()) })
    }

    pub fn get(&self, name: &str) -> Value {
        let Ok(name) = CString::new(name) else {
            return Value::Null;
        };
        let mut node = Node {
            value: NodeValue { int: 0 },
            format: 0,
        };
        if unsafe { (self.api.get)(self.handle.as_ptr(), name.as_ptr(), NODE_VALUE, &mut node) } < 0
        {
            return Value::Null;
        }
        // The root and its children belong to mpv. Copy the graph before freeing it.
        let value = unsafe { read_node(&node, 0) };
        unsafe { (self.api.free_node)(&mut node) };
        value
    }

    pub fn event(&self, timeout: Duration) -> Event {
        let event =
            unsafe { (self.api.wait)(self.handle.as_ptr(), timeout.as_secs_f64()).as_ref() };
        let Some(event) = event else {
            return Event::Other;
        };
        match event.id {
            1 => Event::Shutdown,
            8 => Event::Loaded,
            21 => Event::PlaybackRestart,
            7 => match unsafe { event.data.cast::<EndFile>().as_ref() } {
                Some(end) if end.reason == 0 => Event::Ended,
                Some(end) if end.reason == 4 => Event::Failed(end.error),
                _ => Event::Other,
            },
            2 => match unsafe { event.data.cast::<LogMessage>().as_ref() } {
                Some(log)
                    if unsafe { copy_string(log.prefix) }.contains("gpu")
                        && unsafe { copy_string(log.text) }
                            .contains("shader compile log (status=0)") =>
                {
                    Event::ShaderError
                }
                _ => Event::Other,
            },
            _ => Event::Other,
        }
    }

    pub fn explain(&self, code: c_int) -> String {
        unsafe { copy_string((self.api.error)(code)) }
    }

    fn check(&self, code: c_int) -> Result<(), Error> {
        if code < 0 {
            Err(Error::Engine(self.explain(code)))
        } else {
            Ok(())
        }
    }
}

impl Drop for Mpv {
    fn drop(&mut self) {
        unsafe { (self.api.destroy)(self.handle.as_ptr()) };
    }
}

unsafe fn read_node(node: &Node, depth: usize) -> Value {
    if depth > 24 {
        return Value::Null;
    }
    match node.format {
        NODE_STRING => Value::from(copy_string(node.value.string)),
        NODE_FLAG => Value::from(node.value.flag != 0),
        NODE_INT => Value::from(node.value.int),
        NODE_DOUBLE => Value::from(node.value.double),
        NODE_ARRAY | NODE_MAP => {
            let Some(list) = node.value.list.as_ref() else {
                return Value::Null;
            };
            let count = list.count.clamp(0, 100_000) as usize;
            if list.values.is_null() {
                return Value::Null;
            }
            let items = std::slice::from_raw_parts(list.values, count);
            if node.format == NODE_ARRAY {
                Value::Array(
                    items
                        .iter()
                        .map(|item| read_node(item, depth + 1))
                        .collect(),
                )
            } else if !list.keys.is_null() {
                let keys = std::slice::from_raw_parts(list.keys, count);
                Value::Object(
                    keys.iter()
                        .zip(items)
                        .map(|(key, item)| (copy_string(*key), read_node(item, depth + 1)))
                        .collect::<Map<_, _>>(),
                )
            } else {
                Value::Null
            }
        }
        _ => Value::Null,
    }
}

unsafe fn symbol<T: Copy>(library: &Library, name: &[u8]) -> Result<T, Error> {
    library
        .get::<T>(name)
        .map(|symbol| *symbol)
        .map_err(|err| Error::Library(err.to_string()))
}

unsafe fn copy_string(value: *const c_char) -> String {
    if value.is_null() {
        String::new()
    } else {
        CStr::from_ptr(value).to_string_lossy().into_owned()
    }
}

#[cfg(windows)]
fn open_library(path: &Path) -> Result<Library, libloading::Error> {
    use libloading::os::windows::{
        Library as WindowsLibrary, LOAD_LIBRARY_SEARCH_DEFAULT_DIRS,
        LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR,
    };
    // All candidates are absolute paths from the installed resources, app directory, or
    // explicitly configured PATH. Resolve dependent DLLs alongside the selected library.
    unsafe {
        WindowsLibrary::load_with_flags(
            path,
            LOAD_LIBRARY_SEARCH_DLL_LOAD_DIR | LOAD_LIBRARY_SEARCH_DEFAULT_DIRS,
        )
        .map(Library::from)
    }
}

#[cfg(not(windows))]
fn open_library(path: &Path) -> Result<Library, libloading::Error> {
    unsafe { Library::new(path) }
}

#[cfg(windows)]
fn load_system() -> Result<Library, Error> {
    let application = std::env::current_exe()
        .ok()
        .and_then(|path| path.parent().map(Path::to_owned));
    let paths = std::env::var_os("PATH");
    let mut last = "请安装 64 位 mpv-2.dll，并将其目录添加到 PATH".to_string();
    for directory in application
        .into_iter()
        .chain(paths.as_ref().into_iter().flat_map(std::env::split_paths))
        .filter(|directory| directory.is_absolute())
    {
        for name in ["mpv-2.dll", "libmpv-2.dll"] {
            let candidate = directory.join(name);
            if !candidate.is_file() {
                continue;
            }
            match open_library(&candidate) {
                Ok(library) => return Ok(library),
                Err(error) => last = error.to_string(),
            }
        }
    }
    Err(Error::Library(last))
}

#[cfg(not(windows))]
fn load_system() -> Result<Library, Error> {
    #[cfg(target_os = "linux")]
    let candidates = ["libmpv.so.2", "libmpv.so"];
    #[cfg(not(target_os = "linux"))]
    let candidates = ["libmpv.2.dylib", "libmpv.dylib"];
    let mut last = String::new();
    for candidate in candidates {
        match open_library(Path::new(candidate)) {
            Ok(library) => return Ok(library),
            Err(error) => last = error.to_string(),
        }
    }
    Err(Error::Library(last))
}
