//! Who may edit: two of the real hub + backend, their deliveries joined, in a space with an editor
//! list. A reader follows and changes nothing; made an editor it can; taken off the list again,
//! its edits are refused by the other even though its own hub still lets it make them.
//!
//! cargo run --example access -- <nool_lcn_hub.dylib> <nool_lcn_ui.dylib> <empty dir>
//!
//! With NODE and FUNDS set (a local chain's node and a wallet key of it), one parts a space
//! with a list on the chain from an open one, and the other finds it, asks, is let in and removed;
//! that alone.

use std::collections::HashMap;
use std::ffi::{CStr, CString, c_char, c_int, c_void};
use std::sync::{Condvar, Mutex, OnceLock, mpsc};
use std::time::{Duration, Instant};

use logos_sdk::cbor::{DecodeOptions, Value, decode, encode};
use nool_host::{Hooks, Host};

type Message = (usize, String, Vec<u8>);
/// All that went over the network.
static SENT: Mutex<Vec<Message>> = Mutex::new(Vec::new());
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

unsafe extern "C" fn view_event(who: *mut c_void, _: c_int, name: *const c_char, data: *const u8, len: usize) {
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
        SENT.lock().unwrap().push((who as usize, topic.clone(), bytes.clone()));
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


fn hub(host: &Host, method: &str, fields: &[(&str, Value)]) -> Value {
    let req = encode(&Value::Map(fields.iter().map(|(k, v)| (Value::text(k), v.clone())).collect())).unwrap();
    let out = host.call_hub(method, &req).unwrap_or_else(|e| panic!("{method}: {:?} {:?}", e.code(), e.message()));
    let v = decode(&out, &DecodeOptions::STRICT).unwrap();
    assert!(get(&v, "failure").is_none(), "{method}: {:?}", get(&v, "failure"));
    v
}

fn state(host: &Host, k: &str) -> Value {
    get(&call(host, "get_view_state", &[]), k).cloned().unwrap_or_else(|| panic!("no {k}"))
}

fn space_id(host: &Host) -> String {
    text(&state(host, "space_id")).unwrap()
}

fn rows(host: &Host) -> usize {
    match get(&call(host, "pages_snapshot", &[]), "rows") {
        Some(Value::Array(r)) => r.len(),
        r => panic!("{r:?}"),
    }
}

fn soon(what: &str, secs: u64, want: impl Fn() -> bool) {
    let t0 = Instant::now();
    while !want() {
        assert!(t0.elapsed() < Duration::from_secs(secs), "{what}: not after {secs} s");
        std::thread::sleep(Duration::from_millis(50));
    }
    println!("{what}: ok, after {:.1?}", t0.elapsed());
}

/// The first starts a space of that name, and the second opens it by its link.
fn share<'a>(host: &dyn Fn(usize) -> &'a Host, name: &str) -> String {
    call(host(1), "join_space", &[("space", Value::text(name))]);
    let secret = get(&call(host(1), "people", &[]), "secret").and_then(text).expect("a link");
    call(host(2), "join_space", &[("space", Value::text(name)), ("secret", Value::text(&secret))]);
    assert_eq!(space_id(host(1)), space_id(host(2)));
    secret
}

fn on_the_chain<'a>(host: &dyn Fn(usize) -> &'a Host) {
    let of = |v: &Value, k: &str| get(v, k).and_then(text).unwrap();
    let is = |v: &Value, k: &str| get(v, k) == Some(&Value::Bool(true));
    let list = |v: &Value, k: &str| match get(v, k) {
        Some(Value::Array(a)) => a.clone(),
        a => panic!("{k}: {a:?}"),
    };
    let people = |who: usize| call(host(who), "people", &[]);
    let node = Value::text(&std::env::var("NODE").expect("NODE"));
    let funds = Value::text(&std::env::var("FUNDS").expect("FUNDS"));
    call(host(1), "connect_chain", &[("node", node.clone()), ("funds", funds)]);
    call(host(2), "connect_chain", &[("node", node)]);
    share(host, "onchain");
    let open = space_id(host(1));
    call(host(1), "new_page", &[]);
    soon("the open space has its page", 20, || rows(host(2)) == 1);
    call(host(1), "attach_list", &[]);
    let line = space_id(host(1));
    assert!(line.starts_with(&open) && line != open);
    assert_eq!((rows(host(1)), is(&people(1), "locked"), state(host(1), "read_only")), (1, false, Value::Bool(false)), "in force at once");
    soon("the list is on the chain", 120, || get(&people(1), "chain").is_some_and(|c| is(c, "settled")));

    // Those in the open space are told, and ask to be let in.
    soon("the open space tells of it", 60, || list(&people(2), "offers").len() == 1);
    let channel = get(&list(&people(2), "offers")[0], "channel").unwrap().clone();
    let origin = Value::text(open.split('~').nth(1).unwrap());
    call(host(2), "join_space", &[("space", Value::text("onchain")), ("origin", origin), ("channel", channel)]);
    assert_eq!(space_id(host(2)), line);
    assert_eq!((state(host(2), "locked"), rows(host(2))), (Value::Bool(true), 0));
    let asked = || !list(&people(1), "requests").is_empty();
    soon("the first hears that it asks", 60, asked);
    let (first, p2) = (list(&people(1), "requests")[0].clone(), people(2));
    assert_eq!((of(&first, "key"), of(&first, "chain")), (of(&p2, "me"), of(&p2, "my_chain")));
    assert!(!is(&first, "reads") && !is(&p2, "on_list"));
    call(host(1), "dismiss_asker", &[("key", Value::text(&of(&first, "key")))]);
    assert!(!asked());
    std::thread::sleep(Duration::from_millis(20));
    call(host(2), "ask_to_edit", &[]);
    soon("turned down, it asks again", 30, asked);

    let map = |f: &[(&str, Value)]| Value::Map(f.iter().map(|(k, v)| (Value::text(k), v.clone())).collect());
    let role = |role: &str| {
        let second = [("key", Value::text(&of(&first, "key"))), ("chain", Value::text(&of(&first, "chain"))),
                      ("name", Value::text("bob")), ("role", Value::text(role))];
        call(host(1), "set_member", &[("member", map(&second))]);
    };
    role("reader");
    soon("let in to read, it is given the key", 60, || state(host(2), "locked") == Value::Bool(false));
    soon("and what is there", 30, || rows(host(2)) == 1);
    assert_eq!((state(host(2), "read_only"), of(&people(2), "role").as_str()), (Value::Bool(true), "reader"));
    assert!(!asked() && get(&people(2), "asked_ms").is_none(), "answered on both sides");
    role("editor");
    soon("made an editor, it may write", 60, || state(host(2), "read_only") == Value::Bool(false));
    call(host(2), "new_page", &[]);
    soon("which the first gets", 20, || rows(host(1)) == 2);

    // Removed, it has what it had, and nothing that is written after.
    call(host(1), "remove_member", &[("key", Value::text(&of(&p2, "me")))]);
    soon("removed, it is shut out", 60, || state(host(2), "locked") == Value::Bool(true));
    call(host(1), "new_page", &[]);
    std::thread::sleep(Duration::from_secs(4));
    assert_eq!((rows(host(1)), rows(host(2))), (3, 2), "the new key is not theirs");

    // The open space went on by itself, and is brought in by hand.
    call(host(2), "join_space", &[("space", Value::text(&open))]);
    call(host(2), "new_page", &[]);
    std::thread::sleep(Duration::from_secs(2));
    assert_eq!((rows(host(1)), rows(host(2))), (3, 2));
    let merged = call(host(1), "merge_space", &[("from", Value::text(&open))]);
    assert!(is(&merged, "changed"));
    soon("what the open space has is brought in", 20, || rows(host(1)) == 4);
    assert!(!is(&call(host(1), "merge_space", &[("from", Value::text(&open))]), "changed"));
}

/// Who only knows a space's name learns nothing of it, and with the link reads it all.
fn by_link<'a>(host: &dyn Fn(usize) -> &'a Host) {
    const SAID: &str = "only for those with the link";
    let name = ("space", Value::text("diary"));
    for who in 1..=2 {
        call(host(who), "join_space", &[name.clone()]);
    }
    let mine = space_id(host(1));
    assert!(mine.starts_with("diary~") && space_id(host(2)) != mine);
    call(host(1), "new_page", &[]);
    let Some(Value::Array(all)) = get(&call(host(1), "pages_snapshot", &[]), "rows").cloned() else { panic!("no rows") };
    let page = get(&all[0], "obj").and_then(text).unwrap();
    call(host(1), "rename_page", &[("title", Value::text(SAID))]);
    std::thread::sleep(Duration::from_secs(3));
    assert_eq!((rows(host(1)), rows(host(2))), (1, 0), "the name alone shows nothing");
    let link = get(&call(host(1), "people", &[]), "secret").and_then(text).expect("a link");
    call(host(2), "join_space", &[name, ("secret", Value::text(&link))]);
    assert_eq!(space_id(host(2)), mine);
    soon("the link leads there", 20, || rows(host(2)) == 1);
    call(host(2), "open_page", &[("page", Value::text(&page))]);
    call(host(2), "leave_space", &[]);
    call(host(2), "join_space", &[("space", Value::text(&mine))]);
    assert_eq!(rows(host(2)), 1, "it opens again without the link");
    all_sealed(&[SAID, &link]);
}

fn all_sealed(not: &[&str]) {
    let sent = SENT.lock().unwrap();
    let has = |bytes: &[u8], what: &str| bytes.windows(what.len()).any(|w| w == what.as_bytes());
    assert!(sent.len() > 10);
    let not: Vec<&str> = not.iter().chain(&["diary", "access", "onchain"]).copied().collect();
    for (_, topic, bytes) in sent.iter() {
        assert!(bytes[0] == 0xC7 && bytes.len() % 256 == 46, "{topic}: not encrypted");
        assert!(not.iter().all(|w| !topic.contains(w) && !has(bytes, w)), "{topic}: in plain");
    }
    println!("{} messages, none to be read", sent.len());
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
    }
    if std::env::var_os("NODE").is_some() {
        on_the_chain(&host);
        all_sealed(&[]);
        println!("done");
        std::process::exit(0);
    }
    share(&host, "access");
    let space = space_id(host(1));
    std::thread::sleep(Duration::from_secs(3));
    let key = |who: usize| get(&hub(host(who), "identity", &[]), "key").expect("a key").clone();
    let keys = [key(1), key(2)];
    assert_ne!(keys[0], keys[1]);
    // A list set by hand on each hub (space_access_set), as the chain would tell them of it.
    let map = |f: &[(&str, Value)]| Value::Map(f.iter().map(|(k, v)| (Value::text(k), v.clone())).collect());
    let allow = |who: usize, editors: &[Value]| {
        let role = |i| Value::text(if i == 0 { "admin" } else { "editor" });
        let members = editors.iter().enumerate();
        let members = members.map(|(i, k)| map(&[("key", k.clone()), ("name", Value::text("x")), ("role", role(i))])).collect();
        hub(host(who), "space_access_set", &[("space", Value::text(&space)), ("members", Value::Array(members))]);
    };
    let people = |who: usize| call(host(who), "people", &[]);
    let hex_of = |who: usize| get(&people(who), "me").and_then(text).unwrap();
    assert_eq!(get(&people(1), "guarded"), Some(&Value::Bool(false)));
    allow(1, &keys[..1]);
    let mine = people(1);
    assert_eq!((get(&mine, "guarded"), get(&mine, "role").and_then(text).as_deref()), (Some(&Value::Bool(true)), Some("admin")));
    println!("the first is the space's admin: ok");
    allow(2, &keys[..1]);
    let read_only = |who: usize| get(&call(host(who), "get_view_state", &[]), "read_only").cloned();
    let turns = |who: usize, want: bool| {
        let deadline = Instant::now() + Duration::from_secs(10);
        while read_only(who) != Some(Value::Bool(want)) {
            assert!(Instant::now() < deadline, "{who}: read_only is {:?}, not {want}", read_only(who));
            std::thread::sleep(Duration::from_millis(100));
        }
    };
    turns(1, false);
    turns(2, true);

    call(host(1), "new_page", &[]);
    std::thread::sleep(Duration::from_millis(500));
    let state = call(host(1), "get_view_state", &[]);
    let Some(Value::Array(layout)) = get(&state, "layout").and_then(|l| get(l, "nodes")) else { panic!("no layout: {state:?}") };
    let object = text(get(&layout[0], "obj").or_else(|| get(&layout[0], "object")).expect("a block")).unwrap();
    let page = get(&state, "current_page").expect("a page").clone();
    let mut seq = 0;
    let mut edit = |who: usize, inserted: &str| -> Option<String> {
        seq += 1;
        let f = [("object", Value::text(&object)), ("pos", Value::Uint(0)), ("removed", Value::Uint(0)),
                 ("inserted", Value::text(inserted)), ("seq", Value::Uint(seq))];
        let req = encode(&Value::Map(f.iter().map(|(k, v)| (Value::text(k), v.clone())).collect())).unwrap();
        let v = decode(&host(who).call("apply_block_edit", &req).unwrap(), &DecodeOptions::STRICT).unwrap();
        get(&v, "failure").map(|f| get(f, "code").and_then(text).expect("a code"))
    };

    // The reader opens the page and follows it; its own edit goes nowhere.
    assert_eq!(edit(1, "one"), None);
    std::thread::sleep(Duration::from_secs(3));
    call(host(2), "open_page", &[("page", page)]);
    let t0 = Instant::now();
    assert_eq!(edit(1, "two "), None);
    until(2, &object, |t| t == "two one");
    println!("a reader follows: ok, after {:?}", t0.elapsed());
    assert_eq!(edit(2, "NO ").as_deref(), Some("read-only"));
    println!("a reader's edit is refused: ok");

    // Committed, the reader is shown that; what is typed after is a draft it has to ask for.
    let state = |who: usize| call(host(who), "get_view_state", &[]);
    let version = |who: usize| get(&state(who), "shown_version").and_then(text).unwrap();
    let shows = |who: usize, want: &dyn Fn(&str) -> bool| {
        let deadline = Instant::now() + Duration::from_secs(20);
        while !want(&version(who)) {
            assert!(Instant::now() < deadline, "{who} shows version {:?}", version(who));
            std::thread::sleep(Duration::from_millis(100));
        }
        version(who)
    };
    call(host(1), "mark_ready", &[("note", Value::text("first"))]);
    call(host(1), "commit_page", &[]);
    let t0 = Instant::now();
    let first = shows(2, &|v| !v.is_empty());
    println!("a reader is shown the commit: ok, after {:?}", t0.elapsed());
    assert_eq!(version(1), "", "an editor stays on the draft");
    assert_eq!(edit(1, "draft "), None);
    std::thread::sleep(Duration::from_secs(4));
    until(2, &object, |t| t == "two one");
    let review = get(&state(2), "review").cloned().unwrap();
    assert_eq!(get(&review, "draft"), Some(&Value::Bool(true)));
    call(host(2), "show_version", &[]);
    until(2, &object, |t| t == "draft two one");
    call(host(2), "show_version", &[("version", Value::text(&first))]);
    until(2, &object, |t| t == "two one");
    let changes = call(host(2), "page_changes", &[("from", Value::text(&first))]);
    assert!(matches!(get(&changes, "changes"), Some(Value::Array(c)) if c.len() == 1), "{changes:?}");
    let refused = encode(&Value::Map(vec![])).unwrap();
    let refused = decode(&host(2).call("commit_page", &refused).unwrap(), &DecodeOptions::STRICT).unwrap();
    assert_eq!(get(&refused, "failure").and_then(|f| get(f, "code")).and_then(text).as_deref(), Some("read-only"));
    call(host(1), "commit_page", &[("note", Value::text("second"))]);
    shows(2, &|v| !v.is_empty() && v != first);
    until(2, &object, |t| t == "draft two one");
    println!("a reader moves on with the next commit: ok");

    // Put on both lists, it edits.
    let second = map(&[("key", Value::text(&hex_of(2))), ("name", Value::text("bob")), ("role", Value::text("editor"))]);
    let refused = decode(&host(2).call("set_member", &encode(&map(&[("member", second.clone())])).unwrap()).unwrap(), &DecodeOptions::STRICT).unwrap();
    assert!(get(&refused, "failure").is_some(), "only an admin adds people");
    call(host(1), "set_member", &[("member", second)]);
    allow(2, &keys);
    turns(2, false);
    let t0 = Instant::now();
    assert_eq!(edit(2, "three "), None);
    for who in 1..=2 {
        until(who, &object, |t| t == "three draft two one");
    }
    println!("a new editor's edit arrives: ok, after {:?}", t0.elapsed());

    // Taken off the first's list only: the second's hub still lets it edit, as a hostile one would.
    call(host(1), "remove_member", &[("key", Value::text(&hex_of(2)))]);
    assert_eq!(edit(2, "BAD "), None);
    until(2, &object, |t| t == "BAD three draft two one");
    std::thread::sleep(Duration::from_secs(6));
    assert_eq!(edit(1, "four "), None);
    until(1, &object, |t| t == "four three draft two one");
    until(2, &object, |t| t.contains("four ") && t.contains("BAD "));
    std::thread::sleep(Duration::from_secs(6));
    until(1, &object, |t| t == "four three draft two one");
    let health = hub(host(1), "space_status", &[("space", Value::text(&space))]);
    let refused = get(&health, "status").and_then(|s| get(s, "refused_frames")).cloned();
    assert!(matches!(refused, Some(Value::Uint(n)) if n > 0), "refused_frames: {refused:?}");
    println!("a removed editor's edits stay out: ok ({refused:?} refused)");

    by_link(&host);

    for h in hosts {
        unsafe { drop(Box::from_raw(h as *mut Host)) };
    }
    println!("done");
    std::process::exit(0);
}
