.pragma library
// The word's opening. It starts as one knot, with the n and the l threaded through the rings. Both
// pop out of the weave at once, and at TIME it is the still drawing again, point for point.
//
//   still(art)        a drawing out of Brand.js, { ink, clay }: lists of outlines, each a list of points
//   ready(art)        Brand.large, made ready to move
//   frame(word, t)    the same as still(), t seconds in; word comes from ready()
//
// Units are those of Brand.large. Nothing is painted over: where one thread passes under another
// its outline is cut, so the gaps are real and any background will do.

var TIME = 1.1

// ── the motion, in units and seconds ──
var CROUCH = 0.13, PUSH = 0.25, LEAVE = 0.34, FREE = 0.38, LAND = 0.64     // FREE: both feet are inside their rings' holes
var AIR = LAND - LEAVE
var N = { side: -1, x: 50, tall: 100, out: 70 }                             // which way it goes, its foot, how tall, how far
var L = { side: 1, x: 327.5, tall: 150, out: 67.5 }
var LOW = 0.09, HIGH = 0.1                                                  // how much shorter it crouches, how much longer it leaves
var BACK = 5, OVER = 0.08                                                   // it leans back first, and comes down leaning out
var DRAG = 0.8                                                              // it is this much faster when it leaves, and slower when it lands
var SPRING = 24, SOFT = 10                                                  // the landing: how fast it swings and calms

function ease(t, a, b) { t = Math.max(0, Math.min(1, (t - a) / (b - a))); return t * t * (3 - 2 * t) }

// How a letter stands: its foot's way out and rise, its stretch, and how far its top is ahead of
// its foot. The top is thrown: one arc from the push to the ground. The stretched thread snaps
// back, which pulls the foot up through the ring; once free, the foot swings out after the top.
// Each part starts with the speed the last one ended with.
function stand(j, t) {
    var s = t - LEAVE, u = s / AIR, push = LEAVE - PUSH
    var up = 2 * (LOW + HIGH) * j.tall / push                               // the top's speed when it leaves
    var over = OVER * j.tall, far = j.out + over
    var tip = (far * (1 + DRAG) / AIR - 2 * BACK / push) / (2 / push + (1 + DRAG) / AIR), way = far - tip
    if (s < 0) {
        var c = ease(t, CROUCH, PUSH), p = Math.max(0, (t - PUSH) / push)
        return { way: 0, rise: 0, stretch: -LOW * c + (LOW + HIGH) * p * p, ahead: -BACK * c + (BACK + tip) * p * p, level: 1 }
    }
    function snap(s) { return HIGH * Math.exp(-12 * s) * Math.cos(42 * s) }
    var land = snap(AIR), fall = j.tall * (HIGH - land) + up * AIR
    if (u < 1) {
        var v = Math.max(0, (t - FREE) / (LAND - FREE)), foot = j.out * (1 - Math.pow(1 - Math.pow(v, 1.1), 2))
        return { way: foot, rise: j.tall * (HIGH - snap(s)) + up * s - fall * u * u, stretch: snap(s),
                 ahead: tip + way * ((1 + DRAG) * u - DRAG * u * u) - foot,
                 level: 1 - ease(u, 0, 0.15) * (1 - ease(u, 0.7, 1)) }      // 1: both feet level, it can only slant
    }
    var q = t - LAND, calm = Math.exp(-SOFT * q) * (1 - ease(t, 0.98, TIME)), rest = calm * Math.cos(SPRING * q), swing = calm * Math.sin(SPRING * q) / SPRING
    return { way: j.out, rise: 0, level: 1,
             stretch: land * rest + ((up - 2 * fall / AIR) / j.tall + SOFT * land) * swing,
             ahead: over * rest + (way * (1 - DRAG) / AIR + SOFT * over) * swing }
}
// How far the rings are pressed down: by the push, then they spring back.
function press(t) {
    if (t < LEAVE) return 0.03 * ease(t, CROUCH, PUSH) + 0.05 * ease(t, PUSH, LEAVE)
    return 0.08 * Math.exp(-7 * (t - LEAVE)) * Math.cos(22 * (t - LEAVE)) * (1 - ease(t, 0.9, 1.05))
}

// ── the drawing ──
var GROUND = 160, HALF = 10, GAP = 3.4                 // a thread's middle on the ground, half its width, the gap beside it
var LEFT = 180, RIGHT = 240, Y = 110, R = 50           // the rings' centres and middle line
var EASE = 1.5                                         // how far each ring's hole sits towards the other ring

function outlines(d) {
    return d.slice(1, -1).split("ZM").map(function (part) { return part.split("L").map(function (p) { return p.split(" ").map(Number) }) })
}
function points(list) { return list.map(function (o) { return o.map(function (p) { return Qt.point(p[0], p[1]) }) }) }
function still(art) { return { ink: points(outlines(art.letters + art.ink)), clay: points(outlines(art.clay)) } }

// Every point of a letter's outline learns where the middle of its thread is. A frame moves the
// middles and the outline keeps its distance, so the thread is as wide as ever.
function ready(art) {
    function thread(outline, middle) {
        var out = []
        outline.forEach(function (a, i) {              // long edges get points in between, for the cuts
            var b = outline[(i + 1) % outline.length], n = Math.ceil(Math.hypot(b[0] - a[0], b[1] - a[1]) / 12)
            for (var k = 0; k < n; k++) {
                var x = a[0] + (b[0] - a[0]) * k / n, y = a[1] + (b[1] - a[1]) * k / n, m = middle(x, y)
                out.push([m[0], m[1], x - m[0], y - m[1]])
            }
        })
        return out
    }
    var letters = outlines(art.letters)
    return {
        n: thread(letters[0], function (x, y) {
            var d = Math.hypot(x - 50, y - 100)
            return y > 100 ? [x < 50 ? 10 : 90, Math.min(y, GROUND)] : [50 + (x - 50) / d * 40, 100 + (y - 100) / d * 40]
        }),
        l: thread(letters[1], function (x, y) { return [L.x, Math.max(10, Math.min(y, GROUND))] }),
        ring: outlines(art.ink)[0].reverse()           // clockwise, as cut() wants all outlines
    }
}
// A letter as it stands: where its middle goes, and how its outline turns with it.
function place(j, o) {
    var tall = 1 + o.stretch, wide = 1 - 0.7 * o.stretch, lean = j.side * Math.asin(o.ahead / j.tall / tall)
    var turn = lean * (1 - o.level), c = Math.cos(turn), s = Math.sin(turn), slant = Math.tan(lean * o.level)
    var x0 = j.x + j.side * (o.way - j.out), y0 = GROUND - o.rise - j.tall * tall * (1 - c)                 // it turns about its top
    return { c: c, s: s, put: function (x, y) {
        y = (y - GROUND) * tall; x = (x - j.x) * wide - y * slant
        return [x0 + x * c - y * s, y0 + x * s + y * c] } }
}
function moved(thread, to) {
    return thread.map(function (p) { var q = to.put(p[0], p[1]); return [q[0] + p[2] * to.c - p[3] * to.s, q[1] + p[2] * to.s + p[3] * to.c] })
}

// Where f changes its sign on the way at(0) to at(1).
function crossing(f, at) {
    var lo = 0, hi = 1, first = f(at(0)) > 0
    for (var i = 0; i < 12; i++) { var m = (lo + hi) / 2; if (f(at(m)) > 0 === first) lo = m; else hi = m }
    return at(lo)
}
// The tools: an oval, and a length of thread with round ends. f(point) is below 0 within; `edge` runs clockwise.
function oval(x, y, a, b) {
    function at(turn) { return [x + a * Math.cos(turn), y + b * Math.sin(turn)] }
    for (var edge = [], i = 0; i < 60; i++) edge.push(at(i * Math.PI / 30))
    return { edge: edge, at: at, turn: function (p) { return Math.atan2((p[1] - y) / b, (p[0] - x) / a) }, soft: 1 / a,
             f: function (p) { var dx = (p[0] - x) / a, dy = (p[1] - y) / b; return dx * dx + dy * dy - 1 } }
}
function bar(p, q, r) {
    var dx = q[0] - p[0], dy = q[1] - p[1], len = Math.hypot(dx, dy), turn = Math.atan2(dy, dx) - Math.PI / 2, edge = []
    for (var i = 0; i < 30; i++) {
        var o = i < 15 ? q : p, a = turn + (i < 15 ? i : i - 1) * Math.PI / 14
        edge.push([o[0] + r * Math.cos(a), o[1] + r * Math.sin(a)])
    }
    return { edge: edge, f: function (c) {
        var x = c[0] - p[0], y = c[1] - p[1], s = Math.max(0, Math.min(1, (x * dx + y * dy) / len / len))
        x -= s * dx; y -= s * dy
        return x * x + y * y - r * r } }
}
// Where a point lies on a closed edge: the corner before it and how far on.
function along(edge, p) {
    var best = Infinity, where = 0
    for (var i = 0; i < edge.length; i++) {
        var a = edge[i], b = edge[(i + 1) % edge.length], dx = b[0] - a[0], dy = b[1] - a[1]
        var s = Math.max(0, Math.min(1, ((p[0] - a[0]) * dx + (p[1] - a[1]) * dy) / (dx * dx + dy * dy)))
        dx = a[0] + s * dx - p[0]; dy = a[1] + s * dy - p[1]
        if (dx * dx + dy * dy < best) { best = dx * dx + dy * dy; where = i + s }
    }
    return where
}
// What is left of a clockwise outline beside a tool (side 1) or within it (side -1). From each
// point where the outline meets the tool, the result follows the tool's edge to the next one.
function cut(outline, tool, side) {
    var n = outline.length, m = tool.edge.length, kept = outline.map(function (p) { return tool.f(p) * side > 0 })
    var start = kept.indexOf(false), runs = [], run, out = []
    if (start < 0) return [outline]
    for (var i = 0; i < n; i++) {
        var a = (start + i) % n, b = (a + 1) % n
        if (kept[a] !== kept[b]) {
            var x = outline[a][0], y = outline[a][1], dx = outline[b][0] - x, dy = outline[b][1] - y
            var p = crossing(tool.f, function (s) { return [x + dx * s, y + dy * s] }), at = along(tool.edge, p)
            if (kept[b]) runs.push(run = { points: [p], from: at }); else { run.points.push(p); run.to = at }
        }
        if (kept[b]) run.points.push(outline[b])
    }
    function gap(r, q) { return ((side < 0 ? q.from - r.to : r.to - q.from) + m) % m }
    while (runs.length) {
        var first = runs.shift(), piece = first.points, r = first, next, k
        do {
            next = first
            runs.forEach(function (q) { if (gap(r, q) < gap(r, next)) next = q })
            var g = gap(r, next)
            if (side < 0) for (k = Math.floor(r.to) + 1; k < r.to + g; k++) piece.push(tool.edge[k % m])
            else for (k = Math.ceil(r.to) - 1; k > r.to - g; k--) piece.push(tool.edge[(k + m) % m])
            if (next !== first) { piece = piece.concat(next.points); runs.splice(runs.indexOf(next), 1) }
            r = next
        } while (next !== first)
        out.push(piece)
    }
    return out
}

// The ink ring, out of its own two edges and the two of the clay ring, gap included, that cut it.
function ring(outer, inner, rim, hole) {
    var part = -Math.acos((RIGHT - LEFT) / 2 / R), out = []                 // where the middle lines cross
    function meet(own, other, to) { return crossing(other.f, function (s) { return own.at(part + to * s) }) }
    function run(o, from, to, way) {
        from = o.turn(from); to = o.turn(to)
        while ((to - from) * way < 0) to += 2 * Math.PI * way
        from += way * o.soft; to -= way * o.soft                            // the corners are a little soft
        for (var i = 0, n = Math.ceil(Math.abs(to - from) / 0.1); i <= n; i++) out.push(o.at(from + (to - from) * i / n))
    }
    var a = meet(outer, rim, -1.2), b = meet(inner, rim, -1.2), c = meet(inner, hole, 1), d = meet(outer, hole, 1)
    run(outer, d, a, 1); run(rim, a, b, -1); run(inner, b, c, -1); run(hole, c, d, 1)
    return out
}

function frame(word, t) {
    // the rings, pressed down
    var down = press(t), sx = 1 + 0.7 * down, sy = 1 - down, middle = (LEFT + RIGHT) / 2, wide = HALF + GAP
    var left = middle + (LEFT - middle) * sx, right = middle + (RIGHT - middle) * sx, y = GROUND + (Y - GROUND) * sy
    function edge(x, off) { return oval(x, y, R * sx + off, R * sy + off) }
    var rim = edge(left, wide), hole = edge(left + EASE, -wide), otherHole = edge(right - EASE, -wide)
    var ink = Math.abs(down) < 0.0005 ? word.ring : ring(edge(left, HALF), edge(left + EASE, -HALF), edge(right, wide), otherHole)
    var clay = ink.map(function (p) { return [2 * middle - p[0], 2 * y - p[1]] })                          // half a turn round

    // In the knot a letter lies over its ring on one side of the ring's middle height, y, and under
    // it on the other. Once both feet are free, the n is behind its ring and the l in front.
    var woven = t < FREE, n = place(N, stand(N, t)), l = place(L, stand(L, t))
    function under(tool, over) { return woven ? { edge: tool.edge, f: function (p) { return over(p) ? -1 : tool.f(p) } } : tool }
    function above(from, to) {                         // what lies over a ring: from here to y or to there, and the gap
        if (woven && from[1] > y !== to[1] > y) to = [from[0] + (to[0] - from[0]) * (y - from[1]) / (to[1] - from[1]), y]
        return bar(from, to, wide)
    }
    // the n: its lower right leg lies over the ink ring
    var shape = moved(word.n, n), foot = n.put(90, GROUND), leg = function (p) { return p[1] > y && p[0] > left - R * sx - wide }
    var letters = cut(shape, under(rim, leg), 1).concat(cut(shape, under(hole, leg), -1))
    ink = woven && foot[1] > y ? cut(ink, above(foot, n.put(90, 100)), 1) : [ink]
    // the l: all but its foot lies over the clay ring
    shape = moved(word.l, l)
    letters = letters.concat(woven ? cut(shape, under(otherHole, function (p) { return p[1] < y }), -1) : [shape])
    clay = cut(clay, above(l.put(L.x, 10), l.put(L.x, GROUND)), 1)
    return { ink: points(ink.concat(letters)), clay: points(clay) }
}
