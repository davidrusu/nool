import QtQuick
import QtQuick.Controls
import QtQuick.Layouts

// The open page's op DAG as a graph, laid out by graphviz dot in the backend
// (dag_layout.cpp): one box per hashseq object the page is made of (its kv,
// the layout body and containers, each block's text, tables, comment
// threads), time running left to right, each op coloured by the semantic
// layer the kb reads it as.
//
// Edges by kind, each pointing from an op to what it depends on:
//   pin     dashed  the causal context its author saw
//   ref     solid   what the op names (anchor, target, overwrites)
//   places  solid   a place op's layout slot
//   opens   bold    the object a slot, embed or comment mark leads to
//
// Only the visible part is painted: the Flickable holds an empty item the
// size of the whole drawing, and one viewport-sized Canvas draws what is
// under it, so a big page scrolls without a huge texture.
Item {
    id: dagView

    // In: the theme, and the DAG as `page_dag` answers it (null until read).
    property var th
    property bool light: true
    property var dag: null
    property bool loading: false
    property string error: ""
    // Out: asks the host to (re)read the DAG.
    signal refreshRequested()

    readonly property var layerOrder: ["title", "page", "kind", "layout", "placement",
                                       "text", "embed", "format", "comment", "table"]
    readonly property var layerInfo: ({
        title:     { color: th ? th.accent : "#08776a", what: "the page's title" },
        page:      { color: light ? "#9c36b5" : "#c77dde", what: "page fields: body, schema" },
        kind:      { color: light ? "#c9410c" : "#ff8a5c", what: "block kinds: heading, list, code" },
        layout:    { color: light ? "#1d6fa5" : "#74b9ff", what: "layout slots and containers" },
        placement: { color: light ? "#1f9d6e" : "#3ddc97", what: "where each block is placed" },
        text:      { color: th ? th.textSoft : "#57544e", what: "characters typed and removed" },
        embed:     { color: light ? "#c2255c" : "#ff7eaa", what: "embedded things: images, links" },
        format:    { color: light ? "#d4900b" : "#ffc145", what: "formatting: bold, code, math…" },
        comment:   { color: light ? "#e8508a" : "#ff9ec0", what: "comments and their threads" },
        table:     { color: light ? "#5a55b5" : "#a5a0ff", what: "table rows and cells" }
    })
    readonly property var edgeKinds: [
        { k: "pin", t: "saw", what: "dashed: what the author had seen when they made the edit" },
        { k: "ref", t: "names", what: "solid: what the edit points at (anchor, target, overwrites)" },
        { k: "places", t: "places", what: "open head: the layout slot a block is placed in" },
        { k: "opens", t: "opens", what: "bold: the object a slot, embed or comment leads to" }
    ]
    function colorOf(layer) { return (layerInfo[layer] || { color: th.dim }).color }

    property var hidden: ({})
    property var hiddenEdges: ({})
    property real zoom: 1.0
    property int selected: -1
    // The page last fitted: a new page fits, a refresh of the same one keeps the view.
    property string fittedFor: ""
    // Until the user zooms or pans, the drawing keeps fitting the window.
    property bool autoFit: true
    // Zoom range: down to well past "fit" on huge pages, up to reading size and beyond.
    property real fitZoom: 1
    readonly property real minZoom: 0.02
    readonly property real maxZoom: 4
    // Ops the drawn nodes stand for (runs count each op).
    property int shownOps: 0

    // Per node: its edges (indices into dag.edges), out (its deps) and in.
    property var outEdges: []
    property var inEdges: []
    property var layerCount: ({})

    onDagChanged: reindex()
    onZoomChanged: canvas.requestPaint()
    onHiddenChanged: canvas.requestPaint()
    onHiddenEdgesChanged: canvas.requestPaint()
    onSelectedChanged: canvas.requestPaint()
    onThChanged: canvas.requestPaint()

    function reindex() {
        var outs = [], ins = [], counts = {}, ops = 0
        if (dag && dag.nodes) {
            for (var i = 0; i < dag.nodes.length; i++) {
                outs.push([]); ins.push([])
                // A typing run or backspace chain is one node standing for many ops.
                var c = dag.nodes[i].count || 1
                counts[dag.nodes[i].layer] = (counts[dag.nodes[i].layer] || 0) + c
                ops += c
            }
            for (var e = 0; e < dag.edges.length; e++) {
                var ed = dag.edges[e]
                outs[ed.from].push(e)
                if (ed.kind !== "opens") ins[ed.to].push(e)
            }
            if (selected >= dag.nodes.length) selected = -1
        } else {
            selected = -1
        }
        outEdges = outs; inEdges = ins; layerCount = counts; shownOps = ops
        var page = dag && dag.objects.length ? dag.objects[0].obj : ""
        if (page !== "" && page !== fittedFor) {
            fittedFor = page
            autoFit = true
        }
        if (autoFit) Qt.callLater(fit)
        canvas.requestPaint()
    }

    Keys.onPressed: function(e) {
        var c = Qt.point(flick.width / 2, flick.height / 2), step = 60
        if (e.text === "+" || e.text === "=") dagView.zoomBy(1.25, c.x, c.y)
        else if (e.text === "-" || e.text === "_") dagView.zoomBy(1 / 1.25, c.x, c.y)
        else if (e.text === "0") { dagView.autoFit = true; dagView.fit() }
        else if (e.key === Qt.Key_Left) dagView.panBy(step, 0)
        else if (e.key === Qt.Key_Right) dagView.panBy(-step, 0)
        else if (e.key === Qt.Key_Up) dagView.panBy(0, step)
        else if (e.key === Qt.Key_Down) dagView.panBy(0, -step)
        else return
        e.accepted = true
    }

    // Opening the view always starts from the whole picture.
    onVisibleChanged: if (visible) { fittedFor = ""; autoFit = true; Qt.callLater(reindex) }
    function fit() {
        if (!dag || dag.width <= 0 || flick.width <= 100) return
        var zx = (flick.width - 48) / dag.width, zy = (flick.height - 48) / dag.height
        zoom = Math.max(minZoom, Math.min(1.5, Math.min(zx, zy)))
        fitZoom = zoom
        // Centred, with a little air around it.
        flick.contentX = -(flick.width - dag.width * zoom) / 2
        flick.contentY = -(flick.height - dag.height * zoom) / 2
        // Time runs left to right: the rightmost op is the newest.
        var best = -1
        for (var i = 0; i < dag.nodes.length; i++)
            if (best < 0 || dag.nodes[i].x > dag.nodes[best].x) best = i
        if (best >= 0) {
            var n = dag.nodes[best]
            var at = screenOf(best)
            nowRing.ping(at.x, at.y, colorOf(n.layer))
        }
    }
    // Zoom by `f` about the viewport point (cx, cy): the drawing under it stays put.
    function zoomBy(f, cx, cy) {
        autoFit = false
        var old = zoom, z = Math.max(minZoom, Math.min(maxZoom, zoom * f))
        if (z === old) return
        var wx = (flick.contentX + cx) / old, wy = (flick.contentY + cy) / old
        zoom = z
        flick.contentX = wx * z - cx
        flick.contentY = wy * z - cy
        clampPan()
    }
    // Pan by a screen delta (positive moves the drawing right/down).
    function panBy(dx, dy) {
        autoFit = false
        flick.contentX -= dx
        flick.contentY -= dy
        clampPan()
    }
    // Keep at least a corner of the drawing in view, so it can't be lost off-screen.
    function clampPan() {
        if (!dag) return
        var keep = 80
        var w = dag.width * zoom, h = dag.height * zoom
        flick.contentX = Math.max(keep - flick.width, Math.min(w - keep, flick.contentX))
        flick.contentY = Math.max(keep - flick.height, Math.min(h - keep, flick.contentY))
    }

    // Where op `i` is on screen (viewport coordinates).
    function screenOf(i) {
        var n = dag.nodes[i]
        return { x: n.x * zoom - flick.contentX, y: n.y * zoom - flick.contentY }
    }
    function hitTest(sx, sy) {
        if (!dag) return -1
        var wx = (flick.contentX + sx) / zoom, wy = (flick.contentY + sy) / zoom
        var nodes = dag.nodes
        for (var i = 0; i < nodes.length; i++) {
            var n = nodes[i]
            if (Math.abs(n.x - wx) <= n.w / 2 + 2 && Math.abs(n.y - wy) <= n.h / 2 + 2)
                return i
        }
        return -1
    }

    // An edge kind's look: colour, width, dash, arrowhead.
    function kindStyle(kind, color) {
        switch (kind) {
        case "pin": return { color: th.dim, width: 0.9, dash: true, head: "vee" }
        case "ref": return { color: color, width: 1.3, dash: false, head: "fill" }
        case "places": return { color: colorOf("placement"), width: 1.3, dash: false, head: "open" }
        default: return { color: color, width: 2.2, dash: false, head: "vee" }
        }
    }
    function edgeStyle(ed) {
        return kindStyle(ed.kind, ed.kind === "opens" ? colorOf(dag.objects[ed.to].layer)
                                                      : colorOf(dag.nodes[ed.from].layer))
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── toolbar: what is shown, and the controls ──────────────────────
        RowLayout {
            Layout.fillWidth: true
            Layout.leftMargin: 20; Layout.rightMargin: 12
            Layout.topMargin: 12; Layout.bottomMargin: 6
            spacing: 10
            Label {
                text: "history"
                color: th.text
                font.family: Qt.application.font.family; font.pixelSize: 14; font.weight: Font.DemiBold
            }
            Label {
                textFormat: Text.PlainText
                Layout.fillWidth: true
                elide: Text.ElideRight
                color: dagView.error !== "" ? th.amber : th.dim
                font.family: Qt.application.font.family; font.pixelSize: 12
                text: dagView.error !== "" ? dagView.error
                      : !dagView.dag ? (dagView.loading ? "drawing…" : "")
                      : dagView.dag.total + " edits"
                        + (dagView.dag.truncated ? " (the first " + dagView.shownOps + " shown)" : "")
                        + (dagView.loading ? " · drawing…" : "")
                HoverHandler { id: statHover }
                ToolTip.visible: statHover.hovered && !!dagView.dag
                ToolTip.delay: 600
                ToolTip.text: dagView.dag ? dagView.dag.edges.length + " links between them, across "
                                            + dagView.dag.objects.length + " objects" : ""
            }
            Repeater {
                model: [{ t: "−", tip: "zoom out  (−, scroll or pinch)", f: function() { dagView.zoomBy(1 / 1.25, flick.width / 2, flick.height / 2) } },
                        { t: "+", tip: "zoom in  (+, scroll, pinch or double-click)", f: function() { dagView.zoomBy(1.25, flick.width / 2, flick.height / 2) } },
                        { t: "fit", tip: "fit to the window  (0)", f: function() { dagView.autoFit = true; dagView.fit() } },
                        { t: "refresh", tip: "reload", f: function() { dagView.refreshRequested() } }]
                delegate: Rectangle {
                    required property var modelData
                    implicitWidth: Math.max(28, toolLabel.implicitWidth + 16)
                    implicitHeight: 28
                    radius: 8
                    color: toolArea.containsMouse ? th.hover : "transparent"
                    Label {
                        textFormat: Text.PlainText
                        id: toolLabel
                        anchors.centerIn: parent
                        text: parent.modelData.t
                        color: toolArea.containsMouse ? th.text : th.textSoft
                        font.family: Qt.application.font.family
                        font.pixelSize: parent.modelData.t.length === 1 ? 16 : 13
                        font.weight: Font.Medium
                    }
                    MouseArea {
                        id: toolArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: parent.modelData.f()
                    }
                    ToolTip.visible: toolArea.containsMouse
                    ToolTip.delay: 600
                    ToolTip.text: modelData.tip
                }
            }
        }

        // ── legend: layers (click to fade), then edge kinds (click to hide) ─
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 20; Layout.rightMargin: 20; Layout.bottomMargin: 10
            spacing: 16
            Repeater {
                model: dagView.layerOrder.filter(function(l) { return (dagView.layerCount[l] || 0) > 0 })
                delegate: Row {
                    id: layerChip
                    required property string modelData
                    readonly property bool off: !!dagView.hidden[modelData]
                    spacing: 6
                    height: 20
                    opacity: off ? 0.35 : 1
                    Rectangle {
                        width: 8; height: 8; radius: 4
                        anchors.verticalCenter: parent.verticalCenter
                        color: dagView.colorOf(layerChip.modelData)
                    }
                    Label {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: layerChip.modelData
                        color: th.textMid
                        font.family: Qt.application.font.family; font.pixelSize: 12
                    }
                    Label {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        text: dagView.layerCount[layerChip.modelData] || 0
                        color: th.dimmer
                        font.family: Qt.application.font.family; font.pixelSize: 12
                    }
                    HoverHandler { id: layerHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler {
                        onTapped: {
                            var h = Object.assign({}, dagView.hidden)
                            h[layerChip.modelData] = !h[layerChip.modelData]
                            dagView.hidden = h
                        }
                    }
                    ToolTip.visible: layerHover.hovered
                    ToolTip.delay: 600
                    ToolTip.text: (dagView.layerInfo[layerChip.modelData] || {}).what || layerChip.modelData
                }
            }
            // The four kinds of link live behind a "?": the graph is the point.
            Rectangle {
                id: edgeHelp
                width: 20; height: 20; radius: 10
                color: helpHover.hovered || edgePop.visible ? th.accentSoft : th.card
                Label { anchors.centerIn: parent; text: "?"; color: helpHover.hovered ? th.accent : th.dim
                        font.family: Qt.application.font.family; font.pixelSize: 12; font.weight: Font.Medium }
                HoverHandler { id: helpHover; cursorShape: Qt.PointingHandCursor }
                TapHandler { onTapped: edgePop.opened ? edgePop.close() : edgePop.open() }
                Popup {
                    id: edgePop
                    y: parent.height + 6
                    padding: 10
                    background: Rectangle { color: th.bg; radius: 8; border.color: th.border }
                    contentItem: Column {
                        spacing: 6
                        Label { text: "links (click to hide)"; color: th.dim
                                font.family: Qt.application.font.family; font.pixelSize: 11 }
                    Repeater {
                        model: dagView.edgeKinds
                        delegate: Row {
                            id: kindChip
                            required property var modelData
                            readonly property bool off: !!dagView.hiddenEdges[modelData.k]
                            spacing: 6
                            height: 20
                            opacity: off ? 0.35 : 1
                            Canvas {
                                // A sample of the edge as drawn.
                                width: 24; height: 10
                                anchors.verticalCenter: parent.verticalCenter
                                property var theme: dagView.th
                                onThemeChanged: requestPaint()
                                onPaint: {
                                    var ctx = getContext("2d")
                                    ctx.reset()
                                    if (!theme) return
                                    var st = dagView.kindStyle(kindChip.modelData.k,
                                                               kindChip.modelData.k === "opens" ? dagView.colorOf("layout") : theme.textSoft)
                                    canvas.strokeEdge(ctx, [[1, 5], [22, 5]], st, 1)
                                }
                            }
                            Label {
                                textFormat: Text.PlainText
                                anchors.verticalCenter: parent.verticalCenter
                                text: kindChip.modelData.t
                                color: th.textMid
                                font.family: Qt.application.font.family; font.pixelSize: 12
                            }
                            HoverHandler { id: kindHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler {
                                onTapped: {
                                    var h = Object.assign({}, dagView.hiddenEdges)
                                    h[kindChip.modelData.k] = !h[kindChip.modelData.k]
                                    dagView.hiddenEdges = h
                                }
                            }
                            ToolTip.visible: kindHover.hovered
                            ToolTip.delay: 600
                            ToolTip.text: kindChip.modelData.what
                        }
                    }
                    }
                }
            }
        }

        Rectangle { Layout.fillWidth: true; height: 1; color: th.border }

        // ── the drawing ───────────────────────────────────────────────────
        Item {
            Layout.fillWidth: true
            Layout.fillHeight: true
            clip: true

            // The viewport: (contentX, contentY) is the drawing point at its top-left corner,
            // in zoomed points. Drag or two-finger scroll pans; pinch, ⌘/ctrl-scroll or a
            // mouse wheel zooms about the pointer; double-click zooms in there.
            Item {
                id: flick
                anchors.fill: parent
                property real contentX: 0
                property real contentY: 0
                onContentXChanged: canvas.requestPaint()
                onContentYChanged: canvas.requestPaint()
                onWidthChanged: { canvas.requestPaint(); if (dagView.autoFit) Qt.callLater(dagView.fit) }
                onHeightChanged: { canvas.requestPaint(); if (dagView.autoFit) Qt.callLater(dagView.fit) }

                MouseArea {
                    id: panArea
                    objectName: "panArea"
                    anchors.fill: parent
                    acceptedButtons: Qt.LeftButton
                    hoverEnabled: true
                    property real lastX: 0
                    property real lastY: 0
                    property bool dragging: false
                    property real pressX: 0
                    property real pressY: 0
                    cursorShape: dragging ? Qt.ClosedHandCursor
                               : dagView.hitTest(mouseX, mouseY) >= 0 ? Qt.PointingHandCursor : Qt.OpenHandCursor
                    onPressed: function(m) {
                        pressX = lastX = m.x; pressY = lastY = m.y; dragging = false
                        dagView.forceActiveFocus()
                    }
                    onPositionChanged: function(m) {
                        if (!pressed) return
                        if (!dragging && Math.hypot(m.x - pressX, m.y - pressY) > 4) dragging = true
                        if (dragging) { dagView.panBy(m.x - lastX, m.y - lastY); lastX = m.x; lastY = m.y }
                    }
                    onReleased: function(m) {
                        if (!dragging) dagView.selected = dagView.hitTest(m.x, m.y)
                        dragging = false
                    }
                    onDoubleClicked: function(m) {
                        if (dagView.hitTest(m.x, m.y) < 0) dagView.zoomBy(2, m.x, m.y)
                    }
                    onWheel: function(w) {
                        var zoomKey = w.modifiers & (Qt.ControlModifier | Qt.MetaModifier)
                        // A trackpad scroll is a gesture (it has a phase): it pans, unless a
                        // zoom key is held. A mouse wheel has no phase: it zooms.
                        var trackpad = w.phase !== Qt.NoScrollPhase
                        var px = w.pixelDelta.x !== 0 || w.pixelDelta.y !== 0
                        if (trackpad && !zoomKey) {
                            if (px) dagView.panBy(w.pixelDelta.x, w.pixelDelta.y)
                            else dagView.panBy(w.angleDelta.x / 8, w.angleDelta.y / 8)
                        } else {
                            var dy = (trackpad && px) ? w.pixelDelta.y / 60 : w.angleDelta.y / 120
                            if (dy !== 0) dagView.zoomBy(Math.pow(1.2, Math.max(-3, Math.min(3, dy))), w.x, w.y)
                        }
                        w.accepted = true
                    }
                }
                // Trackpad pinch (and touch pinch): zoom about the fingers.
                PinchHandler {
                    id: pinch
                    objectName: "pinch"
                    target: null
                    property real lastScale: 1
                    onActiveChanged: lastScale = 1
                    onActiveScaleChanged: {
                        dagView.zoomBy(activeScale / lastScale, centroid.position.x, centroid.position.y)
                        lastScale = activeScale
                    }
                }
            }

            Canvas {
                id: canvas
                anchors.fill: parent
                renderTarget: Canvas.FramebufferObject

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
                            ctx.fillStyle = th.bg
                            ctx.fill()
                            ctx.stroke()
                        }
                    }
                }

                onPaint: {
                    var ctx = getContext("2d")
                    var W = width, H = height
                    ctx.reset()
                    ctx.fillStyle = th.bg
                    ctx.fillRect(0, 0, W, H)
                    var dag = dagView.dag
                    if (!dag) return
                    var z = dagView.zoom, cx = flick.contentX, cy = flick.contentY
                    function sx(x) { return x * z - cx }
                    function sy(y) { return y * z - cy }
                    var nodes = dag.nodes, objs = dag.objects, edges = dag.edges
                    var sel = dagView.selected
                    var near = {}, hotEdge = {}
                    if (sel >= 0) {
                        near[sel] = true
                        var lists = [dagView.outEdges[sel] || [], dagView.inEdges[sel] || []]
                        for (var l = 0; l < 2; l++)
                            for (var q = 0; q < lists[l].length; q++) {
                                var he = edges[lists[l][q]]
                                hotEdge[lists[l][q]] = true
                                near[he.from] = true
                                if (he.kind !== "opens") near[he.to] = true
                            }
                    }
                    function faded(i) { return !!dagView.hidden[nodes[i].layer] || (sel >= 0 && !near[i]) }
                    // Culling, in drawing units.
                    var wx0 = cx / z, wx1 = (cx + W) / z, wy0 = cy / z, wy1 = (cy + H) / z
                    function onScreen(x0, y0, x1, y1) { return x1 >= wx0 && x0 <= wx1 && y1 >= wy0 && y0 <= wy1 }

                    // Object boxes, each labelled at its top left.
                    ctx.font = Math.round(Math.max(8, 11 * Math.min(z, 1.3))) + "px \"" + Qt.application.font.family + "\""
                    ctx.textBaseline = "middle"
                    for (var o = 0; o < objs.length; o++) {
                        var ob = objs[o]
                        if (ob.w === 0 || !onScreen(ob.x, ob.y, ob.x + ob.w, ob.y + ob.h)) continue
                        var col = dagView.colorOf(ob.layer)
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
                        if (z > 0.3) {
                            var t = ob.label
                            var maxc = Math.max(4, Math.floor(ob.w * z / (6.2 * Math.min(z, 1.3))) - 1)
                            if (t.length > maxc) t = t.substring(0, maxc - 1) + "…"
                            ctx.fillText(t, sx(ob.x) + 7, sy(ob.y) + 9 * Math.min(z, 1.3))
                        }
                    }

                    // Edges.
                    for (var e = 0; e < edges.length; e++) {
                        var ed = edges[e]
                        if (dagView.hiddenEdges[ed.kind]) continue
                        var p = ed.path
                        var bx0 = 1e9, by0 = 1e9, bx1 = -1e9, by1 = -1e9
                        for (var k = 0; k < p.length; k += 2) {
                            if (p[k] < bx0) bx0 = p[k]
                            if (p[k] > bx1) bx1 = p[k]
                            if (p[k + 1] < by0) by0 = p[k + 1]
                            if (p[k + 1] > by1) by1 = p[k + 1]
                        }
                        if (!onScreen(bx0, by0, bx1, by1)) continue
                        var pts = []
                        for (k = 0; k < p.length; k += 2) pts.push([sx(p[k]), sy(p[k + 1])])
                        var dim = sel >= 0 ? !hotEdge[e]
                                           : (faded(ed.from) || (ed.kind !== "opens" && faded(ed.to)))
                        ctx.globalAlpha = dim ? 0.08 : (ed.kind === "pin" ? 0.75 : 0.9)
                        strokeEdge(ctx, pts, dagView.edgeStyle(ed), z)
                    }

                    // Nodes: shape by op, the label inside.
                    var showText = z >= 0.45
                    ctx.font = Math.round(9.5 * Math.min(z, 1.5)) + "px \"" + Qt.application.font.family + "\""
                    ctx.textAlign = "center"
                    for (var i = 0; i < nodes.length; i++) {
                        var n = nodes[i]
                        if (!onScreen(n.x - n.w / 2, n.y - n.h / 2, n.x + n.w / 2, n.y + n.h / 2)) continue
                        var c = dagView.colorOf(n.layer)
                        var x = sx(n.x), y = sy(n.y), bw = n.w * z, bh = n.h * z
                        ctx.globalAlpha = faded(i) ? 0.15 : 1
                        ctx.beginPath()
                        if (n.op === "place" || n.op === "put") {
                            // Registers: a tag with pointed ends.
                            var nb = Math.min(bh / 2, bw / 4)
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
                            var maxChars = Math.max(1, Math.floor(bw / (5.9 * Math.min(z, 1.5))))
                            if (label.length > maxChars) label = label.substring(0, Math.max(1, maxChars - 1)) + "…"
                            ctx.fillStyle = hollow ? c : (n.layer === "text" ? th.bg : "#ffffff")
                            ctx.fillText(label, x, y + 0.5)
                        }
                    }
                    ctx.globalAlpha = 1
                }
            }

            // Nothing yet: a little thread and a line.
            Column {
                anchors.centerIn: parent
                spacing: 12
                visible: dagView.error === "" && !dagView.loading
                         && (!dagView.dag || dagView.dag.nodes.length === 0)
                Canvas {
                    anchors.horizontalCenter: parent.horizontalCenter
                    width: 56; height: 12
                    property var theme: dagView.th
                    onThemeChanged: requestPaint()
                    onPaint: {
                        var c = getContext("2d"); c.reset()
                        if (!theme) return
                        c.lineWidth = 1.5; c.lineCap = "round"; c.strokeStyle = theme.handle
                        c.beginPath(); c.moveTo(2, 6)
                        for (var x = 2; x <= 48; x++) c.lineTo(x, 6 + 3 * Math.sin((x - 2) / 44 * 3 * Math.PI))
                        c.stroke()
                        c.fillStyle = theme.accent2
                        c.beginPath(); c.arc(51, 6, 2.5, 0, 2 * Math.PI); c.fill()
                    }
                }
                Label {
                    text: "no edits yet"
                    color: th.dim
                    font.family: Qt.application.font.family; font.pixelSize: 14
                }
            }

            // "Now": one ring around the newest edit when a page is first drawn.
            Rectangle {
                id: nowRing
                property real cx: 0
                property real cy: 0
                property real r: 3
                x: cx - r; y: cy - r; width: 2 * r; height: 2 * r; radius: r
                color: "transparent"; border.width: 1.5
                opacity: 0
                visible: nowAnim.running
                function ping(px, py, c) { cx = px; cy = py; border.color = c; nowAnim.restart() }
                ParallelAnimation {
                    id: nowAnim
                    NumberAnimation { target: nowRing; property: "r"; from: 3; to: 16; duration: 600; easing.type: Easing.OutCubic }
                    NumberAnimation { target: nowRing; property: "opacity"; from: 0.8; to: 0; duration: 600 }
                }
            }

            // ── the selected op ───────────────────────────────────────────
            Rectangle {
                id: inspector
                readonly property var node: dagView.selected >= 0 && !!dagView.dag && dagView.selected < dagView.dag.nodes.length
                                            ? dagView.dag.nodes[dagView.selected] : null
                function count(list, kind) {
                    var n = 0
                    for (var i = 0; i < list.length; i++) if (dagView.dag.edges[list[i]].kind === kind) n++
                    return n
                }
                function leadsTo() {
                    var outs = dagView.outEdges[dagView.selected] || []
                    for (var i = 0; i < outs.length; i++) {
                        var ed = dagView.dag.edges[outs[i]]
                        if (ed.kind === "opens") return "→ " + dagView.dag.objects[ed.to].label
                        if (ed.kind === "places") return "places at a slot in " + dagView.dag.objects[dagView.dag.nodes[ed.to].obj].label
                    }
                    return ""
                }
                visible: node !== null
                anchors.right: parent.right; anchors.bottom: parent.bottom
                anchors.margins: 14
                width: 300
                height: info.implicitHeight + 20
                color: th.bg
                border.color: th.border
                radius: 8
                ColumnLayout {
                    id: info
                    anchors.fill: parent; anchors.margins: 12
                    spacing: 4
                    Row {
                        spacing: 6
                        Rectangle { width: 8; height: 8; radius: 4; anchors.verticalCenter: parent.verticalCenter
                                    color: inspector.node ? dagView.colorOf(inspector.node.layer) : th.text }
                        Label {
                            textFormat: Text.PlainText
                            text: !inspector.node ? ""
                                  : inspector.node.count > 1
                                    ? inspector.node.layer + " · " + (inspector.node.op === "remove"
                                        ? inspector.node.count + " backspaces" : "run of " + inspector.node.count + " inserts")
                                  : inspector.node.layer + " · " + inspector.node.op
                            color: th.textMid
                            font.family: Qt.application.font.family; font.pixelSize: 12; font.weight: Font.Medium
                        }
                    }
                    Label {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        wrapMode: Text.WrapAnywhere
                        text: inspector.node ? inspector.node.label : ""
                        color: th.text
                        font.pixelSize: 13
                    }
                    Label {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        text: inspector.node ? "in " + dagView.dag.objects[inspector.node.obj].label : ""
                        color: th.dim
                        font.family: Qt.application.font.family; font.pixelSize: 12
                    }
                    Label {
                        textFormat: Text.PlainText
                        Layout.fillWidth: true
                        elide: Text.ElideRight
                        visible: text !== ""
                        text: inspector.node ? inspector.leadsTo() : ""
                        color: th.textMid
                        font.family: Qt.application.font.family; font.pixelSize: 12
                    }
                    Label {
                        textFormat: Text.PlainText
                        text: inspector.node ? "id " + inspector.node.id.substring(0, 16) + "…" : ""
                        color: th.dimmer
                        font.family: "Menlo"; font.pixelSize: 10
                    }
                    Label {
                        textFormat: Text.PlainText
                        text: !inspector.node ? ""
                              : "saw " + inspector.count(dagView.outEdges[dagView.selected] || [], "pin") + " · names "
                                + inspector.count(dagView.outEdges[dagView.selected] || [], "ref") + " · "
                                + (dagView.inEdges[dagView.selected] || []).length + " build on it"
                        color: th.dim
                        font.family: Qt.application.font.family; font.pixelSize: 12
                    }
                }
            }
        }
    }
}
