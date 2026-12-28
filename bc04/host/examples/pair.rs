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
        // What sets a Typst page is looked for beside the hub.
        let typeset = std::path::Path::new(&args[1]).with_file_name("nool-typeset");
        std::fs::copy(typeset, d.join("nool-typeset")).unwrap();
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
    call(host(1), "join_space", &[("space", Value::text("pair"))]);
    let secret = get(&call(host(1), "people", &[]), "secret").expect("a link").clone();
    call(host(2), "join_space", &[("space", Value::text("pair")), ("secret", secret)]);
    std::thread::sleep(Duration::from_secs(3));
    call(host(1), "new_page", &[]);
    std::thread::sleep(Duration::from_millis(500));
    let state = call(host(1), "get_view_state", &[]);
    let Some(Value::Array(layout)) = get(&state, "layout").and_then(|l| get(l, "nodes")) else { panic!("no layout: {state:?}") };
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

    // 1 presses Enter before "brown" while its view lacks what 2 has just written there, types in
    // the new block without waiting for word of it, and joins the two again. The new block's id
    // is what the view makes of its origin (Blocks.js); it has seen no version of it, 0.
    let (_, base) = until(1, &object, |t| t == want);
    let (_, base2) = until(2, &object, |t| t == want);
    edit(2, Some(base2), 24, 0, "ish");
    until(1, &object, |t| t == "Look: the quick dk brownish fox.");
    let made = "1c7ad3c30818e73da36ab0e125fbb26225b98918ca6a7cc8651077ec17fe9ec0";
    let gesture = |method: &str, seq: u64, more: &[(&str, Value)]| {
        let mut f = vec![("seq", Value::Uint(seq))];
        f.extend(more.iter().cloned());
        call(host(1), method, &f);
    };
    gesture("split_block", 1001, &[("object", Value::text(&object)), ("base", Value::Uint(base)), ("caret", Value::Uint(18)),
                                   ("origin", Value::text(&"07".repeat(32)))]);
    gesture("apply_block_edit", 1002, &[("object", Value::text(made)), ("base", Value::Uint(0)), ("pos", Value::Uint(0)),
                                        ("removed", Value::Uint(0)), ("inserted", Value::text("A"))]);
    for who in 1..=2 {
        until(who, &object, |t| t == "Look: the quick dk");
    }
    until(1, made, |t| t == "A brownish fox.");
    // A block new to a view comes with the layout, or with that and an update.
    let deadline = Instant::now() + Duration::from_secs(20);
    loop {
        let state = call(host(2), "get_view_state", &[]);
        let Some(Value::Array(nodes)) = get(&state, "layout").and_then(|l| get(l, "nodes")) else { panic!("no layout") };
        let read: Vec<_> = nodes.iter().map(|n| get(n, "text").and_then(text).unwrap()).collect();
        if read == ["Look: the quick dk", "A brownish fox."] {
            break;
        }
        assert!(Instant::now() < deadline, "{read:?}");
        std::thread::sleep(Duration::from_millis(100));
    }
    let (_, base) = until(1, &object, |_| true);
    let (_, base2) = until(1, made, |_| true);
    let state = call(host(1), "get_view_state", &[]);
    assert_eq!(get(&state, "layout").and_then(|l| get(l, "seq")), Some(&Value::Uint(1001)));
    gesture("join_block", 1003, &[("object", Value::text(made)), ("base", Value::Uint(base2)), ("into", Value::text(&object)),
                                  ("into_base", Value::Uint(base))]);
    for who in 1..=2 {
        until(who, &object, |t| t == "Look: the quick dkA brownish fox.");
    }
    let want = "Look: the quick dkA brownish fox.";
    println!("a split, typing in the new block, and a join: ok");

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

    // What 1 did is undone, not what 2 has written since; and done again.
    let undo = |who: usize, redo: bool, canvas: bool| {
        let r = call(host(who), "undo", &[("redo", Value::Bool(redo)), ("canvas", Value::Bool(canvas))]);
        get(&r, "did") == Some(&Value::Bool(true))
    };
    let shows = |who: usize, want: &[&str]| {
        let deadline = Instant::now() + Duration::from_secs(20);
        loop {
            let state = call(host(who), "get_view_state", &[]);
            let Some(Value::Array(nodes)) = get(&state, "layout").and_then(|l| get(l, "nodes")) else { panic!("no layout") };
            let read: Vec<_> = nodes.iter().map(|n| {
                let kind = get(n, "kind").and_then(text).map(|k| k + ": ").unwrap_or_default();
                // The update that came last has the text; a layout has what it was when it was made.
                let obj = get(n, "obj").and_then(text).unwrap();
                let now = TEXTS.lock().unwrap().get_or_insert_default().get(&(who, obj)).map(|(t, _)| t.clone());
                kind + &now.unwrap_or_else(|| get(n, "text").and_then(text).unwrap())
            }).collect();
            if read == want {
                return nodes.iter().map(|n| get(n, "obj").and_then(text).unwrap()).collect::<Vec<_>>();
            }
            assert!(Instant::now() < deadline, "{who} shows {read:?}, not {want:?}");
            std::thread::sleep(Duration::from_millis(100));
        }
    };
    call(host(1), "open_page", &[("page", page.clone())]);
    call(host(1), "paste_markdown", &[("object", Value::text(&object)), ("pos", Value::Uint(want.len() as u64)),
                                      ("md", Value::text("\n\n- one\n  - **two**\n\nlast"))]);
    let pasted = [want, "bullet: one", "bullet:1: two", "last"];
    let ids = shows(1, &pasted);
    shows(2, &pasted);
    let (_, base2) = until(2, &object, |t| t == want);
    edit(2, Some(base2), 4, 0, " here");
    let theirs = want.replacen("Look", "Look here", 1);
    until(1, &object, |t| t == theirs);
    assert!(undo(1, false, false));
    for who in 1..=2 {
        shows(who, &[&theirs]);
    }
    assert!(undo(1, true, false));
    let again = [&theirs, "bullet: one", "bullet:1: two", "last"];
    let ids2 = shows(1, &again);
    shows(2, &again);
    assert_eq!(ids[0], ids2[0]);
    println!("undo beside a peer's edit: ok");

    // A selection over blocks: two of them plain, then gone, in one step to undo each.
    let list = |of: &[&String]| Value::Array(of.iter().map(|o| Value::text(o)).collect());
    let kind = |o: &String| Value::Map(vec![(Value::text("object"), Value::text(o)), (Value::text("kind"), Value::text(""))]);
    let group = |on: bool| drop(call(host(1), "undo_group", &[("on", Value::Bool(on))]));
    group(true);
    gesture("set_block_kinds", 1010, &[("kinds", Value::Array(vec![kind(&ids2[1]), kind(&ids2[2])]))]);
    group(false);
    shows(2, &[&theirs, "one", "two", "last"]);
    group(true);
    gesture("delete_blocks", 1011, &[("objects", list(&[&ids2[1], &ids2[2]]))]);
    group(false);
    for who in 1..=2 {
        shows(who, &[&theirs, "last"]);
    }
    assert!(undo(1, false, false));
    shows(2, &[&theirs, "one", "two", "last"]);
    assert!(undo(1, false, false));
    for who in 1..=2 {
        shows(who, &again);
    }
    let range = |o: &String, n: u64| Value::Map(vec![(Value::text("object"), Value::text(o)), (Value::text("start"), Value::Uint(0)), (Value::text("end"), Value::Uint(n))]);
    call(host(1), "mark_ranges", &[("ranges", Value::Array(vec![range(&ids2[1], 3), range(&ids2[3], 4)])), ("kind", Value::text("bold")), ("value", Value::text("on"))]);
    println!("several blocks at once: ok");

    // On the canvas, the page's name goes back; 2 has nothing of its own to undo there.
    call(host(1), "canvas_rename", &[("node", page.clone()), ("title", Value::text("Named"))]);
    assert_eq!(titled(1), "Named");
    assert!(undo(1, false, true));
    assert_eq!(titled(1), "");
    assert!(!undo(2, false, true));
    println!("undo on the canvas: ok");

    // 1 deletes the page 2 has open: it stays open there, says so, and is put back from there.
    let trashed = |who: usize| {
        let state = call(host(who), "get_view_state", &[]);
        get(&state, "trashed").and_then(|t| get(t, "on")) == Some(&Value::Bool(true)) && get(&state, "current_page") == Some(&page)
    };
    let becomes = |on: bool| {
        let deadline = Instant::now() + Duration::from_secs(20);
        while trashed(2) != on {
            assert!(Instant::now() < deadline, "2's page is not {}", if on { "in the trash" } else { "back" });
            std::thread::sleep(Duration::from_millis(100));
        }
    };
    let trash = |who: usize| match get(&call(host(who), "trash", &[]), "pages") {
        Some(Value::Array(pages)) => pages.iter().map(|p| (get(p, "obj").cloned().unwrap(), get(p, "edited") == Some(&Value::Bool(true)))).collect::<Vec<_>>(),
        other => panic!("trash: {other:?}"),
    };
    call(host(1), "canvas_delete", &[("node", page.clone())]);
    becomes(true);
    assert!(!trashed(1));
    assert_eq!(trash(1), [(page.clone(), false)]);
    assert_eq!(trash(2), trash(1));
    shows(2, &again);
    call(host(2), "put_back", &[("page", page.clone())]);
    becomes(false);
    assert_eq!(trash(2), []);
    // 1's own, undone by 1: back too.
    let deadline = Instant::now() + Duration::from_secs(20);
    while !trash(1).is_empty() {
        assert!(Instant::now() < deadline, "1 still has it in the trash");
        std::thread::sleep(Duration::from_millis(100));
    }
    call(host(1), "canvas_delete", &[("node", page.clone())]);
    becomes(true);
    assert!(undo(1, false, true));
    becomes(false);
    println!("the trash: ok");

    // A Typst page they both write in: each ends with the same blocks, and the same page as set.
    let doc = get(&call(host(1), "canvas_create_doc", &[("parent", Value::text("")), ("typst", Value::Bool(true))]), "node").unwrap().clone();
    let read = |who: usize| -> Vec<(String, String, u64)> {
        let state = call(host(who), "get_view_state", &[]);
        let Some(Value::Array(nodes)) = get(&state, "layout").and_then(|l| get(l, "nodes")) else { panic!("no layout") };
        nodes.iter().map(|n| {
            let obj = get(n, "obj").and_then(text).unwrap();
            let rev = if let Some(Value::Uint(r)) = get(n, "rev") { *r } else { 0 };
            let now = TEXTS.lock().unwrap().get_or_insert_default().get(&(who, obj.clone())).cloned();
            let (t, r) = now.filter(|(_, r)| *r >= rev).unwrap_or_else(|| (get(n, "text").and_then(text).unwrap(), rev));
            (obj, t, r)
        }).collect()
    };
    let texts = |who: usize| read(who).into_iter().map(|(_, t, _)| t).collect::<Vec<_>>();
    let wait = |what: &str, ok: &dyn Fn() -> bool| {
        let deadline = Instant::now() + Duration::from_secs(20);
        while !ok() {
            assert!(Instant::now() < deadline, "{what}: {:?} and {:?}", texts(1), texts(2));
            std::thread::sleep(Duration::from_millis(50));
        }
    };
    // The page as it is drawn: a picture and the mistakes of each block, once all are made.
    let drawn = |who: usize| -> Vec<(Option<String>, usize)> {
        let deadline = Instant::now() + Duration::from_secs(30);
        loop {
            let r = call(host(who), "typeset", &[("width", Value::Uint(48000)), ("scale", Value::Uint(200)), ("ink", Value::text("#2b2622")),
                                                 ("open", Value::Array(vec![]))]);
            let Some(Value::Array(blocks)) = get(&r, "blocks") else { panic!("{r:?}") };
            if !blocks.iter().any(|b| get(b, "waits") == Some(&Value::Bool(true))) {
                return blocks.iter().map(|b| (get(b, "picture").and_then(|p| get(p, "data_url")).and_then(text),
                                              if let Some(Value::Array(m)) = get(b, "mistakes") { m.len() } else { 0 })).collect();
            }
            assert!(Instant::now() < deadline, "{who}'s page is never set");
            std::thread::sleep(Duration::from_millis(50));
        }
    };
    call(host(1), "open_page", &[("page", doc.clone())]);
    std::thread::sleep(Duration::from_secs(2));
    call(host(2), "open_page", &[("page", doc.clone())]);
    let mut seq = 100_000;
    let mut write = |who: usize, block: usize, pos: usize, removed: usize, inserted: &str| {
        let (obj, _, base) = read(who)[block].clone();
        seq += 1;
        call(host(who), "apply_block_edit", &[("object", Value::text(&obj)), ("base", Value::Uint(base)), ("pos", Value::Uint(pos as u64)),
                                              ("removed", Value::Uint(removed as u64)), ("inserted", Value::text(inserted)), ("seq", Value::Uint(seq))]);
    };
    write(1, 0, 0, 0, "#let n = 3");
    wait("the first block", &|| texts(1) == ["#let n = 3"]);
    let (first, _, base) = read(1)[0].clone();
    gesture("split_block", 200_000, &[("object", Value::text(&first)), ("base", Value::Uint(base)), ("caret", Value::Uint(10)),
                                      ("origin", Value::text(&"09".repeat(32)))]);
    wait("a second block", &|| texts(1).len() == 2);
    write(1, 1, 0, 0, "Twice that is #(2 * n).");
    wait("both blocks with 2", &|| texts(2) == ["#let n = 3", "Twice that is #(2 * n)."]);
    let before = drawn(1);
    assert!(before == drawn(2) && before[1].0.is_some() && before.iter().all(|b| b.1 == 0), "set alike");
    // 2 changes the number while 1 writes where it is used.
    write(2, 0, 9, 1, "7");
    write(1, 1, 23, 0, " And more.");
    let want = ["#let n = 7", "Twice that is #(2 * n). And more."];
    wait("both changes", &|| (1..=2).all(|who| texts(who) == want));
    let after = drawn(1);
    assert!(after == drawn(2) && after[1].0 != before[1].0 && after.iter().all(|b| b.1 == 0), "set alike after it");
    println!("a Typst page, a value and its use changed at once: ok");
    // At random, neither waiting for the other.
    let mut x = 12345u64;
    let mut next = move |n: usize| { x = x.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407); (x >> 33) as usize % n };
    let some = ["a", " ", "*", "$", "x", "#", "n", "\n", "= ", "é"];
    for _ in 0..200 {
        let who = 1 + next(2);
        let block = next(2);
        let long = read(who)[block].1.encode_utf16().count();
        let pos = next(long + 1);
        if next(3) == 0 && pos < long { write(who, block, pos, 1, "") } else { write(who, block, pos, 0, some[next(some.len())]) }
    }
    wait("random writing", &|| texts(1) == texts(2) && { std::thread::sleep(Duration::from_millis(1500)); texts(1) == texts(2) });
    assert!(drawn(1) == drawn(2), "set alike after random writing: {:?}", texts(1));
    println!("a Typst page, 200 edits by both at once: ok");

    for h in hosts {
        unsafe { drop(Box::from_raw(h as *mut Host)) };
    }
    println!("done");
    // The relay's thread is left with hosts that are gone; nothing sends any more.
    std::process::exit(0);
}
