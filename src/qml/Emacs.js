.pragma library

// Emacs keys: which command a key asks for, and what the commands do to text. All positions
// are UTF-16 offsets into a block's text; an edit is {pos, removed, inserted, caret}. The
// editor (NoolView.qml, `emacs`) carries them out. Control and Option are free on a Mac, where
// Nool's own shortcuts are on Cmd.

function isModifier(key) {
    return key === Qt.Key_Shift || key === Qt.Key_Control || key === Qt.Key_Meta || key === Qt.Key_Alt
        || key === Qt.Key_CapsLock || key === Qt.Key_AltGr
}

var CTRL = {}
CTRL[Qt.Key_F] = "right"; CTRL[Qt.Key_B] = "left"; CTRL[Qt.Key_N] = "down"; CTRL[Qt.Key_P] = "up"
CTRL[Qt.Key_A] = "lineStart"; CTRL[Qt.Key_E] = "lineEnd"
CTRL[Qt.Key_V] = "pageDown"; CTRL[Qt.Key_L] = "recenter"
CTRL[Qt.Key_D] = "delete"; CTRL[Qt.Key_K] = "killLine"; CTRL[Qt.Key_W] = "killRegion"; CTRL[Qt.Key_Y] = "yank"
CTRL[Qt.Key_Space] = "mark"; CTRL[Qt.Key_At] = "mark"; CTRL[Qt.Key_2] = "mark"; CTRL[Qt.Key_G] = "cancel"
CTRL[Qt.Key_T] = "transpose"; CTRL[Qt.Key_O] = "openLine"; CTRL[Qt.Key_J] = "newline"
CTRL[Qt.Key_Slash] = "undo"; CTRL[Qt.Key_Underscore] = "undo"; CTRL[Qt.Key_Minus] = "undo"; CTRL[Qt.Key_Question] = "redo"
CTRL[Qt.Key_S] = "search"; CTRL[Qt.Key_R] = "searchBack"
CTRL[Qt.Key_X] = "prefix"
var META = {}
META[Qt.Key_F] = "wordRight"; META[Qt.Key_B] = "wordLeft"; META[Qt.Key_V] = "pageUp"
META[Qt.Key_Less] = "docStart"; META[Qt.Key_Greater] = "docEnd"
META[Qt.Key_BraceLeft] = "blockUp"; META[Qt.Key_BraceRight] = "blockDown"
META[Qt.Key_M] = "indentStart"; META[Qt.Key_D] = "killWord"; META[Qt.Key_Backspace] = "killWordBack"
META[Qt.Key_W] = "copyRegion"; META[Qt.Key_Y] = "yankPop"; META[Qt.Key_Semicolon] = "comment"
META[Qt.Key_U] = "upper"; META[Qt.Key_L] = "lower"; META[Qt.Key_C] = "capital"
META[Qt.Key_Underscore] = "redo"
// Some layouts report the unshifted key with Shift held.
var SHIFTED = {}
SHIFTED[Qt.Key_Comma] = Qt.Key_Less; SHIFTED[Qt.Key_Period] = Qt.Key_Greater
SHIFTED[Qt.Key_BracketLeft] = Qt.Key_BraceLeft; SHIFTED[Qt.Key_BracketRight] = Qt.Key_BraceRight
SHIFTED[Qt.Key_Minus] = Qt.Key_Underscore; SHIFTED[Qt.Key_Slash] = Qt.Key_Question

// Option with a letter, should it come as the sign it types on a US layout.
var SIGNS = { 0x192: Qt.Key_F, 0x222B: Qt.Key_B, 0x2202: Qt.Key_D, 0x2211: Qt.Key_W, 0xA5: Qt.Key_Y, 0x221A: Qt.Key_V,
              0xB5: Qt.Key_M, 0x39C: Qt.Key_M, 0xC7: Qt.Key_C, 0xE7: Qt.Key_C, 0xAC: Qt.Key_L, 0x2026: Qt.Key_Semicolon,
              0xAF: Qt.Key_Less, 0x2D8: Qt.Key_Greater }

// The command `key` with `modifiers` asks for, "" for none. After "prefix" (C-x) it is that of the second key.
function command(key, modifiers, prefixed) {
    var ctrl = (modifiers & Qt.MetaModifier) !== 0, alt = (modifiers & Qt.AltModifier) !== 0
    if (modifiers & Qt.ControlModifier) return ""  // Cmd: Nool's own
    if (prefixed)
        return key === Qt.Key_X && ctrl ? "exchange" : key === Qt.Key_H && !alt ? "markBlock"
             : key === Qt.Key_U && !alt ? "undo" : "cancel"
    if ((modifiers & Qt.ShiftModifier) && SHIFTED[key] !== undefined) key = SHIFTED[key]
    if (alt && SIGNS[key] !== undefined) key = SIGNS[key]
    if (ctrl && alt) return key === Qt.Key_F ? "bracketRight" : key === Qt.Key_B ? "bracketLeft" : ""
    return (ctrl ? CTRL[key] : alt ? META[key] : "") || ""
}

function isWordAt(t, i) {
    var u = t.charCodeAt(i)
    return (u >= 97 && u <= 122) || (u >= 65 && u <= 90) || (u >= 48 && u <= 57)
        || (u >= 0xC0 && u !== 0xD7 && u !== 0xF7 && u !== 0xFFFC && !(u >= 0x2000 && u <= 0x206F))
}
function wordRight(t, p) {
    while (p < t.length && !isWordAt(t, p)) p++
    while (p < t.length && isWordAt(t, p)) p++
    return p
}
function wordLeft(t, p) {
    while (p > 0 && !isWordAt(t, p - 1)) p--
    while (p > 0 && isWordAt(t, p - 1)) p--
    return p
}
function low(t, i) { var c = t.charCodeAt(i); return c >= 0xDC00 && c <= 0xDFFF }
function right(t, p) { return p >= t.length ? t.length : p + (low(t, p + 1) ? 2 : 1) }
function left(t, p) { return p <= 0 ? 0 : p - (p > 1 && low(t, p - 1) ? 2 : 1) }

function lineStart(t, p) { return p <= 0 ? 0 : t.lastIndexOf("\n", p - 1) + 1 }
function lineEnd(t, p) { var i = t.indexOf("\n", p); return i < 0 ? t.length : i }
function indentAt(t, p) { return /^[ \t]*/.exec(t.substring(lineStart(t, p), lineEnd(t, p)))[0] }
function indentStart(t, p) { return lineStart(t, p) + indentAt(t, p).length }
// The next (or last) blank line, or the end.
function blankLine(t, p, dir) {
    var at = lineStart(t, p)
    while (true) {
        if (dir > 0) {
            var e = lineEnd(t, at)
            if (e >= t.length) return t.length
            at = e + 1
        } else {
            if (at === 0) return 0
            at = lineStart(t, at - 1)
        }
        if (t.substring(at, lineEnd(t, at)).trim() === "") return at
    }
}
// What C-k takes: to the end of the line, or the line break when there.
function killLineEnd(t, p) { var e = lineEnd(t, p); return e === p && e < t.length ? e + 1 : e }

// Over the next bracketed group (or word) and back.
var PAIR = { "(": ")", "[": "]", "{": "}" }
var BACK = { ")": "(", "]": "[", "}": "{" }
function bracket(t, p, dir) {
    var i = dir > 0 ? p : p - 1, start = dir > 0 ? PAIR : BACK, end = dir > 0 ? BACK : PAIR
    while (i >= 0 && i < t.length && !start[t[i]] && !end[t[i]] && !isWordAt(t, i)) i += dir
    if (i < 0 || i >= t.length || end[t[i]]) return p
    if (!start[t[i]]) return dir > 0 ? wordRight(t, i) : wordLeft(t, i + 1)
    for (var depth = 0; i >= 0 && i < t.length; i += dir) {
        if (start[t[i]]) depth++
        else if (end[t[i]] && --depth === 0) return dir > 0 ? i + 1 : i
    }
    return p
}

function transpose(t, p) {
    if (p === lineEnd(t, p)) p = left(t, p)
    if (p <= lineStart(t, p)) return null
    var a = left(t, p), b = right(t, p)
    if (b === p) return null
    return { pos: a, removed: b - a, inserted: t.substring(p, b) + t.substring(a, p), caret: b }
}
function recase(t, p, how) {
    var e = wordRight(t, p), s = t.substring(p, e)
    var to = how === "upper" ? s.toUpperCase() : how === "lower" ? s.toLowerCase() : s.toLowerCase()
    if (how === "capital")
        for (var i = 0; i < to.length; i++)
            if (isWordAt(to, i)) { to = to.substring(0, i) + to.charAt(i).toUpperCase() + to.substring(i + 1); break }
    return s === "" ? null : { pos: p, removed: s.length, inserted: to, caret: p + to.length }
}

// ── code ──
var TWO = { javascript: true, typescript: true, nim: true, json: true, yaml: true, protobuf: true }
// One level of indent: the smallest the code already uses, else the language's custom.
function unit(t, lang) {
    if (/^\t/m.test(t)) return "\t"
    var least = 9, re = /^( +)\S/gm, m
    while ((m = re.exec(t)) !== null)
        if (m[1].length > 1 && m[1].length < least) least = m[1].length
    if (least > 4) least = TWO[lang] ? 2 : 4
    return "        ".substring(0, least)
}
// Return in code: the new line starts where this one does, a level deeper after an opener, and
// a closer straight after the caret goes to a line of its own.
function newline(t, a, b, lang) {
    var ls = lineStart(t, a), before = t.substring(ls, a)
    var ind = /^[ \t]*/.exec(before)[0], last = before.replace(/\s+$/, "").slice(-1)
    var deeper = PAIR[last] !== undefined || (last === ":" && (lang === "python" || lang === "nim" || lang === "yaml"))
    var put = "\n" + ind + (deeper ? unit(t, lang) : ""), caret = a + put.length
    if (PAIR[last] !== undefined && t[b] === PAIR[last]) put += "\n" + ind
    return { pos: a, removed: b - a, inserted: put, caret: caret }
}
// A closing bracket typed first on its line steps back a level.
function closer(t, p, ch, lang) {
    var ls = lineStart(t, p), ind = t.substring(ls, p), u = unit(t, lang)
    if (!BACK[ch] || ind.length < u.length || ind.trim() !== "") return null
    var to = ind.substring(0, ind.length - u.length) + ch
    return { pos: ls, removed: ind.length, inserted: to, caret: ls + to.length }
}

// The whole lines [a, b) touches, each through `f`.
function lines(t, a, b, f) {
    var s = lineStart(t, a), e = lineEnd(t, b > a && t[b - 1] === "\n" ? b - 1 : b)
    var was = t.substring(s, e), to = was.split("\n").map(f).join("\n")
    return was === to ? null : { pos: s, removed: was.length, inserted: to, was: was }
}
function outdented(line, u) {
    if (line[0] === "\t") return line.substring(1)
    var n = 0
    while (n < u.length && line[n] === " ") n++
    return line.substring(n)
}
// Tab: indents the selected lines, or the line when the caret is in its indent; else spaces to
// the next stop. Shift-Tab takes a level away.
function tab(t, a, b, back, lang) {
    var u = unit(t, lang), e
    if (a === b && !back && a > indentStart(t, a)) {
        var fill = u === "\t" ? u : u.substring((a - lineStart(t, a)) % u.length)
        return { pos: a, removed: 0, inserted: fill, caret: a + fill.length }
    }
    e = lines(t, a, b, function(l) { return back ? outdented(l, u) : l === "" && a !== b ? l : u + l })
    if (!e) return null
    if (a === b) e.caret = Math.max(e.pos, a + e.inserted.length - e.removed)
    else e.select = true
    return e
}

var MARKER = { python: "#", nim: "#", yaml: "#", bash: "#", sh: "#", shell: "#", toml: "#", ruby: "#",
               haskell: "--", sql: "--", lua: "--", abnf: ";", cddl: ";", lisp: ";", elisp: ";", json: "", diff: "", markdown: "" }
function gap(l) { return /^\s*/.exec(l)[0].length }
// Comments the lines out, or back in when all of them are.
function comment(t, a, b, lang) {
    var mk = MARKER[lang] === undefined ? "//" : MARKER[lang]
    if (mk === "") return null
    var s = lineStart(t, a), e = lineEnd(t, b > a && t[b - 1] === "\n" ? b - 1 : b)
    var full = t.substring(s, e).split("\n").filter(function(l) { return l.trim() !== "" })
    if (full.length === 0) return null
    var all = full.every(function(l) { return l.substring(gap(l)).indexOf(mk) === 0 })
    var at = Math.min.apply(null, full.map(gap))
    var r = lines(t, a, b, function(l) {
        if (l.trim() === "") return l
        if (!all) return l.substring(0, at) + mk + " " + l.substring(at)
        var i = l.indexOf(mk), n = i + mk.length
        return l.substring(0, i) + l.substring(l[n] === " " ? n + 1 : n)
    })
    if (a === b) r.caret = Math.max(r.pos, a + r.inserted.length - r.removed)
    else r.select = true
    return r
}

// ── undo in code ── own edits, newest last: {pos, removed, inserted, at}, with the text of both.
function record(log, e, now) {
    var last = log[log.length - 1]
    // A run of typing, or of deleting, is one step.
    if (last && now - last.at < 1000 && e.inserted.indexOf("\n") < 0 && last.inserted.indexOf("\n") < 0) {
        if (e.removed === "" && last.removed === "" && e.pos === last.pos + last.inserted.length) {
            last.inserted += e.inserted; last.at = now
            return
        }
        if (e.inserted === "" && last.inserted === "" && e.pos + e.removed.length === last.pos) {
            last.removed = e.removed + last.removed; last.pos = e.pos; last.at = now
            return
        }
    }
    log.push({ pos: e.pos, removed: e.removed, inserted: e.inserted, at: now })
    if (log.length > 300) log.shift()
}

// ── search ── small letters find either case.
// The match from `at` {i, pos} on (or before it), through the blocks' texts and round: {i, pos}.
function find(texts, q, at, dir) {
    if (q === "" || texts.length === 0) return null
    var fold = q === q.toLowerCase()
    for (var n = 0; n <= texts.length; n++) {
        var i = (((at.i + dir * n) % texts.length) + texts.length) % texts.length
        var t = fold ? texts[i].toLowerCase() : texts[i]
        if (t.length !== texts[i].length) t = texts[i]  // a letter whose small form is longer
        var p = dir > 0 ? t.indexOf(q, n === 0 ? at.pos : 0)
              : n === 0 ? (at.pos < 0 ? -1 : t.lastIndexOf(q, at.pos)) : t.lastIndexOf(q)
        if (p >= 0) return { i: i, pos: p }
    }
    return null
}
