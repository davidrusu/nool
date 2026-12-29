//! The real hub and backend for a view on this computer, over HTTP: `POST /<method>` with the
//! request as JSON; `GET /events` for what has come since the last time, once some has. Delivery is a loopback; with a relay's port, also to whoever else is there: a line of
//! hex a message, `<topic> <payload>`, which the relay passes on to the others.
//!
//! cargo run --example serve -- <libnool_module.dylib> <libnool_backend.dylib> <state dir> <port> [relay port]

use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::io::{BufRead, BufReader, Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::{Condvar, Mutex, OnceLock};
use std::time::Duration;

use logos_sdk::cbor::{DecodeOptions, Value, decode, encode};
use nool_host::{Hooks, Host};
use serde_json::{Value as Json, json};

struct Shared(*mut Host);
unsafe impl Send for Shared {}
unsafe impl Sync for Shared {}

static HOST: OnceLock<Shared> = OnceLock::new();
static EVENTS: Mutex<Vec<Json>> = Mutex::new(Vec::new());
static SOME: Condvar = Condvar::new();
static OTHERS: Mutex<Option<TcpStream>> = Mutex::new(None);

fn host() -> &'static Host {
    unsafe { &*HOST.get().unwrap().0 }
}

unsafe extern "C" fn view_event(_: *mut c_void, side: c_int, name: *const c_char, data: *const u8, len: usize) {
    let name = unsafe { CStr::from_ptr(name) }.to_string_lossy();
    let bytes = unsafe { std::slice::from_raw_parts(data, len) };
    let data = decode(bytes, &DecodeOptions::STRICT).map(|v| to_json(&v)).unwrap_or_default();
    if name == "nool_view.agents_picture_event" {
        if side > 0 {
            return;
        }
        // As the shim does, but that a camera's words stay in, and there is no storage network.
        std::thread::spawn(move || {
            let made = match std::fs::read(data["path"].as_str().unwrap()) {
                Ok(b) if b.len() < 120_000 => (Value::text("data"), Value::Bytes(b)),
                _ => (Value::text("failure"), Value::text("there is no storage here")),
            };
            ask(0, "agents_picture", Value::Map(vec![(Value::text("id"), Value::Uint(data["id"].as_u64().unwrap())), made]));
        });
        return;
    }
    EVENTS.lock().unwrap().push(json!({ "side": side, "name": name, "data": data }));
    SOME.notify_one();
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
    if unsafe { CStr::from_ptr(op) } == c"send" {
        // Back to us, as the relay would echo our own message.
        let bytes = unsafe { std::slice::from_raw_parts(payload, len) }.to_vec();
        let topic: CString = unsafe { CStr::from_ptr(topic) }.into();
        if let Some(relay) = &mut *OTHERS.lock().unwrap() {
            let _ = relay.write_all(format!("{} {}\n", hex(topic.as_bytes()), hex(&bytes)).as_bytes());
        }
        std::thread::spawn(move || arrived(&topic, &bytes));
    }
    0
}

fn arrived(topic: &CStr, bytes: &[u8]) {
    let Some(h) = HOST.get() else { return };
    unsafe { nool_host::ffi_delivery_message(h.0, c"0xabc".as_ptr(), topic.as_ptr(), bytes.as_ptr(), bytes.len(), 1) };
}

fn hex(b: &[u8]) -> String {
    b.iter().map(|b| format!("{b:02x}")).collect()
}

fn unhex(s: &str) -> Vec<u8> {
    (0..s.len() / 2).map(|i| u8::from_str_radix(&s[2 * i..2 * i + 2], 16).unwrap()).collect()
}

fn hear(from: TcpStream) {
    for line in BufReader::new(from).lines() {
        let Ok(line) = line else { return };
        let Some((topic, bytes)) = line.split_once(' ') else { continue };
        arrived(&CString::new(unhex(topic)).unwrap(), &unhex(bytes));
    }
}

unsafe extern "C" fn log(_: *mut c_void, line: *const c_char) {
    eprintln!("{}", unsafe { CStr::from_ptr(line) }.to_string_lossy());
}

fn to_json(v: &Value) -> Json {
    match v {
        Value::Uint(n) => json!(n),
        Value::Nint(n) => json!(-1 - *n as i64),
        Value::Bytes(b) => json!(b),
        Value::Text { bytes, .. } => json!(String::from_utf8_lossy(bytes)),
        Value::Array(a) => a.iter().map(to_json).collect(),
        Value::Map(m) => Json::Object(m.iter().map(|(k, v)| (to_json(k).as_str().unwrap_or_default().into(), to_json(v))).collect()),
        Value::Bool(b) => json!(b),
    }
}

fn from_json(j: &Json) -> Value {
    match j {
        Json::Null => Value::Map(vec![]),
        Json::Bool(b) => Value::Bool(*b),
        Json::Number(n) => match n.as_u64() {
            Some(n) => Value::Uint(n),
            None => {
                let n = n.as_f64().unwrap().round() as i64;
                if n < 0 { Value::Nint((-1 - n) as u64) } else { Value::Uint(n as u64) }
            }
        },
        Json::String(s) => Value::text(s),
        Json::Array(a) => Value::Array(a.iter().map(from_json).collect()),
        Json::Object(m) => Value::Map(m.iter().filter(|(_, v)| !v.is_null()).map(|(k, v)| (Value::text(k), from_json(v))).collect()),
    }
}

fn ask(side: usize, method: &str, req: Value) -> Json {
    match host().call_side(side, method, &encode(&req).unwrap()) {
        Ok(out) => decode(&out, &DecodeOptions::STRICT).map(|v| to_json(&v)).unwrap_or_default(),
        Err(e) => json!({ "failure": { "code": "unavailable", "detail": format!("{:?} {:?}", e.code(), e.message()) } }),
    }
}

/// `{ object, path }`: a picture as it is, in the backend's three steps.
fn upload(side: usize, req: &Json) -> Json {
    let path = req["path"].as_str().or(req["url"].as_str()).unwrap().trim_start_matches("file://");
    let path = std::path::Path::new(path);
    let bytes = std::fs::read(path).unwrap();
    let name = path.file_name().unwrap().to_string_lossy();
    let begun = ask(side, "upload_init", from_json(&json!({ "object": req["object"], "filename": name })));
    let Some(session) = begun["session"].as_str() else { return begun };
    for part in bytes.chunks(48 * 1024) {
        ask(side, "upload_chunk", Value::Map(vec![(Value::text("session"), Value::text(session)), (Value::text("data"), Value::Bytes(part.to_vec()))]));
    }
    ask(side, "upload_finalize", from_json(&json!({ "session": session })))
}

/// `{ name, tool, args }`: a call of an agent, as nool-mcp makes it.
fn agent(req: &Json) -> Json {
    let door = std::path::Path::new(ask(0, "agents", from_json(&json!({})))["program"].as_str().unwrap()).with_file_name("door");
    let Some(to) = std::fs::read(door).ok().and_then(|d| serde_json::from_slice::<Json>(&d).ok()) else { return json!({ "closed": true }) };
    let mut stream = TcpStream::connect(("127.0.0.1", to["port"].as_u64().unwrap() as u16)).unwrap();
    let call = json!({ "key": to["key"], "agent": { "id": req["name"], "name": req["name"] }, "tool": req["tool"], "args": req["args"] });
    writeln!(stream, "{call}").unwrap();
    let mut out = String::new();
    stream.read_to_string(&mut out).unwrap();
    serde_json::from_str(&out).unwrap_or_default()
}

fn answer(mut stream: TcpStream) -> std::io::Result<()> {
    let mut from = BufReader::new(stream.try_clone()?);
    let mut line = String::new();
    from.read_line(&mut line)?;
    let method = line.split(' ').nth(1).unwrap_or("/").trim_start_matches('/').to_owned();
    let mut len = 0;
    loop {
        line.clear();
        from.read_line(&mut line)?;
        if line.trim().is_empty() {
            break;
        }
        if let Some(n) = line.to_ascii_lowercase().strip_prefix("content-length:") {
            len = n.trim().parse().unwrap_or(0);
        }
    }
    let mut body = vec![0; len];
    from.read_exact(&mut body)?;
    let req: Json = serde_json::from_slice(&body).unwrap_or_default();
    let out = if method == "ask_beside" {
        reply(1, req["method"].as_str().unwrap_or_default(), &req["args"])
    } else {
        reply(0, &method, &req)
    }
    .to_string();
    write!(stream, "HTTP/1.1 200 OK\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{out}", out.len())
}

fn reply(side: usize, method: &str, req: &Json) -> Json {
    match method {
        "events" => {
            let (mut some, _) = SOME.wait_timeout_while(EVENTS.lock().unwrap(), Duration::from_secs(1), |e| e.is_empty()).unwrap();
            Json::Array(std::mem::take(&mut *some))
        }
        // How it went is an event, as the shim's.
        "upload_image" => {
            let made = upload(side, req);
            let mut said = json!({ "object": req["object"] });
            if let Some(f) = made.get("failure") {
                said["failure"] = f.clone();
            }
            said["last"] = made["last"].clone();
            EVENTS.lock().unwrap().push(json!({ "side": side, "name": "upload_finished", "data": said }));
            SOME.notify_one();
            made
        }
        "agent" => agent(req),
        // Every picture's original, if the folder has one: the storage network is not there.
        "request_original" => match std::fs::read(format!("{}/original.txt", std::env::args().nth(3).unwrap())) {
            Ok(url) => json!({ "state": "ready", "data_url": String::from_utf8(url).unwrap().trim() }),
            Err(_) => json!({ "state": "none" }),
        },
        "where" => json!(std::env::args().nth(3)),
        "open" => json!({ "state": ask(side, "get_view_state", from_json(&json!({}))), "rows": ask(side, "pages_snapshot", from_json(&json!({})))["rows"] }),
        m => ask(side, m, from_json(req)),
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let hooks = Hooks { user_data: std::ptr::null_mut(), view_event: Some(view_event), delivery: Some(delivery), log: Some(log) };
    if let Some(port) = args.get(5) {
        let relay = TcpStream::connect(("127.0.0.1", port.parse().unwrap())).unwrap();
        let from = relay.try_clone().unwrap();
        std::thread::spawn(move || hear(from));
        *OTHERS.lock().unwrap() = Some(relay);
    }
    let host = Host::start(args[1].as_ref(), args[2].as_ref(), args[3].as_ref(), hooks).expect("start");
    let _ = HOST.set(Shared(Box::into_raw(Box::new(host))));
    let door = TcpListener::bind(("127.0.0.1", args[4].parse().unwrap())).unwrap();
    println!("ready");
    for stream in door.incoming().flatten() {
        std::thread::spawn(move || answer(stream));
    }
}
