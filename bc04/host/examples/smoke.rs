//! Drives the real hub + backend through nool-host, with no Qt: delivery is a loopback.
//!
//! cargo run --example smoke -- <libnool_module.dylib> <libnool_backend.dylib> <state dir>

use std::ffi::{CStr, c_char, c_int, c_void};
use std::sync::atomic::{AtomicUsize, Ordering};
use std::time::Duration;

use logos_sdk::cbor::{DecodeOptions, Value, decode, encode};
use nool_host::{Hooks, Host};

static HOST: AtomicUsize = AtomicUsize::new(0);

unsafe extern "C" fn view_event(_: *mut c_void, _: c_int, name: *const c_char, data: *const u8, len: usize) {
    let name = unsafe { CStr::from_ptr(name) }.to_string_lossy();
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    println!("  event {name}: {}", show(bytes, 300));
}

unsafe extern "C" fn delivery(
    _: *mut c_void,
    op: *const c_char,
    topic: *const c_char,
    payload: *const u8,
    len: usize,
    _err: *mut c_char,
    _cap: usize,
) -> c_int {
    let op = unsafe { CStr::from_ptr(op) }.to_string_lossy().into_owned();
    let topic_s = unsafe { CStr::from_ptr(topic) }.to_string_lossy().into_owned();
    println!("  delivery.{op} {topic_s} ({len} bytes)");
    if op == "start" {
        std::thread::sleep(Duration::from_millis(200));
    }
    if op == "send" {
        // Loop it back, as the relay would echo our own message.
        let bytes = unsafe { std::slice::from_raw_parts(payload, len) }.to_vec();
        std::thread::spawn(move || {
            let h = HOST.load(Ordering::Acquire) as *mut Host;
            let topic = std::ffi::CString::new(topic_s).unwrap();
            unsafe {
                nool_host::ffi_delivery_message(h, c"0xabc".as_ptr(), topic.as_ptr(), bytes.as_ptr(), bytes.len(), 1)
            };
        });
    }
    0
}

unsafe extern "C" fn log(_: *mut c_void, line: *const c_char) {
    println!("  log {}", unsafe { CStr::from_ptr(line) }.to_string_lossy());
}

fn show(bytes: &[u8], max: usize) -> String {
    let s = match decode(bytes, &DecodeOptions::STRICT) {
        Ok(v) => fmt(&v),
        Err(e) => format!("<{e:?}>"),
    };
    if s.len() > max { format!("{}…", &s[..s.char_indices().take_while(|(i, _)| *i < max).last().map_or(0, |(i, _)| i)]) } else { s }
}

fn fmt(v: &Value) -> String {
    match v {
        Value::Uint(n) => n.to_string(),
        Value::Nint(n) => format!("-{}", n + 1),
        Value::Bytes(b) => format!("h'{}b'", b.len()),
        Value::Text { bytes, .. } => format!("{:?}", String::from_utf8_lossy(bytes)),
        Value::Array(a) => format!("[{}]", a.iter().map(fmt).collect::<Vec<_>>().join(", ")),
        Value::Map(m) => format!("{{{}}}", m.iter().map(|(k, v)| format!("{}: {}", fmt(k), fmt(v))).collect::<Vec<_>>().join(", ")),
        Value::Bool(b) => b.to_string(),
    }
}

fn map(fields: &[(&str, Value)]) -> Vec<u8> {
    encode(&Value::Map(fields.iter().map(|(k, v)| (Value::text(k), v.clone())).collect())).unwrap()
}

fn call(host: &Host, method: &str, req: Vec<u8>) -> Option<Value> {
    match host.call(method, &req) {
        Ok(resp) => {
            println!("{method} -> {}", show(&resp, 600));
            decode(&resp, &DecodeOptions::STRICT).ok()
        }
        Err(e) => {
            println!("{method} -> ERROR {:?} {:?}", e.code(), e.message());
            None
        }
    }
}

fn get<'a>(v: &'a Value, key: &str) -> Option<&'a Value> {
    match v {
        Value::Map(m) => m.iter().find(|(k, _)| matches!(k, Value::Text { bytes, .. } if bytes == key.as_bytes())).map(|(_, v)| v),
        _ => None,
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let hooks = Hooks {
        user_data: std::ptr::null_mut(),
        view_event: Some(view_event),
        delivery: Some(delivery),
        log: Some(log),
    };
    let host = Host::start(args[1].as_ref(), args[2].as_ref(), args[3].as_ref(), hooks).expect("start");
    let host = Box::into_raw(Box::new(host));
    HOST.store(host as usize, Ordering::Release);
    let host = unsafe { &*host };

    call(host, "start", map(&[]));
    std::thread::sleep(Duration::from_millis(500));
    call(host, "join_space", map(&[("space", Value::text("smoke"))]));
    std::thread::sleep(Duration::from_millis(500));
    call(host, "new_page", map(&[]));
    std::thread::sleep(Duration::from_millis(300));
    let vs = call(host, "get_view_state", map(&[]));
    // Type into the first block of the layout.
    let first = vs.as_ref().and_then(|v| get(v, "layout")).and_then(|l| get(l, "nodes")).and_then(|l| match l {
        Value::Array(a) => a.first().cloned(),
        _ => None,
    });
    if let Some(node) = first {
        if let Some(Value::Text { bytes, .. }) = get(&node, "obj").or_else(|| get(&node, "object")) {
            let obj = String::from_utf8_lossy(bytes).into_owned();
            println!("first block {obj}");
            call(host, "apply_block_edit", map(&[
                ("object", Value::text(&obj)),
                ("seq", Value::Uint(1)),
                ("pos", Value::Uint(0)),
                ("removed", Value::Uint(0)),
                ("inserted", Value::text("hello from basecamp 0.4")),
            ]));
        } else {
            println!("first node: {}", fmt(&node));
        }
    }
    call(host, "pages_snapshot", map(&[]));
    call(host, "page_dag", map(&[]));
    std::thread::sleep(Duration::from_millis(1500));
    println!("stopping");
    unsafe { drop(Box::from_raw(HOST.load(Ordering::Acquire) as *mut Host)) };
    println!("stopped");
}
