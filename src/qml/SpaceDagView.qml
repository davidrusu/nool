import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "DagPaint.js" as Paint
import "SpaceMap.js" as SpaceMap

// The whole space's DAG: every page's own, as graphviz lays it out, in its tile in its board's
// box (SpaceMap.js). Close up it is drawn as in the page's view; further off what belongs
// together merges where it stands (DagPaint.js `paintLevel`), down to a node for a page and one
// for a board. The backend lays out one page at a time, what is in view first: the drawing from
// afar (its outline) for every page, kept; every op only for the few that are large, a few kept.
Item {
    id: spaceDag
    // In: the theme, the pages as `space_dag` answers them, and how to read a page's graph:
    // readPage(obj, outline, function(dag), function(error)).
    property var th
    property bool light: true
    property string space: ""
    property var pages: null
    property bool loading: false
    property string error: ""
    property var readPage: null
    signal refreshRequested()
    signal openPage(string obj)
    signal openPageDag(string obj)
    signal closeRequested()

    // Tile widths on screen, in pixels, from which each is drawn.
    readonly property int nameFrom: 84
    // A board narrower than this is one node.
    readonly property int boardFrom: 30
    readonly property int keepGraphs: 16

    property var map: null
    property var hidden: ({})
    property var layerCount: ({})
    property int total: 0
    property int selected: -1
    readonly property var usedLayers: Paint.layerOrder.filter(function(l) { return (layerCount[l] || 0) > 0 })
    // What the pointer is on, when the drawing is too small to say.
    readonly property int under: pan.hovered ? hitTest(pan.pointerX, pan.pointerY) : -1
    readonly property alias zoom: pan.zoom
    // The page whose graph is being read.
    property string reading: ""
    property string drawnSpace: ""

    property var maps: ({ spaceGraphs: new Map(), spaceOutlines: new Map() })  // or the side's (Maps.js)
    onPagesChanged: rebuild()
    onHiddenChanged: redraw()
    onSelectedChanged: redraw()
    onThChanged: redraw()
    onVisibleChanged: if (visible) { forceActiveFocus(); want.restart(); if (pan.autoFit) Qt.callLater(fit) }

    // obj -> { dag, ops, used }: graphs read, by the op count they were read at.
    function graphs() { return maps.spaceGraphs }
    // obj -> { dag, ops }: outlines read, likewise.
    function outlines() { return maps.spaceOutlines }

    function rebuild() {
        var chosen = selected >= 0 && map ? map.pages[selected].obj : ""
        if (space !== drawnSpace) {
            drawnSpace = space
            graphs().clear()
            outlines().clear()
            pan.autoFit = true
        }
        var m = pages ? SpaceMap.layout(SpaceMap.plain(pages)) : null
        var counts = {}, sum = 0, sel = -1
        if (m) m.pages.forEach(function(p, i) {
            if (p.obj === chosen) sel = i
            sum += p.ops
            p.layers.forEach(function(l) { counts[l.layer] = (counts[l.layer] || 0) + l.ops })
        })
        map = m; layerCount = counts; total = sum; selected = sel
        if (pan.autoFit) Qt.callLater(fit)
        redraw()
        want.restart()
    }
    function redraw() { canvas.refresh(); web.refresh() }
    function said(pages, boards) {
        return pages + (pages === 1 ? " page" : " pages") + (boards === 0 ? "" : " and " + boards + (boards === 1 ? " board" : " boards"))
    }
    function number(n) { return n.toLocaleString(Qt.locale(), "f", 0) }
    function fit() {
        if (!map || map.width <= 0 || pan.width <= 100) return
        pan.show(0, 0, map.width, map.height, 1.5)
    }
    function flyTo(i) {
        var t = map.pages[i].tile
        pan.autoFit = false
        pan.show(t.x, t.y, t.w, t.h, pan.maxZoom)
    }
    function hitTest(sx, sy) {
        if (!map) return -1
        var x = (pan.contentX + sx) / pan.zoom, y = (pan.contentY + sy) / pan.zoom
        for (var i = 0; i < map.pages.length; i++) {
            var t = map.pages[i].tile
            if (x >= t.x && x <= t.x + t.w && y >= t.y && y <= t.y + t.h) return i
        }
        return -1
    }
    // Where page `i` is on screen.
    function tileOnScreen(i) {
        var t = map.pages[i].tile, z = pan.zoom
        return { x: t.x * z - pan.contentX, y: t.y * z - pan.contentY, w: t.w * z, h: t.h * z }
    }
    // The outermost board around `b` (itself included) that is one node at zoom `z`, as an index
    // into map.boxes, if any: what it holds is drawn as that node.
    function oneOf(b, z) {
        var found = -1
        for (; b >= 0; b = map.boxes[b].up) if (map.boxes[b].w * z < boardFrom) found = b
        return found
    }
    function asOne(b, z) { return oneOf(b, z) >= 0 }
    // Whether an outline is too coarse at `z` pixels per point: its every op is read.
    function wantsOps(far, z) { return far.levels.length > 0 && far.levels[0].cell * z >= 2 * Paint.APART }
    // Page `p`'s graph as it is drawn at zoom `z`: { dag, at (SpaceMap.inside), full }; null until
    // it is read.
    function drawnAt(p, z) {
        var far = outlines().get(p.obj)
        if (!far || !far.dag) return null
        var at = SpaceMap.inside(p.tile, far.dag), near = wantsOps(far.dag, at.k * z) ? graphs().get(p.obj) : undefined
        if (!near || !near.dag) return { dag: far.dag, at: at, full: false }
        near.used = Date.now()
        return { dag: near.dag, at: SpaceMap.inside(p.tile, near.dag), full: true }
    }
    // Where links to page `i` meet it at zoom `z`: its first node, or the board it is part of.
    function anchor(i, z) {
        var b = oneOf(map.inside[i], z), t = b >= 0 ? map.boxes[b] : map.pages[i].tile, g = b >= 0 ? null : drawnAt(map.pages[i], z)
        if (!g) return { x: (t.x + t.w / 2) * z, y: (t.y + t.h / 2) * z }
        var n = Paint.levelAt(g.dag, g.at.k * z).boxes
        return { x: (g.at.x + (n[0] + n[2] / 2) * g.at.k) * z, y: (g.at.y + (n[1] + n[3] / 2) * g.at.k) * z }
    }
    function visibleOnScreen(r) { return r.x < pan.width && r.y < pan.height && r.x + r.w > 0 && r.y + r.h > 0 }

    // Reads what is missing, one at a time. In view: every op of a page large enough, then
    // outlines, the largest and nearest the middle first, again once a page large enough to
    // tell has changed. Then the other pages' outlines.
    function readNext() {
        if (reading !== "" || !visible || !map || !readPage) return
        var best = -1, most = -1, full = false
        for (var i = 0; i < map.pages.length; i++) {
            var p = map.pages[i], r = tileOnScreen(i), seen = visibleOnScreen(r) && !asOne(map.inside[i], pan.zoom)
            if (p.ops === 0) continue
            var far = outlines().get(p.obj), near = graphs().get(p.obj), score = -1, all = false
            if (!far || (far.ops !== p.ops && seen && r.w > 100)) score = seen ? 1 : 0
            else if (seen && far.dag && wantsOps(far.dag, SpaceMap.inside(p.tile, far.dag).k * pan.zoom) && (!near || near.ops !== p.ops)) { score = 2; all = true }
            if (score < 0) continue
            if (seen) score += r.w / (r.w + 100 + Math.hypot(r.x + r.w / 2 - pan.width / 2, r.y + r.h / 2 - pan.height / 2))
            if (score > most) { most = score; best = i; full = all }
        }
        if (best < 0) return
        var obj = map.pages[best].obj, ops = map.pages[best].ops, of = drawnSpace
        reading = obj
        function done(dag) {
            reading = ""
            if (of !== drawnSpace) return
            // A page that cannot be drawn stays one node, and is not asked for again as it is.
            var got = { dag: dag && dag.levels && dag.levels.length > 0 ? Paint.plain(dag) : null, ops: ops, used: Date.now() }
            if (full) { graphs().set(obj, got); trim() } else outlines().set(obj, got)
            if (full) redraw(); else if (!fresh.running) fresh.start()
            Qt.callLater(readNext)
        }
        readPage(obj, !full, done, function() { done(null) })
    }
    // Outlines come in many a second: drawn a few times a second, and not while the view moves.
    Timer { id: fresh; interval: 300; onTriggered: if (canvas.moving) start(); else spaceDag.redraw() }
    function trim() {
        var all = Array.from(graphs().entries()).sort(function(a, b) { return b[1].used - a[1].used })
        for (var i = keepGraphs; i < all.length; i++) graphs().delete(all[i][0])
    }
    // Once the view rests: panning past a page does not read it.
    Timer { id: want; interval: 140; onTriggered: spaceDag.readNext() }

    Keys.onPressed: function(e) {
        if (e.key === Qt.Key_Escape) closeRequested()
        else if (e.text === "0") { pan.autoFit = true; fit() }
        else if ((e.key === Qt.Key_Return || e.key === Qt.Key_Enter) && selected >= 0) openPage(map.pages[selected].obj)
        else if (!pan.key(e)) return
        e.accepted = true
    }

    Rectangle { anchors.fill: parent; color: th.bg }
    ColumnLayout {
        anchors.fill: parent
        spacing: 0
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20; Layout.rightMargin: 12
            Layout.topMargin: 12; Layout.bottomMargin: 6
            spacing: 10
            Label {
                text: "DAG"
                color: th.text
                font.family: Qt.application.font.family; font.pixelSize: 14; font.weight: Font.DemiBold
            }
            Label {
                objectName: "spaceDagStat"
                textFormat: Text.PlainText
                Layout.fillWidth: true
                elide: Text.ElideRight
                color: spaceDag.error !== "" ? th.amber : th.dim
                font.family: Qt.application.font.family; font.pixelSize: 12
                text: spaceDag.error !== "" ? spaceDag.error
                      : !spaceDag.map ? (spaceDag.loading ? "drawing…" : "")
                      : spaceDag.under >= 0 ? spaceDag.map.pages[spaceDag.under].title
                      : spaceDag.number(spaceDag.total) + " edits in " + spaceDag.said(spaceDag.map.pages.length - spaceDag.map.boxes.length, spaceDag.map.boxes.length)
            }
            Repeater {
                model: [{ t: "−", tip: "zoom out  (−, scroll or pinch)", f: function() { pan.zoomBy(1 / 1.25, pan.width / 2, pan.height / 2) } },
                        { t: "+", tip: "zoom in  (+, scroll, pinch or double-click)", f: function() { pan.zoomBy(1.25, pan.width / 2, pan.height / 2) } },
                        { t: "fit", tip: "fit to the window  (0)", f: function() { pan.autoFit = true; spaceDag.fit() } },
                        { t: "refresh", tip: "draw it anew, with the latest edits", f: function() { spaceDag.refreshRequested() } },
                        { t: "close", tip: "back to the boards  (Esc)", f: function() { spaceDag.closeRequested() } }]
                delegate: DagButton {
                    required property var modelData
                    th: spaceDag.th; text: modelData.t; tip: modelData.tip
                    onClicked: modelData.f()
                }
            }
        }
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 20; Layout.rightMargin: 20; Layout.bottomMargin: 10
            spacing: width < 720 ? 8 : 16
            Repeater {
                model: spaceDag.usedLayers
                delegate: DagLayerChip {
                    th: spaceDag.th; light: spaceDag.light
                    count: spaceDag.layerCount[modelData] || 0
                    off: !!spaceDag.hidden[modelData]
                    onToggled: {
                        var h = Object.assign({}, spaceDag.hidden)
                        h[modelData] = !h[modelData]
                        spaceDag.hidden = h
                    }
                }
            }
        }
        Rectangle { Layout.fillWidth: true; height: 1; color: th.border }

        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true
            PanZoom {
                id: pan
                objectName: "spaceDagPan"
                anchors.fill: parent
                worldW: spaceDag.map ? spaceDag.map.width : 0
                worldH: spaceDag.map ? spaceDag.map.height : 0
                minZoom: 0.005
                maxZoom: 60
                hitTest: spaceDag.hitTest
                function moved() { want.restart() }
                onPressed: spaceDag.forceActiveFocus()
                onTapped: function(x, y) { spaceDag.selected = spaceDag.hitTest(x, y) }
                onDoubleTapped: function(x, y) {
                    var i = spaceDag.hitTest(x, y)
                    // Closer than the whole tile already: go on in.
                    if (i < 0 || spaceDag.tileOnScreen(i).w > width * 0.8) zoomBy(2, x, y)
                    else spaceDag.flyTo(i)
                }
                onZoomChanged: moved()
                onContentXChanged: moved()
                onContentYChanged: moved()
                onWidthChanged: { moved(); if (autoFit) Qt.callLater(spaceDag.fit) }
                onHeightChanged: { moved(); if (autoFit) Qt.callLater(spaceDag.fit) }
            }

            ViewCanvas {
                id: canvas
                objectName: "spaceDagCanvas"
                view: pan
                // What the last paint drew: boards as one node, pages, and nodes in all.
                property var drew: ({ boards: 0, pages: 0, nodes: 0, edits: 0 })

                function name(ctx, text, x, y, room, px, color, weight) {
                    var most = Math.floor(room / (px * 0.56))
                    if (most < 4) return
                    ctx.font = weight + px + "px \"" + Qt.application.font.family + "\""
                    ctx.fillStyle = color
                    ctx.fillText(text.length > most ? text.substring(0, most - 1) + "…" : text, x, y)
                }
                draw: function(ctx, d) {
                    ctx.fillStyle = th.bg
                    ctx.fillRect(0, 0, width, height)
                    var map = spaceDag.map
                    if (!map) return
                    var z = d.z, sel = spaceDag.selected, light = spaceDag.light
                    var ox = d.cx, oy = d.cy, W = d.w, H = d.h
                    var count = { boards: 0, pages: 0, nodes: 0, edits: 0 }
                    ctx.textBaseline = "middle"
                    ctx.textAlign = "left"

                    // A page or a board as one node, in the layer that most of it is.
                    function dot(x, y, ops, page) {
                        var layer = page.layers.length ? page.layers[0].layer : ""
                        ctx.globalAlpha = spaceDag.hidden[layer] ? 0.15 : 1
                        ctx.fillStyle = Paint.colorOf(layer, light)
                        Paint.pill(ctx, x, y, 100, 100, ops)
                        ctx.globalAlpha = 1
                        count.nodes++
                    }

                    // Boards; one too small for its pages is a node.
                    for (var b = 0; b < map.boxes.length; b++) {
                        var box = map.boxes[b]
                        var r = { x: box.x * z - ox, y: box.y * z - oy, w: box.w * z, h: box.h * z }
                        if (spaceDag.asOne(box.up, z)) continue
                        if (r.x > W || r.y > H || r.x + r.w < 0 || r.y + r.h < 0) continue
                        if (r.w < spaceDag.boardFrom) {
                            dot(r.x + r.w / 2, r.y + r.h / 2, box.ops, map.pages[box.most])
                            count.boards++
                            continue
                        }
                        var rad = Math.min(14, r.w * 0.03)
                        ctx.beginPath()
                        ctx.roundedRect(r.x, r.y, r.w, r.h, rad, rad)
                        ctx.fillStyle = box.depth % 2 ? th.bg : th.panel
                        ctx.fill()
                        ctx.lineWidth = 1
                        ctx.strokeStyle = th.border
                        ctx.stroke()
                        var px = Math.min(16, Math.round(box.head * z * 0.62))
                        // The name stays in sight while any of the board is.
                        if (px >= 9) name(ctx, map.pages[box.page].title, Math.max(r.x, d.mx) + Math.min(12, SpaceMap.PAD * z),
                                          r.y + box.head * z / 2, Math.min(r.x + r.w, W - d.mx) - Math.max(r.x, d.mx) - 20, px, th.textMid, "600 ")
                    }

                    for (var i = 0; i < map.pages.length; i++) {
                        var p = map.pages[i], own = p.tile
                        var t = { x: own.x * z - ox, y: own.y * z - oy, w: own.w * z, h: own.h * z }
                        if (t.x > W || t.y > H || t.x + t.w < 0 || t.y + t.h < 0) continue
                        if (spaceDag.asOne(map.inside[i], z)) continue
                        count.pages++
                        var g = spaceDag.drawnAt(p, z)
                        if (!g) dot(t.x + t.w / 2, t.y + t.h / 2, p.ops, p)
                        else {
                            var o = { z: g.at.k * z, cx: ox - g.at.x * z, cy: oy - g.at.y * z, w: W, h: H, th: th, light: light,
                                      font: Qt.application.font.family, hidden: spaceDag.hidden }
                            if (g.full && o.z >= Paint.MERGE) { Paint.paint(ctx, g.dag, o); count.edits++ }
                            else count.nodes += Paint.paintLevel(ctx, g.dag, Paint.levelAt(g.dag, o.z), o, sel >= 0 && i !== sel ? 0.5 : 1)
                            ctx.textBaseline = "middle"; ctx.textAlign = "left"
                        }
                        if (t.w >= spaceDag.nameFrom) {
                            var size = Math.max(10, Math.min(16, Math.round(t.h * 0.14))), left = Math.max(t.x, d.mx) + Math.min(14, t.w * 0.06)
                            var title = t.w > 220 ? p.title + "   " + spaceDag.number(p.ops) + " edits" : p.title
                            name(ctx, title, left, t.y + t.h * 0.13, Math.min(t.x + t.w, W - d.mx) - left, size, th.text, "")
                        }
                        if (i === sel) {
                            var round = Math.min(8, t.w * 0.04)
                            ctx.beginPath()
                            ctx.roundedRect(t.x - 2, t.y - 2, t.w + 4, t.h + 4, round, round)
                            ctx.lineWidth = 2
                            ctx.strokeStyle = th.accent
                            ctx.stroke()
                        }
                    }
                    drew = count
                }
            }

            // Links between pages: a hint of them all, the chosen page's plainly. On a canvas
            // of their own without smoothing, a stroke each: smoothed they cost more than all
            // the pages, and as one path several times that again.
            ViewCanvas {
                id: web
                objectName: "spaceDagLinks"
                view: pan
                antialiasing: false
                draw: function(ctx, d) {
                    var map = spaceDag.map
                    if (!map) return
                    var z = d.z, sel = spaceDag.selected
                    ctx.strokeStyle = Paint.colorOf("embed", spaceDag.light)
                    var at = map.pages.map(function(p, i) { return spaceDag.anchor(i, z) })
                    function links(hot) {
                        ctx.lineWidth = hot ? 1.4 : 1
                        ctx.globalAlpha = hot ? 0.7 : (sel >= 0 ? 0.04 : 0.07)
                        for (var i = 0; i < map.pages.length; i++) {
                            var out = map.pages[i].links, ax = at[i].x - d.cx, ay = at[i].y - d.cy
                            for (var k = 0; k < out.length; k++) {
                                if (((i === sel || out[k] === sel) && sel >= 0) !== hot) continue
                                var cx = at[out[k]].x - d.cx, cy = at[out[k]].y - d.cy
                                if (Math.max(ax, cx) < 0 || Math.min(ax, cx) > d.w || Math.max(ay, cy) < 0 || Math.min(ay, cy) > d.h) continue
                                var span = Math.abs(cx - ax) + Math.abs(cy - ay)
                                if (span < 10) continue
                                ctx.beginPath()
                                ctx.moveTo(ax, ay)
                                if (span < 40) ctx.lineTo(cx, cy)
                                else ctx.quadraticCurveTo((ax + cx) / 2, (ay + cy) / 2 - Math.min(80, span * 0.15), cx, cy)
                                ctx.stroke()
                            }
                        }
                    }
                    links(false)
                    if (sel >= 0) links(true)
                }
            }

            Label {
                anchors.centerIn: parent
                visible: spaceDag.error === "" && !spaceDag.loading && (!spaceDag.map || spaceDag.map.pages.length === 0)
                text: "no pages yet"
                color: th.dim
                font.family: Qt.application.font.family; font.pixelSize: 14
            }

            // The chosen page.
            Rectangle {
                readonly property var page: spaceDag.map && spaceDag.selected >= 0 ? spaceDag.map.pages[spaceDag.selected] : null
                id: card
                objectName: "spaceDagCard"
                visible: page !== null
                anchors.right: parent.right; anchors.bottom: parent.bottom
                anchors.margins: 14
                width: 280
                height: cardColumn.implicitHeight + 22
                color: th.bg
                border.color: th.border
                radius: 8
                ColumnLayout {
                    id: cardColumn
                    anchors.left: parent.left; anchors.right: parent.right; anchors.top: parent.top
                    anchors.margins: 12
                    spacing: 4
                    Label {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: card.page ? card.page.title : ""
                        color: th.text
                        font.family: Qt.application.font.family; font.pixelSize: 14; font.weight: Font.DemiBold
                    }
                    Label {
                        textFormat: Text.PlainText
                        text: card.page ? spaceDag.number(card.page.ops) + " edits in " + spaceDag.number(card.page.objects) + " parts" : ""
                        color: th.dim
                        font.family: Qt.application.font.family; font.pixelSize: 12
                    }
                    Row {
                        spacing: 4
                        Layout.leftMargin: -8
                        DagButton { th: spaceDag.th; text: "open"; tip: "open the page  (Return)"; onClicked: spaceDag.openPage(card.page.obj) }
                        DagButton { th: spaceDag.th; text: "its DAG"; tip: "this page's own graph, with every edit to click"; onClicked: spaceDag.openPageDag(card.page.obj) }
                    }
                }
            }
        }
    }
}
