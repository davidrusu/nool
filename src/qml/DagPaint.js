.pragma library

// A page's op DAG where graphviz put it, for a page's view (DagView.qml) and the space's
// (SpaceDagView.qml). `z` is pixels per point of the layout. From MERGE on every op is drawn, and
// its label from LABELS on; further off, what belongs together and comes too close is one node
// (`levels`, from the backend's dag_levels.cpp).
var MERGE = 0.3, LABELS = 0.45
// Merged nodes are at least about this far apart on screen.
var APART = 11

var layerOrder = ["title", "page", "kind", "layout", "placement", "text", "embed", "format", "comment", "table"]
var layers = {
    title:     { light: "#08776a", dark: "#4fd8bc", what: "the page's title" },
    page:      { light: "#8a6242", dark: "#d0a880", what: "page fields: body, schema" },
    kind:      { light: "#c9410c", dark: "#ff8a5c", what: "block kinds: heading, list, code" },
    layout:    { light: "#1d6fa5", dark: "#74b9ff", what: "layout slots and containers" },
    placement: { light: "#1f9d6e", dark: "#3ddc97", what: "where each block is placed" },
    text:      { light: "#57544e", dark: "#c9c4bb", what: "characters typed and removed" },
    embed:     { light: "#c2255c", dark: "#ff7eaa", what: "embedded things: images, links" },
    format:    { light: "#d4900b", dark: "#ffc145", what: "formatting: bold, code, math…" },
    comment:   { light: "#e8508a", dark: "#ff9ec0", what: "comments and their threads" },
    table:     { light: "#7a7a1e", dark: "#c9c968", what: "table rows and cells" }
}
function colorOf(layer, light) {
    var l = layers[layer]
    return l ? (light ? l.light : l.dark) : (light ? "#8a857c" : "#8f897f")
}

// `dag` as the backend sent it, copied once into plain objects (reading a converted list costs
// each time, and what is written on one is lost), with each edge's bounds.
function plain(dag) {
    function copy(list, keys) {
        var out = []
        for (var i = 0; i < list.length; i++) {
            var from = list[i], to = {}
            for (var k = 0; k < keys.length; k++) to[keys[k]] = from[keys[k]]
            out.push(to)
        }
        return out
    }
    var edges = copy(dag.edges, ["from", "to", "kind"])
    for (var e = 0; e < edges.length; e++) {
        var from = dag.edges[e].path, p = []
        var x0 = 1e9, y0 = 1e9, x1 = -1e9, y1 = -1e9
        for (var k = 0; k < from.length; k += 2) {
            var x = from[k], y = from[k + 1]
            p.push(x, y)
            x0 = Math.min(x0, x); x1 = Math.max(x1, x); y0 = Math.min(y0, y); y1 = Math.max(y1, y)
        }
        edges[e].path = p
        edges[e].box = [x0, y0, x1, y1]
    }
    var levels = []
    var given = dag.levels || []
    for (var v = 0; v < given.length; v++) {
        var l = given[v]
        levels.push({ cell: l.cell, boxes: Array.from(l.boxes), ops: Array.from(l.ops), layer: Array.from(l.layer),
                      links: Array.from(l.links), groups: Array.from(l.groups), groupLayer: Array.from(l.group_layer) })
    }
    return { levels: levels, layers: Array.from(dag.layers || []), objects: copy(dag.objects, ["obj", "layer", "label", "x", "y", "w", "h"]),
             nodes: copy(dag.nodes, ["id", "obj", "layer", "op", "label", "count", "x", "y", "w", "h"]),
             edges: edges, width: dag.width, height: dag.height, total: dag.total, truncated: dag.truncated }
}

// An edge kind's look: colour, width, dash, arrowhead.
function kindStyle(kind, color, th, light) {
    switch (kind) {
    case "pin": return { color: th.dim, width: 0.9, dash: true, head: "vee", bg: th.bg }
    case "ref": return { color: color, width: 1.3, dash: false, head: "fill", bg: th.bg }
    case "places": return { color: colorOf("placement", light), width: 1.3, dash: false, head: "open", bg: th.bg }
    default: return { color: color, width: 2.2, dash: false, head: "vee", bg: th.bg }
    }
}

// A cubic bezier path ([[x, y], ...]: p0 then three points per
// segment) as a polyline, for dashing and the arrowhead.
function flatten(pts) {
    if (pts.length < 4) return pts
    var out = [pts[0]]
    for (var i = 1; i + 2 < pts.length; i += 3) {
        var a = pts[i - 1], b = pts[i], c = pts[i + 1], d = pts[i + 2]
        for (var s = 1; s <= 10; s++) {
            var t = s / 10, u = 1 - t
            out.push([u * u * u * a[0] + 3 * u * u * t * b[0] + 3 * u * t * t * c[0] + t * t * t * d[0],
                      u * u * u * a[1] + 3 * u * u * t * b[1] + 3 * u * t * t * c[1] + t * t * t * d[1]])
        }
    }
    return out
}
// One edge in screen space: the line (dashed for pins; the
// canvas has no line dash) and its arrowhead at the target.
function strokeEdge(ctx, pts, st, z) {
    var line = pts.length >= 4 ? flatten(pts) : pts
    var n = line.length
    if (n < 2) return
    ctx.strokeStyle = st.color
    ctx.fillStyle = st.color
    ctx.lineWidth = Math.max(0.6, st.width * Math.min(z, 1.6))
    var hl = Math.max(4, 7 * Math.min(z, 1.4))
    var tip = line[n - 1], prev = line[n - 2]
    for (var b = n - 2; b > 0; b--) {
        if (Math.hypot(tip[0] - line[b][0], tip[1] - line[b][1]) > hl) break
        prev = line[b - 1]
    }
    var ang = Math.atan2(tip[1] - prev[1], tip[0] - prev[0])
    if (st.dash) {
        var on = Math.max(2, 4 * Math.min(z, 1.4)), off = on * 0.8
        var left = on, drawing = true
        ctx.beginPath()
        ctx.moveTo(line[0][0], line[0][1])
        for (var i = 1; i < n; i++) {
            var x0 = line[i - 1][0], y0 = line[i - 1][1]
            var dx = line[i][0] - x0, dy = line[i][1] - y0
            var len = Math.hypot(dx, dy), at = 0
            while (len - at > left) {
                at += left
                var px = x0 + dx * at / len, py = y0 + dy * at / len
                if (drawing) ctx.lineTo(px, py); else ctx.moveTo(px, py)
                drawing = !drawing
                left = drawing ? on : off
            }
            left -= len - at
            if (drawing) ctx.lineTo(line[i][0], line[i][1]); else ctx.moveTo(line[i][0], line[i][1])
        }
        ctx.stroke()
    } else {
        // Stop short of the tip so the head stays crisp.
        ctx.beginPath()
        ctx.moveTo(line[0][0], line[0][1])
        for (var j = 1; j < n - 1; j++) ctx.lineTo(line[j][0], line[j][1])
        ctx.lineTo(tip[0] - Math.cos(ang) * hl * 0.6, tip[1] - Math.sin(ang) * hl * 0.6)
        ctx.stroke()
    }
    var lx = tip[0] - Math.cos(ang - 0.42) * hl, ly = tip[1] - Math.sin(ang - 0.42) * hl
    var rx = tip[0] - Math.cos(ang + 0.42) * hl, ry = tip[1] - Math.sin(ang + 0.42) * hl
    ctx.beginPath()
    if (st.head === "vee") {
        ctx.moveTo(lx, ly); ctx.lineTo(tip[0], tip[1]); ctx.lineTo(rx, ry)
        ctx.stroke()
    } else {
        ctx.moveTo(tip[0], tip[1]); ctx.lineTo(lx, ly); ctx.lineTo(rx, ry); ctx.closePath()
        if (st.head === "fill") {
            ctx.fill()
        } else {
            ctx.fillStyle = st.bg
            ctx.fill()
            ctx.stroke()
        }
    }
}

// The level of a `plain` dag to draw at `z`.
function levelAt(dag, z) {
    for (var i = 0; i < dag.levels.length; i++) if (dag.levels[i].cell * z >= APART) return dag.levels[i]
    return dag.levels[dag.levels.length - 1]
}
// How large a node that stands for `ops` edits is: longer for a longer run, as when it is drawn
// whole, and a little higher.
function pill(ctx, x, y, w, h, ops) {
    var more = Math.log(Math.max(1, ops)) / Math.LN10
    w = Math.max(3, Math.min(w - Math.min(3, w * 0.2), 9 + 3 * more))
    h = Math.max(2.5, Math.min(h, 4.2 + 0.5 * more))
    ctx.beginPath()
    ctx.roundedRect(x - w / 2, y - h / 2, w, h, h / 2, h / 2)
    ctx.fill()
}
// Draws one level; how many nodes that was. `o` as in `paint`.
function paintLevel(ctx, dag, l, o, fade) {
    var z = o.z, cx = o.cx, cy = o.cy, W = o.w, H = o.h, hidden = o.hidden || {}, i, x, y, w, h, n = 0
    for (i = 0; i < l.groupLayer.length; i++) {
        x = l.groups[4 * i] * z - cx; y = l.groups[4 * i + 1] * z - cy; w = l.groups[4 * i + 2] * z; h = l.groups[4 * i + 3] * z
        if (h < 16 || x > W || y > H || x + w < 0 || y + h < 0) continue
        ctx.beginPath()
        ctx.roundedRect(x - 4, y - 3, w + 8, h + 6, 5, 5)
        ctx.globalAlpha = fade
        ctx.fillStyle = o.th.panel
        ctx.fill()
        ctx.globalAlpha = 0.3 * fade
        ctx.lineWidth = 1
        ctx.strokeStyle = colorOf(dag.layers[l.groupLayer[i]], o.light)
        ctx.stroke()
    }
    function mid(m, k) { return (l.boxes[4 * m + k] + l.boxes[4 * m + 2 + k] / 2) * z - (k ? cy : cx) }
    ctx.lineWidth = 0.9
    ctx.globalAlpha = 0.6 * fade
    // A stroke each: one path that crosses itself a lot is several times slower.
    for (i = 0; i < l.links.length; i += 2) {
        var a = l.links[i], b = l.links[i + 1], ax = mid(a, 0), ay = mid(a, 1), bx = mid(b, 0), by = mid(b, 1)
        if (Math.max(ax, bx) < 0 || Math.min(ax, bx) > W || Math.max(ay, by) < 0 || Math.min(ay, by) > H) continue
        ctx.strokeStyle = colorOf(dag.layers[l.layer[a]], o.light)
        ctx.beginPath(); ctx.moveTo(ax, ay); ctx.lineTo(bx, by); ctx.stroke()
    }
    for (i = 0; i < l.ops.length; i++) {
        x = mid(i, 0); y = mid(i, 1)
        if (x < -20 || y < -20 || x > W + 20 || y > H + 20) continue
        var layer = dag.layers[l.layer[i]]
        ctx.globalAlpha = (hidden[layer] ? 0.15 : 1) * fade
        ctx.fillStyle = colorOf(layer, o.light)
        pill(ctx, x, y, l.boxes[4 * i + 2] * z, l.boxes[4 * i + 3] * z, l.ops[i])
        n++
    }
    ctx.globalAlpha = 1
    return n
}

// `text` cut to `room`, or nothing if a letter or two is all there is room for.
function fitted(ctx, text, room) {
    text = text.replace(/\s+/g, " ")
    var w = ctx.measureText(text).width
    if (w <= room) return text
    var n = Math.floor(text.length * room / w)
    while (n > 2 && ctx.measureText(text.substring(0, n) + "…").width > room) n--
    return n > 2 ? text.substring(0, n) + "…" : ""
}

// Draws a `plain` dag into a `w` × `h` view whose top left is (cx, cy) in zoomed points.
// o: { z, cx, cy, w, h, th, light, font, sel, outEdges, inEdges, hidden, hiddenEdges }
function paint(ctx, dag, o) {
    var z = o.z, cx = o.cx, cy = o.cy, W = o.w, H = o.h, th = o.th, light = o.light
    function sx(x) { return x * z - cx }
    function sy(y) { return y * z - cy }
    var nodes = dag.nodes, objs = dag.objects, edges = dag.edges
    var sel = o.sel === undefined ? -1 : o.sel, hidden = o.hidden || {}, hiddenEdges = o.hiddenEdges || {}
    var near = {}, hotEdge = {}
    if (sel >= 0) {
        near[sel] = true
        var lists = [o.outEdges[sel] || [], o.inEdges[sel] || []]
        for (var l = 0; l < 2; l++)
            for (var q = 0; q < lists[l].length; q++) {
                var he = edges[lists[l][q]]
                hotEdge[lists[l][q]] = true
                near[he.from] = true
                if (he.kind !== "opens") near[he.to] = true
            }
    }
    function faded(i) { return !!hidden[nodes[i].layer] || (sel >= 0 && !near[i]) }
    // Culling, in drawing units.
    var wx0 = cx / z, wx1 = (cx + W) / z, wy0 = cy / z, wy1 = (cy + H) / z
    function onScreen(x0, y0, x1, y1) { return x1 >= wx0 && x0 <= wx1 && y1 >= wy0 && y0 <= wy1 }

    var far = z < MERGE && dag.levels.length > 0
    if (far) {
        paintLevel(ctx, dag, levelAt(dag, z), o, sel >= 0 ? 0.25 : 1)
        // What is chosen, and what it is linked to, stay themselves.
        if (sel < 0) return
    }

    // Object boxes, each labelled at its top left.
    ctx.font = Math.round(Math.max(8, 11 * Math.min(z, 2.5))) + "px \"" + o.font + "\""
    ctx.textBaseline = "middle"
    if (!far) for (var b = 0; b < objs.length; b++) {
        var ob = objs[b]
        if (ob.w === 0 || !onScreen(ob.x, ob.y, ob.x + ob.w, ob.y + ob.h)) continue
        var col = colorOf(ob.layer, light)
        ctx.globalAlpha = 1
        ctx.fillStyle = th.panel
        ctx.strokeStyle = col
        ctx.lineWidth = 1
        ctx.beginPath()
        ctx.roundedRect(sx(ob.x), sy(ob.y), ob.w * z, ob.h * z, 8, 8)
        ctx.fill()
        ctx.globalAlpha = sel >= 0 ? 0.2 : 0.4
        ctx.stroke()
        ctx.globalAlpha = sel >= 0 ? 0.5 : 1
        ctx.fillStyle = col
        ctx.textAlign = "left"
        // One with nothing in it needs no name.
        if (z > 0.3 && !/·\s*$/.test(ob.label))
            ctx.fillText(fitted(ctx, ob.label, ob.w * z - 14), sx(ob.x) + 7, sy(ob.y) + Math.max(8, 9 * Math.min(z, 2.5)))
    }

    for (var e = 0; e < edges.length; e++) {
        var ed = edges[e]
        if (far && !hotEdge[e]) continue
        if (hiddenEdges[ed.kind]) continue
        var p = ed.path, eb = ed.box
        if (!onScreen(eb[0], eb[1], eb[2], eb[3])) continue
        var pts = []
        for (var k = 0; k < p.length; k += 2) pts.push([sx(p[k]), sy(p[k + 1])])
        var dim = sel >= 0 ? !hotEdge[e]
                           : (faded(ed.from) || (ed.kind !== "opens" && faded(ed.to)))
        ctx.globalAlpha = dim ? 0.08 : (ed.kind === "pin" ? 0.75 : 0.9)
        strokeEdge(ctx, pts, kindStyle(ed.kind, colorOf(ed.kind === "opens" ? objs[ed.to].layer : nodes[ed.from].layer, light), th, light), z)
    }

    // Nodes: shape by op, the label inside.
    var showText = z >= LABELS
    ctx.font = Math.round(9.5 * Math.min(z, 2.5)) + "px \"" + o.font + "\""
    ctx.textAlign = "center"
    for (var i = 0; i < nodes.length; i++) {
        var n = nodes[i]
        if (!onScreen(n.x - n.w / 2, n.y - n.h / 2, n.x + n.w / 2, n.y + n.h / 2)) continue
        if (far && !near[i]) continue
        var c = colorOf(n.layer, light)
        var x = sx(n.x), y = sy(n.y), bw = n.w * z, bh = n.h * z
        ctx.globalAlpha = faded(i) ? 0.15 : 1
        ctx.beginPath()
        var ends = 0
        if (n.op === "place" || n.op === "put") {
            // Registers: a tag with pointed ends.
            var nb = ends = Math.min(bh / 2, bw / 4)
            ctx.moveTo(x - bw / 2, y); ctx.lineTo(x - bw / 2 + nb, y - bh / 2)
            ctx.lineTo(x + bw / 2 - nb, y - bh / 2); ctx.lineTo(x + bw / 2, y)
            ctx.lineTo(x + bw / 2 - nb, y + bh / 2); ctx.lineTo(x - bw / 2 + nb, y + bh / 2)
            ctx.closePath()
        } else {
            var rr = n.op === "mark" ? 1.5 : bh / 2
            ctx.roundedRect(x - bw / 2, y - bh / 2, bw, bh, rr, rr)
        }
        var hollow = n.op === "remove" || n.op === "move"
        if (hollow) {
            ctx.fillStyle = th.bg
            ctx.fill()
            ctx.lineWidth = Math.max(1, 1.4 * Math.min(z, 1.5))
            ctx.strokeStyle = c
            ctx.stroke()
        } else {
            ctx.fillStyle = c
            ctx.fill()
        }
        if (i === sel) {
            ctx.lineWidth = 2
            ctx.strokeStyle = th.accent
            ctx.stroke()
        }
        if (showText) {
            var label = n.op === "remove" && !(n.count > 1) ? "×" : n.label
            // In the dark the shapes are light.
            ctx.fillStyle = hollow ? c : light && n.layer !== "text" ? "#ffffff" : th.bg
            ctx.fillText(fitted(ctx, label, bw - 4 * z - 1.2 * ends), x, y + 0.5)
        }
    }
    ctx.globalAlpha = 1
}
