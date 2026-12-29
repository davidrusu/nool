.pragma library
.import "KbText.js" as KbText
.import "Emacs.js" as Emacs

// Typst's markup while its page is written on. An edit reads the text into letters that know
// whether they are bold or italic, changes those, and writes the marks anew, so that they always
// match. Positions are UTF-16 offsets into a block's text; an edit is {pos, removed, inserted,
// caret}.

// Between two of these a star or an underscore is only that.
function isWord(c) { return !!c && /[A-Za-z0-9\u00AA-\u00BA\u00C0-\u00D6\u00D8-\u00F6\u00F8-\u02C1\u0370-\u1FFF]/.test(c) }

// ── reading ──
// The tokens of `t`: { raw, from, to, b, i, kind }. Kinds: "c" a letter; "code" a formula, a value,
// raw text; "line" a statement, with nothing after it; "[" and "]" around a content that a call has, "][" between two; "mark" what makes a line
// a heading or an item; "end" what bold does not go over. `b`, `i`: bold and italic, as its
// content has it. "at" is empty and stands at `p`.
var PLAIN = " abcdefgijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.,;:!?'\"()-+=%&"
function read(t, p) {
    var out = [], i = 0, b = false, it = false, levels = [], line = true, head = false
    function put(kind, n) {
        out.push({ kind: kind, raw: t.substr(i, n), from: i, to: i + n, b: b, i: it })
        i += n
    }
    // `f(..)`, `"..."`, `{..}`: to the end of it.
    function code(k) {
        var shut = [], pair = { "(": ")", "[": "]", "{": "}" }
        while (k < t.length) {
            var c = t[k]
            if (c === "\"") { k++; while (k < t.length && t[k] !== "\"") k += t[k] === "\\" ? 2 : 1 }
            else if (c === "/" && t[k + 1] === "/") while (k + 1 < t.length && t[k + 1] !== "\n") k++
            else if (pair[c]) shut.push(pair[c])
            else if (c === shut[shut.length - 1]) { shut.pop(); if (shut.length === 0) return k + 1 }
            k++
        }
        return t.length
    }
    function ended(from, c) {
        var stop = /\n[ \t]*(\n|=+[ \t]|[-+][ \t]|\d{1,3}\.[ \t]|\/[ \t])/g
        stop.lastIndex = from
        var m = stop.exec(t), to = m ? m.index : t.length
        for (var k = from + 1; k < to; k++) {
            if (t[k] === "\\") k++
            else if (t[k] === c && !(isWord(t[k - 1]) && isWord(t[k + 1]))) return true
        }
        return false
    }
    function here() { if (p !== undefined && !here.done && i >= p) { here.done = true; out.push({ kind: "at", raw: "", from: i, to: i, b: b, i: it }) } }
    while (i < t.length) {
        here()
        var c = t[i], n = t[i + 1], m
        // Most of a text is letters, and an expression looks for its start in all it is given.
        if (!line && PLAIN.indexOf(c) >= 0) { put("c", 1); continue }
        var rest = t.substr(i, 200)
        if (line) {
            line = false
            m = /^[ \t]*(=+[ \t]+|[-+][ \t]+|\d{1,3}\.[ \t]+|\/[ \t]+)/.exec(rest)
            if (m) { head = m[1][0] === "="; b = it = false; put("mark", m[0].length); continue }
        }
        if (c === "\n") {
            m = /^\n([ \t]*\n)+/.exec(rest)
            var ends = head || !!m || /^\n[ \t]*(=+[ \t]|[-+][ \t]|\d{1,3}\.[ \t]|\/[ \t])/.test(rest)
            if (ends) b = it = false
            put(ends ? "end" : "c", m ? m[0].length : 1)
            line = true
            head = false
        } else if (c === "\\") put("c", Math.min(2, t.length - i))
        else if (c === "/" && n === "/" && t[i - 1] !== ":") put("code", (t.indexOf("\n", i) + 1 || t.length + 1) - 1 - i)
        else if (c === "`") {
            m = /^`+/.exec(rest)[0]
            var e = m.length === 2 ? i : t.indexOf(m, i + m.length)
            // One that does not end is but a letter, for now.
            if (e < 0) put("c", 1)
            else put("code", m.length === 2 ? 2 : e + m.length - i)
        } else if (c === "$") {
            var k = i + 1
            while (k < t.length && t[k] !== "$") k += t[k] === "\\" ? 2 : 1
            if (k >= t.length) put("c", 1)
            else put("code", k + 1 - i)
        } else if (c === "#") {
            m = /^#(strong|emph)\[/.exec(rest)
            if (m) {
                levels.push({ b: b, i: it, style: true })
                if (m[1] === "strong") b = true; else it = true
                i += m[0].length
                continue
            }
            m = /^#[A-Za-z_][\w-]*(\.[A-Za-z][\w-]*)*/.exec(rest)
            var to = i + (m ? m[0].length : 1)
            if (/^#(let|set|show|import|include|if|for|while|context|return)$/.test(m ? m[0] : "")) {
                // A statement: its line, or as far as what it opens goes.
                while (to < t.length && t[to] !== "\n") to = "([{\"".indexOf(t[to]) >= 0 ? (t[to] === "\"" ? to + 1 : code(to)) : to + 1
                put("line", to - i)
            } else {
                while (to < t.length && "({".indexOf(t[to]) >= 0) to = code(to)
                if (t[to] === "[" && m) { put("[", to + 1 - i); levels.push({ b: b, i: it }); b = it = false }
                else put("code", to - i + (t[to] === ";" ? 1 : 0))
            }
        } else if (c === "[") {
            // A bracket of the text, `plain`: only that every one has its other.
            put("[", 1)
            out[out.length - 1].plain = true
            levels.push({ b: b, i: it, plain: out[out.length - 1] })
        }
        else if (c === "]" && levels.length > 0) {
            var l = levels.pop()
            b = l.b
            it = l.i
            if (l.style) { i++; if (t[i] === ";") i++; continue }
            if (l.plain) { put("]", 1); out[out.length - 1].plain = true }
            else if (n === "[") { put("][", 2); levels.push(l); b = it = false }
            else put("]", n === ";" ? 2 : 1)
        } else if ((c === "*" || c === "_") && !(isWord(t[i - 1]) && isWord(n))) {
            // One that nothing in the paragraph ends is but a letter.
            if (!(c === "*" ? b : it) && !ended(i, c)) { put("c", 1); continue }
            if (c === "*") b = !b; else it = !it
            i++
        } else if ((m = /^https?:\/\/[^\s\]]*/.exec(rest)) || (m = /^@[\w-]+(\[[^\]]*\])?/.exec(rest)) || (m = /^<[A-Za-z][\w:.-]*>/.exec(rest))) put("code", m[0].length)
        else put("c", c >= "\uD800" && c <= "\uDBFF" ? 2 : 1)
    }
    if (p !== undefined && !here.done) { i = Math.max(i, p); here() }
    // One that does not end is but a letter.
    levels.forEach(function(l) { if (l.plain) l.plain.kind = "c" })
    return out
}

// The tokens of a text that was just read, only to look at: a key asks for them more than once.
var known = []
function seen(t) {
    for (var i = 0; i < known.length; i++) if (known[i].text === t) return known[i].tokens
    known = [{ text: t, tokens: read(t) }].concat(known.slice(0, 3))
    return known[0].tokens
}

// The text as it is on the page, without the markup: { text, at }, with where each of its letters is
// in `t`, and the end. What code comes to is not known here, only that it is something (\uFFFC).
// `prose`: without the formulas and raw text.
// `says(from, to)`: what the page makes of the code there, Figure 1; without it that is one sign.
function said(t, prose, says) {
    var text = "", at = []
    function put(c, p) { text += c; at.push(p) }
    function all(raw, p) { for (var i = 0; i < raw.length; i++) put(raw[i] === "\n" ? " " : raw[i], p + i) }
    seen(t).forEach(function(k) {
        var r = k.raw
        if (k.kind === "c") {
            if (r[0] === "\\" && /\s/.test(r[1] || " ")) put("\n", k.from)
            else if (r[0] === "\\") put(r[1], k.from + 1)
            else all(r, k.from)
        } else if (k.plain) put(r, k.from)
        else if (k.kind === "end" || k.kind === "][") put("\n", k.from)
        else if (k.kind !== "code" || /^(\/\/|<)/.test(r)) return
        else if (/^http/.test(r)) all(r, k.from)
        else if (r[0] === "$" || r[0] === "`") {
            var m = /^(`+|\$)([^]*?)\1$/.exec(r)
            if (prose || !m) put("\uFFFC", k.from)
            else all(m[2], k.from + m[1].length)
        } else {
            var into = cells(r), come = (says ? says(k.from, k.to) : "").replace(/\u00a0/g, " ")
            // (Of a figure its number: what else it says is written in it.)
            if (into.length > 0) come = (/(?:^|\n)([^\n:]+ [\d.]+: )[^\n]*$/.exec(come) || ["", ""])[1]
            for (var n = 0; n < come.length; n++) put(come[n] === "\n" ? " " : come[n], n === 0 ? k.from : k.to - 1)
            if (into.length === 0 && come === "") put("\uFFFC", k.from)
            into.forEach(function(c) {
                var s = said(r.substring(c.from, c.to), prose)
                for (var i = 0; i < s.text.length; i++) put(s.text[i], k.from + c.from + s.at[i])
                put("\n", k.from + c.to)
            })
        }
    })
    at.push(t.length)
    return { text: text, at: at }
}
// Which of the letters of `s` (as `said` has it) is the first from `p` on.
function letter(s, p) { var i = 0; while (i < s.text.length && s.at[i] < p) i++; return i }
// The end of the word after `p` as the page has it, or the start of the one before; -1 for none.
function word(t, p, dir) {
    var s = said(t), i = letter(s, p), q = dir > 0 ? Emacs.wordRight(s.text, i) : Emacs.wordLeft(s.text, i)
    if (q === i || dir > 0 && !Emacs.isWordAt(s.text, q - 1) || dir < 0 && !Emacs.isWordAt(s.text, q)) return -1
    return dir > 0 ? s.at[q - 1] + 1 : s.at[q]
}
// The word after `p` in capitals and the like, as Emacs.recase, and nothing else.
function recase(t, p, how) {
    var s = said(t, true), i = letter(s, p), e = Emacs.recase(s.text, i, how)
    if (!e || e.inserted.length !== e.removed) return null
    var out = t.split("")
    for (var n = 0; n < e.removed; n++) if (s.text[i + n] !== "\uFFFC" && s.text[i + n] !== "\n") out[s.at[i + n]] = e.inserted[n]
    var to = s.at[i + e.removed - 1] + 1
    return { pos: p, removed: to - p, inserted: out.slice(p, to).join(""), caret: to }
}
// The letters around `p` changed over, if both are letters of the page.
function transpose(t, p) {
    var e = Emacs.transpose(t, p), at = said(t, true).at
    return e && at.indexOf(e.pos) >= 0 && at.indexOf(e.pos + e.removed - 1) >= 0 ? e : null
}

// ── writing ──
// Stands for the caret while the text is put together.
var HERE = "\uE000"
// And these for a star and an underscore that are no marks.
var STAR = "\uE001", BAR = "\uE002"
function first(s) { return s[0] === HERE ? s[1] : s[0] }
function last(s) { return s[s.length - 1] === HERE ? s[s.length - 2] : s[s.length - 1] }

// `tokens` as text, and where "at" ends in it: { text, caret }.
// A stroke beside a star would begin or end a comment: */mnt/data*.
function marked(mark, body) {
    if (mark === "*" && body[0] === "/") body = "\\" + body
    if (mark === "*" && /(^|[^\\])\/$/.test(body)) body = body.slice(0, -1) + "\\/"
    return mark + body + mark
}
function write(tokens) {
    // Bold does not begin or end with a space.
    ["b", "i"].forEach(function(s) {
        function trim(k, before) { if (k[s] && k.kind === "c" && /^\s+$/.test(k.raw) && !(before && before[s])) k[s] = false }
        for (var i = 0; i < tokens.length; i++) trim(tokens[i], tokens[i - 1])
        for (var j = tokens.length - 1; j >= 0; j--) trim(tokens[j], tokens[j + 1])
    })
    // Up to where the content that `i` begins ends, or the next one starts.
    function shut(i, to) {
        for (var n = i + 1, deep = 0; n < to; n++) {
            var k = tokens[n].kind
            if (k === "[") deep++
            else if (k === "]" && deep-- === 0 || k === "][" && deep === 0) return n
        }
        return to
    }
    function run(i, to, s) {
        var n = i
        while (n < to && tokens[n][s]) n = tokens[n].kind === "[" || tokens[n].kind === "][" ? shut(n, to) : n + 1
        return n
    }
    // From `i` to `to`, in what is bold or slanted already; `prev` is the letter before.
    function some(i, to, bold, slant, prev) {
        var out = ""
        while (i < to) {
            var k = tokens[i], before = out === "" ? prev : last(out) || prev
            var b = k.b && !bold ? run(i, to, "b") : i, it = k.i && !slant ? run(i, to, "i") : i, end = Math.max(b, it)
            if (end > i) {
                var strong = b >= it, mark = strong ? "*" : "_", next = ""
                var body = some(i, end, bold || strong, slant || !strong, mark)
                for (var n = end; n < tokens.length && next === ""; n++) next = tokens[n].raw
                if (body === "" || body === HERE) out += body
                else if (isWord(before) && isWord(first(body)) || isWord(last(body)) && isWord(next[0]) || before === mark || next[0] === mark
                         // The end of an address would take the mark with it.
                         || /^https?:/.test(tokens[end - 1].raw))
                    out += (strong ? "#strong[" : "#emph[") + body + (/^[(\[.;]/.test(next) ? "];" : "]")
                else out += marked(mark, body)
                i = end
            } else if (k.kind === "[" || k.kind === "][") {
                end = shut(i, to)
                out += k.raw + some(i + 1, end, k.plain && bold, k.plain && slant, "[")
                i = end
            } else {
                out += k.kind !== "c" ? k.raw : k.raw === "*" ? STAR : k.raw === "_" ? BAR : k.raw
                if (k.kind === "at") out += HERE
                i++
            }
        }
        return out
    }
    // Text does not run on from code.
    tokens.forEach(function(k, n) {
        for (var j = n + 1, next = ""; j < tokens.length && next === ""; j++) next = tokens[j].raw
        // An underscore would be part of its name.
        if (k.kind === "code" && k.i && /^#.*\w$/.test(k.raw) && !(tokens[n + 1] && tokens[n + 1].i)) k.raw += ";"
        if (k.kind === "line" && next !== "" && next[0] !== "\n") k.raw += "\n"
        else if ((k.kind === "code" && k.raw[0] === "#" || k.kind === "]" && !k.plain) && !/;$/.test(k.raw) && /^([\w(\[{\u00C0-\u024F]|\.[A-Za-z])/.test(next)
                 && !(k.kind === "]" && /^[\w\u00C0]/.test(next))) k.raw += ";"
    })
    var text = some(0, tokens.length, false, false, "")
    // One that was inside a word may be at its edge now.
    text = text.replace(/[\uE001\uE002]/g, function(c, i) {
        var to = c === STAR ? "*" : "_", next = text[i + 1] === HERE ? text[i + 2] : text[i + 1]
        return (isWord(text[i - 1] === HERE ? text[i - 2] : text[i - 1]) && isWord(next) ? "" : "\\") + to
    })
    return { text: text.replace(HERE, ""), caret: text.indexOf(HERE) }
}

// From `t` to `w` (as `write` has it), as an edit.
function edit(t, w) {
    var d = KbText.diff(t, w.text)
    return { pos: d.pos, removed: d.removed, inserted: d.inserted, caret: w.caret }
}

// ── edits ──
// Takes [a, b) out of the tokens, but not one end of a content without the other.
// The contents that `#table(..)` and the like are given: `[..]`, not those within another.
function cells(raw) {
    var out = [], deep = 0
    for (var i = 0; i < raw.length; i++) {
        var c = raw[i]
        if (c === "\\") i++
        else if (c === "\"" && deep === 0) { i++; while (i < raw.length && raw[i] !== "\"") i += raw[i] === "\\" ? 2 : 1 }
        else if (c === "[" && deep++ === 0) out.push({ from: i + 1, to: raw.length })
        else if (c === "]" && deep > 0 && --deep === 0) out[out.length - 1].to = i
    }
    return out
}
function callAt(t, a, b) {
    return seen(t).filter(function(k) { return (k.kind === "code" || k.kind === "line") && k.raw[0] === "#" && k.from < a && b < k.to })[0]
}
// The formula that `a` to `b` is in, between its dollars: { from, to }, or null.
function formulaAt(t, a, b) {
    if (t.indexOf("$") < 0) return null
    if (callAt(t, a, b)) {
        var c = cellAt(t, a, b), f = c.code ? null : formulaAt(t.substring(c.from, c.to), a - c.from, b - c.from)
        return f && { from: c.from + f.from, to: c.from + f.to }
    }
    var k = seen(t).filter(function(k) { return k.kind === "code" && k.raw[0] === "$" && k.from < a && b < k.to })[0]
    return k ? { from: k.from, to: k.to } : null
}
// Whether it stands on its own: Typst goes by the spaces inside.
function isDisplay(raw) { return /^\$\s[^]*\s\$$/.test(raw) }
// The cell that `a` to `b` is in, or, as `code`, what else the call says, or a formula.
function cellAt(t, a, b) {
    var k = callAt(t, a, b)
    if (!k) return formulaAt(t, a, b) ? { code: true } : null
    var c = cells(k.raw).filter(function(c) { return k.from + c.from <= a && b <= k.from + c.to })[0]
    return c ? { from: k.from + c.from, to: k.from + c.to } : { code: true }
}
// What is written at the end of a link is behind it, and no part of it.
function pastLink(t, p) {
    if (t[p] !== "]") return p
    var all = seen(t), n = all.findIndex(function(k) { return k.kind === "]" && k.from === p }), deep = 1, to = n < 0 ? p : all[n].to
    while (deep > 0 && --n >= 0) deep += all[n].kind === "]" ? 1 : all[n].kind === "[" ? -1 : 0
    return n >= 0 && /^#link\(/.test(all[n].raw) && all[n].to < p ? to : p
}
// What is written at the end of a cell that is all bold, as a header's, is bold too.
function inBold(t, p) {
    if (t[p - 1] !== "*") return p
    var c = cellAt(t, p, p), own = c && !c.code ? t.substring(c.from, c.to) : ""
    return c && p === c.to && /^\*[^*]+\*$/.test(own) ? p - 1 : p
}
// What `f` does to it, done to all of `t`.
function inCell(t, c, f) {
    var e = f(t.substring(c.from, c.to))
    if (!e) return e
    e = Object.assign({}, e)
    ;["pos", "caret", "from", "to", "split"].forEach(function(n) { if (e[n] !== undefined) e[n] += c.from })
    return e
}
// The table `p` is in, or that begins there: { from, raw, wide, columns, cells }, with where its cells
// are in `t`, row after row. None if they do not fill their rows.
function tableAt(t, p, uneven) {
    var k = callAt(t, p, p) || callAt(t, p + 1, p + 1)
    if (!k || !/^#(figure\(\s*)?(table|grid)\(/.test(k.raw)) return null
    var m = /columns:\s*(\d+|\(([^()]|\([^()]*\))*\))/.exec(k.raw), all = cells(k.raw).filter(function(c) { return !/caption:\s*\[$/.test(k.raw.substring(0, c.from)) })
    if (!m) return null
    var each = m[1][0] === "(" ? m[1].slice(1, -1).split(/,(?![^(]*\))/).map(function(s) { return s.trim() }).filter(function(s) { return s !== "" }) : null
    var wide = each ? each.length : Number(m[1])
    if (!wide || all.length === 0 || !uneven && all.length % wide) return null
    return { from: k.from, raw: k.raw, wide: wide, each: each, columns: { from: k.from + m.index + m[0].length - m[1].length, to: k.from + m.index + m[0].length },
             cells: all.map(function(c) { return { from: k.from + c.from, to: k.from + c.to } }) }
}
// Whether all the cells of table `g` are written in it, and none come of code.
function typedOut(g) {
    var last = g.columns.to, rest = ""
    g.cells.forEach(function(c) { rest += g.raw.substring(last - g.from, c.from - g.from); last = c.to })
    return !/\.\.|=>|#|\bfor\b/.test(rest + g.raw.substring(last - g.from))
}
// The table around `p` with one more row or column behind its own, or without that one: each place it
// changes on its own, from the back to the front, for what others write in a cell to stay in it.
function reshape(t, p, what, out) {
    var g = tableAt(t, p)
    if (!g) return null
    var n = g.cells.findIndex(function(c) { return c.from <= p && p <= c.to })
    if (n < 0) return null
    var row = Math.floor(n / g.wide), col = n % g.wide, high = g.cells.length / g.wide
    function whole(i) { return { from: i === 0 ? g.cells[i].from - 1 : g.cells[i - 1].to + 1, to: g.cells[i].to + 1 } }
    function step(from, to, put) { return { pos: from, removed: to - from, inserted: put } }
    // Above or before is after the one before it, but for the first.
    if (what === "above" && row > 0) return reshape(t, g.cells[n - g.wide].from, "row")
    if (what === "before" && col > 0) return reshape(t, g.cells[n - 1].from, "column")
    if (what === "above") {
        var top = g.cells[0].from - 1, heads = /table\.header\(\s*$/.exec(t.substring(g.columns.to, top))
        if (heads) return null  // nothing is over the heading
        return { steps: [step(top, top, new Array(g.wide + 1).join("[], ").slice(0, -1) + "\n  ")], caret: top + 1, row: true }
    }
    if (what === "row" && !out) {
        var q = g.cells[row * g.wide + g.wide - 1].to + 1, put = ",\n  " + new Array(g.wide + 1).join("[], ").slice(0, -2)
        // Under a heading, and not in it.
        var closed = row === 0 && /table\.header\([^)]*$/.test(t.substring(g.columns.to, g.cells[0].from)) && /^\s*,?\s*\)/.exec(t.substring(q))
        if (closed) q += closed[0].length
        return { steps: [step(q, q, put)], caret: q + 5, row: true }
    }
    if (what === "row") {
        if (high < 2) return null
        var a = whole(row * g.wide).from
        // The first row leaves its beginning to the next.
        return { steps: [step(a, row === 0 ? g.cells[g.wide].from - 1 : whole(row * g.wide + g.wide - 1).to, "")],
                 caret: row === 0 ? a + 1 : g.cells[(row - 1) * g.wide + col].from }
    }
    if (out && g.wide < 2) return null
    var steps = []
    for (var r = high - 1; r >= 0; r--) {
        var i = r * g.wide + col, c = whole(i), first = g.cells[i].from - 1
        if (what === "before") steps.push(step(first, first, "[], "))
        else if (!out) steps.push(step(c.to, c.to, ", []"))
        else steps.push(col === 0 ? step(first, g.cells[i + 1].from - 1, "") : step(c.from, c.to, ""))
    }
    // The columns are listed and not counted: of two who add one at once, both are there then.
    var wide = g.wide + (out ? -1 : 1), each = g.each || new Array(g.wide).fill("auto"), list = "("
    var ends = each.map(function(s, n) { list += (n > 0 ? ", " : "") + s; return list.length })
    list += each.length === 1 ? ",)" : ")"
    if (t.substring(g.columns.from, g.columns.to) !== list || wide === 1) {
        each = each.slice()
        if (out) each.splice(col, 1); else each.splice(what === "before" ? col : col + 1, 0, "auto")
        steps.push(step(g.columns.from, g.columns.to, "(" + each.join(", ") + (each.length === 1 ? ",)" : ")")))
    }
    else if (what === "before") steps.push(step(g.columns.from + 1, g.columns.from + 1, "auto, "))
    else if (!out) steps.push(step(g.columns.from + ends[col], g.columns.from + ends[col], ", auto"))
    else if (col === 0) steps.push(step(g.columns.from + 1, g.columns.from + ends[0] + 2, ""))
    else steps.push(step(g.columns.from + ends[col - 1], g.columns.from + ends[col], ""))
    // Where that is after all this: the same row, beside it.
    var then = tableAt(taken(t, steps), g.from + 1)
    var to = then && then.cells[row * wide + (out ? Math.min(col, wide - 1) : what === "before" ? col : col + 1)]
    return { steps: steps, caret: to ? to.from : g.from }
}
// Whether `p` is in a cell of a table, also one whose rows are not all of a length just then: what
// someone else does to a table comes a cell at a time.
function inTable(t, p) { var g = tableAt(t, p, true); return !!g && g.cells.some(function(c) { return c.from <= p && p <= c.to }) }
// `p` is in a table, and in none of its cells: { pos, removed, inserted }, what stands around it that no
// table has there, `text`, what it says, and `near`, the end of the cell before. Or null.
function outOfCells(t, p) {
    var g = tableAt(t, p, true)
    if (!g || g.cells.some(function(c) { return c.from <= p && p <= c.to })) return null
    var n = g.cells.findIndex(function(c) { return c.from > p }), next = n < 0 ? g.from + g.raw.length : g.cells[n].from - 1
    var last = g.cells[(n < 0 ? g.cells.length : n) - 1], a = last ? last.to + 1 : g.columns.to, gap = t.substring(a, next)
    // One comma there is the table's: the first, or else the last.
    var lead = /^\s*,?\s*/.exec(gap)[0], says = gap.substring(lead.length).replace(n < 0 ? /\s*\)$/ : /\s*$/, "")
    if (lead.indexOf(",") < 0) says = says.replace(/,$/, "")
    if (/table\.|\w+:/.test(says)) return null
    var from = says !== "" ? a + lead.length : p
    return { pos: from, removed: says.length, inserted: "", text: says, near: last ? last.to : g.cells[0].from }
}
// A row of a table has as many cells as the others, each on a line of its own: what makes it so, with
// the caret still where it is in the text. Or null.
function evened(t, p, old) {
    var g = tableAt(t, p, true)
    if (!g) return null
    var rows = []
    g.cells.forEach(function(c, i) {
        if (i === 0 || t.substring(g.cells[i - 1].to, c.from).indexOf("\n") >= 0) rows.push([])
        rows[rows.length - 1].push(c)
    })
    // One with a cell for a column that has been taken out since.
    var was = old ? tableAt(old, g.from + 1, true) : null, steps = []
    // Who did not have the row yet leaves it to the one who made it.
    var mine = function(r) { return !old || old.indexOf(t.substring(r[0].from - 1, r[r.length - 1].to + 1)) >= 0 }
    if (was && was.from === g.from && was.wide === g.wide + 1 && rows[0].length === g.wide) {
        var says = function(s, c) { return s.substring(c.from, c.to) }, col = rows[0].findIndex(function(c, i) { return says(t, c) !== says(old, was.cells[i]) })
        if (col < 0) col = g.wide
        rows.slice(1).reverse().forEach(function(r) {
            if (r.length !== was.wide || !mine(r)) return
            var from = col === 0 ? r[0].from - 1 : r[col - 1].to + 1
            steps.push({ pos: from, removed: (col === 0 ? r[1].from - 1 : r[col].to + 1) - from, inserted: "" })
        })
        return steps.length === 0 ? null : { steps: steps, caret: steps.reduce(function(q, s) { return s.pos + s.removed <= p ? q - s.removed : s.pos < p ? s.pos - 1 : q }, p) }
    }
    var full = rows.filter(function(r) { return r.length === g.wide }), short = rows.filter(function(r) { return r.length < g.wide })
    if (short.length === 0 || short.length + full.length < rows.length || full.length < short.length) return null
    // Where the others have nothing yet is the new column.
    var none = function(c) { return c.from === c.to }
    // (Or the one that was not in the table before.)
    var text = function(s, c) { return s.substring(c.from, c.to) }
    var fresh = was && was.from === g.from && was.wide === g.wide - 1 && rows[0].length === g.wide
              ? rows[0].findIndex(function(c, i) { return i === was.wide || text(t, c) !== text(old, was.cells[i]) }) : -1
    var bare = fresh >= 0 ? [fresh] : full[0].map(function(c, i) { return i }).filter(function(i) { return full.every(function(r) { return none(r[i]) }) })
    short.reverse().filter(mine).forEach(function(r) {
        for (var k = g.wide - r.length; k > 0; k--) {
            var at = bare.length >= k ? bare[k - 1] - (k - 1) : r.length, to = at <= 0 ? r[0].from - 1 : r[Math.min(at, r.length) - 1].to + 1
            steps.push({ pos: to, removed: 0, inserted: at <= 0 ? "[], " : ", []" })
        }
    })
    if (steps.length === 0) return null
    steps.sort(function(x, y) { return y.pos - x.pos })
    return { steps: steps, caret: steps.reduce(function(q, s) { return s.pos < p ? q + s.inserted.length : q }, p) }
}
function taken(t, steps) { return steps.reduce(function(s, e) { return s.substring(0, e.pos) + e.inserted + s.substring(e.pos + e.removed) }, t) }
// `was` at `pos` made `put`, without touching what is in both: what others write there meanwhile stays
// where it was meant. What is only put around it, or taken from around it, is two steps, the later first.
function least(pos, was, put) {
    var a = 0, b = 0, n = Math.min(was.length, put.length), i
    while (a < n && was[a] === put[a]) a++
    while (b < n - a && was[was.length - 1 - b] === put[put.length - 1 - b]) b++
    was = was.substring(a, was.length - b)
    put = put.substring(a, put.length - b)
    pos += a
    if (was !== "" && (i = put.indexOf(was)) >= 0)
        return [{ pos: pos + was.length, removed: 0, inserted: put.substring(i + was.length) }, { pos: pos, removed: 0, inserted: put.substring(0, i) }]
    if (put !== "" && (i = was.indexOf(put)) >= 0)
        return [{ pos: pos + i + put.length, removed: was.length - i - put.length, inserted: "" }, { pos: pos, removed: i, inserted: "" }]
    return [{ pos: pos, removed: was.length, inserted: put }]
}
// Tab in a table: the next cell, chosen; behind the last one, a new row.
// `own`: the row was the last one when the caret came into it, so what is below it now is somebody else's.
function nextCell(t, p, by, own) {
    var k = callAt(t, p, p)
    if (!k || !/^#(table|grid|figure)\b/.test(k.raw)) return null
    var g = by > 0 ? tableAt(t, p) : null, at = g ? g.cells.findIndex(function(c) { return c.from <= p && p <= c.to }) : -1
    if (at >= 0 && (at === g.cells.length - 1 || own && (at + 1) % g.wide === 0)) {
        var end = g.cells[g.cells.length - 1].to + 1
        // Under a heading, and not in it.
        var closed = g.cells.length === g.wide && /table\.header\([^)]*$/.test(t.substring(g.columns.to, g.cells[0].from)) && /^\s*,?\s*\)/.exec(t.substring(end))
        if (closed) end += closed[0].length
        return { pos: end, removed: 0, inserted: ",\n  " + new Array(g.wide + 1).join("[], ").slice(0, -2), caret: end + 5, row: true }
    }
    var all = cells(k.raw), n = all.findIndex(function(c) { return k.from + c.from <= p && p <= k.from + c.to })
    if (n < 0) return null
    var to = all[n + by]
    if (to) {
        // What is all bold stays so.
        var m = /^([*_]?)[^*_]*\1$/.exec(k.raw.substring(to.from, to.to)), in_ = m ? m[1].length : 0
        return { pos: p, removed: 0, inserted: "", caret: p, from: k.from + to.from + in_, to: k.from + to.to - in_ }
    }
    return { pos: p, removed: 0, inserted: "", caret: p }
}
// The row of its table that `p` is in: { row, last }, or null.
function rowAt(t, p) {
    var g = tableAt(t, p), n = g ? g.cells.findIndex(function(c) { return c.from <= p && p <= c.to }) : -1
    if (n < 0) return null
    var row = Math.floor(n / g.wide)
    return { row: row, last: (row + 1) * g.wide === g.cells.length }
}
function without(tokens, a, b) {
    var open = [], alone = [], keep = tokens.map(function(k) { return k.kind === "at" || k.to <= a || k.from >= b })
    tokens.forEach(function(k, n) {
        if (k.kind === "[") open.push([n])
        else if (k.kind === "][" && open.length > 0) open[open.length - 1].push(n)
        else if (k.kind === "]" && open.length > 0) {
            var all = open.pop().concat([n])
            // Of two brackets of the text the one that is left is a letter.
            if (k.plain && keep[all[0]] !== keep[n]) { alone = alone.concat(all); return }
            if (all.some(function(m) { return keep[m] })) all.forEach(function(m) { keep[m] = true })
        }
    })
    open.forEach(function(all) { all.forEach(function(m) { keep[m] = true }) })
    return tokens.map(function(k, n) {
        if (keep[n]) return alone.indexOf(n) < 0 ? k : Object.assign({}, k, { kind: "c", raw: "\\" + k.raw })
        // Letters of raw text, out of the middle of it.
        var m = k.kind === "code" ? /^`+/.exec(k.raw) : null, w = m ? m[0].length : 0
        if (m && k.raw.length > 2 * w) {
            var raw = k.raw.substring(0, Math.max(w, a - k.from)) + k.raw.substring(Math.min(k.raw.length - w, b - k.from))
            if (raw.length > 2 * w) return Object.assign({}, k, { raw: raw })
        }
        return null
    }).filter(function(k) { return k !== null })
}
// `put` in the place of [a, b).
function change(t, a, b, put) {
    var c = cellAt(t, a, b)
    // Over more than one cell it is what is in them that goes.
    var g = c && c.code && a < b ? tableAt(t, a) : null
    if (g && a > g.columns.to && b <= g.cells[g.cells.length - 1].to) {
        var s = t, on = false
        g.cells.slice().reverse().forEach(function(k) {
            var x = Math.max(a, k.from), y = Math.min(b, k.to), e
            if (x > y || x === y && !(k.from <= a && a <= k.to)) return
            on = k.from <= a && a <= k.to
            e = change(s, x, y, on ? put : "")
            s = s.substring(0, e.pos) + e.inserted + s.substring(e.pos + e.removed)
        })
        return edit(t, { text: s, caret: Math.min(a, s.length) + (on ? (put || "").length : 0) })
    }
    if (c) return c.code ? { pos: a, removed: b - a, inserted: put || "", caret: a + (put || "").length } : inCell(t, c, function(s) { return change(s, a - c.from, b - c.from, put) })
    var says = put || ""
    // In code, or a listing, a letter is a letter, as long as something is left there.
    if (seen(t).some(function(k) {
        var w = k.kind === "code" ? /^`*/.exec(k.raw)[0].length : 0
        return w > 0 && k.from + w <= a && b <= k.to - w && k.to - k.from - 2 * w + says.length > b - a
    })) return { pos: a, removed: b - a, inserted: says, caret: a + says.length }
    var tokens = without(read(t, a), a, b)
    // Bold that is put in is bold there too, whatever it comes to stand beside.
    var styled = says.length > 2 && /[*_]/.test(says) && says.indexOf("\n") < 0
    tokens = [].concat.apply([], tokens.map(function(k) {
        if (k.kind !== "at") return [k]
        if (!styled) { k.raw = says; return [k] }
        return read(says).map(function(s) { s.b = s.b || k.b; s.i = s.i || k.i; return s }).concat([k])
    }))
    return edit(t, write(tokens))
}
// Whether the letter `c` at `p` is no more than that: nothing there minds what is beside it.
function plain(t, p, c) {
    var before = t[p - 1], after = t[p]
    return !("*_".indexOf(before || " ") >= 0 && t[p - 2] !== "\\" || "*_".indexOf(after || " ") >= 0) && "*_".indexOf(c) < 0
}

// ── lines ──
function lineStart(t, p) { return p <= 0 ? 0 : t.lastIndexOf("\n", p - 1) + 1 }
function lineEnd(t, p) { var i = t.indexOf("\n", p); return i < 0 ? t.length : i }
// What the line at `p` starts with, that makes it a heading or an item: { from, to, mark, box, indent }, `box`: of what is to be done.
function lineMark(t, p) {
    var s = lineStart(t, p), m = /^([ \t]*)(=+[ \t]+|(?:[-+]|\d{1,3}\.)[ \t]+(?:([☐☑]+)(?:[ \t]+|$))?)/.exec(t.substring(s, lineEnd(t, p)))
    return m ? { from: s + m[1].length, to: s + m[0].length, mark: m[3] ? m[2].replace(/\s*[☐☑]+\s*$/, "") : m[2].trim(), box: m[3] || "", indent: m[1] } : null
}
// Where what is chosen from `a` to `b` begins, when it is taken along: of several lines the first is an item
// too, though its sign cannot be chosen.
function fromMark(t, a, b) {
    var m = lineMark(t, a)
    return m && m.mark[0] !== "=" && a > m.from && a <= m.to && t.substring(a, b).indexOf("\n") > 0 ? lineStart(t, a) : a
}
// What is chosen from the start of an item to that of a later line is all lines: { from, to }, and how long the `sign` is of what comes after.
function asLines(t, a, b) {
    var m = lineMark(t, a), n = lineMark(t, b), to = lineStart(t, b)
    return m && m.mark[0] !== "=" && a > m.from && a <= m.to && to > a && (b === to || n && b === n.to) && !inside(t, a) && !cellAt(t, a, b) ? { from: lineStart(t, a), to: to, sign: n ? n.to - to : 0 } : null
}
// What is taken along of `t`: { from, text }.
function along(t, a, b) {
    var all = asLines(t, a, b) || { from: fromMark(t, a, b), to: b }
    // Raw text that is cut in two is raw text in both.
    function raw(p) { return seen(t).some(function(k) { return k.kind === "code" && /^`(?!`)/.test(k.raw) && k.from < p && p < k.to }) ? "`" : "" }
    var text = t.substring(all.from, all.to), one = raw(a) !== "" && seen(t).some(function(k) { return k.kind === "code" && k.from < a && b < k.to })
    return { from: all.from, text: one ? text : raw(a) + text + raw(b) }
}
// Whether it is lines of a list, to the end of the last.
function areLines(t) { return /^[ \t]*([-+]|\d{1,3}\.) [^]*\n$/.test(t) && !/\n[ \t]*\n/.test(t) }
// Nothing to see yet: no text, or only the start of a heading or a list.
function bare(t) { return t.trim().length < 20 && /^\s*(=+|-|\+|\/|\d{1,3}\.)?\s*$/.test(t) }
// Whether text put behind it would be behind what code makes. (A formula is part of the text.)
function endsInCode(t) { var k = seen(t).slice(-1)[0]; return !!k && (k.kind === "line" || k.kind === "]" || k.kind === "code" && k.raw[0] === "#") }
// Whether the block ends, or begins, with what is on lines of its own: a table, a picture, lines of code.
var ALONE = /^(#(table|figure|image|line|grid|stack|align|block|outline|bibliography|quote\(block)\b|```)/
function endsAlone(t) { var k = drawsLast(t); return !!k && ALONE.test(k) }
function drawsLast(t) {
    var all = seen(t).filter(function(k) { return k.kind !== "at" && !/^<.*>$/.test(k.raw) && !(k.kind === "c" && /^\s+$/.test(k.raw)) }), last = all[all.length - 1]
    if (!last) return ""
    if (last.kind !== "]") return last.raw
    for (var i = all.length - 1, deep = 0; i >= 0; i--) {
        if (all[i].kind === "]") deep++
        else if (all[i].kind === "[" && --deep === 0) return all[i].raw
    }
    return ""
}
function beginsAlone(t) { return ALONE.test(t) }
// The lines of code around `p`, between their fences: { from, to }, or null.
// Where lines of code that are all of `t` end: before the fence.
function fenceEnd(t) { return /^```[^\n]*\n[^]*\n```\s*$/.test(t) ? t.lastIndexOf("\n```") : t.length }
function fencedAt(t, p) {
    var k = seen(t).filter(function(k) { return k.kind === "code" && /^```[^\n]*\n/.test(k.raw) && k.from < p && p < k.to })[0]
    return k ? { from: k.from + k.raw.indexOf("\n") + 1, to: k.from + Math.max(k.raw.indexOf("\n") + 1, k.raw.lastIndexOf("\n")) } : null
}
// Whether it works something out, for longer maybe than one would think.
function computes(t) { return /(^|[^\\])#(?!(link|strong|emph|strike|underline|image|figure|table|grid|quote|line|footnote|text|h|v|align|outline|bibliography)\b)/.test(t) }
// What can be set beside the page: a number, with a unit or without, a text, or true and false.
var SETTING = '(-?\\d+(?:\\.\\d+)?)(pt|mm|cm|in|em|deg|rad|fr|%)?|true|false|"(?:[^"\\\\\\n]|\\\\.)*"'
function setting(text) {
    var m = new RegExp("^(?:" + SETTING + ")$").exec(text.trim())
    return m ? { text: m[0], raw: m[1] || "", unit: m[2] || "" } : null
}
// Such a value, where `name` is given it: from where to where, and the number in it. The last one
// counts, and one of the page before one in a function.
function settingOf(t, name) {
    var found = null, m, all = new RegExp('(^|[^\\w-])(#?)let[ \\t]+([^\\s=(){}\\[\\],;:"]+)[ \\t]*=[ \\t]*(' + SETTING + ')[ \\t]*(?=$|[;\\n}]|//)', "g")
    while ((m = all.exec(t))) {
        if (m[3] !== name || t.substring(t.lastIndexOf("\n", m.index) + 1, m.index).indexOf("//") >= 0) continue
        if (found && found.top && !m[2]) continue
        var end = m.index + m[0].replace(/[ \t]+$/, "").length
        found = { from: end - m[4].length, to: end, text: m[4], raw: m[5] || "", unit: m[6] || "", top: !!m[2] }
    }
    return found
}
// A number so many steps on: each is a hundredth of it, and at least one of its last digit.
function turned(raw, steps) {
    var places = (raw.split(".")[1] || "").length, digits = Number(raw.replace(".", ""))
    var step = Math.max(1, Math.ceil(Math.abs(digits) / 100))
    return ((digits + steps * step) / Math.pow(10, places)).toFixed(places)
}
// Whether there is something in it to read, and not only code, which may draw nothing.
function speaks(t) {
    return seen(t).some(function(k) { return k.kind === "mark" || k.kind === "c" && /\S/.test(k.raw) || k.kind === "code" && /^[$`]/.test(k.raw) })
}
// Whether `p` is in the content of a call, which cannot be parted.
function inside(t, p) {
    var deep = 0
    read(t, p).some(function(k) {
        if (k.kind === "[") deep++
        else if (k.kind === "]") deep--
        return k.kind === "at"
    })
    return deep > 0
}

// Enter: an edit, and where the block is to be parted after it, if it is.
// `$` with the caret at `p`: a formula, one that stands on its own when it is typed again, or over
// the end of it.
function dollar(t, p) {
    var f = formulaAt(t, p, p), over = { pos: p, removed: 0, inserted: "", caret: p }
    if (f && f.to - f.from === 2) return { pos: p, removed: 0, inserted: "  ", caret: p + 1 }
    if (f && /^\s*$/.test(t.substring(p, f.to - 1))) { over.caret = f.to; return over }
    if (f) return { pos: p, removed: 0, inserted: "\\$", caret: p + 2 }
    // `$$x$$`, by habit.
    var before = formulaAt(t, p - 1, p - 1)
    if (before && isDisplay(t.substring(before.from, before.to))) return over
    // The end of what began with a number: a formula after all, and no price. (Not of $20-$30.)
    var m = /^[^]*\\\$(\d(?:[^$\n]*[^$\s\\,;:(=+\/-])?)$/.exec(t.substring(lineStart(t, p), p))
    if (m) return { pos: p - m[1].length - 2, removed: m[1].length + 2, inserted: "$" + m[1].replace(/\\([\\#$*_`<>@~\[\]\/])/g, "$1") + "$" }
    // About $20: no space that keeps two words together.
    if (/(^|[^\\~])~$/.test(t.substring(0, p))) return { pos: p - 1, removed: 1, inserted: "\\~$$", caret: p + 2 }
    return { pos: p, removed: 0, inserted: "$$", caret: p + 1 }
}
function enter(t, p) {
    var c = cellAt(t, p, p)
    if (c) {
        var e = c.code ? { split: p } : inCell(t, c, function(s) { return enter(s, p - c.from) })
        // A caption is done.
        var k = callAt(t, p, p)
        if (!c.code && /^#figure\(/.test(k.raw) && !/^#figure\(\s*(table|grid)\(/.test(k.raw)) return { pos: p, removed: 0, inserted: "", caret: p, split: behindLabel(t, k.to) }
        // It is not parted: a line of its own.
        return e.split === undefined ? e : { pos: p, removed: 0, inserted: " \\\n", caret: p + 3 }
    }
    // A line across the page.
    // Another line of code, as far in as the one before; from an empty last one it goes on below.
    var code = fencedAt(t, p)
    if (code && p >= code.from && p <= code.to) {
        if (p === code.to && t[p - 1] === "\n" && p > code.from) return { pos: p - 1, removed: 1, inserted: "", caret: p - 1, split: t.length - 1 }
        return Emacs.newline(t, p, p, KbText.langOf(/^`+(\w*)/.exec(t.substring(t.lastIndexOf("```", code.from - 1)))[1]))
    }
    var put = "#line(length: 100%)"
    if (/^\s*---+\s*$/.test(t)) return { pos: 0, removed: t.length, inserted: put, caret: put.length, split: put.length }
    var m = lineMark(t, p), item = m && m.mark[0] !== "=", deep = inside(t, p)
    // From an empty paragraph at the end of a quote it goes on below that.
    if (deep && /\n\n$/.test(t.substring(0, p)) && /^\]+;?\s*$/.test(t.substring(p))) return { pos: p - 2, removed: 2, inserted: "", caret: p - 2, split: t.length - 2 }
    put = "\n\n"
    if (item && p >= m.to) {
        // On an empty item it ends the list.
        if (!deep && t.substring(m.to, lineEnd(t, p)).trim() === "") {
            var from = Math.max(0, lineStart(t, p) - 1), end = lineEnd(t, p)
            // In the midst of one it parts it, with a line between that belongs to neither.
            if (t.substring(end).trim() !== "") return { pos: from, removed: end + 1 - from, inserted: "", caret: from, split: from, apart: true }
            return { pos: from, removed: lineEnd(t, p) - from, inserted: "", caret: from, split: from }
        }
        put = "\n" + m.indent + (/^\d/.test(m.mark) ? (parseInt(m.mark) + 1) + "." : m.mark) + " " + (m.box ? "☐ " : "")
        deep = true
    }
    if (!deep && m && p >= m.from && p <= m.to) return { pos: p, removed: 0, inserted: "", caret: p, split: m.from }
    var tokens = read(t, p)
    if (deep) {
        tokens.forEach(function(k) { if (k.kind === "at") { k.raw = put; k.b = k.i = false } })
        return edit(t, write(tokens))
    }
    var n = tokens.findIndex(function(k) { return k.kind === "at" })
    var above = write(tokens.slice(0, n)).text, below = write(tokens.slice(n)).text, e = edit(t, { text: above + below, caret: above.length })
    e.split = above.length
    return e
}
// The line made one of `mark` ("=", "-", ...), or plain when it is one.
function setLine(t, p, mark) {
    var m = lineMark(t, p), s = m ? m.from : lineStart(t, p), n = m ? m.to - m.from : 0
    var put = m && m.mark === mark || mark === "" ? "" : mark + " "
    return { pos: s, removed: n, inserted: put, caret: Math.max(s + put.length, p + put.length - n) }
}
// The box at `p` ticked, or not any more; null if there is none.
function ticked(t, p) {
    var m = lineMark(t, p), i = m && m.box ? t.indexOf(m.box, m.from) : -1
    // Two who tick it at once may leave two: they become one again.
    return i >= 0 && p >= i && p <= i + m.box.length ? { pos: i, removed: m.box.length, inserted: m.box === "☐" ? "☑" : "☐" } : null
}
function indent(t, p, by) {
    var m = lineMark(t, p), s = lineStart(t, p)
    if (!m || m.mark[0] === "=") return null
    if (by > 0) {
        // Typed as 2., it is the first of its own there, and the ones below go on without it.
        if (!/^\d/.test(m.mark) || !/(^|\n)[ \t]*(\d+\.|\+) [^\n]*\n$/.test(t.substring(0, s))) return { pos: s, removed: 0, inserted: "  ", caret: p + 2 }
        var below = /^(\n[ \t]*(\d+\.|\+|-) [^\n]*)*/.exec(t.substring(lineEnd(t, p)))[0], to = lineEnd(t, p) + below.length
        var put = "  " + t.substring(s, to).replace(/(^|\n)([ \t]*)\d+\. /g, "$1$2+ ")
        return { pos: s, removed: to - s, inserted: put, caret: Math.max(m.from, p - m.mark.length + 1) + 2 }
    }
    var n = Math.min(2, m.indent.length)
    if (n === 0) return null
    // There it goes on with the list it comes into, and with its numbers.
    var above = t.substring(0, s).split("\n").slice(0, -1).reverse(), deep = m.indent.length - n
    var on = above.find(function(l) { return /^\s*/.exec(l)[0].length <= deep }), beside = on ? lineMark(on, on.length) : null
    var sign = beside && beside.indent.length === deep && beside.mark[0] !== "=" ? /^\d/.test(beside.mark) ? parseInt(beside.mark) + 1 + "." : beside.mark : m.mark
    return { pos: s, removed: m.from + m.mark.length - s, inserted: m.indent.substring(n) + sign, caret: Math.max(s, p - n + sign.length - m.mark.length) }
}

// All the items from `a` to `b`, with where they are then.
function indentAll(t, a, b, by) {
    var s = t, from = a, tail = t.length - b, last = b > a && lineStart(t, b) === b ? b - 1 : b
    for (var at = lineStart(t, last), stop = lineStart(t, a); at >= stop; at = lineStart(t, at - 1)) {
        var e = indent(s, at === stop ? a : at, by)
        if (e) { s = s.substring(0, e.pos) + e.inserted + s.substring(e.pos + e.removed); if (at === stop) from = e.caret }
        if (at === 0) break
    }
    if (s === t) return null
    var w = edit(t, { text: s, caret: from })
    w.from = from
    w.to = s.length - tail
    return w
}

// ── bold and italic ── "b" or "i" on [a, b), or off when all of it has it.
function letters(t, a, b) {
    return seen(t).filter(function(k) { return k.from < b && k.to > a && (k.kind === "c" || k.kind === "code") && !/^\s*$/.test(k.raw) })
}
// The place past the next letter, or the one before, by the text alone; -1 if there is none.
function beside(t, p, dir) {
    var call = callAt(t, p, p)
    if (call) {
        var all = cells(call.raw), n = all.findIndex(function(c) { return call.from + c.from <= p && p <= call.from + c.to })
        if (n < 0) return dir > 0 ? call.to : call.from
        var c = all[n], q = beside(call.raw.substring(c.from, c.to), p - call.from - c.from, dir)
        if (q >= 0) return call.from + c.from + q
        var next = all[n + dir]
        return next ? call.from + (dir > 0 ? next.from : next.to) : dir > 0 ? call.to : call.from
    }
    var all = drawn(t), found = -1
    for (var i = 0; i < all.length; i++) {
        if (dir > 0 && all[i].to > p) return all[i].to
        if (dir < 0 && all[i].from < p) found = all[i].from
    }
    return found
}
// Every place there is for the caret, by the text alone.
function places(t) {
    var out = []
    drawn(t).forEach(function(k) {
        if (out[out.length - 1] !== k.from && !k.end) out.push(k.from)
        if (out[out.length - 1] !== k.to) out.push(k.to)
    })
    return out.length ? out : [t.length]
}
// All of `t`, if there is no more to see than between `a` and `b`: a note at its end and what makes
// it a heading go along.
function whole(t, a, b) { b = withLabel(t, a, b); return a < b ? { from: a <= edge(t, false) ? 0 : a, to: b >= seenTo(t) ? t.length : b } : { from: a, to: b } }
// The end of what is to be seen in `t`, but for the numbers of the notes it ends with.
function seenTo(t) {
    var all = seen(t), i = all.length, to = t.length
    while (i > 0) {
        var n = i - 1, deep = 0
        while (n >= 0 && all[n].kind === "c" && /^\s$/.test(all[n].raw)) n--
        if (n < 0 || all[n].kind !== "]") break
        do { deep += all[n].kind === "]" ? 1 : all[n].kind === "[" ? -1 : 0 } while (deep > 0 && --n >= 0)
        if (n < 0 || !/^#footnote\[/.test(all[n].raw)) break
        to = all[n].from
        i = n
    }
    return to === t.length ? edge(t, true) : to
}
// The stars and underscores that begin what nothing ends, made letters: #rate * 2. The places, the last first.
function loneMarks(t) {
    return seen(t).filter(function(k) { return k.kind === "c" && (k.raw === "*" || k.raw === "_") && !(isWord(t[k.from - 1]) && isWord(t[k.to])) })
        .map(function(k) { return { pos: k.from, removed: 0, inserted: "\\" } }).reverse()
}
// Whether `t` is a paragraph with some code in it, all of which is there: it can go on in the next.
function isSaid(t) {
    var all = seen(t), first = all[0], deep = 0
    if (!first || !(first.kind === "c" && /[^\s#]/.test(first.raw) || first.kind === "mark") || all.some(function(k) { return k.kind === "line" }) || !all.some(function(k) { return k.raw[0] === "#" })) return false
    all.forEach(function(k) { deep += k.kind === "[" ? 1 : k.kind === "]" ? -1 : 0 })
    return deep === 0 && all.every(function(k) {
        if (k.kind !== "code" || k.raw[0] !== "#") return true
        for (var i = 1, open = 0, str = false; i < k.raw.length; i++) {
            var c = k.raw[i]
            if (c === "\"" && k.raw[i - 1] !== "\\") str = !str
            else if (!str) open += "([{".indexOf(c) >= 0 ? 1 : ")]}".indexOf(c) >= 0 ? -1 : 0
        }
        return k.raw.length > 1 && open === 0 && !str
    })
}
// Where the text begins, or ends, for the caret.
function edge(t, last) {
    var all = drawn(t).filter(function(k) { return !k.end })
    return all.length === 0 ? t.length : last ? all[all.length - 1].to : all[0].from
}
// The letters there are to see, by the text alone, and what is as one: { from, to }, and `end` for
// what parts two lines.
function drawn(t) {
    // Raw text is letters too, and so is a formula, as it is while the caret is in it.
    var all = [].concat.apply([], seen(t).map(function(k) {
        var w = k.kind === "code" ? /^`*/.exec(k.raw)[0].length : 0, letters = []
        if (w === 0 && !(k.kind === "code" && k.raw[0] === "$")) return [k]
        for (var i = k.from + w, n; i < k.to - w; i += n) {
            n = t[i] >= "\uD800" && t[i] <= "\uDBFF" ? 2 : 1
            letters.push({ kind: "c", from: i, to: i + n, own: true })
        }
        return letters
    }))
    var tail = t.length - /\s*$/.exec(t)[0].length
    return all.filter(function(k, i) {
        if (k.kind !== "c" && k.kind !== "code" && k.kind !== "end") return false
        // A space at the start of a line, or after another, is not. At the end one is being written.
        return k.own || t[k.from] !== " " || k.from >= tail || !(i === 0 || /\s/.test(t[k.from - 1]) || all[i - 1].kind === "mark")
    }).map(function(k) {
        var next = all[all.indexOf(k) + 1]
        return { from: k.from, to: k.kind === "end" && next && next.kind === "mark" ? next.to : k.to, end: k.kind === "end" }
    })
}
function has(t, a, b, style) { 
    var c = cellAt(t, a, b)
    if (c) return !c.code && has(t.substring(c.from, c.to), a - c.from, b - c.from, style)
    var all = letters(t, a, b); return all.length > 0 && all.every(function(k) { return k[style] }) }
function mark(t, a, b, style, on) {
    var c = cellAt(t, a, b)
    if (c) return c.code ? null : inCell(t, c, function(s) { return mark(s, a - c.from, b - c.from, style, on) })
    if (on === undefined) on = !has(t, a, b, style)
    var tokens = read(t), n = 0
    tokens.forEach(function(k) { if (k.from < b && k.to > a && (k.kind === "c" || k.kind === "code")) { k[style] = on; n++ } })
    if (n === 0) return null
    var w = write(tokens), e = edit(t, { text: w.text, caret: 0 })
    // What was chosen stays so: as many letters from either end.
    e.from = place(t, a, w.text, 1)
    e.to = place(t, b, w.text, -1)
    return e
}
// The place in `w`, the same letters in other marks, that `p` is in `t`; after a mark it is
// behind (1), or before it (-1).
function place(t, p, w, side) {
    var n = 0, all = seen(t), now = seen(w)
    all.forEach(function(k) { if (side > 0 ? k.to <= p : k.from < p) n++ })
    var k = side > 0 ? now[n] : now[n - 1]
    return !k ? (side > 0 ? w.length : 0) : side > 0 ? k.from : k.to
}
// Raw text, or what it was.
function raw(t, a, b) {
    var k = seen(t).filter(function(k) { return k.kind === "code" && k.raw[0] === "`" && k.from <= a && k.to >= b })[0]
    if (k) return { pos: k.from, removed: k.raw.length, inserted: k.raw.replace(/^`+|`+$/g, ""), from: k.from, to: k.to - 2 }
    var s = t.substring(a, b)
    if (/[`\n]/.test(s) || s === "") return null
    return { pos: a, removed: b - a, inserted: "`" + s + "`", from: a + 1, to: b + 1 }
}

// Behind an equation, or a figure, it is behind its label.
function pastLabel(t, p) {
    return t[p - 1] === "$" || t[p - 1] === ")" && seen(t).some(function(k) { return k.to === p && /^#(figure|align)\(/.test(k.raw) }) ? behindLabel(t, p) : p
}
function behindLabel(t, p) { var m = /^\s*<[\w:.-]+>/.exec(t.substring(p)); return m ? p + m[0].length : p }
// Where `a` to `b` ends with its label, if it is a figure or an equation: that goes along.
function withLabel(t, a, b) {
    return seen(t).some(function(k) { return k.from === a && k.to === b && /^(#(figure|align)\(|\$)/.test(k.raw) }) ? behindLabel(t, b) : b
}
// Whether at `p` there is a reference that is written, @here.
function refAt(t, p) { return seen(t).some(function(k) { return k.raw[0] === "@" && k.from <= p && p <= k.to }) }
// Whether `p` is at the end of a small index, x₂ or R², which a space ends.
function endsIndex(t, p) { return t[p] === "]" && /#(sub|super)\[[^\[\]]+$/.test(t.substring(0, p)) }
// `raw` as a formula, or a formula as what is in it: words stay words, but for the names of signs.
var SIGNS = /^(alpha|beta|gamma|delta|epsilon|zeta|eta|theta|iota|kappa|lambda|mu|nu|xi|pi|rho|sigma|tau|upsilon|phi|chi|psi|omega|sum|product|integral|infinity|sin|cos|tan|sinh|cosh|tanh|exp|log|ln|lg|lim|min|max|sup|inf|det|gcd|dim|mod|dot|dots|times|div|plus|minus|partial|nabla|sqrt|root|frac|binom|vec|mat|cases|hat|tilde|bar|arrow|bold|upright|cal|frak|bb|abs|norm|floor|ceil|approx|prop|eq|lt|gt|in|degree|quad|space|thin|ell|hbar|dif|prime|tr|RR|NN|ZZ|QQ|CC)$/i
function formula(raw) {
    var word = /^[A-Za-z\u00C0-\u024F]{2,}([ -][A-Za-z\u00C0-\u024F]+)*$/.test(raw)
        && !SIGNS.test(raw)
    return word ? '$"' + raw + '"$' : "$" + raw + "$"
}
// Whether a label may stand behind `line`: a heading, an equation, a figure.
function labels(before) {
    var last = seen(before.trim()).filter(function(k) { return k.kind !== "at" }).slice(-1)[0]
    return /(^|\n)\s*=+ [^\n]*$/.test(before) || !!last && (last.kind === "]" || last.kind === "code" && /^[$#]/.test(last.raw))
}
// What is written in Markdown by habit, once `c` at `p` ends it.
function habit(t, p, c) {
    var s = lineStart(t, p), line = t.substring(s, p), m, put
    if (c === " " && line === ">" && s === 0) {
        put = "#quote(block: true)["
        return { pos: 0, removed: t.length, inserted: put + t.substring(1) + "]", caret: put.length }
    }
    if (c === ")" && (m = /\[([^\[\]]+)\]\(((https?:\/\/|mailto:)[^\s()"]+)$/.exec(line))) put = '#link("' + m[2] + '")[' + m[1] + "]"
    if (c === "~" && (m = /~~([^~\s](?:[^~]*[^~\s])?)~$/.exec(line))) put = "#strike[" + m[1] + "]"
    // Raw text on lines of its own.
    if (c === "`" && /^\s*((?:[-+]|\d+\.) +)?``$/.test(line) && lineEnd(t, p) === p) return { pos: p, removed: 0, inserted: "`\n```", caret: p + 1, code: true }
    // Less than, and no label: that has only letters, and is behind what can have one.
    var open = put ? null : /(^|[^\\#])<([^\s<>]*)$/.exec(line), name = open ? open[2] : ""
    if (open && (c === ">" ? !labels(t.substring(0, p - name.length - 1)) : !/[\w:.-]/.test(c) || name === "" && /\d/.test(c))) {
        var sign = /[@#$*_`~\[\]\\]/.test(c) ? "\\" + c : c
        return { pos: p - name.length - 1, removed: name.length + 1, inserted: "\\<" + name + sign, caret: p + 1 + sign.length }
    }
    // Signs that are something else to Typst: about 5, an address of a mail, no comment.
    if (c !== "~" && /(^|[^\\~])~$/.test(line)) return { pos: p - 1, removed: 1, inserted: "\\~" + c, caret: p + 2 }
    // Something to be done.
    if (c === " " && (m = /^\s*(?:(?:[-+]|\d+\.) +([☐☑] +)?)?(\\?\[([ xX]?)\\?\])$/.exec(line)) && !inside(t, p)) {
        // (It has a box already, as the one above it.)
        if (m[1]) return { pos: p - m[2].length, removed: m[2].length, inserted: "", caret: p - m[2].length }
        m.splice(1, 1)
        put = (/^\s*([-+]|\d)/.test(line) ? "" : "- ") + (/x/i.test(m[2]) ? "☑ " : "☐ ")
        return { pos: p - m[1].length, removed: m[1].length, inserted: put, caret: p - m[1].length + put.length }
    }
    // A heading is no item.
    if (c === " " && (m = /^\s*(?:[-+]|\d+\.) +(?:[☐☑] )?(=+)$/.exec(line)) && !inside(t, p)) return { pos: s, removed: p - s, inserted: m[1] + " ", caret: s + m[1].length + 1 }
    // Before a word that was there: *very* a.
    if (c === " " && (m = /(^|[^\w\\])\\([*_])([^\s*_](?:[^*_]*[^\s*_\\])?)\\\2$/.exec(line)) && !inside(t, p) && !/[\[\]$`#]/.test(m[3])) {
        put = m[2] + m[3] + m[2] + " "
        return { pos: p - m[0].length + m[1].length, removed: m[0].length - m[1].length, inserted: put, caret: p - m[0].length + m[1].length + put.length }
    }
    // An item has its sign already.
    if (c === " " && /^\s*([-+]|\d+\.) +([☐☑] +)?([-+]|\d+\.)$/.test(line)) {
        m = /\S+$/.exec(line)[0]
        // Of another kind, it is one of that.
        var is = lineMark(t, p)
        if ((is.mark === "-") !== (m === "-")) return { pos: is.from, removed: p - is.from, inserted: m + " " + (is.box ? is.box + " " : ""), caret: is.from + m.length + 1 + (is.box ? is.box.length + 1 : 0) }
        return { pos: p - m.length, removed: m.length, inserted: "", caret: p - m.length }
    }
    if (c === "@" && isWord(t[p - 1]) || c === "/" && t[p - 1] === "*" && t[p - 2] !== "\\" || (c === "/" || c === "*") && t[p - 1] === "/" && t[p - 2] !== ":" && t[p - 2] !== "\\")
        return { pos: p, removed: 0, inserted: "\\" + c, caret: p + 2 }
    return put ? { pos: p - m[0].length, removed: m[0].length, inserted: put, caret: p - m[0].length + put.length } : null
}

// Whether `p` is in an address, or behind it with nothing between.
function inAddress(t, p) { return /https?:\/\/[^\s"<>\])]*$/.test(t.substring(lineStart(t, p), p)) && !inside(t, p) }
// ── typing ── What the key `c` does at `p`, when it is not just the letter: null then.
function typed(t, p, c) {
    // An address goes on to the next space, whatever is in it.
    if (!/[\s"<>\])]/.test(c) && inAddress(t, p)) return { pos: p, removed: 0, inserted: c, caret: p + 1 }
    var into = cellAt(t, p, p), by = into ? null : habit(t, p, c)
    if (by) return by
    // An empty cell in a head of bold ones.
    var g = into && !into.code && into.from === into.to && isWord(c) ? tableAt(t, p) : null, n = g ? g.cells.findIndex(function(k) { return k.from === into.from }) : -1
    if (n >= 0 && n < g.wide && g.cells.slice(0, g.wide).some(function(k) { return /^\*[^*]+\*$/.test(t.substring(k.from, k.to)) }))
        return { pos: p, removed: 0, inserted: "*" + c + "*", caret: p + 1 + c.length }
    if (into) return into.code ? null : inCell(t, into, function(s) { return typed(s, p - into.from, c) })
    // In a name of code: #speed_of.
    if ((c === "_" || isWord(c)) && /(^|[^\\\w])#[A-Za-z_][\w.-]*$/.test(t.substring(lineStart(t, p), p))) return { pos: p, removed: 0, inserted: c, caret: p + c.length }
    // Nothing starts with a space: 5 * 3.
    if (c === " " && (t[p] === "*" || t[p] === "_") && t[p - 1] === t[p] && t[p - 2] !== "\\")
        return { pos: p - 1, removed: 2, inserted: "\\" + t[p] + " ", caret: p + 2 }
    if (c === "*" || c === "_") return star(t, p, c)
    if (c === "`") return begin(t, p, c)
    return isWord(c) && t[p - 1] === "_" && within(t, p, c) || (plain(t, p, c) ? null : change(t, p, p, c))
}
// The underscore before `p` did not end anything after all: my_var. Nor did the one it was the end of begin it.
function within(t, p, c) {
    var before = read(t, p).filter(function(k) { return k.to <= p - 1 }), n = before.length
    if (t[p - 2] === "\\" || !isWord(t[p - 2]) || n === 0 || !before[n - 1].i) return null
    while (n > 0 && before[n - 1].i) n--
    var from = before[n].from - 1
    return t[from] === "_" ? { pos: from, removed: p - from, inserted: "\\_" + t.substring(from + 1, p - 1) + "\\_" + c, caret: p + 3 } : null
}
// `t` for a page where `taken(name)` labels are given already: what brings one along gets a name of its
// own, and what refers to it in `t` goes with it.
function relabel(t, taken) {
    var given = {}
    t.replace(/[^\s(,\\][ \t\n]*<([A-Za-z][\w:.-]*)>/g, function(all, name) { given[name] = true; return all })
    var to = {}
    Object.keys(given).filter(taken).forEach(function(name) {
        var n = 2, stem = name.replace(/-\d+$/, "")
        while (taken(stem + "-" + n) || given[stem + "-" + n]) n++
        given[to[name] = stem + "-" + n] = true
    })
    // All in one go: what one is called now may be what another was.
    return t.replace(/<([A-Za-z][\w:.-]*)>|@([A-Za-z](?:[\w:-]|\.(?=\w))*)/g, function(all, label, ref) {
        var is = to[label || ref]
        return !is ? all : label ? "<" + is + ">" : "@" + is
    })
}
// A star, or an underscore, is one until another ends what it began: _private, my_var, 2 *3.
function star(t, p, c) {
    var on = read(t, p).filter(function(k) { return k.kind === "at" })[0][c === "*" ? "b" : "i"]
    if (t[p] === c && on) return { pos: p, removed: 0, inserted: "", caret: p + 1 }
    // `**bold**`, by habit: the second star takes the first of the two before along.
    if (c === "*" && !on && t[p - 1] === c && t[p - 2] !== "\\") {
        var o = p - 2
        while (o >= 0 && (t[o] !== c || t[o - 1] === "\\")) o--
        return t.substring(o - 2, o) === "\\*" ? { pos: o - 2, removed: 2, inserted: "", caret: p - 2 } : { pos: p, removed: 0, inserted: "", caret: p }
    }
    var s = lineStart(t, p), at = t.lastIndexOf("\\" + c, p - 1), mid = t.substring(at + 2, p)
    if (!on && at >= s && t[at - 1] !== "\\" && !isWord(t[at - 1]) && /^\S([^]*\S)?$/.test(mid) && !/[\[\]]/.test(mid) && !isWord(t[p])
            && !inside(t.substring(at + 2), p - at - 2) && mid.split("$").length % 2 === 1 && mid.split("`").length % 2 === 1)
        return { pos: at, removed: p - at, inserted: marked(c, mid), caret: at + marked(c, mid).length }
    return change(t, p, p, "\\" + c)
}
// Bold, italic or raw text that is to be written at `p`.
function begin(t, p, c) {
    var over = read(t, p).filter(function(k) { return k.kind === "at" })[0]
    // It ends there.
    if (c !== "`" && (t[p] === c || t[p] === "]") && (c === "*" ? over.b : over.i)) return { pos: p, removed: 0, inserted: "", caret: p + 1 }
    if (c !== "`" && isWord(t[p - 1])) {
        var call = c === "*" ? "#strong[" : "#emph["
        return { pos: p, removed: 0, inserted: call + "]", caret: p + call.length }
    }
    {
        var at = read(t, p).filter(function(k) { return k.kind === "at" })[0], on = c === "*" ? at.b : c === "_" ? at.i : false
        // Over the end that is there already.
        if (t[p] === c && (on || c === "`")) return { pos: p, removed: 0, inserted: "", caret: p + 1 }
        if (c !== "`" && (isWord(t[p - 1]) || isWord(t[p]))) return change(t, p, p, "\\" + c)
        if (t[p] === c || t[p - 1] === c) return change(t, p, p, "\\" + c)
        if (plain(t, p, "`")) return { pos: p, removed: 0, inserted: c + c, caret: p + 1 }
        var e = change(t, p, p, c + c)
        e.caret--
        return e
    }
}
// Whether `t`, from elsewhere, has signs in it that Typst reads as its own: the hub says it in Typst then.
// (Code of its own is not: it begins as only that does.)
function foreign(t) { return !/^\s*#(let|set|show|import|include|context|for|if|while|figure|table|grid|image|align|box|block|link|footnote|outline|bibliography)\b\s*[^\s]/.test(t) && !/^\s*(https?:\/\/|mailto:)\S+\s*$/.test(t) && /[\n\t\\#$*_`<@~\[\]|]|\/\/|^\s*([-=+\/>\u2022\u25cf\u25aa\u2023\u00b7\u25e6]+|\d+[.)])\s/.test(t) }
// `t` as nothing but text.
function literal(t) {
    return t.replace(/\r\n?/g, "\n").split(/(https?:\/\/[^\s\]]+)/).map(function(s, i) {
        return i % 2 ? s : s.replace(/[\\#$*_`<@~\[\]]/g, "\\$&").replace(/\/\//g, "/\\/").replace(/(^|\n)([ \t]*)(?=(=+|[-+\/]|\d+\.)[ \t])/g, "$1$2\\")
    }).join("").replace(/([^\n])\n(?=[^\n])/g, "$1 \\\n")
}
// What is copied to be pasted elsewhere: the words, without the marks. `says(from, to)`: what the
// code there comes to on the page, if that is known.
function bareText(t, says) {
    var out = "", open = [], nth = 0, unseen = ""
    seen(t).forEach(function(k) {
        var r = k.raw, m
        if (k.kind === "line" && /^#(let|set|show|import)\b/.test(r)) { unseen += (unseen && "\n\n") + r; return }
        if (k.kind === "mark" && r.trim() !== "+") nth = 0
        if (k.kind === "c") out += r[0] !== "\\" ? r : r[1] === "\n" || r[1] === undefined ? "\n" : r[1] === " " ? "\n" : r[1]
        else if (k.kind === "end" || k.kind === "line") out += r
        else if (k.kind === "mark") out += r.trim()[0] === "=" ? "" : r.trim() === "+" ? r.replace("+", ++nth + ".") : r
        else if (k.kind === "[") {
            m = /^#link\("([^"]*)"\)/.exec(r)
            open.push(m ? { to: m[1], at: out.length } : { end: /^#footnote/.test(r) ? ")" : r === "[" ? "]" : "" })
            out += /^#footnote/.test(r) ? " (" : r === "[" ? "[" : ""
        } else if (k.kind === "][") out += "\n"
        else if (k.kind === "]") {
            m = open.pop() || { end: "" }
            out += m.to === undefined ? m.end : /^nool:/.test(m.to) || out.substring(m.at) === m.to ? "" : " (" + m.to + ")"
        } else if (k.kind === "code" && !/^(\/\/|<)/.test(r)) {
            var g = tableAt(r, 0), come = says && /^[#@]/.test(r) ? says(k.from, k.from + r.length) : ""
            if (come && !/^#(align\([^,()]*,\s*)?image\(/.test(r) && !(g && typedOut(g))) out += come
            else if ((m = /^(`+)([^]*?)\1$/.exec(r))) out += m[1].length > 2 ? m[2].replace(/^\w*\n?|\n$/g, "") : m[2]
            else if (g) {
                g.cells.forEach(function(c, i) { out += (i === 0 ? "" : i % g.wide ? "\t" : "\n") + bareText(r.substring(c.from, c.to), says && function(from, to) { return says(k.from + c.from + from, k.from + c.from + to) }).replace(/\s+/g, " ") })
                if ((m = /caption:\s*\[([^\]]*)\]/.exec(r.substring(g.cells[g.cells.length - 1].to)))) out += "\n" + bareText(m[1])
            }
            else if (/^#(align\([^,()]*,\s*)?(figure|image)\(/.test(r)) out += (m = /caption:\s*\[([^\]]*)\]/.exec(r)) ? bareText(m[1]) : ""
            else if (/^#line\(/.test(r)) out += "---"
            else out += r
        }
    })
    // What is defined is not on the page: it goes along only alone.
    if (unseen !== "") out = out.trim() === "" ? unseen : out.replace(/^\n+/, "").replace(/\n{3,}/g, "\n\n")
    // As it comes back from a clipboard.
    return out.replace(/[\u00a0\u2000-\u200a\u202f]/g, " ").replace(/[\u2028\u2029\r]/g, "\n").replace(/[\u0000\u200b\u2060\ufeff\ufffc]/g, "").replace(/[ \t]+(?=\n)/g, "")
}
// The cells of a sheet poured into the table around `p`, from there on; it grows for them.
function pour(t, p, text) {
    var rows = text.replace(/\r\n?/g, "\n").replace(/\n+$/, "").split("\n").map(function(l) { return l.split("\t") }), now = t, g = tableAt(t, p)
    var n = g ? g.cells.findIndex(function(c) { return c.from <= p && p <= c.to }) : -1
    if (n < 0) return null
    var col = n % g.wide, row = Math.floor(n / g.wide), wide = col + Math.max.apply(null, rows.map(function(r) { return r.length }))
    function grow(at, what) {
        now = taken(now, reshape(now, at.from, what).steps)
        g = tableAt(now, g.from + 1)
    }
    while (g && g.wide < wide) grow(g.cells[g.wide - 1], "column")
    while (g && g.cells.length / g.wide < row + rows.length) grow(g.cells[g.cells.length - 1], "row")
    if (!g) return null
    var caret = 0, bold = function(c) { return /^\*[^*]*\*$/.test(now.substring(c.from, c.to)) }
    for (var i = rows.length - 1; i >= 0; i--) for (var j = rows[i].length - 1; j >= 0; j--) {
        var c = g.cells[(row + i) * g.wide + col + j], put = literal(rows[i][j].trim())
        // What is all bold stays so, and a new column is headed like the first.
        if (put !== "" && (bold(c) || row + i === 0 && bold(g.cells[0]))) put = "*" + put + "*"
        now = now.substring(0, c.from) + put + now.substring(c.to)
        caret = caret === 0 ? c.from + put.length : caret + put.length - (c.to - c.from)
    }
    var d = KbText.diff(t, now)
    return { pos: d.pos, removed: d.removed, inserted: d.inserted, caret: caret }
}
// Whether `t` begins with what has a line of its own.
function begins(t) { return /^\s*(=+ |[-+] |\d+\. |```|#(table|figure|quote|line|image|let|set|show|import|grid)\b|\$\s)/.test(t) }
// What a block that is only a quote says.
function quoted(t) { var m = /^#quote\(block: true\)\[([^]*)\]$/.exec(t); return m ? m[1] : null }
function isLatex(formula) { return /\\[A-Za-z]|[_^]\{/.test(formula) }

// ── what is referred to ──
// The headings, equations and figures of a page, whose blocks' texts are given, each with the block
// it is in, its label, or where to put one: { kind, title, label, block, at }.
function referable(texts) {
    var out = []
    texts.forEach(function(t, block) {
        var all = seen(t)
        function label(n) {
            while (all[n] && all[n].kind === "c" && /^\s$/.test(all[n].raw)) n++
            return all[n] && /^<.*>$/.test(all[n].raw) ? all[n].raw.slice(1, -1) : ""
        }
        all.forEach(function(k, n) {
            if (k.kind === "mark" && k.raw.trim()[0] === "=") {
                var to = n + 1
                while (to < all.length && all[to].kind !== "end" && !/^</.test(all[to].raw)) to++
                var title = all.slice(n + 1, to).map(function(k) { return k.raw }).join("")
                if (title.trim() !== "") out.push({ kind: "heading", title: title.trim(), label: label(to), block: block, at: k.to + t.substring(k.to, to < all.length ? all[to].from : t.length).replace(/\s+$/, "").length })
            } else if (k.kind === "code" && isDisplay(k.raw))
                out.push({ kind: "equation", title: k.raw.slice(1, -1).replace(/\s+/g, " ").trim(), label: label(n + 1), block: block, at: k.to })
            else if (k.kind === "code" && /^#figure\(/.test(k.raw)) {
                var says = /caption:\s*\[([^\]]*)\]/.exec(k.raw)
                out.push({ kind: "figure", title: says ? says[1] : "", label: label(n + 1), block: block, at: k.to })
            }
        })
    })
    return out
}
// A label for it, that is not among `taken`.
function newLabel(it, taken) {
    var words = it.kind === "equation" ? [] : it.title.toLowerCase().normalize("NFD").replace(/[\u0300-\u036f]/g, "").match(/[a-z0-9]+/g) || []
    var name = words.slice(0, 4).join("-") || { equation: "eq", figure: "fig", heading: "part" }[it.kind], to = words.length ? name : name + "-1"
    for (var n = 2; taken.indexOf(to) >= 0; n++) to = name + "-" + n
    return to
}

// ── pictures ──
// `raw`, code, if it is a picture, or a figure of one: { width, caption }.
// It may be in an `align`, as a new one is.
var PICTURE = /^(#align\([\w.+\s]+(?:,\s*|\)\s*\[\s*#)|#)(image|figure\(\s*image)\(/
function picture(raw) {
    if (!PICTURE.test(raw)) return null
    var w = /image\([^)]*?width:\s*([^,)]+)/.exec(raw)
    return { width: w ? w[1].trim() : "", caption: /caption:/.test(raw) }
}
function setWidth(raw, width) {
    if (picture(raw).width !== "") return raw.replace(/(image\([^)]*?width:\s*)[^,)]+/, "$1" + width)
    return raw.replace(/(image\(\s*"[^"]*")/, "$1, width: " + width)
}
// As a figure, whose caption is to be written. That is in the middle of itself.
var CAPTION = "What it shows"
function captioned(raw) {
    var around = PICTURE.exec(raw)[1], end = around === "#" ? "" : around.slice(-1) === "#" ? "]" : ")"
    var image = raw.slice(around.length).replace(/\s*;?$/, "")
    if (end !== "") image = image.slice(0, image.lastIndexOf(end)).trim()
    if (/^#align\(\s*center\b/.test(around)) { around = "#"; end = "" }
    return around + "figure(\n  " + image + ",\n  caption: [" + CAPTION + "],\n)" + end
}

// Where a text that is pasted parts into blocks: at the empty lines that are in nothing.
function parts(t) {
    var deep = 0, out = []
    read(t).forEach(function(k) {
        if (k.kind === "[") deep++
        else if (k.kind === "]") deep--
        else if (k.kind === "end" && deep === 0 && k.raw.split("\n").length > 2 && k.from > 0 && k.to < t.length) out.push({ from: k.from, to: k.to })
    })
    return out
}
// `change` made to each line from `a` to `b` that is not in something: it is given the line, and answers it anew.
function eachLine(t, a, b, change) {
    var out = "", i = 0
    t.split("\n").forEach(function(line, n) {
        var on = i <= b && i + line.length >= a && line.trim() !== "" && !inside(t, i)
        out += (n > 0 ? "\n" : "") + (on ? change(line) : line)
        i += line.length + 1
    })
    var d = KbText.diff(t, out)
    return { pos: d.pos, removed: d.removed, inserted: d.inserted }
}
function isItem(line, mark) { var m = lineMark(line, line.length); return !!m && (m.mark === mark || mark === "+" && /^\d/.test(m.mark)) }
function asItem(line, mark) {
    var m = lineMark(line, line.length)
    return (m ? m.indent : "") + (mark ? mark + " " : "") + (m ? line.substring(m.to) : line)
}
