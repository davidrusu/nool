import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import "DagPaint.js" as Paint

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

    readonly property var edgeKinds: [
        { k: "pin", t: "saw", what: "dashed: what the author had seen when they made the edit" },
        { k: "ref", t: "names", what: "solid: what the edit points at (anchor, target, overwrites)" },
        { k: "places", t: "places", what: "open head: the layout slot a block is placed in" },
        { k: "opens", t: "opens", what: "bold: the object a slot, embed or comment leads to" }
    ]
    function colorOf(layer) { return Paint.colorOf(layer, light) }

    property var hidden: ({})
    property var hiddenEdges: ({})
    property alias zoom: flick.zoom
    property alias autoFit: flick.autoFit
    property int selected: -1
    // The page last fitted: a new page fits, a refresh of the same one keeps the view.
    property string fittedFor: ""
    // Ops the drawn nodes stand for (runs count each op).
    property int shownOps: 0

    // The DAG as it is painted (DagPaint.js `plain`).
    property var drawn: null
    // Per node: its edges (indices into dag.edges), out (its deps) and in.
    property var outEdges: []
    property var inEdges: []
    property var layerCount: ({})
    readonly property var usedLayers: Paint.layerOrder.filter(function(l) { return (layerCount[l] || 0) > 0 })

    onDagChanged: reindex()
    onHiddenChanged: canvas.refresh()
    onHiddenEdgesChanged: canvas.refresh()
    onSelectedChanged: canvas.refresh()
    onThChanged: canvas.refresh()

    function reindex() {
        var outs = [], ins = [], counts = {}, ops = 0
        if (dag && dag.nodes) {
            drawn = Paint.plain(dag)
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
            drawn = null
            selected = -1
        }
        outEdges = outs; inEdges = ins; layerCount = counts; shownOps = ops
        var page = dag && dag.objects.length ? dag.objects[0].obj : ""
        if (page !== "" && page !== fittedFor) {
            fittedFor = page
            autoFit = true
        }
        if (autoFit) Qt.callLater(fit)
        canvas.refresh()
    }

    Keys.onPressed: function(e) {
        if (e.text === "0") { autoFit = true; fit() }
        else if (!flick.key(e)) return
        e.accepted = true
    }

    // Opening the view always starts from the whole picture.
    onVisibleChanged: if (visible) { fittedFor = ""; autoFit = true; Qt.callLater(reindex) }
    function fit() {
        if (!dag || dag.width <= 0 || flick.width <= 100) return
        flick.show(0, 0, dag.width, dag.height, 1.5)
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
    function zoomBy(f, cx, cy) { flick.zoomBy(f, cx, cy) }
    function panBy(dx, dy) { flick.panBy(dx, dy) }

    // Where op `i` is on screen (viewport coordinates).
    function screenOf(i) {
        var n = dag.nodes[i]
        return { x: n.x * zoom - flick.contentX, y: n.y * zoom - flick.contentY }
    }
    function hitTest(sx, sy) {
        if (!drawn) return -1
        var wx = (flick.contentX + sx) / zoom, wy = (flick.contentY + sy) / zoom
        var nodes = drawn.nodes
        for (var i = 0; i < nodes.length; i++) {
            var n = nodes[i]
            if (Math.abs(n.x - wx) <= n.w / 2 + 2 && Math.abs(n.y - wy) <= n.h / 2 + 2)
                return i
        }
        return -1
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
                text: "DAG"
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
                delegate: DagButton {
                    required property var modelData
                    th: dagView.th; text: modelData.t; tip: modelData.tip
                    onClicked: modelData.f()
                }
            }
        }

        // ── legend: layers (click to fade), then edge kinds (click to hide) ─
        Flow {
            Layout.fillWidth: true
            Layout.leftMargin: 20; Layout.rightMargin: 20; Layout.bottomMargin: 10
            spacing: 16
            Repeater {
                model: dagView.usedLayers
                delegate: DagLayerChip {
                    th: dagView.th; light: dagView.light
                    count: dagView.layerCount[modelData] || 0
                    off: !!dagView.hidden[modelData]
                    onToggled: {
                        var h = Object.assign({}, dagView.hidden)
                        h[modelData] = !h[modelData]
                        dagView.hidden = h
                    }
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
                                    var st = Paint.kindStyle(kindChip.modelData.k,
                                                               kindChip.modelData.k === "opens" ? dagView.colorOf("layout") : theme.textSoft, theme, dagView.light)
                                    Paint.strokeEdge(ctx, [[1, 5], [22, 5]], st, 1)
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

            PanZoom {
                id: flick
                anchors.fill: parent
                worldW: dagView.dag ? dagView.dag.width : 0
                worldH: dagView.dag ? dagView.dag.height : 0
                hitTest: dagView.hitTest
                onPressed: dagView.forceActiveFocus()
                onTapped: function(x, y) { dagView.selected = dagView.hitTest(x, y) }
                onDoubleTapped: function(x, y) { if (dagView.hitTest(x, y) < 0) zoomBy(2, x, y) }
                onWidthChanged: { if (autoFit) Qt.callLater(dagView.fit) }
                onHeightChanged: { if (autoFit) Qt.callLater(dagView.fit) }
            }

            ViewCanvas {
                id: canvas
                objectName: "dagCanvas"
                view: flick
                draw: function(ctx, d) {
                    ctx.fillStyle = th.bg
                    ctx.fillRect(0, 0, width, height)
                    if (!dagView.drawn) return
                    Paint.paint(ctx, dagView.drawn, {
                        z: d.z, cx: d.cx, cy: d.cy, w: d.w, h: d.h,
                        th: th, light: dagView.light, font: Qt.application.font.family, sel: dagView.selected,
                        outEdges: dagView.outEdges, inEdges: dagView.inEdges,
                        hidden: dagView.hidden, hiddenEdges: dagView.hiddenEdges
                    })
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
