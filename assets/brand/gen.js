// The Nool logo: "nool", its two o's linked rings of thread. Writes the SVGs here and
// src/qml/Brand.js. Run render.sh.
//
// One measure, the thread's width, is 20 units in the large drawing. A drawing `a`:
//   R, w, d     a ring's outer radius, its thread's width, the distance between the two centres
//   gap, one    the gap where a thread passes under; the wider one, for a single colour
//   f, ease     how round the cut corners are; how far each hole sits towards the other ring
const fs = require('fs')
const LARGE = { R: 60, w: 20, d: 60, gap: 3.4, one: 4.4, f: 1, ease: 1.5 }
const SMALL = { R: 6, w: 2, d: 6, gap: 0.85, one: 1.2, f: 0.12, ease: 0 }          // 12 px high, upright strokes on whole pixels
const MARK16 = { R: 5.5, w: 2, d: 5, gap: 0.9, one: 1.3, f: 0.12, ease: 0 }
const TILE = { R: 28, w: 10.2, d: 26, gap: 2, f: 0.5, ease: 0.7 }                  // on the icon, 100 wide
// Around the rings: the n's width, the space after it, the space before the l, how far the l stands up.
const WORD = { rings: LARGE, n: 100, no: 20, ol: 17.5, up: 50 }
const WORD12 = { rings: SMALL, n: 10, no: 2, ol: 2, up: 5 }

const INK = '#1f1b17', BONE = '#f2ede7', CLAY = '#cb5c46', CLAY_DARK = '#ed8b75', PAPER = '#fffefc'

// ── circles ──
const dist = (a, b) => Math.hypot(a[0] - b[0], a[1] - b[1])
function meet(c1, r1, c2, r2) {                         // both points where two circles meet
    const dx = c2[0] - c1[0], dy = c2[1] - c1[1], d = Math.hypot(dx, dy)
    const a = (r1 * r1 - r2 * r2 + d * d) / (2 * d), h = Math.sqrt(Math.max(0, r1 * r1 - a * a))
    const x = c1[0] + a * dx / d, y = c1[1] + a * dy / d
    return [[x - h * dy / d, y + h * dx / d], [x + h * dy / d, y - h * dx / d]]
}
// A soft corner of ink between two circles, within each (in) or outside it: where it leaves them.
function corner(c1, r1, in1, c2, r2, in2, f) {
    const near = meet(c1, r1, c2, r2).sort((p, q) => p[1] - q[1])[0]
    const c = meet(c1, in1 ? r1 - f : r1 + f, c2, in2 ? r2 - f : r2 + f).sort((p, q) => dist(p, near) - dist(q, near))[0]
    const on = (o, r) => [o[0] + r * (c[0] - o[0]) / dist(o, c), o[1] + r * (c[1] - o[1]) / dist(o, c)]
    return [on(c1, r1), on(c2, r2)]
}

// ── paths: [x, y] is a line's end, [r, large, clockwise, x, y] an arc's ──
const num = v => String(+v.toFixed(4) || 0)
const svgPath = steps => steps.map((s, i) => i === 0 ? 'M' + s.map(num).join(' ')
    : s.length === 2 ? 'L' + s.map(num).join(' ')
    : `A${num(s[0])} ${num(s[0])} 0 ${+s[1]} ${+s[2]} ${num(s[3])} ${num(s[4])}`).join('') + 'Z'

// The ink ring, cut where the clay one passes over it. (x, y) is the middle of the pair; the clay
// ring is the same, half a turn round.
function ring(a, x, y, turned) {
    const { R, w, gap, f, ease } = a, r = R - w, h = a.d / 2, s = turned ? -1 : 1
    const own = [-h, 0], hole = [-h + ease, 0], other = [h, 0], otherHole = [h - ease, 0]
    const [a1, a2] = corner(own, R, true, other, R + gap, false, f), [b1, b2] = corner(hole, r, false, other, R + gap, false, f)
    const [c1, c2] = corner(own, R, true, otherHole, r - gap, true, f), [d1, d2] = corner(hole, r, false, otherHole, r - gap, true, f)
    const at = p => [x + s * p[0], y + s * p[1]], arc = (radius, large, way, p) => [radius, large, way, ...at(p)]
    return [at(a1), arc(R, true, false, c1), arc(f, false, false, c2), arc(r - gap, false, false, d2), arc(f, false, false, d1),
            arc(r, true, true, b1), arc(f, false, false, b2), arc(R + gap, false, true, a2), arc(f, false, false, a1)]
}
// The n is one bend of thread, the l one length.
function word(o) {
    const a = o.rings, s = a.w, q = s / 2, bend = o.n / 2, top = o.up + bend, foot = o.up + 2 * a.R - q
    const x = o.n + o.no + a.R + a.d / 2, y = o.up + a.R, l = o.n + o.no + 2 * a.R + a.d + o.ol
    return {
        width: l + s, height: o.up + 2 * a.R,
        n: [[0, foot], [0, top], [bend, false, true, o.n, top], [o.n, foot], [q, false, true, o.n - s, foot], [o.n - s, top],
            [bend - s, false, false, s, top], [s, foot], [q, false, true, 0, foot]],
        l: [[l, q], [q, false, true, l + s, q], [l + s, foot], [q, false, true, l, foot]],
        ink: ring(a, x, y), clay: ring(a, x, y, true)
    }
}

// ── the files ──
const fill = (color, ...paths) => `<path fill="${color}" d="${paths.map(svgPath).join('')}"/>`
const save = (name, w, h, body) =>
    fs.writeFileSync(name + '.svg', `<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 ${num(w)} ${num(h)}">${body}</svg>\n`)
for (const [way, ink, clay] of [['light', INK, CLAY], ['dark', BONE, CLAY_DARK], ['ink', INK, INK], ['bone', BONE, BONE]]) {
    const cut = a => ink === clay ? { ...a, gap: a.one } : a
    for (const [name, o] of [['word', WORD], ['word-12px', WORD12]]) {
        const p = word({ ...o, rings: cut(o.rings) })
        save(`${name}-${way}`, p.width, p.height, fill(ink, p.n, p.l) + fill(ink, p.ink) + fill(clay, p.clay))
    }
    const a = cut(LARGE), b = cut(MARK16)
    save(`mark-${way}`, 180, 120, fill(ink, ring(a, 90, 60)) + fill(clay, ring(a, 90, 60, true)))
    save(`mark-16px-${way}`, 16, 16, fill(ink, ring(b, 8, 8.5)) + fill(clay, ring(b, 8, 8.5, true)))
}
save('icon', 100, 100, `<rect width="100" height="100" rx="22.5" fill="${CLAY}"/>` + fill(INK, ring(TILE, 50, 50)) + fill(PAPER, ring(TILE, 50, 50, true)))

// Qt draws an arc with too few straight pieces, so the app gets points, at most 0.04 units off.
function points(steps) {
    let out = '', x, y
    const to = (cmd, p) => { out += cmd + p.map(v => String(+v.toFixed(3))).join(' ') }
    steps.forEach((s, i) => {
        const [ex, ey] = s.slice(-2)
        if (s.length > 2) {
            const [r, large, way] = s, dx = (ex - x) / 2, dy = (ey - y) / 2, half = Math.hypot(dx, dy)
            const h = Math.sqrt(Math.max(0, r * r - half * half)) * (large === way ? 1 : -1) / half
            const cx = x + dx + h * dy, cy = y + dy - h * dx, from = Math.atan2(y - cy, x - cx), full = 2 * Math.PI
            const turn = (Math.atan2(ey - cy, ex - cx) - from) * (way ? 1 : -1), angle = ((turn % full + full) % full) * (way ? 1 : -1)
            const n = Math.ceil(Math.abs(angle) / (2 * Math.acos(Math.max(0, 1 - 0.04 / r))))
            for (let k = 1; k < n; k++) to('L', [cx + r * Math.cos(from + angle * k / n), cy + r * Math.sin(from + angle * k / n)])
        }
        to(i ? 'L' : 'M', [ex, ey]); x = ex; y = ey
    })
    return out + 'Z'
}
const art = o => { const p = word(o); return `{\n    letters: "${points(p.n) + points(p.l)}",\n    ink: "${points(p.ink)}",\n    clay: "${points(p.clay)}"\n}` }
fs.writeFileSync('../../src/qml/Brand.js', `.pragma library
// The logo, "nool" with its two o's as linked rings: the n and l, the ink ring, the clay ring.
// Generated by assets/brand; don't edit here. large: 337.5 x 170 units. small: 34 x 17, with wider
// gaps, for an x-height of 12 px.
var large = ${art(WORD)}
var small = ${art(WORD12)}
`)
