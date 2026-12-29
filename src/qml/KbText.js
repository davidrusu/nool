.pragma library

// The block editor's rich-text face. Each block's TextArea holds HTML built
// here from the hub's spans. The HTML is styled so that its PLAIN text
// (TextArea.getText) is the block text exactly, char for char in UTF-16:
// - marks become character styles;
// - "\n" becomes <br> (read back as U+2028);
// - each U+FFFC embed atom becomes a sized <img>, one character;
// - spaces keep their width through `white-space: pre-wrap`.
// So editor positions are document positions, and edits diff against the
// shadow text unchanged.
//
// Inline math the caret is outside of is concealed: transparent ink and a
// letter-spacing that squeezes it to the rendered image's width, with the
// image drawn over it by the view. Code panels with a language get a small
// per-line lexer (keywords, strings, comments, numbers).

// A 1x1 transparent PNG. The view routes it through Pictures.qml
// (the sandbox refuses data: URLs) and passes the result as `blank`.
var BLANK_PNG = "data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAAC0lEQVR4nGNgAAIAAAUAAXpeqz8AAAAASUVORK5CYII="

var OBJ = "\uFFFC"

// The editor's plain text with line separators back to "\n".
function plain(s) {
    return s.replace(/[\u2028\u2029]/g, "\n")
}

function esc(s) {
    return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;").replace(/"/g, "&quot;")
}

var KEYWORDS = {
    python: ["def", "return", "if", "elif", "else", "for", "while", "in", "not", "and", "or",
             "import", "from", "as", "class", "try", "except", "finally", "with", "lambda",
             "pass", "break", "continue", "yield", "raise", "None", "True", "False", "global",
             "nonlocal", "assert", "async", "await", "is", "del"],
    javascript: ["function", "return", "if", "else", "for", "while", "in", "of", "var", "let",
                 "const", "class", "extends", "new", "this", "typeof", "instanceof", "try",
                 "catch", "finally", "throw", "switch", "case", "default", "break", "continue",
                 "yield", "async", "await", "null", "undefined", "true", "false", "import",
                 "from", "export", "delete"],
    rust: ["fn", "return", "if", "else", "for", "while", "loop", "in", "let", "mut", "const",
           "static", "struct", "enum", "impl", "trait", "pub", "use", "mod", "crate", "self",
           "Self", "match", "move", "ref", "break", "continue", "async", "await", "dyn", "where",
           "unsafe", "true", "false", "as", "type"],
    c: ["int", "char", "float", "double", "void", "long", "short", "unsigned", "signed", "return",
        "if", "else", "for", "while", "do", "switch", "case", "default", "break", "continue",
        "struct", "union", "enum", "typedef", "const", "static", "extern", "sizeof", "goto",
        "auto", "bool", "true", "false", "class", "public", "private", "namespace", "template",
        "typename", "virtual", "override", "new", "delete", "nullptr", "include"],
    typescript: ["interface", "type", "enum", "implements", "public", "private", "protected",
                 "readonly", "namespace", "declare", "abstract", "as", "string", "number",
                 "boolean", "any", "void", "unknown", "never"],
    protobuf: ["syntax", "package", "import", "option", "message", "enum", "service", "rpc",
               "returns", "stream", "oneof", "map", "repeated", "optional", "required",
               "reserved", "extend", "bytes", "string", "bool", "double", "float", "int32",
               "int64", "uint32", "uint64", "sint32", "sint64", "fixed32", "fixed64",
               "sfixed32", "sfixed64", "true", "false"],
    nim: ["proc", "func", "method", "iterator", "template", "macro", "type", "object", "ref",
          "ptr", "var", "let", "const", "if", "elif", "else", "case", "of", "for", "while",
          "in", "notin", "and", "or", "not", "is", "return", "result", "discard", "break",
          "continue", "yield", "import", "from", "include", "export", "try", "except",
          "finally", "raise", "async", "await", "nil", "true", "false", "enum", "tuple", "seq",
          "set", "array", "distinct", "block", "when", "echo"],
    solidity: ["pragma", "contract", "interface", "library", "function", "modifier", "event",
               "error", "struct", "enum", "mapping", "address", "bool", "string", "bytes",
               "bytes32", "uint", "uint8", "uint64", "uint128", "uint256", "int", "int256",
               "public", "private", "internal", "external", "view", "pure", "payable",
               "memory", "storage", "calldata", "constant", "immutable", "returns", "return",
               "if", "else", "for", "while", "emit", "require", "revert", "new", "delete",
               "import", "is", "constructor", "indexed", "virtual", "override", "true", "false"],
    json: ["true", "false", "null"],
    yaml: ["true", "false", "null", "yes", "no"],
    typst: ["let", "set", "show", "if", "else", "for", "while", "in", "return", "break", "continue", "context",
            "import", "include", "and", "or", "not", "none", "auto", "true", "false"],
    diff: []
}
KEYWORDS.typescript = KEYWORDS.javascript.concat(KEYWORDS.typescript)
// Other names a block's language goes by.
var LANGS = { js: "javascript", jsx: "javascript", ts: "typescript", tsx: "typescript", cpp: "c", "c++": "c",
              h: "c", py: "python", rs: "rust", proto: "protobuf", proto3: "protobuf", yml: "yaml",
              jsonrpc: "json", sol: "solidity", patch: "diff" }
var HASH_COMMENTS = { python: true, nim: true, yaml: true }
function langOf(lang) {
    var l = (lang || "").toLowerCase()
    return LANGS.hasOwnProperty(l) ? LANGS[l] : l
}
var KW_SETS = {}
function keywordSet(lang) {
    lang = langOf(lang)
    if (!KEYWORDS.hasOwnProperty(lang))
        return null
    if (!KW_SETS[lang]) {
        var s = {}
        KEYWORDS[lang].forEach(function(k) { s[k] = true })
        KW_SETS[lang] = s
    }
    return KW_SETS[lang]
}

function isDigit(c) { return c >= "0" && c <= "9" }
// By char code: this runs per character of every code panel on every render,
// and Qt's JS engine makes a regex test per character expensive.
function isWordCode(u) {
    return (u >= 97 && u <= 122) || (u >= 65 && u <= 90) || (u >= 48 && u <= 57) || u === 95
        || (u >= 0xC0 && u <= 0xFFFF && u !== 0xFFFC)
}
function isWord(c) { return c !== "" && isWordCode(c.charCodeAt(0)) }

// Token classes per character ("" / "kw" / "str" / "cmt" / "num", in a diff "add" / "del"); lines lex
// independently, so a multi-line string degrades to per-line coloring.
function lex(text, lang) {
    var kw = keywordSet(lang)
    var n = text.length
    var out = new Array(n)
    for (var z = 0; z < n; z++) out[z] = ""
    if (!kw)
        return out
    lang = langOf(lang)
    var hash = HASH_COMMENTS[lang] === true, slashes = !hash && lang !== "json"
    var i = 0
    var j, k
    if (lang === "diff") {  // by how the line starts
        while (i < n) {
            j = text.indexOf("\n", i)
            if (j < 0) j = n
            var head = text.substring(i, Math.min(j, i + 3)), first = head.charAt(0)
            var tok = head === "+++" || head === "---" || first === "@" ? "cmt" : first === "+" ? "add" : first === "-" ? "del" : ""
            for (; i < j; i++) out[i] = tok
            i++
        }
        return out
    }
    // Typst is prose with code in it: a word after #, the line one starts, and what is indented.
    var typst = lang === "typst", script = typst && /^\s/.test(text)
    while (i < n) {
        var u = text.charCodeAt(i)
        if (u === 10) { i++; script = /[ \t]/.test(text[i] || ""); continue }
        if (typst) {
            if (u === 35) {
                j = i + 1
                while (j < n && (isWordCode(text.charCodeAt(j)) || (text.charCodeAt(j) === 46 && isWordCode(text.charCodeAt(j + 1))))) j++
                script = script || kw[text.substring(i + 1, j)] === true
                for (; i < j; i++) out[i] = "kw"
                continue
            }
            if (!script && !(u === 47 && text.charCodeAt(i - 1) !== 58)) { i++; continue }
        }
        if (hash ? u === 35 : slashes && u === 47 && i + 1 < n && text.charCodeAt(i + 1) === 47) {  // # or //
            while (i < n && text.charCodeAt(i) !== 10) out[i++] = "cmt"
            continue
        }
        if (u === 34 || u === 39) {  // " or '
            j = i + 1
            while (j < n) {
                var v = text.charCodeAt(j)
                if (v === u || v === 10) break
                if (v === 92) j++  // backslash
                j++
            }
            // A lone ' is an apostrophe or a Rust lifetime, not a string.
            if (u === 39 && (j >= n || text.charCodeAt(j) !== 39
                             || (lang === "rust" && j - i > 2 && text.charCodeAt(i + 1) !== 92))) {
                i++
                continue
            }
            j = Math.min(j + 1, n)
            for (; i < j; i++) out[i] = "str"
            continue
        }
        if (u >= 48 && u <= 57) {
            j = i
            while (j < n && (isWordCode(text.charCodeAt(j)) || text.charCodeAt(j) === 46)) j++
            for (; i < j; i++) out[i] = "num"
            continue
        }
        if (isWordCode(u)) {
            j = i
            while (j < n && isWordCode(text.charCodeAt(j))) j++
            if (kw[text.substring(i, j)] === true)
                for (k = i; k < j; k++) out[k] = "kw"
            i = j
            continue
        }
        i++
    }
    return out
}

function marksOf(span) {
    var m = {}
    for (var i = 0; i < span.marks.length; i++) {
        var k = span.marks[i].kind
        if (k.indexOf("comment:") === 0) m.comment = true
        else m[k] = true
    }
    return m
}

// The CSS for one character's state. Concealed math replaces everything:
// its width is computed against the editor's plain face.
function css(st, ink) {
    if (st.conceal !== undefined)
        return "color:rgba(0,0,0,0);letter-spacing:" + st.conceal.toFixed(2) + "px"
    var out = []
    var m = st.marks
    if (st.tok === "kw") out.push("color:" + ink.kw)
    else if (st.tok === "str") out.push("color:" + ink.str)
    else if (st.tok === "cmt") out.push("color:" + ink.cmt, "font-style:italic")
    else if (st.tok === "num") out.push("color:" + ink.num)
    else if (st.tok === "add") out.push("color:" + ink.green)
    else if (st.tok === "del") out.push("color:" + ink.red)
    if (m.bold) out.push("font-weight:bold")
    if (m.italic) out.push("font-style:italic")
    if (m.strike) out.push("text-decoration:line-through")
    if (m.code) out.push("color:" + ink.codeInk, "font-family:Menlo", "background-color:" + ink.card)
    if (m.math) out.push("color:" + ink.math, "font-style:italic", "font-family:Menlo")
    if (m.comment) out.push("background-color:" + ink.amberBg)
    return out.join(";")
}

// Styled HTML for one block.
//   spans    the hub's spans ({text, marks}), in order
//   opt.lang       code-panel language ("" = none)
//   opt.ink        the theme's inks
//   opt.blank      a loadable transparent image URL for embed atoms
//   opt.atomW      {pos: width} for embed atoms drawn over (page chips)
//   opt.conceal    {spanIndex: targetWidth} for concealed math spans
//   opt.advance    function(text) → natural width in the editor's font
//   opt.dim        leading characters drawn faint (a heading's "# ")
//   opt.hideDim    conceal them instead (the caret is elsewhere)
function html(spans, opt) {
    var text = ""
    var spanOf = []
    for (var s = 0; s < spans.length; s++) {
        // Read once: `spans` may be a sequence wrapper over the backend's
        // QVariantList, where each `spans[s]` converts the element (and its
        // whole text) anew — per character, that was quadratic.
        var st0 = spans[s].text
        for (var c = 0, n0 = st0.length; c < n0; c++) spanOf.push(s)
        text += st0
    }
    var toks = lex(text, opt.lang || "")

    // Per-span styles and conceal spacing, computed once.
    var marks = spans.map(marksOf)
    var squeeze = {}
    for (var key in opt.conceal) {
        var si = Number(key)
        var t = spans[si].text
        var nat = opt.advance(t)
        var per = nat / Math.max(t.length, 1)
        var delta = (opt.conceal[key] - nat) / Math.max(t.length, 1)
        // keep a sliver of advance per character so caret hit-testing stays monotonic
        if (per + delta < 0.5) delta = 0.5 - per
        squeeze[si] = delta
    }

    // A hidden "# " keeps a sliver of advance per character, like concealed math.
    var hideDelta = 0
    if (opt.dim && opt.hideDim) {
        var dimNat = opt.advance(text.substring(0, opt.dim)) / opt.dim
        hideDelta = 0.5 - dimNat
    }
    var dimCss = opt.dim ? (opt.hideDim ? css({ conceal: hideDelta }, opt.ink)
                                        : "color:" + opt.ink.faint + ";font-weight:normal")
                         : ""
    // A style depends only on (span, token): compute each pair's CSS once,
    // and escape whole runs, not characters (Qt's JS engine makes the
    // per-character version cost hundreds of ms on a long code block).
    var cssMemo = {}
    function cssAt(i) {
        if (i < (opt.dim || 0))
            return dimCss
        var sp = spanOf[i]
        var mk = sp + ":" + toks[i]
        var hit = cssMemo[mk]
        if (hit !== undefined)
            return hit
        var st = { marks: marks[sp], tok: toks[i] }
        if (squeeze[sp] !== undefined) st.conceal = squeeze[sp]
        return (cssMemo[mk] = css(st, opt.ink))
    }
    var parts = ["<div style=\"white-space:pre-wrap\">"]
    var from = 0          // start of the pending run
    var runCss = null
    function flush(to) {
        if (to > from) {
            var body = esc(text.substring(from, to))
            parts.push(runCss ? "<span style=\"" + runCss + "\">" + body + "</span>" : body)
        }
        from = to
    }
    for (var i = 0; i < text.length; i++) {
        var u = text.charCodeAt(i)
        if (u === 0xFFFC || u === 10) {
            flush(i)
            runCss = null
            if (u === 10) {
                parts.push("<br>")
            } else {
                var w = opt.atomW && opt.atomW[i] ? opt.atomW[i] : 1
                parts.push("<img src=\"" + esc(opt.blank || "") + "\" width=\"" + Math.round(w) + "\" height=\"1\">")
            }
            from = i + 1
            continue
        }
        var c2 = cssAt(i)
        if (c2 !== runCss) {
            flush(i)
            runCss = c2
        }
    }
    flush(text.length)
    parts.push("</div>")
    return parts.join("")
}

// A code panel as lines, one paragraph each: Qt lays out a paragraph alone,
// so a keystroke or a restyle touches one line, not the whole panel (one
// paragraph of <br>-joined lines cost ~10 ms per keystroke at 750 lines).
// Lines lex independently (see lex), so a line's HTML depends only on its own
// text, the marks over it, the language and the theme, which its key names: `memo` (key → html) carries the unchanged ones
// across renders. Returns {lines: [{text, key, html}], memo}, or null when
// the panel needs whole-block rendering (concealed math, atoms, a dim prefix).
function codeLines(spans, opt, memo) {
    for (var c in opt.conceal) return null
    for (var a in opt.atomW) return null
    if (opt.dim) return null
    memo = memo || {}
    var next = {}
    var lines = []
    var segs = []      // the current line's {text, marks}
    var look = opt.inkKey + "\u0002" + (opt.lang || "")
    var keyParts = [look]
    function close() {
        var text = ""
        for (var i = 0; i < segs.length; i++) text += segs[i].text
        var key = keyParts.join("\u0001")
        var h = memo[key]
        if (h === undefined) {
            h = html(segs, opt)
            h = h.substring(h.indexOf(">") + 1, h.length - 6)  // drop the <div …>…</div>
        }
        next[key] = h
        lines.push({ text: text, key: key, html: h })
        segs = []
        keyParts = [look]
    }
    for (var s = 0; s < spans.length; s++) {
        var st = spans[s].text
        if (st.indexOf("\uFFFC") >= 0) return null
        var marks = spans[s].marks
        var mk = marks.map(function(m) { return m.kind }).join(",")
        var from = 0
        while (true) {
            var nl = st.indexOf("\n", from)
            var piece = st.substring(from, nl < 0 ? st.length : nl)
            if (piece !== "") {
                segs.push({ text: piece, marks: marks })
                keyParts.push(mk + "\u0002" + piece)
            }
            if (nl < 0) break
            close()
            from = nl + 1
        }
    }
    close()
    return { lines: lines, memo: next }
}
// One code line as a paragraph; an empty one in Qt's own empty-paragraph form
// (a bare <p></p> is dropped on import, losing the blank line).
function codePara(h) {
    return h === "" ? "<p style=\"-qt-paragraph-type:empty;margin:0\"><br /></p>"
                    : "<p style=\"white-space:pre-wrap;margin:0\">" + h + "</p>"
}
function codeDoc(lines, from, to) {
    var out = []
    for (var i = from || 0, n = to === undefined ? lines.length : to; i < n; i++)
        out.push(codePara(lines[i].html))
    return out.join("")
}

// What decides the HTML besides the text: equal signatures render alike, so a
// keystroke in a plain block (whose signature does not move) never rewrites
// the editor, and its undo history and IME state survive.
function signature(spans, opt) {
    var parts = []
    var pos = 0
    for (var s = 0; s < spans.length; s++) {
        var len = spans[s].text.length
        var kinds = spans[s].marks.map(function(m) { return m.kind }).join(",")
        if (kinds !== "" || opt.conceal[s] !== undefined)
            parts.push(pos + ":" + len + ":" + kinds + ":" + (opt.conceal[s] || ""))
        pos += len
    }
    for (var p in opt.atomW) parts.push("@" + p + ":" + Math.round(opt.atomW[p]))
    var text = spans.map(function(x) { return x.text }).join("")
    if (keywordSet(opt.lang || ""))
        parts.push("lang:" + opt.lang + ":" + text)  // tokens follow the text itself
    // (Line breaks and atoms need no entry: the editor keeps its own in place
    // as the user types, and a text mismatch re-renders regardless.)
    if (opt.dim) parts.push("dim:" + opt.dim + (opt.hideDim ? "h" : ""))
    parts.push("ink:" + opt.inkKey)
    return parts.join("|")
}

// The one contiguous change from `a` to `b`, in UTF-16 units, never cutting
// a surrogate pair (a lone half can't cross the bridge as UTF-8, and the hub
// counts whole characters): {pos, removed, inserted}.
// Where they repeat themselves it could be in more than one place: it ends at `caret` then, a place in `b`.
function diff(a, b, caret) {
    var max = Math.min(a.length, b.length)
    var p = 0, rest = caret === undefined || caret < 0 ? 0 : b.length - caret
    if (rest > 0 && rest <= max && a.endsWith(b.substring(caret))) max -= rest
    else rest = 0
    while (p < max && a.charCodeAt(p) === b.charCodeAt(p)) p++
    if (p > 0 && isHigh(a.charCodeAt(p - 1))) p--
    max += rest
    var q = 0
    while (q < max - p && a.charCodeAt(a.length - 1 - q) === b.charCodeAt(b.length - 1 - q)) q++
    if (q > 0 && isLow(a.charCodeAt(a.length - q))) q--
    return { pos: p, removed: a.length - p - q, inserted: b.substring(p, b.length - q) }
}

// The same in as many pieces as there are, in order: what is alike between them stays (all one
// piece where that would take long to work out). Letters before \0s, which part blocks.
function pieces(a, b) {
    var d = diff(a, b), n = d.removed, m = d.inserted.length
    if (n === 0 || m === 0 || n * m > 1e6) return n + m > 0 ? [d] : []
    var x = a.substr(d.pos, n), y = d.inserted, w = m + 1, len = new Array((n + 1) * w).fill(0), i, j
    for (i = n - 1; i >= 0; i--)
        for (j = m - 1; j >= 0; j--)
            len[i * w + j] = x[i] === y[j] ? (x[i] === "\0" ? 1 : 1000) + len[(i + 1) * w + j + 1] : Math.max(len[(i + 1) * w + j], len[i * w + j + 1])
    var out = [], at = null
    for (i = 0, j = 0; i < n || j < m;) {
        if (i < n && j < m && x[i] === y[j]) { i++; j++; at = null; continue }
        if (!at) out.push(at = { pos: d.pos + i, removed: 0, inserted: "" })
        if (j >= m || i < n && len[(i + 1) * w + j] >= len[i * w + j + 1]) { at.removed++; i++ } else at.inserted += y[j++]
    }
    return out
}

// Where position `x` of `a` is in `b`, by diff(a, b): text put in before it pushes it along,
// and one inside what was replaced goes to its end.
function shift(d, x) {
    if (Array.isArray(d)) return d.reduce(function(y, e) { return y + shift(e, x) - x }, x)
    if (x <= d.pos) return x
    if (x >= d.pos + d.removed) return x + d.inserted.length - d.removed
    return d.pos + d.inserted.length
}
// Where `x` of `a` is in `b`: between the same letters, whatever changed around it.
function moved(a, b, x) {
    if (b.startsWith(a.substring(0, x))) return x
    return b.endsWith(a.substring(x)) ? b.length - a.length + x : shift(pieces(a, b), x)
}
function isHigh(c) { return c >= 0xD800 && c <= 0xDBFF }
function isLow(c) { return c >= 0xDC00 && c <= 0xDFFF }
