//! Two people in one space: two of the real hub + backend, their deliveries joined. One edits a
//! text the other is changing, then deletes a very long one. Panics when they come to differ.
//!
//! cargo run --example pair -- <nool_lcn_hub.dylib> <nool_lcn_ui.dylib> <empty dir>

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::sync::{Condvar, Mutex, OnceLock, mpsc};
use std::time::{Duration, Instant};

use logos_sdk::cbor::{DecodeOptions, Value, decode, encode};
use nool_host::{Hooks, Host};

type Message = (usize, String, Vec<u8>);
static RELAY: OnceLock<Mutex<mpsc::Sender<Message>>> = OnceLock::new();
/// (who, object) -> the text last pushed to that view, with its revision.
static TEXTS: Mutex<Option<HashMap<(usize, String), (String, u64)>>> = Mutex::new(None);
static CHANGED: Condvar = Condvar::new();

fn text(v: &Value) -> Option<String> {
    match v {
        Value::Text { bytes, .. } => Some(String::from_utf8_lossy(bytes).into_owned()),
        _ => None,
    }
}

fn get<'a>(v: &'a Value, key: &str) -> Option<&'a Value> {
    let Value::Map(m) = v else { return None };
    m.iter().find(|(k, _)| text(k).as_deref() == Some(key)).map(|(_, v)| v)
}

unsafe extern "C" fn view_event(who: *mut c_void, name: *const c_char, data: *const u8, len: usize) {
    let name = unsafe { CStr::from_ptr(name) }.to_string_lossy();
    if name.contains("error") {
        println!("{}: {name}: {:?}", who as usize, unsafe { std::slice::from_raw_parts(data, len) }.escape_ascii().to_string());
    }
    if !name.contains("block_updated") {
        return;
    }
    let v = decode(unsafe { std::slice::from_raw_parts(data, len) }, &DecodeOptions::STRICT).unwrap();
    let Some(Value::Uint(rev)) = get(&v, "rev") else { panic!("no rev") };
    let (object, t) = (text(get(&v, "object").unwrap()).unwrap(), text(get(&v, "text").unwrap()).unwrap());
    TEXTS.lock().unwrap().get_or_insert_default().insert((who as usize, object), (t, *rev));
    CHANGED.notify_all();
}

unsafe extern "C" fn delivery(
    who: *mut c_void,
    op: *const c_char,
    topic: *const c_char,
    payload: *const u8,
    len: usize,
    _: *mut c_char,
    _: usize,
) -> c_int {
    if unsafe { CStr::from_ptr(op) }.to_bytes() == b"send" {
        let topic = unsafe { CStr::from_ptr(topic) }.to_string_lossy().into_owned();
        let bytes = unsafe { std::slice::from_raw_parts(payload, len) }.to_vec();
        let _ = RELAY.get().unwrap().lock().unwrap().send((who as usize, topic, bytes));
    }
    0
}

unsafe extern "C" fn log(who: *mut c_void, line: *const c_char) {
    println!("{}: {}", who as usize, unsafe { CStr::from_ptr(line) }.to_string_lossy());
}

fn call(host: &Host, method: &str, fields: &[(&str, Value)]) -> Value {
    let req = encode(&Value::Map(fields.iter().map(|(k, v)| (Value::text(k), v.clone())).collect())).unwrap();
    let out = host.call(method, &req).unwrap_or_else(|e| panic!("{method}: {:?} {:?}", e.code(), e.message()));
    let v = decode(&out, &DecodeOptions::STRICT).unwrap();
    assert!(get(&v, "failure").is_none(), "{method}: {:?}", get(&v, "failure"));
    v
}

/// Waits for `who`'s view of `object` to read as `want` says.
fn until(who: usize, object: &str, want: impl Fn(&str) -> bool) -> (String, u64) {
    let deadline = Instant::now() + Duration::from_secs(20);
    let mut texts = TEXTS.lock().unwrap();
    loop {
        let now = texts.get_or_insert_default().get(&(who, object.to_string())).cloned();
        if let Some(t) = now.as_ref().filter(|(t, _)| want(t)) {
            return t.clone();
        }
        assert!(Instant::now() < deadline, "{who} still reads {:?}", now.map(|(t, _)| t.chars().take(80).collect::<String>()));
        texts = CHANGED.wait_timeout(texts, Duration::from_millis(200)).unwrap().0;
    }
}

fn main() {
    let args: Vec<String> = std::env::args().collect();
    let dir = std::path::Path::new(&args[3]);
    let (tx, rx) = mpsc::channel::<Message>();
    RELAY.set(Mutex::new(tx)).unwrap();
    let mut hosts = Vec::new();
    for who in 1..=2usize {
        // An image of its own for each: one image would share its state.
        let d = dir.join(who.to_string());
        std::fs::create_dir_all(d.join("state")).unwrap();
        std::fs::copy(&args[1], d.join("hub.dylib")).unwrap();
        std::fs::copy(&args[2], d.join("ui.dylib")).unwrap();
        let hooks = Hooks { user_data: who as *mut c_void, view_event: Some(view_event), delivery: Some(delivery), log: Some(log) };
        let host = Host::start(&d.join("hub.dylib"), &d.join("ui.dylib"), &d.join("state"), hooks).expect("start");
        hosts.push(Box::into_raw(Box::new(host)) as usize);
    }
    let ends = hosts.clone();
    std::thread::spawn(move || {
        for (n, (_, topic, bytes)) in rx.into_iter().enumerate() {
            let (id, topic) = (CString::new(format!("0x{n:x}")).unwrap(), CString::new(topic).unwrap());
            for h in &ends {
                unsafe { nool_host::ffi_delivery_message(*h as *mut Host, id.as_ptr(), topic.as_ptr(), bytes.as_ptr(), bytes.len(), 1) };
            }
        }
    });
    let host = |who: usize| unsafe { &*(hosts[who - 1] as *const Host) };
    for who in 1..=2 {
        call(host(who), "start", &[]);
        call(host(who), "join_space", &[("space", Value::text("pair"))]);
    }
    std::thread::sleep(Duration::from_secs(3));
    call(host(1), "new_page", &[]);
    std::thread::sleep(Duration::from_millis(500));
    let state = call(host(1), "get_view_state", &[]);
    let Some(Value::Array(layout)) = get(&state, "layout") else { panic!("no layout: {state:?}") };
    let object = text(get(&layout[0], "obj").or_else(|| get(&layout[0], "object")).expect("a block")).unwrap();
    let page = get(&state, "current_page").expect("a page").clone();
    let mut seqs = [0u64; 2];
    let mut edit = |who: usize, base: Option<u64>, pos: u64, removed: u64, inserted: &str| {
        seqs[who - 1] += 1;
        let mut f = vec![("object", Value::text(&object)), ("pos", Value::Uint(pos)), ("removed", Value::Uint(removed)),
                         ("inserted", Value::text(inserted)), ("seq", Value::Uint(seqs[who - 1]))];
        f.extend(base.map(|b| ("base", Value::Uint(b))));
        call(host(who), "apply_block_edit", &f);
    };

    edit(1, None, 0, 0, "the quick brown fox");
    std::thread::sleep(Duration::from_secs(2));
    call(host(2), "open_page", &[("page", page.clone())]);
    edit(1, None, 19, 0, ".");
    let (_, base) = until(2, &object, |t| t == "the quick brown fox.");

    // 1 writes above; 2, whose view still reads the old text, types two letters at "brown".
    edit(1, None, 0, 0, "Look: ");
    until(2, &object, |t| t.starts_with("Look: "));
    edit(2, Some(base), 10, 0, "d");
    edit(2, Some(base), 11, 0, "k ");
    let want = "Look: the quick dk brown fox.";
    for who in 1..=2 {
        until(who, &object, |t| t == want);
    }
    println!("typing under a peer's edit: ok");

    // A long text goes in and out in one edit each, and the peer keeps what it wrote meanwhile.
    let long = "All work and no play makes a dull test. ".repeat(1500);
    edit(1, None, 0, 0, &long);
    until(2, &object, |t| t.len() == long.len() + want.len());
    let t0 = Instant::now();
    edit(1, None, 0, long.len() as u64, "");
    let took = t0.elapsed();
    for who in 1..=2 {
        until(who, &object, |t| t == want);
    }
    println!("deleting {} characters: {took:?}, with the peer after {:?}: ok", long.len(), t0.elapsed());
    // The DAG views: every page with its counts, and one page's graph by its id.
    let seen = call(host(2), "space_dag", &[]);
    let Some(Value::Array(pages)) = get(&seen, "pages") else { panic!("space_dag: {seen:?}") };
    let obj = get(&pages[0], "obj").and_then(text).expect("obj");
    // Every level from further off stands for the same edits, down to one node.
    let ops_of = |dag: &Value| -> Vec<Vec<u64>> {
        let Some(Value::Array(levels)) = get(dag, "levels") else { panic!("no levels") };
        levels.iter().map(|l| match get(l, "ops") {
            Some(Value::Array(a)) => a.iter().map(|v| if let Value::Uint(n) = v { *n } else { 0 }).collect(),
            _ => panic!("no ops"),
        }).collect()
    };
    let whole = call(host(2), "page_dag", &[("page", Value::text(&obj))]);
    let levels = ops_of(get(&whole, "dag").unwrap());
    let total = levels[0].iter().sum::<u64>();
    assert!(total > 60_000 && levels.iter().all(|l| l.iter().sum::<u64>() == total), "{levels:?}");
    assert!(levels.windows(2).all(|w| w[1].len() <= w[0].len()) && levels.last().unwrap().len() == 1);
    let far = call(host(2), "page_dag", &[("page", Value::text(&obj)), ("outline", Value::Bool(true))]);
    let far = ops_of(get(&far, "dag").unwrap());
    assert!(levels.ends_with(&far));
    println!("DAG of {} pages: ok", pages.len());
    // A title left empty stays empty: what to show for it is the view's to say.
    let titled = |who: usize| {
        let state = call(host(who), "get_view_state", &[]);
        get(&state, "page_title").and_then(text).expect("a title")
    };
    for title in ["a", ""] {
        call(host(1), "canvas_rename", &[("node", page.clone()), ("title", Value::text(title))]);
        assert_eq!(titled(1), title);
    }
    println!("empty title: ok");

    for h in hosts {
        unsafe { drop(Box::from_raw(h as *mut Host)) };
    }
    println!("done");
    // The relay's thread is left with hosts that are gone; nothing sends any more.
    std::process::exit(0);
}
