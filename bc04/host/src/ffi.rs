//! The C API the Qt shim links (include/nool_host.h).

use std::ffi::{CStr, c_char, c_int, c_void};
use std::path::Path;

use crate::Host;

/// The shim's side. Every callback may be called from any thread.
#[repr(C)]
pub struct Hooks {
    pub user_data: *mut c_void,
    /// A backend event for the view of a side (its qualified id and CBOR payload).
    pub view_event: Option<unsafe extern "C" fn(*mut c_void, c_int, *const c_char, *const u8, usize)>,
    /// A delivery_module call: `op` is "start" (createNode + start), "subscribe",
    /// "unsubscribe" or "send". Returns 0, or nonzero with a message in `err`.
    pub delivery: Option<
        unsafe extern "C" fn(*mut c_void, *const c_char, *const c_char, *const u8, usize, *mut c_char, usize) -> c_int,
    >,
    /// A diagnostic line.
    pub log: Option<unsafe extern "C" fn(*mut c_void, *const c_char)>,
}

// SAFETY: the shim promises thread-safe callbacks (see the header).
unsafe impl Send for Hooks {}
// SAFETY: as above.
unsafe impl Sync for Hooks {}

impl Hooks {
    pub(crate) fn view_event(&self, side: usize, name: &CStr, data: &[u8]) {
        if let Some(f) = self.view_event {
            // SAFETY: the shim's callback; the arguments are valid for the call.
            unsafe { f(self.user_data, side as c_int, name.as_ptr(), data.as_ptr(), data.len()) };
        }
    }

    pub(crate) fn delivery(&self, op: &str, topic: &str, payload: &[u8]) -> Result<(), String> {
        let Some(f) = self.delivery else {
            return Err("delivery is not wired".into());
        };
        let op = std::ffi::CString::new(op).map_err(|_| "bad op".to_string())?;
        let topic = std::ffi::CString::new(topic).map_err(|_| "bad topic".to_string())?;
        let mut err = [0 as c_char; 512];
        // SAFETY: the shim's callback; the buffers are valid for the call.
        let rc = unsafe {
            f(self.user_data, op.as_ptr(), topic.as_ptr(), payload.as_ptr(), payload.len(), err.as_mut_ptr(), err.len())
        };
        if rc == 0 {
            return Ok(());
        }
        err[err.len() - 1] = 0;
        // SAFETY: NUL-terminated above.
        let msg = unsafe { CStr::from_ptr(err.as_ptr()) }.to_string_lossy().into_owned();
        Err(if msg.is_empty() { format!("delivery_module {} failed", op.to_string_lossy()) } else { msg })
    }

    pub(crate) fn log(&self, line: &str) {
        match (self.log, std::ffi::CString::new(line)) {
            // SAFETY: the shim's callback.
            (Some(f), Ok(c)) => unsafe { f(self.user_data, c.as_ptr()) },
            _ => eprintln!("{line}"),
        }
    }
}

pub(crate) fn write_err(err: *mut c_char, cap: usize, msg: &str) {
    if err.is_null() || cap == 0 {
        return;
    }
    let n = msg.len().min(cap - 1);
    // SAFETY: the caller's buffer holds `cap` bytes.
    unsafe {
        std::ptr::copy_nonoverlapping(msg.as_ptr(), err.cast::<u8>(), n);
        *err.add(n) = 0;
    }
}

pub(crate) unsafe fn path<'a>(p: *const c_char) -> Option<&'a Path> {
    if p.is_null() {
        return None;
    }
    // SAFETY: a NUL-terminated string from the caller.
    unsafe { CStr::from_ptr(p) }.to_str().ok().map(Path::new)
}

/// Loads both modules. Null on failure, with the reason in `err`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_host_start(
    hub_lib: *const c_char,
    backend_lib: *const c_char,
    state_dir: *const c_char,
    hooks: Hooks,
    err: *mut c_char,
    err_cap: usize,
) -> *mut Host {
    let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        // SAFETY: the caller's strings.
        let (Some(hub), Some(backend), Some(state)) = (unsafe { path(hub_lib) }, unsafe { path(backend_lib) }, unsafe { path(state_dir) }) else {
            return Err("a path is missing or not UTF-8".to_string());
        };
        Host::start(hub, backend, state, hooks)
    }));
    match r {
        Ok(Ok(host)) => Box::into_raw(Box::new(host)),
        Ok(Err(e)) => {
            write_err(err, err_cap, &e);
            std::ptr::null_mut()
        }
        Err(_) => {
            write_err(err, err_cap, "nool-host panicked while starting");
            std::ptr::null_mut()
        }
    }
}

/// One backend method, for a side of the window: 0, or 1 where there are two. Returns 0 with the response in `out` (free it with `nool_host_free`), or
/// the Logos error code with the message in `err`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_host_call(
    host: *mut Host,
    side: c_int,
    method: *const c_char,
    params: *const u8,
    params_len: usize,
    out: *mut *mut u8,
    out_len: *mut usize,
    err: *mut c_char,
    err_cap: usize,
) -> c_int {
    if host.is_null() || method.is_null() || out.is_null() || out_len.is_null() {
        write_err(err, err_cap, "null argument");
        return 2;
    }
    // SAFETY: a live host; the caller's buffers.
    let (host, method, params) = unsafe {
        let params = if params_len == 0 { &[][..] } else { std::slice::from_raw_parts(params, params_len) };
        (&*host, CStr::from_ptr(method).to_string_lossy(), params)
    };
    let r = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| host.call_side(side as usize, &method, params)));
    match r {
        Ok(Ok(bytes)) => {
            let boxed = bytes.into_boxed_slice();
            // SAFETY: the caller's out-pointers.
            unsafe {
                *out_len = boxed.len();
                *out = Box::into_raw(boxed).cast::<u8>();
            }
            0
        }
        Ok(Err(f)) => {
            write_err(err, err_cap, &crate::describe(&f));
            f.code().raw().0.max(1)
        }
        Err(_) => {
            write_err(err, err_cap, "nool-host panicked");
            3
        }
    }
}

#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_host_free(ptr: *mut u8, len: usize) {
    if !ptr.is_null() {
        // SAFETY: a buffer `nool_host_call` returned, freed once.
        drop(unsafe { Box::from_raw(std::ptr::slice_from_raw_parts_mut(ptr, len)) });
    }
}

/// 0.4.x's `messageReceived`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_host_delivery_message(
    host: *mut Host,
    hash: *const c_char,
    topic: *const c_char,
    payload: *const u8,
    payload_len: usize,
    timestamp_ns: i64,
) {
    if host.is_null() || topic.is_null() {
        return;
    }
    // SAFETY: a live host; the caller's strings and bytes.
    unsafe {
        let host = &*host;
        let hash = if hash.is_null() { String::new() } else { CStr::from_ptr(hash).to_string_lossy().into_owned() };
        let topic = CStr::from_ptr(topic).to_string_lossy();
        let payload = if payload_len == 0 { &[][..] } else { std::slice::from_raw_parts(payload, payload_len) };
        let inner = host.inner();
        inner.delivery.message(inner, &hash, &topic, payload, timestamp_ns);
    }
}

/// 0.4.x's `connectionStateChanged`.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_host_delivery_connection(host: *mut Host, status: *const c_char) {
    if host.is_null() || status.is_null() {
        return;
    }
    // SAFETY: a live host; the caller's string.
    unsafe {
        let host = &*host;
        let status = CStr::from_ptr(status).to_string_lossy();
        let inner = host.inner();
        inner.delivery.connection(inner, &status);
    }
}

/// Stops both modules and frees the host.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn nool_host_stop(host: *mut Host) {
    if !host.is_null() {
        // SAFETY: a host `nool_host_start` returned, stopped once.
        drop(unsafe { Box::from_raw(host) });
    }
}
