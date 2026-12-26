// A compact, dependency-free LaTeX-subset renderer for QML Canvas: enough
// for note math — greek + common symbols, ^ _ scripts, \frac, \sqrt, big
// operators with limits, \text, the math alphabets, accents, stretchy
// brackets, matrices, cases and aligned equations. Unknown commands render as literal upright
// text, so nothing ever disappears. Pipeline: parse → boxes (w, asc, desc,
// draw) → paint at a baseline.
.pragma library

var SYMBOLS = {
    alpha: "α", beta: "β", gamma: "γ", delta: "δ", epsilon: "ε",
    varepsilon: "ε", zeta: "ζ", eta: "η", theta: "θ", vartheta: "ϑ",
    iota: "ι", kappa: "κ", lambda: "λ", mu: "μ", nu: "ν", xi: "ξ",
    pi: "π", varpi: "ϖ", rho: "ρ", sigma: "σ", varsigma: "ς", tau: "τ",
    upsilon: "υ", phi: "φ", varphi: "φ", chi: "χ", psi: "ψ", omega: "ω",
    Gamma: "Γ", Delta: "Δ", Theta: "Θ", Lambda: "Λ", Xi: "Ξ", Pi: "Π",
    Sigma: "Σ", Upsilon: "Υ", Phi: "Φ", Psi: "Ψ", Omega: "Ω",
    infty: "∞", partial: "∂", nabla: "∇", forall: "∀", exists: "∃",
    neg: "¬", lnot: "¬", emptyset: "∅", varnothing: "∅", hbar: "ℏ",
    ell: "ℓ", Re: "ℜ", Im: "ℑ", aleph: "ℵ", wp: "℘", angle: "∠",
    dots: "…", ldots: "…", cdots: "⋯", vdots: "⋮", ddots: "⋱",
    prime: "′", dagger: "†", langle: "⟨", rangle: "⟩",
    lfloor: "⌊", rfloor: "⌋", lceil: "⌈", rceil: "⌉",
    sin: "sin", cos: "cos", tan: "tan", log: "log", ln: "ln", exp: "exp",
    min: "min", max: "max", lim: "lim", sup: "sup", inf: "inf",
    det: "det", gcd: "gcd", mod: "mod", bmod: "mod", arg: "arg", Pr: "Pr",
    vert: "|", lvert: "|", rvert: "|", Vert: "‖", lVert: "‖", rVert: "‖",
    lbrace: "{", rbrace: "}", lbrack: "[", rbrack: "]", backslash: "\\",
    top: "⊤", bot: "⊥", checkmark: "✓", square: "□", colon: ":",
    quad: "\u2003", qquad: "\u2003\u2003", space: " ", newline: " ",
}

var OPS = {
    pm: "±", mp: "∓", times: "×", div: "÷", cdot: "·", ast: "∗",
    le: "≤", leq: "≤", ge: "≥", geq: "≥", ne: "≠", neq: "≠",
    equiv: "≡", approx: "≈", sim: "∼", simeq: "≃", cong: "≅",
    propto: "∝", ll: "≪", gg: "≫",
    "in": "∈", notin: "∉", ni: "∋", subset: "⊂", supset: "⊃",
    subseteq: "⊆", supseteq: "⊇", cup: "∪", cap: "∩", setminus: "∖",
    wedge: "∧", vee: "∨", land: "∧", lor: "∨", oplus: "⊕",
    otimes: "⊗", circ: "∘", bullet: "•", vdash: "⊢", models: "⊨",
    mapsto: "↦", to: "→", gets: "←", rightarrow: "→", leftarrow: "←",
    Rightarrow: "⇒", Leftarrow: "⇐", leftrightarrow: "↔",
    Leftrightarrow: "⇔", implies: "⟹", iff: "⟺",
    perp: "⊥", parallel: "∥", mid: "∣", star: "⋆",
    lt: "<", gt: ">", coloneqq: "≔", triangleq: "≜", doteq: "≐",
    impliedby: "⟸", rarr: "→", longrightarrow: "⟶", longleftarrow: "⟵",
    Longrightarrow: "⟹", Longleftarrow: "⟸", Longleftrightarrow: "⟺",
    hookrightarrow: "↪", uparrow: "↑", downarrow: "↓", leadsto: "⇝",
    nsubseteq: "⊈", subsetneq: "⊊", nmid: "∤", succ: "≻", prec: "≺",
    preceq: "⪯", succeq: "⪰", odot: "⊙", ominus: "⊖", lesssim: "≲", gtrsim: "≳",
}

var BIGOPS = {
    sum: "∑", prod: "∏", coprod: "∐", int: "∫", oint: "∮", iint: "∬",
    bigcup: "⋃", bigcap: "⋂", bigoplus: "⨁", bigotimes: "⨂",
}

// The math alphabets, as Unicode has them: [capital A, small a, zero]; the
// letters it had already, elsewhere, are the exceptions.
var ALPHABETS = {
    bf: [0x1D400, 0x1D41A, 0x1D7CE], sf: [0x1D5A0, 0x1D5BA, 0x1D7E2],
    tt: [0x1D670, 0x1D68A, 0x1D7F6], bb: [0x1D538, 0x1D552, 0x1D7D8],
    cal: [0x1D49C, 0x1D4B6, 0], frak: [0x1D504, 0x1D51E, 0]
}
var EXCEPTIONS = {
    bb: { C: "ℂ", H: "ℍ", N: "ℕ", P: "ℙ", Q: "ℚ", R: "ℝ", Z: "ℤ" },
    cal: { B: "ℬ", E: "ℰ", F: "ℱ", H: "ℋ", I: "ℐ", L: "ℒ", M: "ℳ", R: "ℛ", e: "ℯ", g: "ℊ", o: "ℴ" },
    frak: { C: "ℭ", H: "ℌ", I: "ℑ", R: "ℜ", Z: "ℨ" }
}
var FONTS = {
    mathbf: "bf", textbf: "bf", boldsymbol: "bf", bm: "bf", mathsf: "sf", textsf: "sf",
    mathtt: "tt", texttt: "tt", mathbb: "bb", mathcal: "cal", mathscr: "cal", mathfrak: "frak",
    mathit: "it", textit: "it", mathnormal: "it"
}
// Drawn over (or under) what they cover: a stretched line, or one centred mark.
var ACCENTS = {
    overline: "line", bar: "line", underline: "under", hat: "ˆ", widehat: "ˆ",
    tilde: "˜", widetilde: "˜", vec: "→", dot: "˙", ddot: "¨", check: "ˇ"
}
var FENCED = { pmatrix: ["(", ")"], bmatrix: ["[", "]"], Bmatrix: ["{", "}"],
               vmatrix: ["|", "|"], Vmatrix: ["‖", "‖"], cases: ["{", ""] }
var SIZES = /^(big|Big|bigg|Bigg)[lrm]?$/
var IGNORED = { displaystyle: 1, textstyle: 1, scriptstyle: 1, nonumber: 1, limits: 1, nolimits: 1, hline: 1 }

function letter(c, font) {
    var ex = EXCEPTIONS[font]
    if (ex && ex[c]) return ex[c]
    var base = ALPHABETS[font]
    var at = c >= "A" && c <= "Z" ? base[0] + c.charCodeAt(0) - 65
           : c >= "a" && c <= "z" ? base[1] + c.charCodeAt(0) - 97
           : c >= "0" && c <= "9" && base[2] ? base[2] + c.charCodeAt(0) - 48 : 0
    if (!at) return c
    at -= 0x10000
    return String.fromCharCode(0xD800 + (at >> 10), 0xDC00 + (at & 0x3FF))
}

// Sets every letter under `n` in `font`.
function inFont(n, font) {
    if (!n) return n
    if (n.k === "sym" || n.k === "text") {
        if (font === "it") { if (n.t.length === 1) n.it = /[A-Za-z]/.test(n.t) }
        else if (n.k === "text" || /^[A-Za-z0-9]$/.test(n.t)) {
            n.t = n.t.split("").map(function(c) { return letter(c, font) }).join("")
            n.it = false
        }
        return n
    }
    for (var key in n) {
        var v = n[key]
        if (Array.isArray(v)) v.forEach(function(x) { Array.isArray(x) ? x.forEach(function(y) { inFont(y, font) }) : inFont(x, font) })
        else if (v && typeof v === "object") inFont(v, font)
    }
    return n
}

// ── parser ──────────────────────────────────────────────────────────────

function parse(src) {
    var st = { s: src, i: 0 }
    return parseRow(st, null)
}

function peek(st) { return st.i < st.s.length ? st.s[st.i] : "" }
function skipSpace(st) { while (st.i < st.s.length && /\s/.test(st.s[st.i])) st.i++ }

function parseArg(st) {
    skipSpace(st)
    if (peek(st) === "{") {
        st.i++
        var row = parseRow(st, "}")
        if (peek(st) === "}") st.i++
        return row
    }
    return parseAtom(st)
}

// A {group} as written: braces balanced, escapes undone.
function parseText(st) {
    skipSpace(st)
    if (peek(st) !== "{") return ""
    var t = "", depth = 0
    while (st.i < st.s.length) {
        var c = st.s[st.i++]
        if (c === "{") { if (depth++ > 0) t += c }
        else if (c === "}") { if (--depth === 0) break; t += c }
        else if (c === "\\" && st.i < st.s.length && !/[a-zA-Z]/.test(st.s[st.i])) t += st.s[st.i++]
        else if (c !== "$") t += c
    }
    return t
}

// One bracket after \left, \right or \big: "" for the invisible ".".
function parseDelim(st) {
    skipSpace(st)
    if (st.i >= st.s.length) return ""
    var d = st.s[st.i++]
    if (d === "\\") {
        var n = parseCommand(st)
        return n && n.t ? (n.t === "|" && st.s[st.i - 1] === "|" ? "‖" : n.t) : ""
    }
    return d === "." ? "" : d
}

// Rows of cells up to \end{name}.
function parseGrid(st, name) {
    var rows = [[]]
    while (st.i < st.s.length) {
        rows[rows.length - 1].push(parseRow(st, "cell"))
        if (peek(st) === "&") { st.i++; continue }
        if (st.s.substr(st.i, 2) === "\\\\") {
            st.i += 2
            if (/^\s*\[[\d.]+[a-z]+\]/.test(st.s.substr(st.i, 16))) st.i = st.s.indexOf("]", st.i) + 1  // \\[2pt]
            rows.push([])
            continue
        }
        if (st.s.substr(st.i, 4) === "\\end") { st.i += 4; parseText(st) }
        break
    }
    var last = rows[rows.length - 1]
    if (rows.length > 1 && last.length === 1 && last[0].kids.length === 0) rows.pop()
    return { k: "grid", rows: rows, env: name }
}

function parseCommand(st) {
    var name = ""
    while (st.i < st.s.length && /[a-zA-Z]/.test(st.s[st.i]))
        name += st.s[st.i++]
    if (name === "") {
        var c = st.i < st.s.length ? st.s[st.i++] : ""
        if (c === "!") return { k: "row", kids: [] }
        if (c === "|") return { k: "sym", t: "‖", it: false, op: false }
        if (c === "," || c === ";" || c === ":" || c === "\\")
            return { k: "sym", t: " ", it: false, op: false }
        return { k: "sym", t: c, it: false, op: false }
    }
    if (name === "frac" || name === "dfrac" || name === "tfrac") return { k: "frac", num: parseArg(st), den: parseArg(st) }
    if (name === "sqrt") return { k: "sqrt", rad: parseArg(st) }
    if (name === "binom") return { k: "fence", l: "(", r: ")", body: { k: "frac", bare: true, num: parseArg(st), den: parseArg(st) } }
    if (name === "text" || name === "mathrm" || name === "operatorname" || name === "textrm" || name === "mbox") {
        skipSpace(st)
        if (st.s[st.i] === "*") st.i++  // \operatorname*
        skipSpace(st)
        return peek(st) === "{" ? { k: "text", t: parseText(st) } : parseArg(st)
    }
    if (name.indexOf("text") === 0 && FONTS[name]) return inFont({ k: "text", t: parseText(st) }, FONTS[name])
    if (FONTS[name]) return inFont(parseArg(st), FONTS[name])
    if (ACCENTS[name]) return { k: "accent", mark: ACCENTS[name], base: parseArg(st) }
    if (name === "boxed") return { k: "boxed", base: parseArg(st) }
    if (name === "stackrel" || name === "overset") { var over = parseArg(st); return { k: "stack", over: over, base: parseArg(st) } }
    if (name === "underset") { var under = parseArg(st); return { k: "stack", under: under, base: parseArg(st) } }
    if (name === "xrightarrow") return { k: "stack", over: parseArg(st), base: { k: "sym", t: "⟶", it: false, op: true } }
    if (name === "tag") { parseText(st); return { k: "row", kids: [] } }
    if (name === "not") { var no = parseAtom(st); if (no && no.t) no.t += "\u0338"; return no }
    if (name === "left") {
        var l = parseDelim(st)
        var body = parseRow(st, "right")
        if (st.s.substr(st.i, 6) !== "\\right") return { k: "fence", l: l, r: "", body: body }
        st.i += 6
        return { k: "fence", l: l, r: parseDelim(st), body: body }
    }
    if (name === "right" || SIZES.test(name)) return { k: "sym", t: parseDelim(st), it: false, op: false }
    if (name === "begin") {
        var env = parseText(st).replace("*", "")
        if (env === "array" || env === "tabular") parseText(st)  // the column spec
        var grid = parseGrid(st, env)
        var f = FENCED[env]
        return f ? { k: "fence", l: f[0], r: f[1], body: grid } : grid
    }
    if (IGNORED[name]) return { k: "row", kids: [] }
    if (BIGOPS[name]) return { k: "bigop", t: BIGOPS[name], lo: null, hi: null }
    if (OPS[name]) return { k: "sym", t: OPS[name], it: false, op: true }
    if (SYMBOLS[name]) return { k: "sym", t: SYMBOLS[name], it: false, op: false }
    return { k: "text", t: "\\" + name }
}

function parseAtom(st) {
    skipSpace(st)
    if (st.i >= st.s.length) return null
    var c = st.s[st.i]
    if (c === "\\") { st.i++; return parseCommand(st) }
    if (c === "{") {
        st.i++
        var row = parseRow(st, "}")
        if (peek(st) === "}") st.i++
        return row
    }
    st.i++
    if (/[a-zA-Z]/.test(c)) return { k: "sym", t: c, it: true, op: false }
    if ("+-=<>*/".indexOf(c) !== -1)
        return { k: "sym", t: c === "-" ? "−" : c, it: false, op: true }
    return { k: "sym", t: c, it: false, op: false }
}

function parseRow(st, term) {
    var row = { k: "row", kids: [] }
    while (st.i < st.s.length) {
        skipSpace(st)
        if (st.i >= st.s.length || (term && peek(st) === term)) break
        var c = peek(st)
        if (term === "right" && st.s.substr(st.i, 6) === "\\right" && !/[a-zA-Z]/.test(st.s[st.i + 6] || "")) break
        if (term === "cell" && (c === "&" || st.s.substr(st.i, 2) === "\\\\" || st.s.substr(st.i, 4) === "\\end")) break
        // {a \over b}, {n \choose k}: the rest of the group is the lower half.
        var infix = c === "\\" ? /^\\(over|choose)(?![a-zA-Z])/.exec(st.s.substr(st.i, 8)) : null
        if (infix) {
            st.i += infix[0].length
            var half = { k: "frac", bare: infix[1] === "choose", num: row, den: parseRow(st, term) }
            return { k: "row", kids: [infix[1] === "choose" ? { k: "fence", l: "(", r: ")", body: half } : half] }
        }
        if (c === "^" || c === "_") {
            st.i++
            var script = parseArg(st)
            var base = row.kids.length ? row.kids.pop() : { k: "row", kids: [] }
            var sc
            if (base.k === "script" || base.k === "bigop") {
                sc = base
            } else {
                sc = { k: "script", base: base, sub: null, sup: null }
            }
            if (sc.k === "bigop") {
                if (c === "_") sc.lo = script; else sc.hi = script
            } else {
                if (c === "_") sc.sub = script; else sc.sup = script
            }
            row.kids.push(sc)
            continue
        }
        var atom = parseAtom(st)
        if (!atom) break
        row.kids.push(atom)
    }
    return row
}

// ── layout ──────────────────────────────────────────────────────────────

var FONT = "'STIX Two Math', 'Times New Roman', serif"

function setFont(ctx, size, italic) {
    ctx.font = (italic ? "italic " : "") + Math.max(1, Math.round(size)) + "px " + FONT
}

function textBox(ctx, t, size, italic) {
    setFont(ctx, size, italic)
    // An italic f leans well past its own width, into what follows.
    var w = ctx.measureText(t).width + (italic && t === "f" ? size * 0.12 : 0)
    return {
        w: w, asc: size * 0.78, desc: size * 0.24,
        draw: function(c, x, y) {
            setFont(c, size, italic)
            c.fillText(t, x, y)
        }
    }
}

function emptyBox() { return { w: 0, asc: 0, desc: 0, draw: function() {} } }

function layoutRow(ctx, kids, size, display) {
    var boxes = [], gaps = []
    for (var i = 0; i < kids.length; i++) {
        var k = kids[i]
        if (!k) continue
        var b = layoutNode(ctx, k, size, display)
        var g = (k.k === "sym" && k.op) ? size * 0.22 : 0
        var prevG = i > 0 && kids[i-1] && kids[i-1].k === "sym" && kids[i-1].op
                    ? size * 0.22 : 0
        gaps.push(boxes.length === 0 ? 0 : Math.max(g, prevG, size * 0.03))
        boxes.push(b)
    }
    var out = { w: 0, asc: 0, desc: 0 }
    for (i = 0; i < boxes.length; i++) {
        out.w += gaps[i] + boxes[i].w
        out.asc = Math.max(out.asc, boxes[i].asc)
        out.desc = Math.max(out.desc, boxes[i].desc)
    }
    out.draw = function(c, x, y) {
        var cx = x
        for (var j = 0; j < boxes.length; j++) {
            cx += gaps[j]
            boxes[j].draw(c, cx, y)
            cx += boxes[j].w
        }
    }
    return out
}

function layoutNode(ctx, n, size, display) {
    if (!n) return emptyBox()
    switch (n.k) {
    case "row": return layoutRow(ctx, n.kids, size, display)
    case "sym": return textBox(ctx, n.t, size, n.it && n.t.length === 1)
    case "text": return textBox(ctx, n.t, size, false)
    case "frac": {
        var inner = display ? size : size * 0.85
        var num = layoutNode(ctx, n.num, inner, false)
        var den = layoutNode(ctx, n.den, inner, false)
        var pad = size * 0.12
        var rule = Math.max(1, size * 0.055)
        var axis = size * 0.30
        var w = Math.max(num.w, den.w) + pad * 2
        return {
            w: w,
            asc: axis + rule + pad + num.asc + num.desc,
            desc: -axis + pad + den.asc + den.desc,
            draw: function(c, x, y) {
                var ry = y - axis
                if (!n.bare) c.fillRect(x, ry - rule / 2, w, rule)
                num.draw(c, x + (w - num.w) / 2, ry - rule / 2 - pad - num.desc)
                den.draw(c, x + (w - den.w) / 2, ry + rule / 2 + pad + den.asc)
            }
        }
    }
    case "sqrt": {
        var rad = layoutNode(ctx, n.rad, size, display)
        var h = rad.asc + rad.desc
        var hookW = size * 0.55
        var sp = size * 0.10
        var line = Math.max(1, size * 0.055)
        var b = {
            w: hookW + rad.w + sp * 2,
            asc: rad.asc + sp + line * 2,
            desc: rad.desc,
        }
        b.draw = function(c, x, y) {
            var top = y - rad.asc - sp - line
            var bot = y + rad.desc
            c.save()
            c.lineWidth = line
            c.lineJoin = "round"
            c.lineCap = "round"
            c.strokeStyle = c.fillStyle
            c.beginPath()
            c.moveTo(x, bot - h * 0.42)
            c.lineTo(x + hookW * 0.35, bot - h * 0.5)
            c.lineTo(x + hookW * 0.62, bot)
            c.lineTo(x + hookW, top)
            c.lineTo(x + hookW + rad.w + sp * 2, top)
            c.stroke()
            c.restore()
            rad.draw(c, x + hookW + sp, y)
        }
        return b
    }
    case "accent": {
        var ab = layoutNode(ctx, n.base, size, display)
        var bar = Math.max(1, size * 0.05)
        if (n.mark === "under")
            return { w: ab.w, asc: ab.asc, desc: ab.desc + bar * 2,
                     draw: function(c, x, y) { ab.draw(c, x, y); c.fillRect(x, y + ab.desc, ab.w, bar) } }
        if (n.mark === "line")
            return { w: ab.w, asc: ab.asc + bar * 2, desc: ab.desc,
                     draw: function(c, x, y) { ab.draw(c, x, y); c.fillRect(x, y - ab.asc - bar, ab.w, bar) } }
        var mk = textBox(ctx, n.mark, size, false)
        var only = n.base && n.base.k === "row" && n.base.kids.length === 1 ? n.base.kids[0] : n.base
        var high = only && /^[A-Zbdfhklt]$/.test(only.t || "") ? size * 0.17 : 0  // over a capital
        var lift = (n.mark === "→" ? size * 0.5 : size * 0.12) + high
        return { w: ab.w, asc: ab.asc + size * 0.18 + high, desc: ab.desc,
                 draw: function(c, x, y) { ab.draw(c, x, y); mk.draw(c, x + (ab.w - mk.w) / 2, y - Math.max(0, ab.asc - size * 0.78) - lift) } }
    }
    case "boxed": {
        var bb = layoutNode(ctx, n.base, size, display)
        var bp = size * 0.3, bl = Math.max(1, size * 0.05)
        return { w: bb.w + bp * 2, asc: bb.asc + bp, desc: bb.desc + bp,
                 draw: function(c, x, y) {
                     c.save(); c.lineWidth = bl; c.strokeStyle = c.fillStyle
                     c.strokeRect(x + bl / 2, y - bb.asc - bp + bl / 2, bb.w + bp * 2 - bl, bb.asc + bb.desc + bp * 2 - bl)
                     c.restore(); bb.draw(c, x + bp, y) } }
    }
    case "stack": {
        var sb = layoutNode(ctx, n.base, size, display)
        var up = layoutNode(ctx, n.over, size * 0.68, false)
        var dn = layoutNode(ctx, n.under, size * 0.68, false)
        var sw = Math.max(sb.w, up.w, dn.w)
        return { w: sw, asc: sb.asc + up.asc + up.desc, desc: sb.desc + dn.asc + dn.desc,
                 draw: function(c, x, y) {
                     sb.draw(c, x + (sw - sb.w) / 2, y)
                     up.draw(c, x + (sw - up.w) / 2, y - sb.asc - up.desc)
                     dn.draw(c, x + (sw - dn.w) / 2, y + sb.desc + dn.asc) } }
    }
    case "fence": {
        var fb = layoutNode(ctx, n.body, size, display)
        var fl = n.l ? textBox(ctx, n.l, size, false) : emptyBox()
        var fr = n.r ? textBox(ctx, n.r, size, false) : emptyBox()
        // Stretched to the body, about its middle.
        var tall = Math.max(1, (fb.asc + fb.desc) / (size * 1.02))
        var side = function(c, b, x, y) {
            if (b.w === 0) return
            c.save()
            c.translate(x, y + (fb.desc - fb.asc) / 2)
            c.scale(1, tall)
            b.draw(c, 0, size * 0.27)
            c.restore()
        }
        var air = size * 0.06
        return { w: fl.w + fb.w + fr.w + air * 2, asc: Math.max(fb.asc, size * 0.78), desc: Math.max(fb.desc, size * 0.24),
                 draw: function(c, x, y) {
                     side(c, fl, x, y); fb.draw(c, x + fl.w + air, y); side(c, fr, x + fl.w + fb.w + air * 2, y) } }
    }
    case "grid": {
        var aligned = n.env.indexOf("align") === 0 || n.env === "split"
        var cells = n.rows.map(function(row) { return row.map(function(x) { return layoutNode(ctx, x, size, aligned && display) }) })
        var widths = [], lines = [], total = 0, leading = size * 0.35
        cells.forEach(function(row) {
            var asc = size * 0.78, desc = size * 0.24
            row.forEach(function(b, i) {
                widths[i] = Math.max(widths[i] || 0, b.w)
                asc = Math.max(asc, b.asc); desc = Math.max(desc, b.desc)
            })
            lines.push({ asc: asc, desc: desc })
            total += asc + desc
        })
        total += leading * Math.max(0, lines.length - 1)
        // Aligned columns meet in pairs, at the "&"; others stand apart.
        var gapAfter = function(i) { return aligned ? (i % 2 === 0 ? size * 0.22 : size * 1.2) : size * 0.9 }
        var gw = 0
        widths.forEach(function(w, i) { gw += w + (i < widths.length - 1 ? gapAfter(i) : 0) })
        var mid = size * 0.27
        return { w: gw, asc: total / 2 + mid, desc: total / 2 - mid,
                 draw: function(c, x, y) {
                     var ty = y - total / 2 - mid
                     cells.forEach(function(row, ri) {
                         var cx = x
                         row.forEach(function(b, i) {
                             var slack = widths[i] - b.w
                             b.draw(c, cx + (aligned ? (i % 2 === 0 ? slack : 0) : n.env === "cases" ? 0 : slack / 2), ty + lines[ri].asc)
                             cx += widths[i] + gapAfter(i)
                         })
                         ty += lines[ri].asc + lines[ri].desc + leading
                     }) } }
    }
    case "script": {
        var base = layoutNode(ctx, n.base, size, display)
        var ss = size * 0.68
        var sub = layoutNode(ctx, n.sub, ss, false)
        var sup = layoutNode(ctx, n.sup, ss, false)
        var supRaise = base.asc * 0.62 + size * 0.05
        var subDrop = base.desc * 0.4 + size * 0.16
        return {
            w: base.w + Math.max(sub.w, sup.w) + size * 0.04,
            asc: Math.max(base.asc, supRaise + sup.asc),
            desc: Math.max(base.desc, subDrop + sub.desc),
            draw: function(c, x, y) {
                base.draw(c, x, y)
                var sx = x + base.w + size * 0.04
                sup.draw(c, sx, y - supRaise)
                sub.draw(c, sx, y + subDrop)
            }
        }
    }
    case "bigop": {
        var op = textBox(ctx, n.t, size * (display ? 1.6 : 1.25), false)
        var s2 = size * 0.68
        var lo = layoutNode(ctx, n.lo, s2, false)
        var hi = layoutNode(ctx, n.hi, s2, false)
        if (display) {
            var gap = size * 0.12
            var bw = Math.max(op.w, lo.w, hi.w)
            return {
                w: bw,
                asc: op.asc + (hi.w > 0 ? gap + hi.asc + hi.desc : 0),
                desc: op.desc + (lo.w > 0 ? gap + lo.asc + lo.desc : 0),
                draw: function(c, x, y) {
                    var cx = x + bw / 2
                    op.draw(c, cx - op.w / 2, y)
                    if (hi.w > 0)
                        hi.draw(c, cx - hi.w / 2, y - op.asc - gap - hi.desc)
                    if (lo.w > 0)
                        lo.draw(c, cx - lo.w / 2, y + op.desc + gap + lo.asc)
                }
            }
        }
        var supRaise2 = op.asc * 0.55
        var subDrop2 = op.desc + size * 0.12
        return {
            w: op.w + Math.max(lo.w, hi.w) + size * 0.04,
            asc: Math.max(op.asc, supRaise2 + hi.asc),
            desc: Math.max(op.desc, subDrop2 + lo.desc),
            draw: function(c, x, y) {
                op.draw(c, x, y)
                var sx = x + op.w + size * 0.04
                hi.draw(c, sx, y - supRaise2)
                lo.draw(c, sx, y + subDrop2)
            }
        }
    }
    }
    return emptyBox()
}

// Measure + draw entry point. Returns {w, h, asc} in canvas px for the
// given base size; draw paints into a 2d context.
//
// Tight bounds: spacing and alignment belong to the QML side, which places the image by its
// baseline (`asc` = distance from the top edge to the baseline). There is 1px above and below for
// soft edges, and a little more at the ends, where a slanted letter leans out past its own width.
function layout(ctx, tex, size, display) {
    var root = parse(tex)
    var box = layoutRow(ctx, root.kids, size, display)
    var pad = 1, end = Math.ceil(size * 0.12)
    return {
        w: Math.ceil(box.w + end * 2),
        h: Math.ceil(box.asc + box.desc + pad * 2),
        asc: box.asc + pad,
        draw: function(c) {
            box.draw(c, end, pad + box.asc)
        }
    }
}
