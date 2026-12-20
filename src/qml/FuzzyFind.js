// Finding a document by a few letters of its name. Every word typed must match the title or
// the boards it sits on, in this order of worth: the start of a word, inside a word, letters
// in order that begin words ("poq" for Proof of Quota), a word with a slip of the finger.
.pragma library

// One character for each of the text's, lower case and without accents, so places line up.
function fold(s) {
    var out = ""
    for (var i = 0; i < s.length; i++) {
        var c = s[i].normalize("NFD")[0].toLowerCase()
        out += c.length === 1 ? c : s[i]
    }
    return out
}
function isWord(c) { return c !== undefined && /[^\s!-\/:-@\[-`{-~]/.test(c) }
function starts(text, i) { return isWord(text[i]) && !isWord(text[i - 1]) }
function run(at, n) { var out = []; for (var i = 0; i < n; i++) out.push(at + i); return out }

// `word` somewhere in `text` (both folded): { score, at: the places matched }, or null.
function matchWord(word, text) {
    var best = null
    for (var i = text.indexOf(word); i !== -1; i = text.indexOf(word, i + 1)) {
        var whole = !isWord(text[i + word.length])
        var s = (starts(text, i) || !isWord(word[0]) ? (whole ? 100 : 90) : 60) - Math.min(8, i * 0.2)
        if (!best || s > best.score) best = { score: s, at: run(i, word.length) }
    }
    return best || inOrder(word, text) || slipped(word, text)
}

// The letters in order, from the start of a word; each one next to the last or starting a word.
function inOrder(word, text) {
    if (word.length < 2) return null
    var dead = {}
    function from(k, last) {
        if (k === word.length) return []
        var key = k + ":" + last
        if (dead[key]) return null
        if (k > 0 && text[last + 1] === word[k]) {
            var near = from(k + 1, last + 1)
            if (near) return [last + 1].concat(near)
        }
        for (var i = last + 1; i < text.length; i++) {
            if (text[i] !== word[k] || !starts(text, i)) continue
            var rest = from(k + 1, i)
            if (rest) return [i].concat(rest)
        }
        dead[key] = true
        return null
    }
    var at = from(0, -1)
    return at ? { score: 50 - Math.min(20, (at[at.length - 1] - at[0] - word.length) * 0.4), at: at } : null
}

// How many slips (a letter wrong, missing, extra, or two swapped) from `a` to a start of `b`:
// { cost, used }, `used` the letters of `b` taken up.
function slips(a, b) {
    var rows = [[]]
    for (var j = 0; j <= b.length; j++) rows[0].push(j)
    for (var i = 1; i <= a.length; i++) {
        rows.push([i])
        for (j = 1; j <= b.length; j++) {
            var c = Math.min(rows[i - 1][j] + 1, rows[i][j - 1] + 1, rows[i - 1][j - 1] + (a[i - 1] === b[j - 1] ? 0 : 1))
            if (i > 1 && j > 1 && a[i - 1] === b[j - 2] && a[i - 2] === b[j - 1]) c = Math.min(c, rows[i - 2][j - 2] + 1)
            rows[i].push(c)
        }
    }
    var end = rows[a.length], used = 0
    for (j = 1; j < end.length; j++) if (end[j] <= end[used]) used = j
    return { cost: end[used], used: used }
}
function slipped(word, text) {
    if (word.length < 4) return null
    var most = word.length < 8 ? 1 : 2, best = null
    for (var i = 0; i < text.length; i++) {
        if (!starts(text, i) || text[i] !== word[0]) continue
        var end = i
        while (isWord(text[end])) end++
        var r = slips(word, text.slice(i, Math.min(end, i + word.length + most)))
        if (r.cost <= most && (!best || 40 - r.cost * 10 > best.score)) best = { score: 40 - r.cost * 10, at: run(i, r.used) }
    }
    return best
}

// `rows` ({ title, path }) that match `query`, best first: [{ row, at: places in the title }].
// An empty query is every row, in the order given.
function find(query, rows, most) {
    var words = fold(query).split(/\s+/).filter(function(w) { return w !== "" })
    var out = []
    for (var i = 0; i < rows.length; i++) {
        var score = 0, at = [], ok = true
        var title = words.length ? fold(rows[i].title) : "", path = words.length ? fold(rows[i].path || "") : ""
        for (var w = 0; w < words.length && ok; w++) {
            var t = matchWord(words[w], title), p = path === "" ? null : matchWord(words[w], path)
            if (t && (!p || t.score >= p.score * 0.5)) { score += t.score; at = at.concat(t.at) }
            else if (p) score += p.score * 0.5
            else ok = false
        }
        // Between equals, the shorter name; then the order given.
        if (ok) out.push({ row: rows[i], at: at, score: score - (words.length ? Math.min(10, title.length * 0.1) : 0), i: i })
    }
    out.sort(function(a, b) { return b.score - a.score || a.i - b.i })
    return most ? out.slice(0, most) : out
}

// The title as styled text, the matched letters bold.
function marked(title, at) {
    var on = {}, out = "", open = false
    for (var i = 0; i < at.length; i++) on[at[i]] = true
    for (i = 0; i < title.length; i++) {
        if (!!on[i] !== open) { out += open ? "</b>" : "<b>"; open = !open }
        var c = title[i]
        out += c === "&" ? "&amp;" : c === "<" ? "&lt;" : c === ">" ? "&gt;" : c
    }
    return out + (open ? "</b>" : "")
}
