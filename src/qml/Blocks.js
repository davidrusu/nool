.pragma library

// The blocks of a page as this view shows them: what the hub last said, with the gestures it has
// not answered yet made on top (PageState.qml). Pure functions; none changes what it is given.
//
// The rules here are the hub's (nool-module, kb.rs `shown` and `Ordinals`, kb_edit.rs
// `split_block`), so its answer finds the page looking as it does.

var OBJ = "\uFFFC"

// ── names ────────────────────────────────────────────────────────────────

// A new block is named here, so that nothing about it changes when the hub hears of it: 32
// random bytes, and the id of its text object is their hash (hashseq `object_id`): BLAKE3's
// derive_key over one short block, whose context key is KEY.
var IV = [0x6A09E667, 0xBB67AE85, 0x3C6EF372, 0xA54FF53A, 0x510E527F, 0x9B05688C, 0x1F83D9AB, 0x5BE0CD19]
var KEY = [0xbf7051ae, 0x8efa84c0, 0xa88ad271, 0x21625c6d, 0x812c7f1c, 0x5fe2f7ce, 0xe088a601, 0x25d4d263]
var PERMUTE = [2, 6, 3, 10, 7, 0, 4, 13, 1, 11, 12, 5, 9, 14, 15, 8]

function hex(bytes) {
    return bytes.map(function(b) { return (b < 16 ? "0" : "") + b.toString(16) }).join("")
}

function newOrigin() {
    var out = []
    for (var i = 0; i < 32; i++) out.push(Math.floor(Math.random() * 256))
    return hex(out)
}

function objectId(origin) {
    var bytes = [1]  // a sequence
    for (var i = 0; i < 64; i += 2) bytes.push(parseInt(origin.substr(i, 2), 16))
    var m = []
    for (i = 0; i < 16; i++) {
        var w = 0
        for (var j = 3; j >= 0; j--) w = (w << 8) | (bytes[4 * i + j] || 0)
        m.push(w)
    }
    // One chunk of one block, and the root: 1 | 2 | 8, and 64 for derived key material.
    var v = KEY.concat(IV.slice(0, 4), [0, 0, 33, 75])
    function rot(x, n) { return (x >>> n) | (x << (32 - n)) }
    function mix(a, b, c, d, x, y) {
        v[a] = (v[a] + v[b] + x) | 0; v[d] = rot(v[d] ^ v[a], 16)
        v[c] = (v[c] + v[d]) | 0;     v[b] = rot(v[b] ^ v[c], 12)
        v[a] = (v[a] + v[b] + y) | 0; v[d] = rot(v[d] ^ v[a], 8)
        v[c] = (v[c] + v[d]) | 0;     v[b] = rot(v[b] ^ v[c], 7)
    }
    for (var r = 0; r < 7; r++) {
        mix(0, 4, 8, 12, m[0], m[1]);   mix(1, 5, 9, 13, m[2], m[3])
        mix(2, 6, 10, 14, m[4], m[5]);  mix(3, 7, 11, 15, m[6], m[7])
        mix(0, 5, 10, 15, m[8], m[9]);  mix(1, 6, 11, 12, m[10], m[11])
        mix(2, 7, 8, 13, m[12], m[13]); mix(3, 4, 9, 14, m[14], m[15])
        m = PERMUTE.map(function(p) { return m[p] })
    }
    var out = []
    for (i = 0; i < 8; i++) {
        var x = v[i] ^ v[i + 8]
        out.push(x & 255, (x >>> 8) & 255, (x >>> 16) & 255, x >>> 24)
    }
    return hex(out)
}

// ── what is in a block ───────────────────────────────────────────────────

// { text, spans: [{ text, marks }], embeds }: an embed for each OBJ in the text, in order.
function count(text) { return text.split(OBJ).length - 1 }

function slice(c, from, to) {
    var spans = [], at = 0
    for (var i = 0; i < c.spans.length; i++) {
        var s = c.spans[i], a = Math.max(from, at), b = Math.min(to, at + s.text.length)
        if (a < b) spans.push({ text: s.text.substring(a - at, b - at), marks: s.marks })
        at += s.text.length
    }
    var text = c.text.substring(from, to), before = count(c.text.substring(0, from))
    return { text: text, spans: spans, embeds: c.embeds.slice(before, before + count(text)) }
}

function concat(a, b) {
    var spans = a.spans.slice(), last = spans[spans.length - 1], first = b.spans[0]
    if (last && first && JSON.stringify(last.marks) === JSON.stringify(first.marks))
        spans[spans.length - 1] = { text: last.text + first.text, marks: last.marks }
    else if (first) spans.push(first)
    return { text: a.text + b.text, spans: spans.concat(b.spans.slice(1)), embeds: a.embeds.concat(b.embeds) }
}

// What the hub says of a block, with the text it is shown with: `d` (KbText.diff) is what was
// typed since. New text is bare, as the hub has it.
function typed(c, text, d) {
    if (c.text === text) return c
    var bare = { text: d.inserted, spans: d.inserted === "" ? [] : [{ text: d.inserted, marks: [] }], embeds: [] }
    return concat(concat(slice(c, 0, d.pos), bare), slice(c, d.pos + d.removed, c.text.length))
}

// A list item's kind: "bullet" or "number", ":<level>" when nested, "@<n>" when its number is given.
function listKind(kind) {
    var m = /^(bullet|number)(?::(\d+))?(?:@(\d+))?$/.exec(kind || "")
    return m ? { numbered: m[1] === "number", level: Math.min(7, Number(m[2] || 0)), start: m[3] === undefined ? -1 : Number(m[3]) } : null
}

// The kind of the block split off one of `kind`: a list goes on.
function nextKind(kind) { return listKind(kind) ? kind.split("@")[0] : "" }

// ── copied ───────────────────────────────────────────────────────────────

// Text in markdown, as the hub reads it back (nool-module, md.rs). Pictures and links to pages
// are named by their ids, which it knows in the same space.
var MARKS = { bold: "**", italic: "*", code: "`", math: "$" }
function inline(c) {
    var out = "", n = 0
    c.spans.forEach(function(s) {
        var d = ""
        s.marks.forEach(function(m) { if (MARKS[m.kind] && (m.values === undefined || m.values.join("") !== "\u0000")) d = d || MARKS[m.kind] })
        var text = s.text.split(OBJ).map(function(t, i) {
            var e = i > 0 ? c.embeds[n++] : null
            return (e && e.kind === "page" ? "[" + (e.title || "untitled").replace(/[\[\]]/g, "") + "](nool:" + e.payload + ")" : "") + t
        }).join("")
        // No space may stand inside its delimiters.
        var m = /^(\s*)([\s\S]*?)(\s*)$/.exec(text)
        out += d !== "" && m[2] !== "" ? m[1] + d + m[2] + d + m[3] : text
    })
    return out
}
// `items`: [{ c, kind, num, code, eq, lang }], blocks or parts of them.
function markdown(items) {
    var out = "", was = ""
    items.forEach(function(it) {
        var item = listKind(it.kind), kind = item ? "list" : it.kind === "quote" ? "quote" : "", t
        var parts = []
        if (it.code) t = "```" + it.lang + "\n" + it.c.text + "\n```"
        else if (it.eq) t = "$$\n" + it.c.text + "\n$$"
        else {
            t = inline(it.c)
            if (item) t = "  ".repeat(item.level) + (item.numbered ? (it.num || 1) + ". " : "- ") + t.replace(/\n/g, " ")
            else if (kind === "quote") t = "> " + t.replace(/\n/g, " ")
            else t = t.replace(/\n/g, "  \n")
            it.c.embeds.forEach(function(e) {
                if (e.kind === "image") parts.push("![](nool:" + e.payload + ")")
                if (e.kind === "table") parts.push(table(e.rows || []))
            })
            if (t.trim() !== "" || parts.length === 0) parts.unshift(t)
            t = parts.join("\n\n")
        }
        out += (out === "" ? "" : kind !== "" && kind === was ? "\n" : "\n\n") + t
        was = kind
    })
    return out
}
function table(rows) {
    function line(cells) { return "| " + cells.join(" | ") + " |" }
    var out = [], width = 0
    for (var i = 0; i < rows.length; i++) {
        var cells = []
        for (var j = 0; j < rows[i].length; j++) cells.push(rows[i][j].text.replace(/[\n|]/g, " "))
        out.push(line(cells))
        if (i === 0) out.push(line(cells.map(function() { return "---" })))
    }
    return out.join("\n")
}

// ── the page ─────────────────────────────────────────────────────────────

// Nodes are the contract's: { t: "leaf" | "cont", origin, obj, kind, num, text, spans, embeds,
// children, ... }.
function copy(o, more) {
    var out = {}
    for (var k in o) out[k] = o[k]
    for (k in more) out[k] = more[k]
    return out
}

// The hub's nodes as plain arrays: its lists are wrappers that convert an element anew at each
// look, so that nothing in them is the same twice.
function plain(nodes) {
    var out = []
    for (var i = 0; nodes && i < nodes.length; i++) {
        var n = nodes[i]
        out.push(n.t === "cont" ? copy(n, { children: plain(n.children) }) : n)
    }
    return out
}

function leaves(nodes, out) {
    out = out || []
    for (var i = 0; i < nodes.length; i++)
        if (nodes[i].t === "cont") leaves(nodes[i].children, out)
        else out.push(nodes[i])
    return out
}

// `nodes`, with those of `were` that are no other: a block hears only of a change to itself.
function kept(nodes, were) {
    var had = {}
    ;(function all(list) { list.forEach(function(n) { had[n.origin] = n; if (n.t === "cont") all(n.children) }) })(were)
    function same(a, b) {
        for (var k in b) if (k !== "children" && a[k] !== b[k] && JSON.stringify(a[k]) !== JSON.stringify(b[k])) return false
        for (k in a) if (!(k in b)) return false
        return true
    }
    return (function walk(list, was) {
        var out = list.map(function(n) {
            var o = had[n.origin]
            if (n.t === "cont") {
                var kids = walk(n.children, o && o.children || [])
                if (kids !== n.children) n = copy(n, { children: kids })
                return o && o.children === kids && same(n, o) ? o : n
            }
            return o && same(n, o) ? o : n
        })
        return out.length === was.length && out.every(function(n, i) { return n === was[i] }) ? was : out
    })(nodes, were)
}

// A leaf for a block made here, as the hub will first tell of it.
function leaf(origin, kind, c) {
    return { t: "leaf", origin: origin, obj: objectId(origin), atom: "", parent_origin: "", parent_obj: "", depth: 1,
             conflicted: false, kind: kind || undefined, num: 0, rev: 0, text: c.text, spans: c.spans, embeds: c.embeds }
}

// One gesture on the page's nodes:
//   { do: "open", after, node }   a block after `after`, or first ("")
//   { do: "close", obj }          a block goes (joined or deleted); or several, `objs`
//   { do: "kind", kinds }         by obj
function closed(op) { return op.do === "close" ? op.objs || [op.obj] : [] }
function make(nodes, op) {
    var there = leaves(nodes)
    var goes = closed(op), made = op.do !== "open" ? [] : op.nodes || [op.node]
    function has(key, id) { return there.some(function(l) { return l[key] === id }) }
    if (op.do === "open") {
        if (made.some(function(n) { return has("origin", n.origin) })) return nodes
        if (op.after === "") return tidy(made.map(function(n) { return placed(n, there[0] && nodes[0]) }).concat(nodes))
        // The block it came out of was deleted by a peer meanwhile: at the end, for now.
        if (!has("obj", op.after)) return tidy(nodes.concat(made))
    } else if (!goes.concat(Object.keys(op.kinds || {})).some(function(o) { return has("obj", o) })) return nodes
    function walk(list) {
        var out = []
        for (var i = 0; i < list.length; i++) {
            var n = list[i]
            if (n.t === "cont") {
                var kids = walk(n.children)
                // A container is not shown empty, and a block alone in one stands in its place.
                if (kids.length === 1 && kids[0].t !== "cont") out.push(placed(kids[0], n))
                else if (kids.length > 0) out.push(kids === n.children ? n : copy(n, { children: kids }))
            } else if (op.do === "open") {
                var own = n.obj === op.after ? [n].concat(made.map(function(m) { return placed(m, n) })) : [n]
                // Below what is in a row is not beside it.
                out = out.concat(own.length > 1 && n.depth % 2 === 0 ? column(own) : own)
            } else if (op.do === "kind" && op.kinds[n.obj] !== undefined) out.push(copy(n, { kind: op.kinds[n.obj] || undefined }))
            else if (goes.indexOf(n.obj) < 0) out.push(n)
        }
        return out.length === list.length && out.every(function(n, i) { return n === list[i] }) ? list : out
    }
    return tidy(walk(nodes))
}

// What is in a row, one below another.
function column(nodes) {
    var n = nodes[0], origin = nodes[1].origin + "+"
    return { t: "cont", origin: origin, obj: origin, atom: "", parent_origin: n.parent_origin, parent_obj: n.parent_obj, depth: n.depth, conflicted: false,
             children: nodes.map(function(k) { return copy(k, { parent_origin: origin, parent_obj: origin, depth: n.depth + 1 }) }) }
}
// `n` where `by` is.
function placed(n, by) {
    return by ? copy(n, { parent_origin: by.parent_origin, parent_obj: by.parent_obj, depth: by.depth }) : n
}

// Numbers the lists: numbered siblings in a row count up, per level. Any other block ends every
// list, a bullet those at its level and deeper.
function tidy(nodes) {
    var at = [0, 0, 0, 0, 0, 0, 0, 0]
    var out = nodes.map(function(n) {
        var item = n.t === "cont" ? null : listKind(n.kind), num = 0, i
        if (!item) at = at.map(function() { return 0 })
        else {
            for (i = item.level + 1; i < 8; i++) at[i] = 0
            num = at[item.level] = !item.numbered ? 0 : item.start >= 0 ? item.start : at[item.level] + 1
        }
        if (n.t === "cont") {
            var kids = tidy(n.children)
            return kids === n.children ? n : copy(n, { children: kids })
        }
        return (n.num || 0) === num ? n : copy(n, { num: num })
    })
    return out.every(function(n, i) { return n === nodes[i] }) ? nodes : out
}
