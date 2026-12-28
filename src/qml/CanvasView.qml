import QtQuick
import "Emacs.js" as Emacs
import QtQuick.Controls
import QtQuick.Effects
import QtQuick.Shapes

// The canvas: the space as boards of cards. Zoom out of a document and it is a card on a
// board; boards nest like folders (a strict tree), and a document may also sit on other
// boards ("also on"). Zoom into a card far enough and it clicks into the editor.
//
// Geometry. Every board has its own inner plane (canvas units, where its children sit at
// their x, y); on its parent it shows as a card scaled by `s` (it fits about two cards'
// width). Everything is laid out once per read into world coordinates (`wx`, `wy`, scale
// `ws`) and drawn flat: one world item carries the camera (x, y, scale), so zooming and
// panning move three numbers. Cards switch what they show (dot, far, mid, near) at fixed
// on-screen sizes, so a zoom rebuilds a card's contents only when it crosses a threshold.
//
// Resting levels: root, board, card close-up, editor. A zoom gesture that ends between
// levels settles on the nearest. Esc and Cmd+minus go up exactly one level; Cmd+plus down.
//
// Nothing animates while idle: the only animations are the camera moves and the
// card<->editor lens, both started by the user.
Item {
    id: cv
    focus: true
    clip: true

    // ── in ────────────────────────────────────────────────────────────────
    property bool light: true
    property string proseFont: Qt.application.font.family
    property var fields: null  // FieldKeys
    // NoolView's backend helper: call(method, args, onOk, onErr) queued, direct(...) for reads.
    property var hub: null
    property bool ready: false
    property bool active: false
    property bool bare: false  // the path is in the bar above (SideBar.qml)
    property string space: ""
    // The root board is the space itself, so it goes by the space's name.
    readonly property string rootName: space !== "" ? space.split("~")[0] : "Root"
    property string currentPage: ""
    // The page list (page_row maps): what the canvas shows when the hub has no canvas yet.
    property var pageRows: []
    property var presence: []
    property var tintFor: function(name) { return cv.accent }
    // An artifact's displayable URL, "" until it has loaded; `imageRev` says when to ask again.
    property var imageFor: function(artifact) { return "" }
    // What a Typst document looks like (Faces.qml).
    property var faces: null
    property int imageRev: 0

    // ── out ───────────────────────────────────────────────────────────────
    // A document card is being opened: open the page now (the lens covers the swap).
    signal enterDoc(string obj)
    signal openBeside(var row)  // with Shift: on the other side of the window
    // The lens has filled the view: show the editor.
    signal editorReached()
    signal leaving()  // for another place on it
    signal notify(string message)

    // ── look ──────────────────────────────────────────────────────────────
    // Boards are folders (a warm wash, a name tab, no outline); documents are paper cards
    // (a hairline, almost no shadow). The chrome is grey text with no boxes. Clay is
    // rare (the current step, a drag); teal means "this needs a person". All opaque.
    readonly property color bg: light ? "#ffffff" : "#141312"
    readonly property color fg: light ? "#17171a" : "#f0ede8"
    readonly property color muted: light ? "#6a635a" : "#aba399"
    readonly property color line: light ? "#ece8e2" : "#2e2b28"
    readonly property color line2: light ? "#dad5cd" : "#403b36"
    readonly property color soft: light ? "#f8f5f1" : "#1d1b19"
    readonly property color outside: light ? "#f6f3ee" : "#0c0b0a"
    readonly property color wash1: light ? "#faf7f2" : "#23211e"
    readonly property color wash2: light ? "#f3ede4" : "#2d2a27"
    readonly property color wash3: light ? "#ebe3d7" : "#373430"
    readonly property color wash4: light ? "#e5dccf" : "#403c38"
    readonly property color wash5: light ? "#dfd5c7" : "#49453f"
    // How many boards deep the board in view shows, cards and all.
    readonly property int depthShown: 5
    readonly property color cardLine: light ? "#e9e4dc" : "#3d3935"
    readonly property color hoverLine: light ? "#b9b2a8" : "#6a645d"
    readonly property color bar: light ? "#d9d3ca" : "#403a34"
    readonly property color barH: light ? "#8f887e" : "#857c72"
    readonly property color accent: light ? "#a0422d" : "#ed8b75"
    readonly property color accentInk: light ? "#ffffff" : "#141312"
    readonly property color flag: light ? "#0f8478" : "#3fc4b3"
    readonly property color flagInk: light ? "#ffffff" : "#141312"
    readonly property color flagText: light ? "#0c6b63" : "#5fd6c6"
    readonly property color flagWash: light ? "#e4f5f2" : "#0f2826"
    readonly property color flagLine: light ? "#9fd6cd" : "#1f5a55"
    // Shadows: the resting card's (a 1px drop) and the lifted card's (a soft blur).
    readonly property color shadowRest: light ? Qt.rgba(60 / 255, 40 / 255, 20 / 255, 0.05) : Qt.rgba(0, 0, 0, 0.4)
    readonly property color shadowNear: light ? Qt.rgba(60 / 255, 40 / 255, 20 / 255, 0.06) : Qt.rgba(0, 0, 0, 0.4)
    readonly property color shadowLift: light ? Qt.rgba(60 / 255, 40 / 255, 20 / 255, 0.3) : Qt.rgba(0, 0, 0, 0.8)
    function washOf(lvl) { return lvl <= 1 ? wash1 : lvl === 2 ? wash2 : lvl === 3 ? wash3 : lvl === 4 ? wash4 : wash5 }
    // A card's corner, in card units: about 11px on screen far, 14 mid, 20 close up.
    function cardRadius(px) { return Math.min(40, Math.max(16, 13 / px)) }

    // ── geometry constants (canvas units) ─────────────────────────────────
    readonly property int cardW: 480
    readonly property int cardH: 560
    readonly property int pad: 80
    readonly property int gap: 80
    // Extra room above a row of boards, for their name tabs.
    readonly property int tabRoom: 60
    // A board card fits in this box on its parent.
    readonly property int boardFootW: 1040
    readonly property int boardFootH: 760
    readonly property int minBoardW: 640
    readonly property int minBoardH: 480
    // Screen padding when fitting a board: room for the path above and the zoom bar below.
    readonly property var fitPad: ({ l: 28, r: historyOpen ? 328 : 28, t: 64, b: 64 })
    // The scale (screen px per card unit) at which a card rests close up; past 1.3x of it
    // the card clicks into the editor.
    readonly property real closeK: Math.max(0.2, Math.min(1.2, (height - 120) / cardH, (width - 80) / cardW))
    readonly property real clickK: closeK * 1.3

    // ── state ─────────────────────────────────────────────────────────────
    property var model: null          // { root, nodes } as read (plain JS)
    property bool locked: false       // it has a key this Nool lacks
    property bool readOnly: false     // the space is not this Nool's to change
    property bool live: false         // read from the hub's canvas (else from the page list)
    property bool loading: false
    property bool loadAgain: false
    property bool everLoaded: false
    property string note: ""          // why the canvas is limited, if it is
    property string rootId: ""
    property var boards: ({})         // obj -> board geometry
    property var byKey: ({})          // placement key -> card geometry
    property var homeKeys: ({})       // doc obj -> its home placement key
    property var keysOf: ({})         // doc obj -> every placement key
    property var boardItems: []
    property var cardItems: []
    // The drawn boards and cards: one lasting item per key, so a change moves what is there
    // instead of making everything anew. A slot's `rev` steps when its entry below changes.
    property var boardOf: ({})        // obj -> its boardItems entry
    property var cardOf: ({})         // key -> its cardItems entry
    ListModel { id: boardSlots }
    ListModel { id: cardSlots }
    // A drop just landed: what it moves glides to its place.
    property bool settling: false
    Timer { id: settleTimer; interval: 220; onTriggered: cv.settling = false }
    property var flagItems: []
    property var localPos: ({})       // page-list mode: positions kept for this session
    property int docCount: 0

    // Camera: world = (screen - t) / zoom.
    property real zoom: 1
    property real tx: 0
    property real ty: 0
    property bool camSet: false
    // What the zoom buttons and Esc aim at.
    property string focusKey: ""
    // Chrome, recomputed after camera moves (at most once per frame).
    property int level: 0
    property int curDepth: 0
    property string curBoard: ""
    property var crumbs: []
    // The card close up (level 2), if any; the boards the current board sits in.
    property string closeKey: ""
    readonly property var curAnc: boards[curBoard] && boards[curBoard].anc ? boards[curBoard].anc : []
    // Exactly two boards in a loop are each other's partners: they get one flag row (under
    // the left one), left board first. More than two: a row each.
    readonly property var loopPair: {
        var out = []
        for (var i = 0; i < flagItems.length; i++) {
            var f = flagItems[i]
            if (f.board && f.looped && boards[f.obj] && boards[f.obj].ws !== undefined) out.push(f)
        }
        if (out.length !== 2) return null
        return boards[out[0].obj].fx <= boards[out[1].obj].fx ? out : [out[1], out[0]]
    }
    // The node a history row under the pointer refers to: ringed on the canvas.
    property string histHover: ""

    // A card or board being dragged: its key, the board subtree that moves with it, and
    // the offset in world units.
    property string dragKey: ""
    property string dragRoot: ""
    property real dragDx: 0
    property real dragDy: 0
    property string dropTarget: ""
    property var pendingModel: null
    // Moves show at once; a read that started before the hub had them all would undo them, so
    // it is dropped (each gesture asks for a new one when it is done).
    property int gesturesOut: 0
    property int gestureSeq: 0
    Timer { id: gestureLimit; interval: 8000; onTriggered: { cv.gesturesOut = 0; cv.requestRefresh() } }

    // Arriving from the editor before the first read: where to land.
    property string arrivePage: ""
    // Something just made: open it (doc) or name it (board) once the read shows it.
    property string pendingOpen: ""
    property string pendingName: ""
    // What an undo changed: ringed, and in view.
    property string pendingShow: ""

    property bool historyOpen: false
    property var historyEntries: []
    property bool historyLoading: false
    property string historyError: ""

    // The pointer over the surface, for "+ at the pointer".
    property real pointerX: width / 2
    property real pointerY: height / 2

    onActiveChanged: {
        if (active) {
            refresh()
            forceActiveFocus()
        } else {
            stopCam()
            historyOpen = false
        }
    }
    onSpaceChanged: {
        model = null
        everLoaded = false
        camSet = false
        localPos = ({})
        historyEntries = []
        rebuild()
        if (active) refresh()
    }
    onPageRowsChanged: if (!live) Qt.callLater(fallbackModel)
    onWidthChanged: resized()
    onHeightChanged: resized()
    // The view rests on a described place (root, a board, a card) until a pan or zoom by
    // hand: a new size (the first layout, a resized window) frames that place again.
    property var restView: null
    Timer { id: resizeTimer; interval: 30; onTriggered: cv.reframe() }
    function resized() { Qt.callLater(moved); if (!camSet) Qt.callLater(fitAuto); else resizeTimer.restart() }
    function reframe() {
        if (!restView || !boards[rootId] || dragKey !== "" || lens.visible || camAnim.running) return
        setCam(resolve(restView), restView)
        updateChrome()
    }
    onZoomChanged: Qt.callLater(moved)
    onTxChanged: Qt.callLater(moved)
    onTyChanged: Qt.callLater(moved)
    function moved() { look(); updateChrome() }
    onHistoryOpenChanged: { if (historyOpen) loadHistory(); else histHover = "" }

    // ── reading ───────────────────────────────────────────────────────────
    // A change event only restarts this timer: reads never run inside event callbacks.
    function requestRefresh() { if (active) refreshTimer.restart() }
    Timer { id: refreshTimer; interval: 120; onTriggered: cv.refresh() }

    function refresh() {
        if (!active || !ready || !hub || space === "")
            return
        if (loading) { loadAgain = true; return }
        loading = true
        var seq = gestureSeq
        hub.direct("read_canvas", {}, function(r) {
            live = true
            note = ""
            if (gesturesOut === 0 && seq !== gestureSeq) loadAgain = true
            else if (gesturesOut === 0) setModel(r && r.canvas ? plainCanvas(r.canvas) : null)
            readDone()
        }, function(e) {
            // An older hub: show the page list as boards and documents.
            live = false
            note = "Showing pages only: this hub cannot store board layouts yet."
            fallbackModel()
            readDone()
        })
        if (historyOpen) loadHistory()
    }
    function readDone() {
        loading = false
        everLoaded = true
        if (loadAgain) { loadAgain = false; refreshTimer.restart() }
    }
    // The bridge's maps and lists as plain JS, converted once.
    function plainCanvas(c) {
        var nodes = []
        var src = c.nodes || []
        for (var i = 0; i < src.length; i++) {
            var n = src[i], o = {}
            for (var k in n) o[k] = n[k]
            o.refs = plainList(n.refs)
            o.outline = plainList(n.outline)
            nodes.push(o)
        }
        return { root: c.root || "", nodes: nodes }
    }
    function plainList(xs) {
        var out = []
        if (!xs) return out
        for (var i = 0; i < xs.length; i++) {
            var x = xs[i], o = {}
            for (var k in x) o[k] = x[k]
            if (x.children) o.children = plainList(x.children)
            out.push(o)
        }
        return out
    }
    function fallbackModel() {
        if (live) return
        var rows = pageRows || []
        var nodes = [], root = ""
        var n = rows.length !== undefined ? rows.length : (rows.count || 0)
        for (var i = 0; i < n; i++) {
            var r = rows[i]
            if (!r) continue
            if (r.depth === 0 && !r.orphan && r.parent) root = r.parent
            nodes.push({ obj: r.obj, origin: r.origin, title: r.title || "", kind: "doc",
                         parent: r.orphan ? "" : (r.parent || ""), pos_conflict: false,
                         conflicted: !!r.conflicted, orphan: !!r.orphan, refs: [], outline: [],
                         blocks: 0, comments: 0 })
        }
        setModel({ root: root || "root", nodes: nodes })
    }
    function setModel(m) {
        if (dragKey !== "") { pendingModel = m; return }
        // Read again and nothing changed, as on the way back from a page: laid out already.
        if (m && model && rootId !== "" && JSON.stringify(m) === JSON.stringify(model)) { afterBuild(); return }
        model = m
        rebuild()
    }

    // ── layout ────────────────────────────────────────────────────────────
    function isNum(v) { return typeof v === "number" && isFinite(v) }
    // A stored position, or none: the hub's auto-layout slots (320 x 240 apart) are tighter
    // than a card (480 x 560), so unplaced cards are laid out here instead (a grid in child
    // order, below anything placed by hand).
    function posX(n) { return n.placed === false ? undefined : n.x }
    function posY(n) { return n.placed === false ? undefined : n.y }

    // Make `slots` show `items` in order, by `id`. Returns the entries by id; those of items
    // just taken away stay one more round, for delegates on their way out.
    function syncSlots(slots, before, items, id) {
        var of = {}, i, j, k
        for (i = 0; i < slots.count; i++) { k = slots.get(i).key; of[k] = before[k] }
        for (i = 0; i < items.length; i++) {
            k = items[i][id]
            if (id === "obj") {
                var all = JSON.stringify(items[i])
                if (of[k] && of[k].all === all) items[i] = of[k]
                else items[i].all = all
            }
            of[k] = items[i]
        }
        if (id === "obj") boardOf = of
        else cardOf = of
        for (i = 0; i < items.length; i++) {
            k = items[i][id]
            for (j = i; j < slots.count && slots.get(j).key !== k; j++) {}
            if (j >= slots.count) slots.insert(i, { key: k, rev: 0 })
            else {
                if (j !== i) slots.move(j, i, 1)
                if (before[k] !== items[i]) slots.setProperty(i, "rev", slots.get(i).rev + 1)
            }
        }
        if (slots.count > items.length) slots.remove(items.length, slots.count - items.length)
        return of
    }
    function rebuild() {
        var m = model
        var bds = {}, keys = {}, homes = {}, kOf = {}, bItems = [], cItems = [], flags = []
        var docs = 0
        if (!m) {
            boards = bds; byKey = keys; homeKeys = homes; keysOf = kOf
            boardItems = bItems; cardItems = cItems; flagItems = flags; rootId = ""; docCount = 0
            boardSlots.clear(); cardSlots.clear(); boardOf = ({}); cardOf = ({})
            return
        }
        var root = m.root || "root"
        var byObj = {}, i, n
        for (i = 0; i < m.nodes.length; i++) byObj[m.nodes[i].obj] = m.nodes[i]
        var hasKids = {}
        for (i = 0; i < m.nodes.length; i++) {
            n = m.nodes[i]
            if (n.parent && n.parent !== root && byObj[n.parent]) hasKids[n.parent] = true
        }
        function isBoard(n) { return n.kind === "board" || hasKids[n.obj] === true }
        function homeOf(n) {
            if (n.parent && n.parent !== root && byObj[n.parent]) return n.parent
            return root
        }
        bds[root] = { obj: root, title: rootName, parent: "", node: null, kids: [], docs: 0, subs: 0 }
        for (i = 0; i < m.nodes.length; i++) {
            n = m.nodes[i]
            if (isBoard(n))
                bds[n.obj] = { obj: n.obj, title: n.title || "Untitled board", parent: homeOf(n), node: n,
                               kids: [], docs: 0, subs: 0 }
        }
        // Each board's children, in child order. A legacy page with subpages is a board, and
        // its own text is a document card on it.
        for (i = 0; i < m.nodes.length; i++) {
            n = m.nodes[i]
            var home = homeOf(n)
            if (bds[n.obj]) {
                bds[home].kids.push({ type: "board", key: "board:" + n.obj, obj: n.obj, node: n,
                                      x: posX(n), y: posY(n) })
                bds[home].subs++
                if (n.kind !== "board" || n.body === true)
                    bds[n.obj].kids.unshift({ type: "doc", key: n.obj + "#notes", obj: n.obj, node: n,
                                              notes: true })
                continue
            }
            docs++
            bds[home].kids.push({ type: "doc", key: n.obj, obj: n.obj, node: n, x: posX(n), y: posY(n) })
            bds[home].docs++
            var refs = n.refs || []
            for (var j = 0; j < refs.length; j++) {
                var rb = refs[j].board
                if (!bds[rb] || rb === home) continue
                bds[rb].kids.push({ type: "doc", key: n.obj + "@" + rb, obj: n.obj, node: n,
                                    x: refs[j].x, y: refs[j].y, ref: true })
                bds[rb].docs++
            }
        }
        // Positions kept locally (page-list mode) win over auto-layout.
        if (!live) {
            for (var bk in bds) {
                var ks = bds[bk].kids
                for (i = 0; i < ks.length; i++) {
                    var lp = localPos[ks[i].key]
                    if (lp) { ks[i].x = lp.x; ks[i].y = lp.y }
                }
            }
        }

        // No two children of a board overlap. Stored positions are wishes: in a fixed order
        // (placed by hand first, top to bottom, then left to right, ties by id; then the grid),
        // each child takes its wish unless that overlaps one already settled, and then steps
        // right or down past it, whichever is the shorter step. Steps only go right or down,
        // so it ends; every peer computes it from the same synced state, so everyone sees the
        // same layout and nothing is written back. A board that grows pushes its neighbours.
        function unoverlap(ks) {
            var order = ks.slice().sort(function(a, b) {
                if (a.placed !== b.placed) return a.placed ? -1 : 1
                if (!a.placed) return ks.indexOf(a) - ks.indexOf(b)
                if (a.y !== b.y) return a.y - b.y
                if (a.x !== b.x) return a.x - b.x
                return a.key < b.key ? -1 : a.key > b.key ? 1 : 0
            })
            var done = [], m = gap / 2
            for (var i = 0; i < order.length; i++) {
                var c = order[i]
                for (var guard = 0; guard < 4 * order.length + 4; guard++) {
                    var hit = null
                    for (var j = 0; j < done.length; j++) {
                        var o = done[j]
                        if (c.x < o.x + o.w + m && o.x < c.x + c.w + m &&
                            c.y < o.y + o.h + m && o.y < c.y + c.h + m) { hit = o; break }
                    }
                    if (!hit) break
                    var dx = hit.x + hit.w + m - c.x, dy = hit.y + hit.h + m - c.y
                    if (dx < dy) c.x += dx
                    else c.y += dy
                }
                done.push(c)
            }
        }

        // Auto-layout: documents as a grid in child order, boards (in child order) as a
        // block beside it or under it; of every grid width and placement, the one whose
        // extent best fills `aspect` (width / height), so the board's content is shown as
        // large as it can be. Ties go to the earlier (narrower) choice.
        function shelf(items, cols, vgap) {  // rows of `cols`, each row as tall as its tallest
            var w = 0, h = 0, rowH = 0, x = 0, out = []
            for (var i = 0; i < items.length; i++) {
                if (i > 0 && i % cols === 0) { h += rowH + vgap; rowH = 0; x = 0 }
                out.push({ x: x, y: h })
                x += items[i].w + gap
                w = Math.max(w, x - gap)
                rowH = Math.max(rowH, items[i].h)
            }
            return { w: w, h: items.length ? h + rowH : 0, at: out }
        }
        // Boards differ in size, so they go in columns: each, in child order, to the
        // shortest column so far; a column is as wide as its widest board.
        function masonry(items, cols, vgap) {
            var colH = [], colW = [], col = [], i, c
            for (c = 0; c < cols; c++) { colH.push(0); colW.push(0) }
            for (i = 0; i < items.length; i++) {
                var best = 0
                for (c = 1; c < cols; c++) if (colH[c] < colH[best] - 0.5) best = c
                col.push({ c: best, y: colH[best] })
                colH[best] += items[i].h + vgap
                colW[best] = Math.max(colW[best], items[i].w)
            }
            var xs = [], x = 0, used = 0
            for (c = 0; c < cols; c++) { xs.push(x); if (colW[c] > 0) { x += colW[c] + gap; used = x - gap } }
            var h = 0, out = []
            for (c = 0; c < cols; c++) if (colH[c] > 0) h = Math.max(h, colH[c] - vgap)
            for (i = 0; i < items.length; i++) out.push({ x: xs[col[i].c], y: col[i].y })
            return { w: used, h: h, at: out }
        }
        function pack(items, x0, y0, aspect) {
            if (items.length === 0) return
            var ds = items.filter(function(c) { return c.type !== "board" })
            var bs = items.filter(function(c) { return c.type === "board" })
            var best = null
            for (var dc = 1; dc <= Math.max(1, Math.min(ds.length, 8)); dc++) {
                var D = shelf(ds, dc, gap)
                for (var bc = 1; bc <= Math.max(1, Math.min(bs.length, 6)); bc++) {
                    var B = masonry(bs, bc, gap + tabRoom)
                    for (var side = 0; side < 2; side++) {
                        if (side === 1 && (ds.length === 0 || bs.length === 0)) continue
                        var beside = side === 0 && ds.length > 0 && bs.length > 0
                        var w = beside ? D.w + gap + B.w : Math.max(D.w, B.w)
                        var h = beside ? Math.max(D.h, B.h) : D.h + (ds.length && bs.length ? gap + tabRoom : 0) + B.h
                        var fit = Math.min(aspect / w, 1 / h)
                        if (!best || fit > best.fit * 1.0001)
                            best = { fit: fit, D: D, B: B, bx: beside ? D.w + gap : 0,
                                     by: beside || ds.length === 0 ? 0 : D.h + gap + tabRoom }
                    }
                }
            }
            for (var i = 0; i < ds.length; i++) { ds[i].x = x0 + best.D.at[i].x; ds[i].y = y0 + best.D.at[i].y }
            for (i = 0; i < bs.length; i++) { bs[i].x = x0 + best.bx + best.B.at[i].x; bs[i].y = y0 + best.by + best.B.at[i].y }
        }

        // Bottom-up: each board's inner extent, and its children's places (a missing
        // position is a grid in child order, below anything placed by hand).
        var seen = {}
        function measure(bid) {
            var b = bds[bid]
            if (b.g) return b.g
            if (seen[bid]) return { ox: 0, oy: 0, iw: minBoardW, ih: minBoardH }
            seen[bid] = true
            var ks = b.kids, c, k
            for (k = 0; k < ks.length; k++) {
                c = ks[k]
                if (c.type === "board") {
                    var g = measure(c.obj)
                    c.s = Math.min(boardFootW / g.iw, boardFootH / g.ih, 0.6)
                    bds[c.obj].s = c.s
                    c.w = g.iw * c.s
                    c.h = g.ih * c.s
                } else {
                    c.w = cardW
                    c.h = cardH
                }
                c.placed = isNum(c.x) && isNum(c.y)
            }
            // Children without a stored place are packed into the shape the board is shown at
            // (the root: a wide screen). Those placed by hand keep their slot in the packing,
            // empty, so moving one card leaves the others where they are.
            var aspect = bid === root ? 1.6 : boardFootW / boardFootH
            var hand = ks.filter(function(c) { return c.placed })
                         .map(function(c) { return { c: c, x: c.x, y: c.y } })
            pack(ks, pad, pad, aspect)
            for (k = 0; k < hand.length; k++) { hand[k].c.x = hand[k].x; hand[k].c.y = hand[k].y }
            unoverlap(ks)
            var x0 = 0, y0 = 0, x1 = minBoardW, y1 = minBoardH
            for (k = 0; k < ks.length; k++) {
                c = ks[k]
                x0 = Math.min(x0, c.x - pad); y0 = Math.min(y0, c.y - pad)
                x1 = Math.max(x1, c.x + c.w + pad); y1 = Math.max(y1, c.y + c.h + pad)
            }
            b.g = { ox: x0, oy: y0, iw: x1 - x0, ih: y1 - y0 }
            return b.g
        }
        measure(root)

        // Top-down: world places. `ox`, `oy` is the board's inner origin in the world.
        function place(bid, ox, oy, ws, depth, anc) {
            var b = bds[bid]
            var g = measure(bid)
            b.ox = ox; b.oy = oy; b.ws = ws; b.depth = depth; b.anc = anc
            b.fx = ox + g.ox * ws; b.fy = oy + g.oy * ws
            b.fw = g.iw * ws; b.fh = g.ih * ws
            b.title = b.title || rootName
            var n = b.node
            bItems.push({ obj: bid, title: b.title, depth: depth, wx: b.fx, wy: b.fy, w: g.iw, h: g.ih,
                          ws: ws, s: b.s || 1, anc: anc, docs: b.docs, subs: b.subs, root: bid === root, empty: b.kids.length === 0,
                          conflicted: n ? !!n.conflicted : false, orphan: n ? !!(n.orphan || n.looped) : false })
            if (n && (n.conflicted || n.orphan || n.looped))
                flags.push({ obj: bid, title: b.title, board: true, conflicted: !!n.conflicted,
                             orphan: !!(n.orphan || n.looped), looped: !!n.looped, parent: b.parent })
            var inner = anc.concat([bid]), k, c
            for (k = 0; k < b.kids.length; k++) {
                c = b.kids[k]
                if (c.type !== "doc") continue
                var cn = c.node
                var p = { key: c.key, obj: c.obj, board: bid, ref: !!c.ref, notes: !!c.notes,
                          lx: c.x, ly: c.y, wx: ox + c.x * ws, wy: oy + c.y * ws, ws: ws, depth: depth + 1,
                          anc: inner,
                          title: c.notes ? (cn.title || "Untitled") + " notes" : (cn.title || "Untitled"),
                          outline: cn.outline || [], blocks: cn.blocks || 0, comments: cn.comments || 0,
                          set: c.notes ? "" : cn.set || "",
                          also: (cn.refs || []).length, posConflict: !!cn.pos_conflict,
                          conflicted: !c.ref && !c.notes && !!cn.conflicted,
                          orphan: !c.ref && !c.notes && !!(cn.orphan || cn.looped) }
                // Unchanged since the last read: the same object, so nothing drawn from it stirs.
                var old = cardOf[p.key], text = JSON.stringify(p.outline), all = JSON.stringify(p)
                if (old && old.all === all) {
                    p = old
                } else {
                    var kept = old && old.text === text
                    p.bars = kept ? old.bars : barsOf(p.outline)
                    p.heads = kept ? old.heads : headsOf(p.outline)
                    p.lines = kept ? old.lines : linesOf(p.outline)
                    p.pictured = text.indexOf('"kind":"img"') >= 0
                    p.text = text
                    p.all = all
                }
                cItems.push(p)
                keys[p.key] = p
                if (!c.ref) homes[c.obj] = homes[c.obj] || p.key
                ;(kOf[c.obj] = kOf[c.obj] || []).push(p.key)
                if (p.conflicted || p.orphan)
                    flags.push({ obj: c.obj, key: p.key, title: p.title, board: false,
                                 conflicted: p.conflicted, orphan: p.orphan, parent: bid })
            }
            for (k = 0; k < b.kids.length; k++) {
                c = b.kids[k]
                if (c.type !== "board" || bds[c.obj].ws !== undefined) continue
                var cg = measure(c.obj)
                var cws = ws * c.s
                place(c.obj, ox + c.x * ws - cg.ox * cws, oy + c.y * ws - cg.oy * cws, cws, depth + 1, inner)
                bds[c.obj].lx = c.x; bds[c.obj].ly = c.y
            }
        }
        place(root, 0, 0, 1, 0, [])

        // The board in view stays put on screen, also when it grew and so is drawn smaller.
        var was = boards[curBoard], now = bds[curBoard]
        if (camSet && !camAnim.running && was && now && was.ws !== undefined && now.ws !== undefined
                && (was.ws !== now.ws || was.ox !== now.ox || was.oy !== now.oy)) {
            settling = false
            var z = zoom * was.ws / now.ws
            tx += was.ox * zoom - now.ox * z
            ty += was.oy * zoom - now.oy * z
            zoom = z
        }

        rootId = root
        boards = bds
        byKey = keys
        homeKeys = homes
        keysOf = kOf
        boardItems = bItems
        cardItems = cItems
        boardOf = syncSlots(boardSlots, boardOf, bItems, "obj")
        cardOf = syncSlots(cardSlots, cardOf, cItems, "key")
        flagItems = flags
        docCount = docs
        afterBuild()
    }

    // ── cards with pictures ──
    // One layout for every zoom level, so a picture keeps its size and place while the text
    // around it goes from words to bars. Card units, from the card's top left.
    readonly property int faceX: 40
    readonly property int faceY: 36
    readonly property int faceEnd: cardH - 92   // clear of the foot, at every level
    // A picture's height over its width, once it has loaded; `shapesRev` steps then.
    property var shapes: ({})
    property int shapesRev: 0
    function shapeSeen(artifact, ratio) {
        if (!(ratio > 0) || shapes[artifact] === ratio) return
        shapes[artifact] = ratio
        shapesRev++
    }
    // Measures text as the close view sets it.
    Text { id: ruler; visible: false; textFormat: Text.PlainText; wrapMode: Text.Wrap; renderType: Text.QtRendering }
    function heightOf(text, width, size, weight, lines, lead, family) {
        ruler.width = width
        ruler.font.family = family || proseFont
        ruler.font.pixelSize = size
        ruler.font.weight = weight
        ruler.maximumLineCount = lines
        ruler.lineHeight = lead
        ruler.text = text
        return ruler.implicitHeight
    }
    function nearHeight(l, width) {
        var head = l.kind === "h1" || l.kind === "h2"
        return (head ? 18 : 4) + heightOf((l.kind === "li" ? "•  " : "") + (l.text || ""), width,
                                          l.kind === "h1" ? 16 : l.kind === "h2" ? 14 : l.kind === "code" ? 11 : 13,
                                          head ? 650 : Font.Normal, head ? 2 : 4, head ? 1.2 : 1.55, l.kind === "code" ? "Menlo" : proseFont)
    }
    // {title: its height, pics: [{artifact, x, y, w, h}], zones: [{x, y, w, h, lines, mid, bars}]}
    function faceOf(p) {
        var width = cardW - 2 * faceX
        var title = heightOf(p.title, width, 38, 650, 2, 1, proseFont)
        var face = { title: title, pics: [], zones: [] }
        // Room a picture is always left, where there is text enough to push it off the card.
        var least = 130
        function hasPicture(l) { return l.kind === "img" || (l.children || []).some(hasPicture) }
        function zone(lines, x, y, w, h) {
            if (lines.length === 0 || h <= 8) return
            // Close up, a line that would be cut by what is below is left out.
            var used = 0, whole = lines.filter(function(l) { used += nearHeight(l, w); return used <= h + 5 })
            face.zones.push({ x: x, y: y, w: w, h: h, lines: whole, mid: midFit(headsOf(lines), w, h), bars: barsOf(lines) })
        }
        function place(items, x, y, w) {
            var from = y, lines = []
            for (var i = 0; i < items.length; i++) {
                var l = items[i]
                if (l.kind === "row") {
                    var cols = l.children || [], n = Math.max(1, cols.length), cw = (w - 20 * (n - 1)) / n
                    if (hasPicture(l)) y = Math.max(from, Math.min(y, faceEnd - least))
                    zone(lines, x, from, w, y - from)
                    lines = []
                    var end = y
                    for (var c = 0; c < cols.length; c++)
                        end = Math.max(end, place(cols[c].kind === "col" ? cols[c].children || [] : [cols[c]], x + c * (cw + 20), y, cw))
                    from = y = end
                } else if (l.kind === "img") {
                    var top = Math.max(from, Math.min(y + 10, faceEnd - least + 10))
                    var room = faceEnd - top
                    if (!l.artifact || room < 60) continue
                    zone(lines, x, from, w, top - from - 4)
                    lines = []
                    var ratio = shapes[l.artifact] || 0
                    var h = Math.min(260, room, w * (ratio || 0.45))
                    face.pics.push({ artifact: l.artifact, x: x, y: top, w: ratio ? h / ratio : w, h: h })
                    from = y = top + h + 8
                } else {
                    lines.push(l)
                    y += nearHeight(l, w)
                }
            }
            zone(lines, x, from, w, Math.min(y, faceEnd) - from)
            return Math.min(y, faceEnd)
        }
        place(p.outline, faceX, faceY + title + 10, width)
        return face
    }
    // What of a zone's headings and first lines fits at the board's size, and where: {y, text, head, n}.
    function midFit(heads, w, h) {
        var out = [], y = 0
        function add(text, head) {
            var gap = out.length === 0 ? 2 : head ? 16 : 5, line = head ? 30 : 29
            var n = Math.min(head ? 1 : 2, Math.floor((h - y - gap + 3) / line))
            if (text === "" || n < 1) return text === ""
            y += gap
            out.push({ y: y, text: text, head: head, n: n })
            y += head ? line : Math.min(n, heightOf(text, w, 24, Font.Normal, n, 1.2, proseFont) / line) * line
            return true
        }
        for (var i = 0; i < heads.length; i++)
            if (!add(heads[i].h || "", true) || !add(heads[i].first || "", false)) break
        return out
    }

    // An outline row as the stacks draw it: each column read by `read` on its own.
    function colsOf(row, read) {
        return { cols: (row.children || []).map(function(c) { return { items: read(c.kind === "col" ? c.children || [] : [c]) } }) }
    }
    // The close view shows every line.
    function linesOf(outline) {
        return outline.map(function(l) { return l.kind === "row" ? colsOf(l, linesOf) : l })
    }
    // A minibar per outline line: headings short and dark, text full width.
    function barsOf(outline) {
        var out = []
        for (var i = 0; i < outline.length && out.length < 12; i++) {
            var l = outline[i], t = l.text || ""
            if (l.kind === "row") {
                out.push(colsOf(l, barsOf))
            } else if (l.kind === "img") {
                if (l.artifact) out.push({ h: false, w: 1, img: l.artifact })
            } else if (l.kind === "h1" || l.kind === "h2") {
                out.push({ h: true, w: 0.38 })
            } else {
                var lines = Math.max(1, Math.min(3, Math.round(t.length / 60)))
                for (var j = 0; j < lines && out.length < 12; j++)
                    out.push({ h: false, w: j === lines - 1 ? 0.3 + (t.length * 7 % 50) / 100 : 0.9 })
            }
        }
        if (out.length === 0) out = [{ h: true, w: 0.38 }, { h: false, w: 0.9 }, { h: false, w: 0.55 }]
        return out
    }
    // Headings, each with the first line under it, and images in place (the mid view).
    function headsOf(outline) {
        var out = [], cur = null
        for (var i = 0; i < outline.length; i++) {
            var l = outline[i]
            if (l.kind === "row") {
                cur = null  // what follows the row is not under the heading before it
                out.push(colsOf(l, headsOf))
            } else if (l.kind === "img") {
                if (l.artifact) out.push({ h: "", first: "", img: l.artifact })
            } else if (l.kind === "h1" || l.kind === "h2") {
                cur = { h: l.text || "", first: "" }
                out.push(cur)
            } else if (cur && cur.first === "") {
                cur.first = l.text || ""
            } else if (!cur) {
                cur = { h: "", first: l.text || "" }
                out.push(cur)
            }
        }
        return out
    }

    function afterBuild() {
        if (!boards[rootId]) return
        if (pendingOpen !== "" && homeKeys[pendingOpen]) {
            var k = homeKeys[pendingOpen]
            pendingOpen = ""
            goTo({ k: "card", key: k }, function() { cv.enterEditor(cv.byKey[k]) })
            return
        }
        if (pendingShow !== "" && (homeKeys[pendingShow] || boards[pendingShow])) {
            setPick(boards[pendingShow] ? "board:" + pendingShow : "card:" + homeKeys[pendingShow])
            pendingShow = ""
            if (rectOf(pick)) bringInView(rectOf(pick))
        }
        if (pendingName !== "" && boards[pendingName]) {
            var b = pendingName
            pendingName = ""
            goTo({ k: "board", id: b })
            renamer.ask(b, boards[b].title)
        }
        if (arrivePage !== "") {
            var key = homeKeys[arrivePage]
            if (!key && boards[arrivePage] && arrivePage !== rootId) {
                var bid = arrivePage
                arrivePage = ""
                setCam(resolve({ k: "board", id: bid }), { k: "board", id: bid })
                updateChrome()
                return
            }
            arrivePage = ""
            if (key) {
                focusKey = key
                setCam(resolve({ k: "card", key: key }), { k: "card", key: key })
                return
            }
        }
        // Until the user moves the view, it keeps fitting the root.
        if (!camSet) {
            focusKey = homeKeys[currentPage] || focusKey
            fitAuto()
        }
        if (!byKey[focusKey]) focusKey = homeKeys[currentPage] || (cardItems.length > 0 ? cardItems[0].key : "")
        updateChrome()
    }

    // ── geometry helpers ──────────────────────────────────────────────────
    function boardRect(b) { return { x: b.fx, y: b.fy, w: b.fw, h: b.fh } }
    function cardRect(p) { return { x: p.wx, y: p.wy, w: cardW * p.ws, h: cardH * p.ws } }
    function inRect(r, x, y) { return x >= r.x && x <= r.x + r.w && y >= r.y && y <= r.y + r.h }
    function toWorld(sx, sy) { return { x: (sx - tx) / zoom, y: (sy - ty) / zoom } }
    function inside(boardObj, ancestor) {
        var b = boards[boardObj]
        while (b) {
            if (b.obj === ancestor) return true
            b = boards[b.parent]
        }
        return false
    }
    // The deepest board under a world point; `skip` leaves out a board and its subtree.
    function boardAt(w, skip) {
        var best = boards[rootId]
        for (var id in boards) {
            var b = boards[id]
            if (id === rootId || b.ws === undefined) continue
            if (skip && inside(id, skip)) continue
            if (b.depth > best.depth && inRect(boardRect(b), w.x, w.y)) best = b
        }
        return best
    }
    function cardAt(w, skipKey) {
        var hit = null
        for (var i = 0; i < cardItems.length; i++) {
            var p = cardItems[i]
            if (p.key !== skipKey && inRect(cardRect(p), w.x, w.y)) hit = p
        }
        return hit
    }
    function nearestOn(bid, w) {
        var best = null, bd = Infinity
        for (var i = 0; i < cardItems.length; i++) {
            var p = cardItems[i]
            if (p.board !== bid) continue
            var r = cardRect(p)
            var d = Math.pow(r.x + r.w / 2 - w.x, 2) + Math.pow(r.y + r.h / 2 - w.y, 2)
            if (d < bd) { bd = d; best = p }
        }
        return best
    }
    function fitRect(r) {
        var pd = fitPad
        var aw = Math.max(60, width - pd.l - pd.r), ah = Math.max(60, height - pd.t - pd.b)
        var z = Math.min(aw / r.w, ah / r.h)
        return { z: z, tx: pd.l + (aw - r.w * z) / 2 - r.x * z, ty: pd.t + (ah - r.h * z) / 2 - r.y * z }
    }
    function centreOn(r, z) {
        return { z: z, tx: width / 2 - (r.x + r.w / 2) * z, ty: (height + 20) / 2 - (r.y + r.h / 2) * z }
    }
    // A view description as camera numbers.
    function resolve(d) {
        if (d.k === "board" && boards[d.id] && boards[d.id].ws !== undefined && d.id !== rootId)
            return fitRect(boardRect(boards[d.id]))
        if ((d.k === "card" || d.k === "editor") && byKey[d.key]) {
            var p = byKey[d.key]
            return centreOn(cardRect(p), (d.k === "card" ? closeK : clickK) / p.ws)
        }
        return rootFit()
    }
    // The root: what is on it (its boards with their tabs, its loose cards), with a margin,
    // and never blown up past 1:1. An empty root fits its own frame.
    function rootFit() {
        var root = boards[rootId]
        if (!root) return { z: 1, tx: 0, ty: 0 }
        var x0 = Infinity, y0 = Infinity, x1 = -Infinity, y1 = -Infinity, r, id, i
        for (id in boards) {
            var b = boards[id]
            if (b.parent !== rootId || b.ws === undefined) continue
            r = boardRect(b)
            x0 = Math.min(x0, r.x); y0 = Math.min(y0, r.y); x1 = Math.max(x1, r.x + r.w); y1 = Math.max(y1, r.y + r.h)
        }
        for (i = 0; i < cardItems.length; i++) {
            if (cardItems[i].board !== rootId) continue
            r = cardRect(cardItems[i])
            x0 = Math.min(x0, r.x); y0 = Math.min(y0, r.y); x1 = Math.max(x1, r.x + r.w); y1 = Math.max(y1, r.y + r.h)
        }
        if (x0 === Infinity) return fitRect(boardRect(root))
        var pd = fitPad, m = 48, tab = 22
        var aw = Math.max(60, width - pd.l - pd.r - 2 * m), ah = Math.max(60, height - pd.t - pd.b - 2 * m - tab)
        var w = x1 - x0, h = y1 - y0
        var z = Math.min(aw / w, ah / h, 1.0)
        return { z: z, tx: pd.l + m + (aw - w * z) / 2 - x0 * z, ty: pd.t + m + tab + (ah - h * z) / 2 - y0 * z }
    }
    function screenRect(p) {
        var r = cardRect(p)
        return { x: r.x * zoom + tx, y: r.y * zoom + ty, w: r.w * zoom, h: r.h * zoom }
    }

    // ── camera ────────────────────────────────────────────────────────────
    function setCam(v, view) {
        stopCam()
        zoom = v.z; tx = v.tx; ty = v.ty
        camSet = true
        restView = view || null
    }
    function fitAuto() {
        if (!boards[rootId] || width <= 0 || height <= 0) return
        var v = resolve({ k: "root" })
        zoom = v.z; tx = v.tx; ty = v.ty
    }

    property var camFrom: ({ z: 1, tx: 0, ty: 0 })
    property var camTo: ({ z: 1, tx: 0, ty: 0 })
    property var camDone: null
    property real camT: 0
    onCamTChanged: {
        if (!camAnim.running) return
        var a = camFrom, v = camTo, t = camT
        var same = Math.abs(v.z - a.z) < 1e-4 * a.z
        var z = Math.exp(Math.log(a.z) + (Math.log(v.z) - Math.log(a.z)) * t)
        // Pan in step with the zoom, so the target stays put on screen as it grows.
        var k = same ? t : (z - a.z) / (v.z - a.z)
        zoom = z; tx = a.tx + (v.tx - a.tx) * k; ty = a.ty + (v.ty - a.ty) * k
    }
    NumberAnimation {
        id: camAnim
        target: cv; property: "camT"; from: 0; to: 1
        easing.type: Easing.InOutQuad
        onFinished: {
            cv.zoom = cv.camTo.z; cv.tx = cv.camTo.tx; cv.ty = cv.camTo.ty
            var done = cv.camDone
            cv.camDone = null
            if (done) done()
        }
    }
    function animateTo(v, dur, done) {
        stopCam()
        camSet = true
        if (!dur) {
            zoom = v.z; tx = v.tx; ty = v.ty
            if (done) done()
            return
        }
        camFrom = { z: zoom, tx: tx, ty: ty }
        camTo = v
        camDone = done || null
        camAnim.duration = dur
        camAnim.restart()
    }
    function stopCam() {
        if (camAnim.running) { camDone = null; camAnim.stop() }
    }
    function goTo(d, done) {
        cv.leaving()
        if (d.key) focusKey = d.key
        if (d.k === "editor") {
            var p = byKey[d.key]
            animateTo(resolve({ k: "card", key: d.key }), 420, function() { cv.enterEditor(p) })
            return
        }
        animateTo(resolve(d), 420, done)
        restView = d
    }

    function zoomAt(sx, sy, f) {
        if (!boards[rootId] || (lens.visible && lens.growing)) return
        stopCam()
        camSet = true
        restView = null
        var w = toWorld(sx, sy)
        var zmin = resolve({ k: "root" }).z * 0.6
        var p = cardAt(w)
        var zmax = p ? (clickK * 1.05) / p.ws : 1.7 / boardAt(w).ws
        var z = Math.max(zmin, Math.min(zmax, zoom * f))
        tx = sx - (sx - tx) * z / zoom
        ty = sy - (sy - ty) * z / zoom
        zoom = z
        // The card zoomed in on is the one the level buttons go to.
        if (p && z * p.ws >= 0.7 * closeK) focusKey = p.key
        // Far enough into a document: it clicks into the editor.
        if (p && f > 1 && zoom * p.ws >= clickK) {
            snapTimer.stop()
            enterEditor(p)
        }
    }
    function panBy(dx, dy) {
        if (lens.visible && lens.growing) return
        stopCam()
        camSet = true
        restView = null
        tx += dx
        ty += dy
    }

    // The board the view is in: the deepest under the centre that the view is about as
    // close to as its own fit.
    function currentBoard() {
        var b = boardAt(toWorld(width / 2, height / 2))
        while (b && b.obj !== rootId && zoom < 0.96 * fitRect(boardRect(b)).z) b = boards[b.parent]
        return b || boards[rootId]
    }
    function currentLevel() {
        var p = cardAt(toWorld(width / 2, (height + 20) / 2))
        if (p && p.ws * zoom >= 0.7 * closeK) return 2
        return currentBoard().obj === rootId ? 0 : 1
    }
    function updateChrome() {
        if (!boards[rootId]) { crumbs = []; closeKey = ""; return }
        var b = currentBoard()
        var lv = currentLevel()
        if (b.obj !== curBoard) curBoard = b.obj
        if (b.depth !== curDepth) curDepth = b.depth
        if (lv !== level) level = lv
        var path = [], x = b, close = ""
        while (x) { path.unshift({ title: x.obj === rootId ? rootName : x.title, id: x.obj }); x = boards[x.parent] }
        if (lv === 2) {
            var p = cardAt(toWorld(width / 2, (height + 20) / 2))
            if (p) {
                close = p.key
                if (p.board !== b.obj) {
                    path = []
                    x = boards[p.board]
                    while (x) { path.unshift({ title: x.obj === rootId ? rootName : x.title, id: x.obj }); x = boards[x.parent] }
                }
                path.push({ title: p.title, key: p.key })
            }
        }
        if (close !== closeKey) closeKey = close
        var same = path.length === crumbs.length
        for (var i = 0; same && i < path.length; i++)
            same = path[i].id === crumbs[i].id && path[i].key === crumbs[i].key && path[i].title === crumbs[i].title
        if (!same) crumbs = path
    }

    // Settle on the nearest resting level once a zoom gesture stops. Off: a zoom stays where
    // it is left (trying out how that feels).
    property bool snapZoom: false
    property real zoomPtX: width / 2
    property real zoomPtY: height / 2
    Timer { id: snapTimer; interval: 190; onTriggered: cv.snap() }
    function snap() {
        if (!snapZoom || !boards[rootId] || lens.visible || dragKey !== "") return
        var w = toWorld(zoomPtX, zoomPtY)
        var cands = [{ k: "root" }]
        var deepest = boardAt(w), b = deepest
        while (b && b.obj !== rootId) { cands.push({ k: "board", id: b.obj }); b = boards[b.parent] }
        var p = cardAt(w) || (deepest.obj !== rootId ? nearestOn(deepest.obj, w) : null)
        if (p) cands.push({ k: "card", key: p.key })
        var best = cands[0], bd = Infinity
        for (var i = 0; i < cands.length; i++) {
            var dist = Math.abs(Math.log(resolve(cands[i]).z / zoom))
            if (dist < bd) { bd = dist; best = cands[i] }
        }
        if (best.k === "card") focusKey = best.key
        animateTo(resolve(best), 240)
    }

    // ── stepping between levels ───────────────────────────────────────────
    function fixFocus() {
        var cur = currentBoard(), c = toWorld(width / 2, height / 2), target = cur
        if (cur.obj === rootId) {
            var bd = Infinity
            for (var id in boards) {
                var b = boards[id]
                if (b.parent !== rootId || b.ws === undefined) continue
                var r = boardRect(b)
                var dist = Math.pow(r.x + r.w / 2 - c.x, 2) + Math.pow(r.y + r.h / 2 - c.y, 2)
                if (dist < bd) { bd = dist; target = b }
            }
        }
        var f = byKey[focusKey]
        if (f && cur.obj === rootId && f.board === rootId) return
        if (!f || !inside(f.board, target.obj)) {
            var n = nearestOn(target.obj, c) || nearestOn(rootId, c)
            if (n) focusKey = n.key
        }
    }
    function chain() {
        var f = byKey[focusKey], list = []
        if (!f) return [{ k: "root", level: 0 }]
        var b = boards[f.board]
        while (b && b.obj !== rootId) { list.unshift({ k: "board", id: b.obj, level: 1 }); b = boards[b.parent] }
        list.unshift({ k: "root", level: 0 })
        list.push({ k: "card", key: f.key, level: 2 })
        list.push({ k: "editor", key: f.key, level: 3 })
        return list
    }
    function zoomStep(dir) {
        if (lens.visible || !boards[rootId]) return
        fixFocus()
        var list = chain(), idx = 0, bd = Infinity
        for (var i = 0; i < list.length; i++) {
            if (list[i].k === "editor") continue
            var dist = Math.abs(Math.log(resolve(list[i]).z / zoom))
            if (dist < bd) { bd = dist; idx = i }
        }
        var next = list[idx + dir]
        if (!next) { if (dir < 0) goTo({ k: "root" }); return }
        goTo(next)
    }
    function goLevel(lv) {
        if (lens.visible || !boards[rootId]) return
        fixFocus()
        var list = chain(), pick = null
        for (var i = 0; i < list.length; i++) if (list[i].level === lv) pick = list[i]
        if (lv === 1 && curBoard !== rootId) pick = { k: "board", id: curBoard }
        if (pick) goTo(pick)
    }
    function fitCurrent() {
        var b = currentBoard()
        goTo(b.obj === rootId ? { k: "root" } : { k: "board", id: b.obj })
    }

    // ── the click: card <-> editor ────────────────────────────────────────
    function enterEditor(p) {
        if (!p || lens.visible) return
        stopCam()
        snapTimer.stop()
        focusKey = p.key
        cv.enterDoc(p.obj)
        lens.grow(screenRect(p))
    }
    // Back from the editor: land on the page's card close up, the lens shrinking onto it.
    // `from`: the frame the page had drawn in to by then (LeaveFrame), where the lens starts.
    function arrive(page, from) {
        forceActiveFocus()
        // A board opened as a page (its notes): land on the board itself.
        if (boards[page] && boards[page].ws !== undefined && page !== rootId) {
            focusKey = homeKeys[page] || focusKey
            setCam(resolve({ k: "board", id: page }), { k: "board", id: page })
            updateChrome()
            refresh()
            return
        }
        var key = homeKeys[page]
        if (!key || !byKey[key]) {
            arrivePage = page
            refresh()
            return
        }
        // Where the cards are by the page list; once more when their places are known.
        if (!live) arrivePage = page
        focusKey = key
        setCam(resolve({ k: "card", key: key }), { k: "card", key: key })
        updateChrome()
        lens.shrink(key, from)
        refresh()
    }
    // What is in the middle of the view, and how close; or, on its way there, what will be.
    function looking() {
        var v = camAnim.running ? camTo : { z: zoom, tx: tx, ty: ty }
        return { x: (width / 2 - v.tx) / v.z, y: (height / 2 - v.ty) / v.z, z: v.z }
    }
    function lookAgain(l, page) {
        var v = { z: l.z, tx: width / 2 - l.x * l.z, ty: height / 2 - l.y * l.z }
        restView = null
        if (page === "") { animateTo(v, 420); forceActiveFocus(); return }
        // Out of a page, and close to its card: as out of it by hand.
        var p = byKey[homeKeys[page]]
        if (p && l.z * p.ws >= 0.7 * closeK && inRect(cardRect(p), l.x, l.y)) { arrive(page); return }
        forceActiveFocus()
        setCam(v)
        updateChrome()
        refresh()
    }
    // From the canvas itself: the camera goes to the board, or to the document's card.
    function showDoc(obj) {
        if (boards[obj] && boards[obj].ws !== undefined) goTo({ k: "board", id: obj })
        else if (homeKeys[obj]) goTo({ k: "card", key: homeKeys[obj] })
        forceActiveFocus()
    }
    function follow(peer) {
        var key = homeKeys[peer.page]
        if (key) goTo({ k: "editor", key: key })
        else notify((peer.name || "They") + " is not in a document right now")
    }

    // How much of a card shows, by its size on screen.
    function lodAt(px) {
        return px >= 0.86 * closeK ? "near" : px >= 0.36 * closeK ? "mid" : px >= 0.2 * closeK ? "far" : "dot"
    }
    // The part of the world on screen and up to a quarter of a screen around it. What is
    // further out is not drawn, and does no work as the camera moves. Set once a step, not
    // for each of the camera's three numbers.
    property rect inSight: Qt.rect(0, 0, 0, 0)
    function look() {
        if (zoom > 0) inSight = Qt.rect((-width / 4 - tx) / zoom, (-height / 4 - ty) / zoom, 1.5 * width / zoom, 1.5 * height / zoom)
    }
    function near(x, y, w, h) {
        var r = inSight
        return x < r.x + r.width && y < r.y + r.height && x + w > r.x && y + h > r.y
    }

    // ── gestures ──────────────────────────────────────────────────────────
    function gesture(method, args, onOk, onErr) {
        if (!hub) return
        gestureSeq++
        gesturesOut++
        gestureLimit.restart()
        function done() {
            gesturesOut = Math.max(0, gesturesOut - 1)
            if (gesturesOut === 0) gestureLimit.stop()
            cv.requestRefresh()
        }
        hub.call(method, args, function(r) { if (onOk) onOk(r); done() },
                 function(e) { if (onErr) onErr(e); done() })
    }
    // What was made, moved, named or deleted here, not what was written in a document: that is
    // undone in it.
    function undo(redo) {
        gesture("undo", { redo: redo, canvas: true }, function(r) {
            if (!r || !r.did) notify(redo ? "Nothing to redo." : "Nothing to undo.")
            else cv.pendingShow = r.node || ""
        })
    }
    readonly property string undoKey: Qt.platform.os === "osx" ? "⌘Z" : "Ctrl+Z"
    function boardLocal(bid, w) {
        var b = boards[bid]
        return { x: Math.round((w.x - b.ox) / b.ws), y: Math.round((w.y - b.oy) / b.ws) }
    }
    // At the pointer (B, N), or from the toolbar on the board in view, at its centre.
    function newAt(kind, inView) {
        if (!boards[rootId]) return
        var w = toWorld(inView ? width / 2 : pointerX, inView ? height / 2 : pointerY)
        newOn(kind, inView ? currentBoard() : boardAt(w), inView ? null : w)
    }
    // On board `b`: centred on the world point `w`, or without `w` where the board's own
    // layout puts it (after its other unplaced cards).
    function newOn(kind, b, w) {
        if (!b) return
        var parent = b.obj === rootId ? "" : b.obj
        if (!live) {
            if (kind === "board") {
                notify("Boards need a newer hub. For now, put a page inside another one.")
                return
            }
            hub.call("new_page", {}, function() { cv.editorReachedSoon() })
            return
        }
        var args = { parent: parent }
        if (w) {
            var at = boardLocal(b.obj, w)
            args.x = at.x - (kind === "board" ? 300 : cardW / 2)
            args.y = at.y - (kind === "board" ? 200 : cardH / 2)
        }
        if (kind === "board") {
            gesture("canvas_create_board", args, function(r) {
                if (r && r.node) cv.pendingName = r.node
            })
        } else {
            if (kind === "typst") args.typst = true
            gesture("canvas_create_doc", args, function(r) {
                if (r && r.node) cv.pendingOpen = r.node
            })
        }
    }
    // Page-list mode: new_page opened the page already.
    function editorReachedSoon() { lensFull(); }

    function startDrag(key, root) {
        stopCam()
        snapTimer.stop()
        camSet = true
        settling = false
        dragKey = key
        dragRoot = root || ""
        dragDx = 0
        dragDy = 0
        dropTarget = ""
    }
    function moveDrag(dxScreen, dyScreen, sx, sy) {
        dragDx = dxScreen / zoom
        dragDy = dyScreen / zoom
        var skip = dragRoot !== "" ? dragRoot : ""
        var t = boardAt(toWorld(sx, sy), skip)
        var id = t ? t.obj : ""
        if (id !== dropTarget) dropTarget = id
    }
    function endDrag(alt, sx, sy, cancelled) {
        var key = dragKey, rootObj = dragRoot, dx = dragDx, dy = dragDy
        if (key === "") return
        settling = true
        settleTimer.restart()
        dragKey = ""
        dragRoot = ""
        dragDx = 0
        dragDy = 0
        dropTarget = ""
        if (pendingModel) { model = pendingModel; pendingModel = null; rebuild() }
        if (cancelled || (Math.abs(dx) * zoom < 3 && Math.abs(dy) * zoom < 3)) return
        if (rootObj !== "") dropBoard(rootObj, dx, dy, sx, sy)
        else dropCard(byKey[key], dx, dy, alt, sx, sy)
    }
    function dropCard(p, dx, dy, alt, sx, sy) {
        if (!p) return
        var w = toWorld(sx, sy)
        var t = boardAt(w)
        // On its own board the card keeps its offset from the pointer; onto another board
        // (a different scale) it lands centred on the pointer.
        var at = t.obj === p.board ? boardLocal(t.obj, { x: p.wx + dx, y: p.wy + dy })
                                   : boardLocal(t.obj, w)
        if (t.obj !== p.board) { at.x -= cardW / 2; at.y -= cardH / 2 }
        at = freeSpot(t.obj, p.obj, at, cardW, cardH)
        var board = boards[p.board]
        if (!live) {
            if (t.obj === p.board) {
                var lp = localPos
                lp[p.key] = { x: at.x, y: at.y }
                localPos = lp
                rebuild()
            } else if (t.obj !== rootId && !p.notes) {
                hub.call("drop_page", { src: p.obj, target: t.obj, zone: "into" }, function() { cv.requestRefresh() })
                notify(p.title + " moved into " + t.title)
            } else {
                notify("Pages can be moved onto other pages here, not back to the top yet.")
            }
            return
        }
        if (t.obj === p.board && !p.conflicted && !p.orphan) {
            gesture("canvas_set_pos", { board: p.board, child: p.obj, x: at.x, y: at.y })
            placeLocally(p.obj, p.board, at, p.ref)
            return
        }
        if (p.notes) { notify("A board's own notes stay on it."); return }
        if (t.obj === p.board) { reparent(p.obj, p.title, board.title, t, at); return }
        if ((keysOf[p.obj] || []).some(function(k) { return cv.byKey[k].board === t.obj })) {
            notify(p.title + " is already on " + t.title + ". A board shows a document once.")
            return
        }
        if (alt) {
            gesture("canvas_add_ref", { board: t.obj, doc: p.obj, x: at.x, y: at.y })
            placeLocally(p.obj, t.obj, at, true)
            notify(p.title + " is now on " + t.title + " as well. It is still on " + board.title + ".")
            return
        }
        if (p.ref) {
            // A second place moved to a third board: put it there, take it off here.
            hub.together(function() {
                gesture("canvas_add_ref", { board: t.obj, doc: p.obj, x: at.x, y: at.y })
                gesture("canvas_remove_ref", { board: p.board, doc: p.obj })
            })
            placeLocally(p.obj, t.obj, at, true, p.board)
            notify(p.title + " moved from " + board.title + " to " + t.title + ".")
            return
        }
        reparent(p.obj, p.title, board.title, t, at)
    }
    function dropBoard(id, dx, dy, sx, sy) {
        var b = boards[id]
        if (!b) return
        var w = toWorld(sx, sy)
        var t = boardAt(w, id)
        if (inside(t.obj, id)) {
            notify(b.title + " cannot go inside " + t.title + ", because " + t.title + " is already inside it.")
            return
        }
        var at
        if (t.obj === b.parent) {
            at = boardLocal(t.obj, { x: b.fx + dx, y: b.fy + dy })
        } else {
            // Its footprint, in the new board's units, centred on the pointer.
            var pw = boards[b.parent] ? b.fw / boards[b.parent].ws : 0, ph = boards[b.parent] ? b.fh / boards[b.parent].ws : 0
            at = boardLocal(t.obj, w)
            at.x = Math.round(at.x - pw / 2)
            at.y = Math.round(at.y - ph / 2)
        }
        var holder = boards[b.parent]
        if (holder) at = freeSpot(t.obj, id, at, b.fw / holder.ws, b.fh / holder.ws)
        if (!live) {
            if (t.obj !== b.parent && t.obj !== rootId)
                hub.call("drop_page", { src: id, target: t.obj, zone: "into" }, function() { cv.requestRefresh() })
            return
        }
        if (t.obj === b.parent && !(b.node && (b.node.conflicted || b.node.orphan))) {
            gesture("canvas_set_pos", { board: t.obj, child: id, x: at.x, y: at.y })
            placeLocally(id, t.obj, at, false)
            return
        }
        reparent(id, b.title, boards[b.parent] ? boards[b.parent].title : rootName, t, at)
    }
    function reparent(obj, title, fromTitle, t, at) {
        var into = t.obj === rootId ? rootName : t.title
        gesture("canvas_reparent", { node: obj, board: t.obj, x: at.x, y: at.y }, function() {
            cv.notify(title + " moved from " + fromTitle + " to " + into + ".")
        }, function(e) {
            var why = (e && (e.detail || e.message || e.code)) || ""
            if (/loop/i.test(why))
                cv.notify(title + " cannot go inside " + into + ", because " + into + " is already inside it.")
            else
                cv.notify("Could not move " + title + (why ? ": " + why : ""))
        })
        placeLocally(obj, t.obj, at, false)
    }
    // The free spot on board `bid` nearest to `at` for something `w` x `h`: what is dropped
    // gives way to what is already there. `obj` is the thing itself.
    function freeSpot(bid, obj, at, w, h) {
        var m = gap / 2, ks = [], i, k
        var kids = boards[bid] ? boards[bid].kids : []
        for (i = 0; i < kids.length; i++)
            if (kids[i].obj !== obj || kids[i].notes) ks.push(kids[i])
        function clear(x, y) {
            for (var j = 0; j < ks.length; j++) {
                var o = ks[j]
                if (x < o.x + o.w + m && o.x < x + w + m && y < o.y + o.h + m && o.y < y + h + m) return false
            }
            return true
        }
        if (clear(at.x, at.y)) return at
        // The nearest free spot touches an edge of something near; look at those only.
        function far(o) { return Math.abs(o.x + o.w / 2 - at.x - w / 2) + Math.abs(o.y + o.h / 2 - at.y - h / 2) }
        var near = ks.slice().sort(function(a, b) { return far(a) - far(b) }).slice(0, 24)
        var xs = [at.x], ys = [at.y]
        for (i = 0; i < near.length; i++) {
            k = near[i]
            xs.push(Math.floor(k.x - w - m), Math.ceil(k.x + k.w + m))
            ys.push(Math.floor(k.y - h - m), Math.ceil(k.y + k.h + m))
        }
        var best = null, bestD = Infinity
        for (i = 0; i < xs.length; i++) {
            for (k = 0; k < ys.length; k++) {
                var dx = xs[i] - at.x, dy = ys[k] - at.y, d = dx * dx + dy * dy
                if (d < bestD && clear(xs[i], ys[k])) { bestD = d; best = { x: xs[i], y: ys[k] } }
            }
        }
        return best || at
    }
    // Show a move at once, laid out as the read after it will be. `ref`: a document's second
    // place, taken off the board `off` if given.
    function placeLocally(obj, board, at, ref, off) {
        var nodes = model ? model.nodes : []
        for (var i = 0; i < nodes.length; i++) {
            var n = nodes[i]
            if (n.obj !== obj) continue
            if (ref) {
                n.refs = (n.refs || []).filter(function(r) { return r.board !== board && r.board !== off })
                n.refs.push({ board: board, x: at.x, y: at.y, pos_conflict: false })
            } else {
                n.parent = board
                n.x = at.x; n.y = at.y
                n.placed = true
                n.pos_conflict = n.conflicted = n.orphan = n.looped = false
            }
            rebuild()
            return
        }
    }
    // Settle a flagged node where it is shown: a fresh move there, for everyone.
    function settle(f) {
        var parent = f.board ? (boards[f.obj] ? boards[f.obj].parent : rootId) : f.parent
        var x = 0, y = 0
        if (f.board && boards[f.obj]) { x = boards[f.obj].lx || 0; y = boards[f.obj].ly || 0 }
        else if (f.key && byKey[f.key]) { x = byKey[f.key].lx; y = byKey[f.key].ly }
        if (!live) { notify("Settling this needs a newer hub."); return }
        hub.call("canvas_reparent", { node: f.obj, board: parent || rootId, x: Math.round(x), y: Math.round(y) }, function() {
            cv.notify(f.title + " now stays here, for everyone.")
            cv.requestRefresh()
        }, function(e) { cv.notify("Could not settle " + f.title + ": " + ((e && (e.detail || e.code)) || "")) })
    }
    function cycleAlso(p) {
        var list = keysOf[p.obj] || []
        if (list.length < 2) return
        var i = list.indexOf(p.key)
        var next = byKey[list[(i + 1) % list.length]]
        focusKey = next.key
        goTo({ k: "board", id: next.board })
        notify("The same document, on " + (next.board === rootId ? rootName : boards[next.board].title))
    }
    function peersOn(obj) {
        var out = []
        var ps = presence || []
        for (var i = 0; i < ps.length; i++) if (ps[i].page === obj) out.push(ps[i])
        return out
    }

    // ── board history ─────────────────────────────────────────────────────
    function loadHistory() {
        if (!hub || !ready || space === "") return
        if (!live) { historyError = "Board history needs a newer hub."; historyEntries = []; return }
        historyLoading = true
        hub.direct("board_log", { limit: 300 }, function(r) {
            historyLoading = false
            historyError = ""
            var out = [], es = (r && r.entries) || []
            for (var i = 0; i < es.length; i++) {
                var e = es[i], o = {}
                for (var k in e) o[k] = e[k]
                o.day = dayOf(o.at_ms)
                out.push(o)
            }
            historyEntries = out
        }, function(e) {
            historyLoading = false
            historyError = "Could not read the history: " + ((e && (e.detail || e.message || e.code)) || "unknown")
        })
    }
    function dayOf(ms) {
        var d = new Date(ms), now = new Date()
        var start = new Date(now.getFullYear(), now.getMonth(), now.getDate()).getTime()
        if (ms >= start) return "Today"
        if (ms >= start - 86400000) return "Yesterday"
        return Qt.formatDate(d, "ddd d MMM")
    }
    function boardName(id) {
        if (!id) return ""
        if (id === rootId) return rootName
        return boards[id] ? boards[id].title : "a board"
    }
    function esc(s) { return String(s).replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;") }
    // A history row: one grey sentence, only the thing that changed in the text colour.
    function describe(e) {
        var who = esc(e.author || "Someone")
        var t = '<span style="color:' + fg + '; font-weight:500">' + esc((e.node === rootId ? rootName : e.title) || "Untitled") + "</span>"
        var to = esc(boardName(e.to)), from = esc(boardName(e.from))
        switch (e.op) {
        case "create": return who + " made " + t + (e.to ? " on " + to : "")
        case "move": return who + " moved " + t + (e.to || e.from ? " on " + esc(boardName(e.to || e.from)) : "")
        case "reparent":
            if (e.from && e.to) return who + " moved " + t + " from " + from + " to " + to
            if (e.to) return who + " moved " + t + " into " + to
            return who + " moved " + t + (e.from ? " out of " + from : "")
        case "ref_add": return who + " put " + t + " on " + to + " as well"
        case "ref_remove": return who + " took " + t + " off " + from
        case "rename": return who + " renamed " + t
        case "delete": return who + " deleted " + t
        case "put_back": return who + " put " + t + " back" + (e.to ? " on " + to : "")
        case "tidy": return who + " tidied up " + t
        }
        return who + " changed " + t
    }
    // A move behind a flag that is still open.
    function behindFlag(e) {
        if (e.op !== "reparent" && e.op !== "move") return false
        for (var i = 0; i < flagItems.length; i++) if (flagItems[i].obj === e.node) return true
        return false
    }
    function showEntry(e) {
        if (boards[e.node] && boards[e.node].ws !== undefined) { goTo({ k: "board", id: e.node }); return }
        var key = homeKeys[e.node]
        if (key) { goTo({ k: "card", key: key }); return }
        notify(e.title + " is no longer here.")
    }

    // ── keys ──────────────────────────────────────────────────────────────
    // What the keyboard is on, ringed: "card:<key>" or "board:<id>". Any click puts it away.
    property string pick: ""
    readonly property bool emacsKeys: Qt.platform.os === "osx" || Qt.platform.os === "macos"
    function rectOf(id) {
        var card = id.indexOf("card:") === 0, it = card ? byKey[id.slice(5)] : boards[id.slice(6)]
        return !it || it.ws === undefined ? null : card ? cardRect(it) : boardRect(it)
    }
    // What stands on a board, as it reads: row by row, from the left.
    function itemsOn(bid) {
        var all = []
        for (var i = 0; i < cardItems.length; i++)
            if (cardItems[i].board === bid) all.push({ id: "card:" + cardItems[i].key, r: cardRect(cardItems[i]) })
        for (var id in boards)
            if (boards[id].parent === bid && boards[id].ws !== undefined && id !== rootId) all.push({ id: "board:" + id, r: boardRect(boards[id]) })
        all.sort(function(a, b) { return a.r.y - b.r.y || a.r.x - b.r.x })
        var out = [], row = []
        function flush() { row.sort(function(a, b) { return a.r.x - b.r.x }); out = out.concat(row); row = [] }
        for (i = 0; i < all.length; i++) {
            if (row.length > 0 && all[i].r.y > row[0].r.y + row[0].r.h / 2) flush()
            row.push(all[i])
        }
        flush()
        return out
    }
    // The nearest of `items` from `r` towards "left", "right", "up" or "down"; null when none is.
    function towards(items, r, dir) {
        var across = dir === "left" || dir === "right", sign = dir === "right" || dir === "down" ? 1 : -1, best = null, bd = Infinity
        for (var i = 0; i < items.length; i++) {
            var q = items[i].r
            var dx = q.x + q.w / 2 - r.x - r.w / 2, dy = q.y + q.h / 2 - r.y - r.h / 2
            var on = sign * (across ? dx : dy)
            // Clear of it, not just a little further along.
            var past = across ? (sign > 0 ? q.x - r.x - r.w / 2 : r.x + r.w / 2 - q.x - q.w)
                              : (sign > 0 ? q.y - r.y - r.h / 2 : r.y + r.h / 2 - q.y - q.h)
            if (on <= 0 || past < 0) continue
            // Straight ahead first: how far it is out of the way, past any overlap.
            var off = across ? Math.max(0, Math.max(q.y - r.y - r.h, r.y - q.y - q.h)) + Math.abs(dy) / 8
                             : Math.max(0, Math.max(q.x - r.x - r.w, r.x - q.x - q.w)) + Math.abs(dx) / 8
            var d = on + 3 * off
            if (d < bd) { bd = d; best = items[i] }
        }
        return best
    }
    function indexOfItem(items, id) {
        for (var i = 0; i < items.length; i++) if (items[i].id === id) return i
        return -1
    }
    function movePick(cmd) {
        var close = level === 2 && byKey[closeKey] ? closeKey : ""
        var bid = close !== "" ? byKey[close].board : currentBoard().obj
        var items = itemsOn(bid)
        if (items.length === 0) return
        var at = indexOfItem(items, close !== "" ? "card:" + close : pick), to = null
        if (cmd === "docStart") to = items[0]
        else if (cmd === "docEnd") to = items[items.length - 1]
        else if (at < 0) {
            // The first press only shows where the keyboard is.
            at = indexOfItem(items, "card:" + focusKey)
            to = items[Math.max(0, at)]
        } else if (cmd === "lineStart" || cmd === "lineEnd") {
            var r = items[at].r, row = items.filter(function(q) { return q.r.y < r.y + r.h / 2 && q.r.y + q.r.h > r.y + r.h / 2 })
            row.sort(function(a, b) { return a.r.x - b.r.x })
            to = cmd === "lineStart" ? row[0] : row[row.length - 1]
        } else {
            to = towards(items, items[at].r, cmd)
            // Off the end of a row: on to the next one.
            if (!to && cmd === "right") to = items[at + 1]
            if (!to && cmd === "left") to = items[at - 1]
        }
        if (!to) return
        setPick(to.id)
        if (close !== "") goPick()
        else bringInView(to.r)
    }
    function setPick(id) {
        pick = id
        if (id.indexOf("card:") === 0) focusKey = id.slice(5)
    }
    function goPick() {
        if (pick.indexOf("card:") === 0) goTo({ k: "card", key: pick.slice(5) })
        else if (pick !== "") {
            var id = pick.slice(6), first = itemsOn(id)[0]
            goTo({ k: "board", id: id })
            setPick(first ? first.id : pick)
        }
    }
    function bringInView(r) {
        var m = 24, x = r.x * zoom + tx, y = r.y * zoom + ty, w = r.w * zoom, h = r.h * zoom, dx = 0, dy = 0
        var top = fitPad.t, bottom = height - fitPad.b, right = width - fitPad.r
        if (x < m) dx = m - x; else if (x + w > right) dx = Math.max(m - x, right - x - w)
        if (y < top) dy = top - y; else if (y + h > bottom) dy = Math.max(top - y, bottom - y - h)
        if (dx !== 0 || dy !== 0) { animateTo({ z: zoom, tx: tx + dx, ty: ty + dy }, 160); restView = null }
    }
    // Out a level, the ring on what was left.
    function stepOut() {
        var left = level === 2 ? "card:" + closeKey : curBoard !== rootId ? "board:" + curBoard : ""
        zoomStep(-1)
        if (left !== "") setPick(left)
    }
    // Emacs keys, and the plain arrows. False when `event` is none of them.
    function pickKey(event) {
        var bare = (event.modifiers & ~Qt.KeypadModifier) === 0
        var cmd = bare ? (event.key === Qt.Key_Left ? "left" : event.key === Qt.Key_Right ? "right"
                        : event.key === Qt.Key_Up ? "up" : event.key === Qt.Key_Down ? "down" : "")
                : emacsKeys ? (event.key === Qt.Key_M && event.modifiers === Qt.MetaModifier ? "newline"
                               : Emacs.command(event.key, event.modifiers, false)) : ""
        if (cmd === "wordRight") cmd = "right"
        if (cmd === "wordLeft") cmd = "left"
        if (event.matches(StandardKey.Undo)) cmd = "undo"
        if (event.matches(StandardKey.Redo)) cmd = "redo"
        if (lens.visible && cmd !== "") return true
        switch (cmd) {
        case "undo": undo(false); return true
        case "redo": undo(true); return true
        case "left": case "right": case "up": case "down": case "lineStart": case "lineEnd": case "docStart": case "docEnd":
            movePick(cmd); return true
        case "pageDown": case "pageUp":
            animateTo({ z: zoom, tx: tx, ty: ty + (cmd === "pageUp" ? 1 : -1) * height * 0.7 }, 160); restView = null; return true
        case "recenter": fitCurrent(); return true
        case "cancel": stepOut(); return true
        case "newline": openPick(); return true
        }
        return false
    }
    function openPick() {
        if (level === 2) enterEditor(byKey[focusKey])
        else if (pick !== "" && rectOf(pick)) goPick()
        else return false
        return true
    }

    // On top, so it sees a press that a card or board then keeps to itself.
    Item {
        anchors.fill: parent
        z: 1000
        PointHandler { acceptedButtons: Qt.LeftButton | Qt.RightButton; onActiveChanged: if (active) cv.pick = "" }
    }
    Keys.onPressed: function(event) {
        if (pickKey(event)) { event.accepted = true; return }
        if (event.modifiers & Qt.AltModifier) return
        var cmd = (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier)) !== 0
        if (event.key === Qt.Key_Escape) {
            if (historyOpen) historyOpen = false
            else zoomStep(-1)
        } else if (cmd && (event.key === Qt.Key_Minus || event.key === Qt.Key_Underscore)) {
            zoomStep(-1)
        } else if (cmd && (event.key === Qt.Key_Plus || event.key === Qt.Key_Equal)) {
            zoomStep(1)
        } else if (!cmd && event.key === Qt.Key_0) {
            fitCurrent()
        } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
            if (!openPick()) return
        } else if (!cmd && event.key === Qt.Key_N) {
            newAt("doc")
        } else if (!cmd && event.key === Qt.Key_B) {
            newAt("board")
        } else {
            return
        }
        event.accepted = true
    }

    // ── the surface ───────────────────────────────────────────────────────
    // The ground: white at root; inside a board, the board is a sheet on a warmer ground.
    Rectangle { anchors.fill: parent; color: cv.curDepth === 0 ? cv.bg : cv.outside }

    Item {
        id: surface
        anchors.fill: parent

        HoverHandler {
            id: surfaceHover
            onPointChanged: { cv.pointerX = point.position.x; cv.pointerY = point.position.y }
        }
        // Right-click on empty space: the board in view's own menu.
        TapHandler {
            acceptedButtons: Qt.RightButton
            onTapped: function(ev) {
                var b = cv.boardAt(cv.toWorld(ev.position.x, ev.position.y))
                if (b) groundMenu.openFor(b)
            }
        }
        // Drag on empty space pans.
        DragHandler {
            id: panDrag
            target: null
            property real lastX: 0
            property real lastY: 0
            onActiveChanged: {
                lastX = centroid.position.x
                lastY = centroid.position.y
                if (active) cv.forceActiveFocus()
            }
            onCentroidChanged: {
                if (!active) return
                cv.panBy(centroid.position.x - lastX, centroid.position.y - lastY)
                lastX = centroid.position.x
                lastY = centroid.position.y
            }
        }
        // A trackpad scroll pans, unless Ctrl/Cmd is held; a mouse wheel zooms.
        WheelHandler {
            id: wheel
            target: null
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            onWheel: function(w) {
                var zoomKey = (w.modifiers & (Qt.ControlModifier | Qt.MetaModifier)) !== 0
                var trackpad = w.phase !== Qt.NoScrollPhase || (w.pixelDelta.x !== 0 || w.pixelDelta.y !== 0)
                if (trackpad && !zoomKey) {
                    if (w.pixelDelta.x !== 0 || w.pixelDelta.y !== 0) cv.panBy(w.pixelDelta.x, w.pixelDelta.y)
                    else cv.panBy(w.angleDelta.x / 8, w.angleDelta.y / 8)
                } else {
                    var dy = (w.pixelDelta.y !== 0) ? w.pixelDelta.y / 80 : w.angleDelta.y / 120
                    if (dy === 0) return
                    cv.zoomPtX = point.position.x
                    cv.zoomPtY = point.position.y
                    cv.zoomAt(point.position.x, point.position.y, Math.pow(1.2, Math.max(-3, Math.min(3, dy))))
                    if (!cv.lensBusy) snapTimer.restart()
                }
            }
        }
        // Trackpad pinch: zoom about the fingers, then settle.
        PinchHandler {
            id: pinch
            target: null
            property real lastScale: 1
            onActiveChanged: {
                lastScale = 1
                if (!active && !cv.lensBusy) cv.snap()
            }
            onActiveScaleChanged: {
                if (!active) return
                cv.zoomPtX = centroid.position.x
                cv.zoomPtY = centroid.position.y
                cv.zoomAt(centroid.position.x, centroid.position.y, activeScale / lastScale)
                lastScale = activeScale
            }
        }

        // The world: the camera is these three numbers.
        Item {
            id: world
            x: cv.tx
            y: cv.ty
            scale: cv.zoom
            transformOrigin: Item.TopLeft

            Repeater {
                model: boardSlots
                delegate: Item {
                    id: boardDel
                    required property string key
                    required property int rev
                    readonly property var b: (rev, cv.boardOf[key])
                    readonly property bool moving: cv.dragRoot !== "" && (b.obj === cv.dragRoot || b.anc.indexOf(cv.dragRoot) >= 0)
                    readonly property bool seen: moving || cv.settling || cv.near(b.wx, b.wy, b.w * b.ws, b.h * b.ws)
                    readonly property real px: seen ? cv.zoom * b.ws : 1
                    readonly property int rel: b.depth - cv.curDepth
                    // Where it stands to the board the view is in: that board (a sheet), one of
                    // the boards that holds it (not drawn), inside it, or outside it (faded).
                    readonly property bool isCur: b.obj === cv.curBoard
                    readonly property bool isAnc: cv.curAnc.indexOf(b.obj) >= 0
                    readonly property bool inner: b.anc.indexOf(cv.curBoard) >= 0
                    readonly property bool outer: !isCur && !isAnc && !inner && !b.root
                    // One wash step per level in; at most `depthShown` levels show.
                    readonly property int lvl: inner ? rel : Math.max(1, rel + 1)
                    readonly property bool flagged: b.conflicted || b.orphan
                    // The tab stands in the gap above the board, so it is no taller than that gap
                    // on screen; too small to read, it is left out.
                    readonly property real tabFit: Math.min(1, (cv.gap / b.s * px - 4) / 22)
                    readonly property bool hasTab: !b.root && !isCur && lvl <= 2 && tabFit >= 0.7
                    readonly property color fill: isCur ? cv.bg : flagged ? cv.flagWash : cv.washOf(lvl)
                    x: b.wx + (moving ? cv.dragDx : 0)
                    y: b.wy + (moving ? cv.dragDy : 0)
                    width: b.w
                    height: b.h
                    scale: b.ws
                    transformOrigin: Item.TopLeft
                    Behavior on x { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on y { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on width { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on height { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    z: moving ? 50 : 0
                    visible: b.root ? isCur : seen && !isAnc && lvl <= cv.depthShown && px * b.w > 4
                    opacity: moving ? 0.85 : outer ? 0.45 : cv.level === 2 && !isCur ? 0.4 : 1

                    // The body: a wash with no outline (the board in view: a sheet with a
                    // hairline). Square at the top left, where the tab joins. The root is not drawn.
                    Rectangle {
                        anchors.fill: parent
                        visible: !boardDel.b.root
                        radius: 30
                        topLeftRadius: boardDel.hasTab ? 0 : 30
                        color: boardDel.fill
                        border.width: boardDel.isCur ? 1 / boardDel.px : 0
                        border.color: cv.line
                    }
                    // A drop lands here: a ring, constant on screen.
                    Rectangle {
                        anchors.fill: parent
                        visible: cv.dropTarget === boardDel.b.obj && !boardDel.b.root
                        radius: 30
                        topLeftRadius: boardDel.hasTab ? 0 : 30
                        color: "transparent"
                        border.width: 2 / boardDel.px
                        border.color: cv.accent
                    }
                    // Step into a board by clicking it; double-click the board you are in for
                    // a new document there.
                    TapHandler {
                        gesturePolicy: TapHandler.ReleaseWithinBounds
                        enabled: !boardDel.b.root || boardDel.isCur
                        onTapped: {
                            if (point.modifiers & Qt.ShiftModifier && !boardDel.b.root) { cv.openBeside({ obj: boardDel.b.obj, parents: true }); return }
                            cv.forceActiveFocus()
                            if (!boardDel.isCur && !boardDel.b.root) cv.goTo({ k: "board", id: boardDel.b.obj })
                        }
                        onDoubleTapped: {
                            if (boardDel.isCur && !cv.readOnly) cv.newAt("doc")
                        }
                    }

                    // An empty board says so, once it is wide enough; a click there starts a
                    // document on it. Constant size on screen.
                    Item {
                        visible: !cv.readOnly && boardDel.b.empty && !boardDel.b.root && boardDel.px * boardDel.b.w >= 200
                        width: emptyRow.implicitWidth + 16
                        height: 28
                        x: (boardDel.b.w - width) / 2
                        y: (boardDel.b.h - height) / 2
                        scale: 1 / boardDel.px
                        Row {
                            id: emptyRow
                            anchors.centerIn: parent
                            spacing: 7
                            Glyph { width: 10; height: 10; d: "M6 1v10M1 6h10"; box: 12; stroke: 1.6
                                    anchors.verticalCenter: parent.verticalCenter }
                            Text {
                                text: "Nothing here yet"
                                color: cv.muted
                                font.family: cv.proseFont; font.pixelSize: 12
                            }
                        }
                        MouseArea {
                            anchors.fill: parent
                            cursorShape: Qt.PointingHandCursor
                            onClicked: {
                                var b = boardDel.b
                                cv.forceActiveFocus()
                                cv.newOn("doc", cv.boards[b.obj], null)
                            }
                        }
                    }

                    // The tab: the board's name, sitting on its top edge, constant on screen.
                    // Hovered, the name darkens and the count shows. Drag it to move the board.
                    Item {
                        id: boardLabel
                        visible: boardDel.hasTab && boardDel.px * boardDel.b.w > 90
                        width: Math.min(tabRow.implicitWidth + 20, boardDel.px * boardDel.b.w / boardDel.tabFit)
                        height: 22
                        y: -height
                        scale: boardDel.tabFit / boardDel.px
                        transformOrigin: Item.BottomLeft
                        Rectangle {
                            anchors.fill: parent
                            topLeftRadius: 8; topRightRadius: 8
                            color: boardDel.fill
                        }
                        Item {
                            anchors.fill: parent
                            clip: true
                            Row {
                                id: tabRow
                                x: 10
                                anchors.verticalCenter: parent.verticalCenter
                                anchors.verticalCenterOffset: 1
                                spacing: 6
                                FlagBadge { size: 13; visible: boardDel.flagged; anchors.verticalCenter: parent.verticalCenter }
                                Text {
                                    textFormat: Text.PlainText
                                    id: tabName
                                    text: boardDel.b.title
                                    color: boardDel.flagged ? cv.flagText : labelHover.hovered ? cv.fg : cv.muted
                                    font.family: cv.proseFont; font.pixelSize: 12; font.weight: Font.DemiBold
                                }
                                Text {
                                    textFormat: Text.PlainText
                                    text: cv.countText(boardDel.b.docs, boardDel.b.subs)
                                    visible: labelHover.hovered && text !== ""
                                    color: cv.muted
                                    font.family: cv.proseFont; font.pixelSize: 11
                                    anchors.baseline: tabName.baseline
                                }
                            }
                        }
                        HoverHandler { id: labelHover; cursorShape: Qt.OpenHandCursor }
                        TapHandler {
                            acceptedButtons: Qt.LeftButton
                            gesturePolicy: TapHandler.ReleaseWithinBounds
                            onTapped: cv.goTo({ k: "board", id: boardDel.b.obj })
                        }
                        TapHandler {
                            acceptedButtons: Qt.RightButton
                            onTapped: cardMenu.openFor({ board: true, obj: boardDel.b.obj, title: boardDel.b.title })
                        }
                        DragHandler {
                            target: null
                            enabled: !cv.readOnly
                            // Once it has the drag, the pan underneath may not take it over.
                            grabPermissions: PointerHandler.CanTakeOverFromAnything
                            onActiveChanged: {
                                var at = cv.mapFromItem(null, centroid.scenePosition.x, centroid.scenePosition.y)
                                if (active) cv.startDrag("board:" + boardDel.b.obj, boardDel.b.obj)
                                else cv.endDrag(false, at.x, at.y, false)
                            }
                            onCentroidChanged: {
                                if (!active) return
                                var at = cv.mapFromItem(null, centroid.scenePosition.x, centroid.scenePosition.y)
                                cv.moveDrag(centroid.scenePosition.x - centroid.scenePressPosition.x,
                                            centroid.scenePosition.y - centroid.scenePressPosition.y, at.x, at.y)
                            }
                            onCanceled: cv.endDrag(false, 0, 0, true)
                        }
                    }
                }
            }

            Repeater {
                model: cardSlots
                delegate: Item {
                    id: card
                    required property string key
                    required property int rev
                    readonly property var p: (rev, cv.cardOf[key])
                    readonly property bool moving: cv.dragKey === p.key
                                                   || (cv.dragRoot !== "" && p.anc.indexOf(cv.dragRoot) >= 0)
                    // The card in hand (not one riding along on a dragged board).
                    readonly property bool held: cv.dragKey === p.key
                    readonly property bool seen: moving || cv.settling || cv.near(p.wx, p.wy, cv.cardW * p.ws, cv.cardH * p.ws)
                    readonly property real px: seen ? cv.zoom * p.ws : 1
                    readonly property int rel: p.depth - 1 - cv.curDepth
                    // A card out of view keeps the face it had: at each step in, all the cards
                    // of a depth would change theirs at once.
                    property string lod: "dot"
                    readonly property string wantLod: seen ? cv.lodAt(cv.zoom * p.ws) : ""
                    onWantLodChanged: if (wantLod !== "") lod = wantLod
                    readonly property var peers: cv.peersOn(p.obj)
                    readonly property bool hot: cardHover.hovered
                    readonly property bool close: cv.level === 2 && cv.closeKey === p.key
                    // The document as it is set, when there is a picture of it.
                    readonly property var page: p.set && cv.faces ? cv.faces.of[p.obj] || null : null
                    readonly property string wanted: p.set && cv.faces && visible ? p.set + cv.faces.ink : ""
                    onWantedChanged: if (wanted !== "") cv.faces.want(p.obj, p.set)
                    readonly property bool lifted: held || close
                    readonly property bool flagged: p.conflicted || p.orphan
                    readonly property real corner: cv.cardRadius(px)
                    // On a board outside the one in view.
                    readonly property bool outer: p.anc.indexOf(cv.curBoard) < 0
                    x: p.wx + (moving ? cv.dragDx : 0)
                    y: p.wy + (moving ? cv.dragDy : 0)
                    width: cv.cardW
                    height: cv.cardH
                    scale: p.ws
                    transformOrigin: Item.TopLeft
                    Behavior on x { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on y { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    Behavior on scale { enabled: cv.settling; NumberAnimation { duration: 140; easing.type: Easing.OutCubic } }
                    z: moving ? 60 : 1
                    visible: seen && rel <= cv.depthShown && px * cv.cardW > 5
                    opacity: outer ? 0.45 : cv.level === 2 && !close ? 0.4 : 1

                    // The paper; tilted while in hand (the delegate's own scale is about its
                    // top left, so the tilt lives here, about the centre).
                    Item {
                        id: paper
                        anchors.fill: parent
                        rotation: card.held ? -2.5 : 0
                        // At rest: a 1px drop, left out when the card is small on screen (or
                        // faded: it would show through the paper).
                        Rectangle {
                            visible: !card.lifted && card.px * cv.cardW >= 60 && card.opacity === 1
                            anchors.fill: parent
                            anchors.topMargin: 1 / card.px
                            anchors.bottomMargin: -1 / card.px
                            radius: card.corner
                            color: cv.shadowRest
                        }
                        // Lifted (in hand, or close up): a soft shadow under it. One card at a
                        // time, so only that card makes the items.
                        Loader {
                            anchors.fill: parent
                            active: card.lifted
                            sourceComponent: Item {
                                RectangularShadow {
                                    anchors.fill: parent
                                    radius: card.corner
                                    offset: Qt.vector2d(0, 14 / card.px)
                                    blur: 32 / card.px
                                    spread: -16 / card.px
                                    color: cv.shadowLift
                                }
                                RectangularShadow {
                                    anchors.fill: parent
                                    radius: card.corner
                                    offset: Qt.vector2d(0, 1 / card.px)
                                    blur: 2 / card.px
                                    color: cv.shadowNear
                                }
                            }
                        }
                        Rectangle {
                            anchors.fill: parent
                            radius: card.corner
                            color: cv.bg
                        }
                        Loader {
                            anchors.fill: parent
                            active: !!card.page || !!card.p.pictured
                            sourceComponent: card.page ? setC : picturedC
                        }
                        Loader {
                            anchors.fill: parent
                            sourceComponent: card.page || card.p.pictured ? (card.lod === "near" ? nearFootC : card.lod === "mid" ? midFootC : null)
                                           : card.lod === "near" ? nearC : card.lod === "mid" ? midC
                                           : card.lod === "far" ? farC : dotC
                        }
                        // Who is here, far out: small beads at the bottom left.
                        Row {
                            visible: (card.lod === "far" || card.lod === "dot") && card.peers.length > 0
                            anchors.left: parent.left
                            anchors.bottom: parent.bottom
                            anchors.leftMargin: 13 / card.px
                            anchors.bottomMargin: 11 / card.px
                            scale: 1 / card.px
                            transformOrigin: Item.BottomLeft
                            spacing: 4
                            Repeater {
                                model: card.peers
                                Rectangle {
                                    required property var modelData
                                    width: 6; height: 6; radius: 3
                                    color: cv.tintFor(modelData.name)
                                }
                            }
                        }
                        // The edge, over the contents (the near view's fade must not hide it):
                        // a hairline, darker on hover; clay in hand, teal when flagged.
                        Rectangle {
                            anchors.fill: parent
                            radius: card.corner
                            color: "transparent"
                            border.width: Math.min(40, 1 / card.px)
                            border.color: card.held ? cv.accent : card.flagged ? cv.flag
                                        : card.hot ? cv.hoverLine : cv.cardLine
                        }
                    }

                    Component {
                        id: midFootC
                        Item {
                            MidFoot { anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                      anchors.leftMargin: 40; anchors.rightMargin: 40; anchors.bottomMargin: 18 / card.px
                                      c: card }
                        }
                    }
                    Component {
                        id: nearFootC
                        Item {
                            NearFoot { anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                       anchors.leftMargin: 40; anchors.rightMargin: 28 / card.px; anchors.bottomMargin: 26 / card.px
                                       c: card }
                        }
                    }
                    Component { id: picturedC; Pictured { c: card } }
                    Component { id: setC; SetPage { c: card } }
                    Component {
                        id: dotC
                        Item {
                            Item {
                                x: 46; y: 46; width: cv.cardW - 92; height: cv.cardH - 92
                                clip: true
                                Stack { width: parent.width; look: "dot"; items: card.p.bars.slice(0, 7); shown: card.visible }
                            }
                        }
                    }
                    Component {
                        id: farC
                        Item {
                          Item {
                          x: 38; y: 38; width: cv.cardW - 76; height: cv.cardH - 76
                          clip: true
                          Column {
                            spacing: 0
                            Text {
                                textFormat: Text.PlainText
                                width: cv.cardW - 76
                                text: card.p.title
                                color: cv.fg
                                font.family: cv.proseFont; font.pixelSize: 46; font.weight: 650
                                font.letterSpacing: -0.46
                                wrapMode: Text.Wrap; maximumLineCount: 4; elide: Text.ElideRight
                                lineHeight: 1.1
                                renderType: Text.QtRendering
                            }
                            Item { width: 1; height: 30 }
                            Stack { width: cv.cardW - 76; look: "far"; items: card.p.bars.slice(0, 7); shown: card.visible }
                          }
                          }
                        }
                    }
                    Component {
                        id: midC
                        Item {
                          Item {
                            id: midBox
                            x: 40; y: 36
                            width: cv.cardW - 80
                            height: cv.cardH - 36 - 44 / card.px  // the foot's row is below
                            clip: true
                            Column {
                                width: parent.width
                                spacing: 0
                                Text {
                                    textFormat: Text.PlainText
                                    width: parent.width
                                    text: card.p.title
                                    color: cv.fg
                                    font.family: cv.proseFont; font.pixelSize: 38; font.weight: 650
                                    font.letterSpacing: -0.38
                                    wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                                    renderType: Text.QtRendering
                                }
                                Stack { width: parent.width; look: "mid"; items: card.p.heads.slice(0, 5); shown: card.visible
                                        room: midBox.height - y }
                            }
                          }
                            Loader { anchors.fill: parent; sourceComponent: midFootC }
                        }
                    }
                    Component {
                        id: nearC
                        Item {
                            clip: true
                            Column {
                                x: 40; y: 36
                                width: cv.cardW - 80
                                spacing: 0
                                Text {
                                    textFormat: Text.PlainText
                                    width: parent.width
                                    text: card.p.title
                                    color: cv.fg
                                    font.family: cv.proseFont; font.pixelSize: 28; font.weight: 650
                                    font.letterSpacing: -0.28
                                    wrapMode: Text.Wrap
                                    bottomPadding: 0
                                    renderType: Text.QtRendering
                                }
                                Stack { width: parent.width; look: "near"; items: card.p.lines; shown: card.visible }
                            }
                            Rectangle {
                                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                                height: 74
                                gradient: Gradient {
                                    GradientStop { position: 0; color: Qt.rgba(cv.bg.r, cv.bg.g, cv.bg.b, 0) }
                                    GradientStop { position: 0.46; color: cv.bg }
                                }
                            }
                            Loader { anchors.fill: parent; sourceComponent: nearFootC }
                        }
                    }
                    HoverHandler { id: cardHover; cursorShape: Qt.PointingHandCursor }
                    // It may be opened next.
                    Timer { interval: 60; running: cardHover.hovered && !!p.set && !!cv.faces; onTriggered: cv.faces.view.typst.ready(p.obj) }
                    // Click: a card on a board comes close; a card close up opens.
                    TapHandler {
                        acceptedButtons: Qt.LeftButton
                        gesturePolicy: TapHandler.ReleaseWithinBounds
                        onTapped: {
                            if (point.modifiers & Qt.ShiftModifier) { cv.openBeside({ obj: card.p.obj }); return }
                            cv.forceActiveFocus()
                            if (card.px >= 0.7 * cv.closeK) cv.enterEditor(card.p)
                            else cv.goTo({ k: "card", key: card.p.key })
                        }
                    }
                    TapHandler {
                        acceptedButtons: Qt.RightButton
                        onTapped: cardMenu.openFor({ board: false, obj: card.p.obj, title: card.p.title,
                                                     ref: card.p.ref, boardObj: card.p.board, notes: card.p.notes })
                    }
                    // Drag to move; Alt-drag puts the same document on another board as well.
                    DragHandler {
                        target: null
                        acceptedModifiers: Qt.NoModifier
                        enabled: !cv.readOnly
                        // Once it has the drag, the pan underneath may not take it over.
                        grabPermissions: PointerHandler.CanTakeOverFromAnything
                        onActiveChanged: card.dragActive(this, false)
                        onCentroidChanged: card.dragMoved(this)
                        onCanceled: cv.endDrag(false, 0, 0, true)
                    }
                    DragHandler {
                        target: null
                        acceptedModifiers: Qt.AltModifier
                        enabled: !cv.readOnly
                        // Once it has the drag, the pan underneath may not take it over.
                        grabPermissions: PointerHandler.CanTakeOverFromAnything
                        onActiveChanged: card.dragActive(this, true)
                        onCentroidChanged: card.dragMoved(this)
                        onCanceled: cv.endDrag(false, 0, 0, true)
                    }
                    function dragActive(h, alt) {
                        var at = cv.mapFromItem(null, h.centroid.scenePosition.x, h.centroid.scenePosition.y)
                        if (h.active) cv.startDrag(card.p.key, "")
                        else if (cv.dragKey === card.p.key) cv.endDrag(alt, at.x, at.y, false)
                    }
                    function dragMoved(h) {
                        if (!h.active) return
                        var at = cv.mapFromItem(null, h.centroid.scenePosition.x, h.centroid.scenePosition.y)
                        cv.moveDrag(h.centroid.scenePosition.x - h.centroid.scenePressPosition.x,
                                    h.centroid.scenePosition.y - h.centroid.scenePressPosition.y, at.x, at.y)
                    }
                }
            }
        }

        // A history row under the pointer: a ring around what it refers to.
        Rectangle {
            id: histRing
            readonly property var bd: cv.histHover !== "" && cv.histHover !== cv.rootId && cv.boards[cv.histHover]
                                      && cv.boards[cv.histHover].ws !== undefined ? cv.boards[cv.histHover] : null
            readonly property var cd: !bd && cv.histHover !== "" ? (cv.byKey[cv.homeKeys[cv.histHover]] || null) : null
            readonly property var r: bd ? cv.boardRect(bd) : cd ? cv.cardRect(cd) : null
            readonly property real rad: bd ? 30 * bd.ws * cv.zoom : cd ? cv.cardRadius(cd.ws * cv.zoom) * cd.ws * cv.zoom : 0
            visible: r !== null && cv.dragKey === ""
            x: r ? r.x * cv.zoom + cv.tx - 4 : 0
            y: r ? r.y * cv.zoom + cv.ty - 4 : 0
            width: r ? r.w * cv.zoom + 8 : 0
            height: r ? r.h * cv.zoom + 8 : 0
            radius: rad + 3
            // A board's top left is square under its tab.
            topLeftRadius: bd && bd.obj !== cv.curBoard ? 3 : rad + 3
            color: "transparent"
            border.width: 1.5
            border.color: cv.accent
        }

        // What the keyboard is on.
        Rectangle {
            objectName: "pickRing"
            readonly property bool card: cv.pick.indexOf("card:") === 0
            readonly property var r: (cv.cardItems, cv.boardItems, cv.pick !== "" ? cv.rectOf(cv.pick) : null)
            readonly property real out: 4
            visible: r !== null && cv.dragKey === "" && cv.level !== 2 && !lens.visible
            x: r ? r.x * cv.zoom + cv.tx - out : 0
            y: r ? r.y * cv.zoom + cv.ty - out : 0
            width: r ? r.w * cv.zoom + 2 * out : 0
            height: r ? r.h * cv.zoom + 2 * out : 0
            radius: !r ? 0 : card ? cv.cardRadius(r.w / cv.cardW * cv.zoom) * r.w / cv.cardW * cv.zoom + 3 : 12
            color: "transparent"
            border.width: 2
            border.color: cv.accent
        }

        // Flags: constant size, pinned under a board, above a card. The one thing that shouts.
        Repeater {
            model: cv.flagItems
            delegate: Rectangle {
                id: flag
                required property var modelData
                readonly property var f: modelData
                readonly property var r: f.board ? (cv.boards[f.obj] ? cv.boardRect(cv.boards[f.obj]) : null)
                                                 : (cv.byKey[f.key] ? cv.cardRect(cv.byKey[f.key]) : null)
                readonly property real sx: r ? r.x * cv.zoom + cv.tx : 0
                readonly property real sy: r ? r.y * cv.zoom + cv.ty : 0
                readonly property bool pairLead: cv.loopPair !== null && cv.loopPair[0].obj === f.obj
                readonly property bool pairTail: cv.loopPair !== null && cv.loopPair[1].obj === f.obj
                // Only while what it flags is on screen.
                visible: r !== null && r.w * cv.zoom > 60 && cv.dragKey === "" && !pairTail
                         && sx < cv.width && sx + r.w * cv.zoom > 0 && sy < cv.height && sy + r.h * cv.zoom > 0
                x: r ? Math.max(4, Math.min(cv.width - width - 4, r.x * cv.zoom + cv.tx)) : 0
                y: r ? Math.max(48, f.board ? sy + r.h * cv.zoom + 10 : sy - height - 10) : 0
                width: flagRow.implicitWidth + 13
                height: 32
                radius: 9
                color: cv.bg
                border.width: 1
                border.color: cv.flagLine
                Row {
                    id: flagRow
                    x: 8
                    anchors.verticalCenter: parent.verticalCenter
                    spacing: 8
                    FlagBadge { size: 14; anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        textFormat: Text.PlainText
                        anchors.verticalCenter: parent.verticalCenter
                        // The hub's read does not say which boards competed (or which board
                        // a loop ran through), so the one choice is to keep it where it is.
                        text: flag.pairLead ? "Moved into each other, so both wait on " + cv.rootName + "."
                            : flag.f.looped ? "Moved into each other, so it waits on " + cv.rootName + "."
                            : flag.f.orphan ? "Its board is gone, so it waits on " + cv.rootName + "."
                                            : "Moved two ways."
                        color: cv.fg
                        font.family: cv.proseFont; font.pixelSize: 12
                    }
                    FlagButton {
                        anchors.verticalCenter: parent.verticalCenter
                        text: flag.pairLead ? "Keep both here" : "Keep it here"
                        onClicked: {
                            if (flag.pairLead) { cv.settle(cv.loopPair[0]); cv.settle(cv.loopPair[1]) }
                            else cv.settle(flag.f)
                        }
                    }
                }
            }
        }

        // Two boards moved into each other, side by side: a two-way arrow between them.
        Glyph {
            id: loopArrow
            readonly property var geo: {
                if (!cv.loopPair) return null
                var a = cv.boardRect(cv.boards[cv.loopPair[0].obj]), b = cv.boardRect(cv.boards[cv.loopPair[1].obj])
                var top = Math.max(a.y, b.y), bottom = Math.min(a.y + a.h, b.y + b.h)
                if (bottom <= top) return null
                return { gx: a.x + a.w, gw: b.x - (a.x + a.w), cy: (top + bottom) / 2 }
            }
            readonly property real gap: geo ? geo.gw * cv.zoom : 0
            visible: geo !== null && gap >= 40 && gap <= 240 && cv.dragKey === ""
            width: 36; height: 20
            x: geo ? (geo.gx + geo.gw / 2) * cv.zoom + cv.tx - width / 2 : 0
            y: geo ? geo.cy * cv.zoom + cv.ty - height / 2 : 0
            box: 36; boxH: 20; stroke: 1.6
            ink: cv.flag
            d: "M4 6h28m0 0-5-4m5 4-5 4M32 14H4m0 0 5-4m-5 4 5 4"
        }
    }

    function countText(docs, subs) {
        var parts = []
        if (docs > 0) parts.push(docs + (docs === 1 ? " doc" : " docs"))
        if (subs > 0) parts.push(subs + (subs === 1 ? " board" : " boards"))
        return parts.join(" · ")
    }

    // ── chrome ────────────────────────────────────────────────────────────
    function goCrumb(c) {
        if (c.key) goTo({ k: "card", key: c.key })
        else if (c.id === rootId) goTo({ k: "root" })
        else goTo({ k: "board", id: c.id })
    }
    // The path along the top, as plain text; each segment goes there.
    Item {
        id: pathBar
        x: 18; y: 12
        height: 32
        width: Math.min(cv.width - toolBar.width - 48, crumbRow.implicitWidth)
        visible: cv.crumbs.length > 0 && !cv.bare
        clip: true
        MouseArea { anchors.fill: parent }
        Row {
            id: crumbRow
            anchors.verticalCenter: parent.verticalCenter
            spacing: 7
            Glyph { width: 13; height: 13; d: "M2 6.5 7 2l5 4.5V12H2z"; box: 14; stroke: 1.3
                    anchors.verticalCenter: parent.verticalCenter }
            Repeater {
                model: cv.crumbs
                Row {
                    id: crumb
                    required property var modelData
                    required property int index
                    readonly property bool here: index === cv.crumbs.length - 1
                    spacing: 7
                    anchors.verticalCenter: parent.verticalCenter
                    Text {
                        visible: crumb.index > 0
                        text: "›"
                        color: cv.line2
                        font.family: cv.proseFont; font.pixelSize: 13
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Text {
                        textFormat: Text.PlainText
                        text: crumb.modelData.title
                        color: crumb.here || crumbHover.hovered ? cv.fg : cv.muted
                        font.family: cv.proseFont; font.pixelSize: 13
                        font.weight: crumb.here ? Font.DemiBold : Font.Normal
                        anchors.verticalCenter: parent.verticalCenter
                        HoverHandler { id: crumbHover; cursorShape: Qt.PointingHandCursor }
                        TapHandler {
                            onTapped: cv.goCrumb(crumb.modelData)
                        }
                    }
                }
            }
        }
    }

    // + Board and + Document, on the board in view.
    Row {
        id: toolBar
        anchors.right: parent.right
        anchors.rightMargin: cv.historyOpen ? 314 : 14
        y: 14
        spacing: 2
        visible: cv.boards[cv.rootId] !== undefined && !cv.readOnly
        ChromeButton {
            text: "+ Board"
            tip: "A new board on this board (B: where the pointer is)"
            enabled: cv.live
            onClicked: cv.newAt("board", true)
        }
        ChromeButton {
            text: "+ Document"
            tip: "A new document on this board (N: where the pointer is)"
            onClicked: cv.newAt("doc", true)
        }
        ChromeButton {
            text: "+ Typst"
            tip: "A new Typst document on this board"
            enabled: cv.live
            onClicked: cv.newAt("typst", true)
        }
    }

    // Zoom: the four levels as words, the current one marked. Hovered, a pill shows with up
    // a level, down a level and fit; their room is kept at rest so the words never move.
    Item {
        id: hud
        anchors.right: parent.right
        anchors.rightMargin: cv.historyOpen ? 314 : 14
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 14
        width: hudRow.implicitWidth + 8
        height: 30
        visible: cv.boards[cv.rootId] !== undefined
        readonly property bool open: hudHover.hovered
        HoverHandler { id: hudHover }
        MouseArea { anchors.fill: parent }
        Rectangle {
            anchors.fill: parent
            radius: 15
            // At rest still paper under it: a board can lie right behind these words.
            color: hud.open ? cv.soft : cv.level === 1 ? cv.outside : cv.bg
            opacity: hud.open ? 1 : 0.86
            Behavior on opacity { NumberAnimation { duration: 110 } }
        }
        Row {
            id: hudRow
            x: 4
            anchors.verticalCenter: parent.verticalCenter
            HudRound { text: "−"; tip: "Up one level (Esc or Cmd+minus)"; onClicked: cv.zoomStep(-1) }
            Repeater {
                model: [cv.rootName, "Board", "Card", "Editor"]
                Item {
                    id: step
                    required property string modelData
                    required property int index
                    readonly property bool current: cv.level === index
                    width: stepRow.implicitWidth + 14
                    height: 24
                    anchors.verticalCenter: parent.verticalCenter
                    Row {
                        id: stepRow
                        x: 7
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 5
                        Rectangle {
                            visible: step.current
                            width: 5; height: 5; radius: 2.5
                            color: cv.accent
                            anchors.verticalCenter: parent.verticalCenter
                        }
                        Text {
                            textFormat: Text.PlainText
                            text: step.modelData
                            width: Math.min(implicitWidth, 160)
                            elide: Text.ElideRight
                            color: step.current || stepArea.containsMouse ? cv.fg : cv.muted
                            font.family: cv.proseFont; font.pixelSize: 12
                            font.weight: step.current ? Font.DemiBold : Font.Normal
                        }
                    }
                    MouseArea {
                        id: stepArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: step.index === 3 ? cv.zoomStep(1) : cv.goLevel(step.index)
                    }
                }
            }
            HudRound { text: "+"; tip: "Down one level (Cmd+plus)"; onClicked: cv.zoomStep(1) }
            HudRound { glyph: "M1.5 5V1.5H5M9 1.5h3.5V5M12.5 9v3.5H9M5 12.5H1.5V9"; tip: "Fit this board (0)"
                       onClicked: cv.fitCurrent() }
        }
    }

    // Why the canvas is limited, or empty.
    Rectangle {
        anchors.left: parent.left
        anchors.bottom: parent.bottom
        anchors.margins: 12
        visible: cv.note !== "" && cv.boards[cv.rootId] !== undefined
        width: Math.min(cv.width - hud.width - 48, noteText.implicitWidth + 24)
        height: 30
        radius: 8
        color: cv.bg
        border.color: cv.line
        Text {
            textFormat: Text.PlainText
            id: noteText
            anchors.verticalCenter: parent.verticalCenter
            x: 12
            width: parent.width - 24
            elide: Text.ElideRight
            text: cv.note
            color: cv.muted
            font.family: cv.proseFont; font.pixelSize: 12
        }
    }
    Column {
        anchors.centerIn: parent
        spacing: 12
        visible: cv.active && (cv.boards[cv.rootId] === undefined || (cv.cardItems.length === 0 && cv.boardItems.length <= 1))
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            text: cv.space === "" ? "Join a space to see its boards"
                : cv.locked ? "This space is not open to you yet"
                : !cv.everLoaded ? "Reading the boards…"
                : "Nothing here yet"
            color: cv.fg
            font.family: cv.proseFont; font.pixelSize: 16; font.weight: Font.DemiBold
        }
        Text {
            textFormat: Text.PlainText
            anchors.horizontalCenter: parent.horizontalCenter
            visible: cv.everLoaded
            text: cv.locked ? "It opens by itself once you are let in. Its people page says how that stands."
                : cv.readOnly ? "" : cv.live ? "Double-click to start a document, or press B for a board."
                          : "Start a document with + Document."
            color: cv.muted
            font.family: cv.proseFont; font.pixelSize: 13
        }
    }

    // ── board history ─────────────────────────────────────────────────────
    // Grey sentences on a thread; only the thing that changed stands out.
    Rectangle {
        id: historyPanel
        visible: cv.historyOpen
        anchors.right: parent.right
        anchors.top: parent.top
        anchors.bottom: parent.bottom
        width: 300
        color: cv.bg
        Rectangle { width: 1; height: parent.height; color: cv.line }
        // Presses and scrolls stay in the panel.
        MouseArea { anchors.fill: parent; acceptedButtons: Qt.AllButtons; onWheel: function(w) { w.accepted = true } }
        Text {
            x: 20
            height: 44
            verticalAlignment: Text.AlignVCenter
            text: "History"
            color: cv.fg
            font.family: cv.proseFont; font.pixelSize: 13; font.weight: Font.DemiBold
        }
        Rectangle {
            anchors.right: parent.right; anchors.rightMargin: 10
            y: 9
            width: 26; height: 26; radius: 8
            color: closeArea.containsMouse ? cv.soft : "transparent"
            Glyph { anchors.centerIn: parent; width: 10; height: 10; d: "M2 2l8 8M10 2l-8 8"; box: 12; stroke: 1.4 }
            MouseArea {
                id: closeArea
                anchors.fill: parent
                hoverEnabled: true
                cursorShape: Qt.PointingHandCursor
                onClicked: cv.historyOpen = false
            }
            ToolTip.visible: closeArea.containsMouse
            ToolTip.delay: 600
            ToolTip.text: "Close (Esc)"
        }
        Text {
            textFormat: Text.PlainText
            x: 20; y: 56
            width: parent.width - 40
            visible: cv.historyError !== "" || (cv.historyEntries.length === 0 && !cv.historyLoading)
            text: cv.historyError !== "" ? cv.historyError : "No changes to boards yet."
            wrapMode: Text.Wrap
            color: cv.muted
            font.family: cv.proseFont; font.pixelSize: 12
        }
        ListView {
            id: histList
            anchors.fill: parent
            anchors.topMargin: 44
            anchors.leftMargin: 10
            anchors.rightMargin: 10
            clip: true
            model: cv.historyEntries
            section.property: "day"
            section.delegate: Item {
                id: dayHead
                required property string section
                width: histList.width
                height: dayText.implicitHeight + 18
                // The thread runs on through a day label, but starts at the first bead.
                Rectangle {
                    x: 12; width: 1; height: parent.height
                    visible: cv.historyEntries.length > 0 && cv.historyEntries[0].day !== dayHead.section
                    color: cv.line
                }
                Text {
                    textFormat: Text.PlainText
                    id: dayText
                    x: 26; y: 14
                    text: dayHead.section
                    color: cv.muted
                    font.family: cv.proseFont; font.pixelSize: 12
                }
            }
            delegate: Item {
                id: entry
                required property var modelData
                required property int index
                width: histList.width
                height: Math.max(18, sentence.implicitHeight) + 12
                // The thread, behind the beads: from the first bead to the last.
                Rectangle {
                    x: 12; width: 1
                    y: entry.index === 0 ? 15 : 0
                    height: (entry.index === histList.count - 1 ? 15 : entry.height) - y
                    visible: height > 0
                    color: cv.line
                }
                Rectangle {
                    anchors.fill: parent
                    radius: 8
                    color: entryHover.hovered ? cv.soft : "transparent"
                }
                // The author's bead; its ring is teal for a move behind an open flag.
                Rectangle {
                    x: 7; y: 10
                    width: 11; height: 11; radius: 5.5
                    color: cv.behindFlag(entry.modelData) ? cv.flag : entryHover.hovered ? cv.soft : cv.bg
                    Rectangle {
                        anchors.centerIn: parent
                        width: 7; height: 7; radius: 3.5
                        color: cv.tintFor(entry.modelData.author)
                    }
                }
                Text {
                    id: sentence
                    x: 28; y: 6
                    width: parent.width - x - 12 - when.width - 10
                    text: cv.describe(entry.modelData)
                    textFormat: Text.RichText
                    wrapMode: Text.Wrap
                    color: cv.muted
                    font.family: cv.proseFont; font.pixelSize: 13
                    lineHeightMode: Text.FixedHeight
                    lineHeight: 18
                }
                Text {
                    textFormat: Text.PlainText
                    id: when
                    anchors.right: parent.right; anchors.rightMargin: 10
                    y: 6
                    height: 18
                    verticalAlignment: Text.AlignVCenter
                    text: Qt.formatTime(new Date(entry.modelData.at_ms), "hh:mm")
                    color: cv.muted
                    font.family: cv.proseFont; font.pixelSize: 11
                    font.features: { "tnum": 1 }
                }
                HoverHandler {
                    id: entryHover
                    cursorShape: Qt.PointingHandCursor
                    onHoveredChanged: {
                        if (hovered) cv.histHover = entry.modelData.node || ""
                        else if (cv.histHover === (entry.modelData.node || "")) cv.histHover = ""
                    }
                }
                TapHandler { onTapped: cv.showEntry(entry.modelData) }
            }
        }
    }

    // ── the lens: a card growing into the editor, or the editor shrinking onto a card ──
    property bool lensBusy: lens.visible
    function lensFull() { lens.grow({ x: width / 2 - 40, y: height / 2 - 40, w: 80, h: 80 }) }
    Rectangle {
        id: lens
        visible: false
        z: 100
        color: cv.bg
        border.color: cv.cardLine
        border.width: 1
        property bool growing: true
        function grow(r) {
            shrinkAnim.stop()
            x = r.x; y = r.y; width = r.w; height = r.h
            radius = Math.max(0, 16 * r.w / cv.cardW)
            opacity = 1
            growing = true
            visible = true
            growAnim.restart()
        }
        // Onto the card where it is on screen now: the camera may move meanwhile, so a scroll
        // that zoomed out of the editor carries on through the card.
        property string ontoKey: ""
        property real t: 0
        property real inset: 0
        function shrink(key, from) {
            growAnim.stop()
            ontoKey = key
            inset = from ? from.inset : 0
            t = 0
            radius = from ? from.corner : 0
            opacity = 1
            growing = false
            visible = true
            track()
            shrinkAnim.restart()
        }
        function track() {
            var p = cv.byKey[ontoKey]
            if (growing || !visible || !p) return
            var r = cv.screenRect(p)
            x = inset + (r.x - inset) * t; y = inset + (r.y - inset) * t
            var w = cv.width - 2 * inset, h = cv.height - 2 * inset
            width = w + (r.w - w) * t
            height = h + (r.h - h) * t
        }
        onTChanged: track()
        ParallelAnimation {
            id: growAnim
            NumberAnimation { target: lens; property: "x"; to: 0; duration: 240; easing.type: Easing.OutCubic }
            NumberAnimation { target: lens; property: "y"; to: 0; duration: 240; easing.type: Easing.OutCubic }
            NumberAnimation { target: lens; property: "width"; to: cv.width; duration: 240; easing.type: Easing.OutCubic }
            NumberAnimation { target: lens; property: "height"; to: cv.height; duration: 240; easing.type: Easing.OutCubic }
            NumberAnimation { target: lens; property: "radius"; to: 0; duration: 240 }
            onFinished: {
                cv.editorReached()
                lens.visible = false
            }
        }
        ParallelAnimation {
            id: shrinkAnim
            NumberAnimation { target: lens; property: "t"; from: 0; to: 1; duration: 250; easing.type: Easing.OutCubic }
            NumberAnimation { target: lens; property: "opacity"; to: 0; duration: 250; easing.type: Easing.InQuad }
            onFinished: lens.visible = false
        }
    }

    // ── menus ─────────────────────────────────────────────────────────────
    Menu {
        id: cardMenu
        property var target: ({})
        function openFor(t) {
            target = t
            popup()
        }
        background: Rectangle {
            implicitWidth: 200
            color: cv.bg; radius: 8; border.color: cv.line
        }
        MenuItem {
            text: cardMenu.target.board ? "Open board" : "Open"
            onTriggered: {
                var t = cardMenu.target
                if (t.board) cv.goTo({ k: "board", id: t.obj })
                else cv.enterEditor(cv.byKey[cv.homeKeys[t.obj]] || null)
            }
        }
        MenuItem {
            text: "Rename…"
            enabled: cv.live && !cv.readOnly
            onTriggered: renamer.ask(cardMenu.target.obj, cardMenu.target.title)
        }
        MenuItem {
            text: "Tidy up"
            visible: !!cardMenu.target.board && cv.live && !cv.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: cv.gesture("canvas_tidy", { board: cardMenu.target.obj })
        }
        MenuItem {
            text: "Copy as Typst"
            visible: !cardMenu.target.board && cv.live && !cv.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: cv.gesture("canvas_create_doc", { parent: cardMenu.target.boardObj || "", typst: true, like: cardMenu.target.obj },
                                    function(r) { if (r && r.node) cv.pendingOpen = r.node })
        }
        MenuItem {
            text: "Take off this board"
            visible: !!cardMenu.target.ref && !cv.readOnly
            height: visible ? implicitHeight : 0
            onTriggered: cv.gesture("canvas_remove_ref", { board: cardMenu.target.boardObj, doc: cardMenu.target.obj })
        }
        MenuItem {
            text: "Delete…"
            enabled: cv.live && !cardMenu.target.notes && !cv.readOnly
            onTriggered: deleter.ask(cardMenu.target)
        }
    }

    Menu {
        id: groundMenu
        property var target: null
        function openFor(b) {
            target = b
            popup()
        }
        background: Rectangle {
            implicitWidth: 200
            color: cv.bg; radius: 8; border.color: cv.line
        }
        MenuItem {
            text: "Tidy up"
            enabled: cv.live && !cv.readOnly
            onTriggered: cv.gesture("canvas_tidy", { board: groundMenu.target.obj === cv.rootId ? "" : groundMenu.target.obj })
        }
        MenuItem {
            text: "New document here"
            enabled: !cv.readOnly
            onTriggered: cv.newOn("doc", groundMenu.target, null)
        }
        MenuItem {
            text: "New Typst document here"
            enabled: cv.live && !cv.readOnly
            onTriggered: cv.newOn("typst", groundMenu.target, null)
        }
        MenuItem {
            text: "New board here"
            enabled: cv.live && !cv.readOnly
            onTriggered: cv.newOn("board", groundMenu.target, null)
        }
    }

    Popup {
        id: renamer
        property string obj: ""
        function ask(o, t) {
            obj = o
            nameField.text = t
            open()
            nameField.selectAll()
            nameField.forceActiveFocus()
        }
        anchors.centerIn: parent
        modal: true
        padding: 16
        background: Rectangle { color: cv.bg; radius: 10; border.color: cv.line }
        onClosed: cv.forceActiveFocus()
        contentItem: Column {
            spacing: 10
            Text { text: "Name"; color: cv.muted; font.family: cv.proseFont; font.pixelSize: 12 }
            TextField {
                id: nameField
                width: 280
                font.family: cv.proseFont; font.pixelSize: 14
                color: cv.fg
                background: Rectangle { color: cv.bg; radius: 7; border.color: nameField.activeFocus ? cv.accent : cv.line2 }
                onAccepted: renamer.commit()
                Keys.onEscapePressed: renamer.close()
                Keys.onPressed: function(event) { event.accepted = cv.fields.press(nameField, event) }
            }
        }
        function commit() {
            var t = nameField.text.replace(/\n/g, " ").trim()
            cv.gesture("canvas_rename", { node: obj, title: t })
            close()
        }
    }

    Popup {
        id: deleter
        property var target: ({})
        function ask(t) { target = t; open() }
        anchors.centerIn: parent
        modal: true
        padding: 18
        background: Rectangle { color: cv.bg; radius: 10; border.color: cv.line }
        onClosed: cv.forceActiveFocus()
        contentItem: Column {
            spacing: 14
            Text {
                textFormat: Text.PlainText
                text: "Delete “" + (deleter.target.title || "") + "”?" + (deleter.target.board ? " What is on it moves to " + cv.rootName + "." : "")
                color: cv.fg
                font.family: cv.proseFont; font.pixelSize: 14
            }
            Row {
                anchors.right: parent.right
                spacing: 8
                ChromeButton { text: "Keep"; onClicked: deleter.close() }
                ChromeButton {
                    text: "Delete"
                    current: true
                    onClicked: {
                        var title = deleter.target.title
                        cv.gesture("canvas_delete", { node: deleter.target.obj }, function() {
                            cv.notify(title + " is in the trash. " + cv.undoKey + " brings it back.")
                        })
                        deleter.close()
                    }
                }
            }
        }
    }

    // "Also on N boards": the same document elsewhere; a click goes to the next place.
    component AlsoOn: Text {
        id: also
        property var c: null
        visible: c !== null && (c.p.also > 0 || c.p.ref)
        text: {
            var n = c ? (cv.keysOf[c.p.obj] || []).length - 1 : 0
            return "also on " + n + (n === 1 ? " board" : " boards")
        }
        color: alsoHover.hovered ? cv.fg : cv.muted
        font.family: cv.proseFont
        HoverHandler { id: alsoHover; cursorShape: Qt.PointingHandCursor }
        TapHandler { gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: cv.cycleAlso(also.c.p) }
    }

    // Who is here: a bead each; a click follows them.
    component Beads: Row {
        id: beads
        property var c: null
        property int size: 7
        spacing: 5
        Repeater {
            model: beads.c ? beads.c.peers : []
            Rectangle {
                required property var modelData
                width: beads.size; height: beads.size; radius: beads.size / 2
                anchors.verticalCenter: parent.verticalCenter
                color: cv.tintFor(modelData.name)
                TapHandler { gesturePolicy: TapHandler.ReleaseWithinBounds; onTapped: cv.follow(parent.modelData) }
                HoverHandler { cursorShape: Qt.PointingHandCursor }
            }
        }
    }

    // A mid card's footer, constant on screen: beads at the left, the open comments at the
    // right. Laid out in screen px inside the card's units.
    // A card's lines, one under another; a row among them has a stack in each column, as the
    // page does. `look` is the level of detail (dot, far, mid, near) and `room` the height left
    // on the card. Plain Components: a stack holds rows that hold stacks.
    component Stack: Loader {
        property var items: []
        property string look: "near"
        property bool shown: true
        property real room: 0
        sourceComponent: stackC
    }
    readonly property var noLine: ({})
    Component {
        id: stackC
        Column {
            id: stack
            readonly property var q: parent
            readonly property string look: q ? q.look : "near"
            readonly property bool shown: !!q && q.shown
            readonly property real room: q ? q.room : 0
            spacing: look === "dot" ? 24 : look === "far" ? 10 : 0
            Repeater {
                model: stack.q ? stack.q.items : []
                Loader {
                    required property var modelData
                    readonly property string look: stack.look
                    readonly property bool shown: stack.shown
                    readonly property real room: stack.room - y
                    width: stack.width
                    sourceComponent: modelData.cols ? rowC : look === "near" ? nearLineC : look === "mid" ? midLineC : barC
                }
            }
        }
    }
    Component {
        id: rowC
        Row {
            id: row
            readonly property var q: parent
            readonly property var cols: q && q.modelData && q.modelData.cols ? q.modelData.cols : []
            spacing: !q || q.look === "near" ? 20 : 24
            Repeater {
                model: row.cols
                Loader {
                    required property var modelData
                    readonly property var items: modelData.items
                    readonly property string look: row.q ? row.q.look : "near"
                    readonly property bool shown: !!row.q && row.q.shown
                    readonly property real room: row.q ? row.q.room : 0
                    width: (row.width - row.spacing * (row.cols.length - 1)) / row.cols.length
                    sourceComponent: stackC
                }
            }
        }
    }
    Component {
        id: barC
        Bar {
            readonly property bool dot: !!parent && parent.look === "dot"
            modelData: parent ? parent.modelData : cv.noLine
            full: width
            thick: dot ? 30 : 12
            pictureH: dot ? 190 : 200
            shown: !!parent && parent.shown
        }
    }
    Component {
        id: midLineC
        Column {
            id: midLine
            readonly property var modelData: parent ? parent.modelData : cv.noLine
            readonly property real room: parent ? parent.room : 0
            readonly property bool shown: !!parent && parent.shown
            topPadding: midLine.modelData.img ? 14 : 22
            spacing: 6
            // Whether this much text fits above the card's foot: a line is left out rather than cut.
            function holds(h) { return topPadding + h <= room }
            Picture {
                visible: !!midLine.modelData.img
                artifact: midLine.modelData.img || ""
                width: parent.width
                // Smaller where the card runs out, rather than cut off.
                maxH: Math.max(70, Math.min(190, midLine.room - midLine.topPadding))
                shown: midLine.shown
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                id: midHead
                visible: !!midLine.modelData.h && midLine.holds(height)
                text: midLine.modelData.h || ""
                color: cv.fg
                font.family: cv.proseFont; font.pixelSize: 25; font.weight: Font.DemiBold
                elide: Text.ElideRight
                renderType: Text.QtRendering
            }
            Text {
                textFormat: Text.PlainText
                width: parent.width
                visible: !!midLine.modelData.first && (midHead.visible || !midLine.modelData.h)
                         && midLine.holds((midHead.visible ? midHead.height : 0) + height)
                text: midLine.modelData.first || ""
                color: cv.muted
                font.family: cv.proseFont; font.pixelSize: 24
                wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
                lineHeight: 1.2
                renderType: Text.QtRendering
            }
        }
    }
    Component {
        id: nearLineC
        Column {
          id: nearLine
          readonly property var modelData: parent ? parent.modelData : cv.noLine
          readonly property bool shown: !!parent && parent.shown
          Picture {
            visible: nearLine.modelData.kind === "img"
            artifact: nearLine.modelData.artifact || ""
            width: parent.width; maxH: 260; gapAbove: 10; gapBelow: 8
            shown: nearLine.shown
          }
          Text {
              textFormat: Text.PlainText
            readonly property var modelData: nearLine.modelData
            readonly property bool head: modelData.kind === "h1" || modelData.kind === "h2"
            visible: modelData.kind !== "img"
            width: parent.width
            text: (modelData.kind === "li" ? "•  " : "") + (modelData.text || "")
            color: cv.fg
            opacity: head ? 1 : 0.78
            topPadding: head ? 18 : 4
            bottomPadding: 0
            font.family: modelData.kind === "code" ? "Menlo" : cv.proseFont
            font.pixelSize: modelData.kind === "h1" ? 16 : modelData.kind === "h2" ? 14
                           : modelData.kind === "code" ? 11 : 13
            font.weight: head ? 650 : Font.Normal
            wrapMode: Text.Wrap
            maximumLineCount: head ? 2 : 4
            elide: Text.ElideRight
            lineHeight: head ? 1.2 : 1.55
            renderType: Text.QtRendering
          }
        }
    }
    // A document's picture on its card: whole, as wide as the card allows up to `maxH` tall;
    // a soft block until its bytes arrive (or when they are not PNG or JPEG). Only a card
    // that is drawn asks for them.
    component Picture: Item {
        id: pic
        property string artifact: ""
        property real maxH: 200
        property real gapAbove: 0
        property real gapBelow: 0
        property bool shown: true
        readonly property string url: (cv.imageRev, artifact !== "" ? cv.imageFor(artifact) : "")
        readonly property bool loaded: img.status === Image.Ready && img.implicitWidth > 0
        readonly property real ratio: loaded ? img.implicitHeight / img.implicitWidth : 0
        property real placeholderH: 0
        readonly property real fit: loaded ? Math.min(width / img.implicitWidth, maxH / img.implicitHeight) : 1
        height: gapAbove + gapBelow + (loaded ? img.implicitHeight * fit : placeholderH > 0 ? placeholderH : Math.min(maxH, width * 0.45))
        function ask() { if (shown && artifact !== "" && url === "" && cv.hub) cv.hub.requestImage(artifact) }
        onShownChanged: Qt.callLater(ask)
        onUrlChanged: Qt.callLater(ask)
        Component.onCompleted: Qt.callLater(ask)
        Rectangle {
            visible: !pic.loaded
            y: pic.gapAbove
            width: parent.width; height: parent.height - y - pic.gapBelow
            radius: 10
            color: cv.wash2
        }
        Image {
            id: img
            y: pic.gapAbove
            source: pic.url
            width: pic.loaded ? implicitWidth * pic.fit : 0
            height: pic.loaded ? implicitHeight * pic.fit : 0
            asynchronous: true
            smooth: true
            mipmap: true
        }
    }
    // A title that keeps its room at every level.
    component FaceTitle: Text {
        id: faceTitle
        property var c: null
        property string family: cv.proseFont
        textFormat: Text.PlainText
        x: cv.faceX; y: cv.faceY
        width: cv.cardW - 2 * cv.faceX
        text: c.lod === "dot" ? "" : c.p.title
        color: cv.fg
        font.family: family; font.weight: 650
        // From afar as large as the title's room takes.
        font.pixelSize: c.lod === "near" ? 28 : c.lod === "mid" ? 38 : 46
        fontSizeMode: c.lod === "far" ? Text.Fit : Text.FixedSize
        minimumPixelSize: 30
        wrapMode: Text.Wrap; maximumLineCount: 2; elide: Text.ElideRight
        renderType: Text.QtRendering
        Rectangle {
            visible: faceTitle.c.lod === "dot"
            y: 6; width: parent.width * 0.5; height: 30; radius: 15
            color: cv.barH
        }
    }
    // The face of a Typst document's card: the top of the page, at every level.
    component SetPage: Item {
        id: setPage
        objectName: "setPage"
        property var c: null
        // How often its pictures are halved: far off, and out of view, they are kept no larger than
        // they show. A large space has hundreds, of 3 MB each, and as much again to draw them.
        readonly property int halved: !c.seen ? 4 : Math.max(0, Math.min(4, Math.floor(Math.log2(cv.faces.dots / (sheet.by * c.px * Screen.devicePixelRatio)))))
        property real title: 0
        readonly property string named: c.p.title
        // The title's, as on the page.
        readonly property string family: c.page ? cv.faces.view.typst.face(c.page.font) : cv.proseFont
        onNamedChanged: measure()
        onFamilyChanged: measure()
        Component.onCompleted: measure()
        function measure() { title = cv.heightOf(named, cv.cardW - 2 * cv.faceX, 38, 650, 2, 1, family) }
        FaceTitle { c: setPage.c; family: setPage.family; height: setPage.title }
        Item {
            id: sheet
            // Some of a picture may be left of its column.
            x: cv.faceX - 12; y: cv.faceY + setPage.title + 14 - 6
            width: cv.cardW - 2 * x; height: cv.faceEnd - y
            clip: true
            readonly property real by: (cv.cardW - 2 * cv.faceX) / cv.faces.column
            Repeater {
                model: setPage.c.page ? setPage.c.page.parts : []
                Image {
                    required property var modelData
                    visible: y < sheet.height
                    x: 12 + modelData.x * sheet.by; y: 6 + modelData.y * sheet.by
                    width: modelData.w * sheet.by; height: modelData.h * sheet.by
                    source: modelData.url
                    sourceSize: setPage.halved > 0 ? Qt.size(Math.ceil(modelData.w * cv.faces.dots / (1 << setPage.halved)), 0) : Qt.size(0, 0)
                    retainWhileLoading: true
                    asynchronous: true
                    smooth: true
                    mipmap: true
                }
            }
            // It goes on.
            Rectangle {
                visible: !!setPage.c.page && setPage.c.page.height * sheet.by > sheet.height
                anchors.left: parent.left; anchors.right: parent.right; anchors.bottom: parent.bottom
                height: 60
                gradient: Gradient {
                    GradientStop { position: 0; color: Qt.rgba(cv.bg.r, cv.bg.g, cv.bg.b, 0) }
                    GradientStop { position: 1; color: cv.bg }
                }
            }
        }
    }
    // The face of a card with pictures (faceOf). The pictures last through every level.
    component Pictured: Item {
        id: pd
        objectName: "pictured"
        property var c: null
        readonly property string lod: c.lod
        property var face: ({ title: 0, pics: [], zones: [] })
        readonly property var from: (cv.shapesRev, c.p)
        onFromChanged: lay()
        Component.onCompleted: lay()
        function lay() {
            var f = cv.faceOf(c.p)
            if (JSON.stringify(f) !== JSON.stringify(face)) face = f
        }
        FaceTitle { objectName: "picturedTitle"; c: pd.c; height: pd.face.title }
        Repeater {
            model: pd.face.zones.length
            Item {
                id: zoneItem
                required property int index
                readonly property var spot: pd.face.zones[index] || ({ x: 0, y: 0, w: 0, h: 0, lines: [], mid: [], bars: [] })
                x: spot.x; y: spot.y; width: spot.w; height: spot.h
                clip: pd.lod === "near"
                Loader {
                    width: parent.width
                    sourceComponent: pd.lod === "near" ? zoneNearC : pd.lod === "mid" ? zoneMidC : zoneBarsC
                }
                Component { id: zoneNearC; Stack { look: "near"; items: zoneItem.spot.lines; shown: pd.c.visible } }
                Component {
                    id: zoneMidC
                    Item {
                        Repeater {
                            model: zoneItem.spot.mid
                            Text {
                                required property var modelData
                                textFormat: Text.PlainText
                                y: modelData.y; width: zoneItem.width
                                text: modelData.text
                                color: modelData.head ? cv.fg : cv.muted
                                font.family: cv.proseFont
                                font.pixelSize: modelData.head ? 25 : 24
                                font.weight: modelData.head ? Font.DemiBold : Font.Normal
                                wrapMode: Text.Wrap; maximumLineCount: modelData.n; elide: Text.ElideRight
                                lineHeight: modelData.head ? 1 : 1.2
                                renderType: Text.QtRendering
                            }
                        }
                    }
                }
                Component {
                    id: zoneBarsC
                    Column {
                        id: zoneBars
                        readonly property bool dot: pd.lod === "dot"
                        readonly property real thick: Math.min(dot ? 26 : 12, zoneItem.spot.h - 6)
                        readonly property int fits: Math.max(1, Math.floor((zoneItem.spot.h - 6 + (dot ? 18 : 10)) / (thick + (dot ? 18 : 10))))
                        spacing: dot ? 18 : 10
                        topPadding: 6
                        Repeater {
                            model: zoneItem.spot.bars.slice(0, zoneBars.fits)
                            Rectangle {
                                required property var modelData
                                width: zoneItem.width * (modelData.w || 0); height: zoneBars.thick; radius: height / 2
                                color: modelData.h ? cv.barH : cv.bar
                            }
                        }
                    }
                }
            }
        }
        Repeater {
            model: pd.face.pics.length
            Picture {
                required property int index
                readonly property var at: pd.face.pics[index] || ({ artifact: "", x: 0, y: 0, w: 0, h: 0 })
                objectName: "cardPicture"
                x: at.x; y: at.y; width: at.w; maxH: at.h; placeholderH: at.h
                artifact: at.artifact
                shown: pd.c.visible
                onLoadedChanged: if (loaded) cv.shapeSeen(artifact, ratio)
            }
        }
    }

    // One line of a card seen from afar: a bar, or the picture itself.
    component Bar: Item {
        id: barItem
        property var modelData: cv.noLine
        property real full: 0
        property real thick: 12
        property real pictureH: 200
        property bool shown: true
        height: modelData.img ? picture.height : thick
        Rectangle {
            visible: !barItem.modelData.img
            width: barItem.full * (barItem.modelData.w || 0); height: barItem.thick; radius: height / 2
            color: !!barItem.modelData.h ? cv.barH : cv.bar
        }
        Picture {
            id: picture
            visible: !!barItem.modelData.img
            artifact: barItem.modelData.img || ""
            width: barItem.full; maxH: barItem.pictureH
            shown: barItem.shown
        }
    }

    component MidFoot: Item {
        id: mf
        property var c: null
        height: 18 / c.px
        Item {
            width: mf.width * mf.c.px
            height: 18
            scale: 1 / mf.c.px
            transformOrigin: Item.TopLeft
            Beads { c: mf.c; size: 7; anchors.verticalCenter: parent.verticalCenter }
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 10
                Text {
                    visible: mf.c.p.posConflict
                    text: "moved by two people"
                    color: cv.muted
                    font.family: cv.proseFont; font.pixelSize: 11
                    anchors.verticalCenter: parent.verticalCenter
                }
                AlsoOn { c: mf.c; font.pixelSize: 11; anchors.verticalCenter: parent.verticalCenter }
                Row {
                    visible: mf.c.p.comments > 0
                    spacing: 4
                    anchors.verticalCenter: parent.verticalCenter
                    Glyph { width: 11; height: 11; d: "M1.5 2.5h8v5h-4l-2 2v-2h-2z"; box: 11; stroke: 1.1
                            anchors.verticalCenter: parent.verticalCenter }
                    Text {
                        textFormat: Text.PlainText
                        text: mf.c.p.comments
                        color: cv.muted
                        font.family: cv.proseFont; font.pixelSize: 11
                        anchors.verticalCenter: parent.verticalCenter
                    }
                }
            }
        }
    }

    // The close-up card's footer: who is here and the comments, and the one filled button.
    component NearFoot: Item {
        id: nf
        property var c: null
        height: 32 / c.px
        Item {
            width: nf.width * nf.c.px
            height: 32
            scale: 1 / nf.c.px
            transformOrigin: Item.TopLeft
            Row {
                anchors.verticalCenter: parent.verticalCenter
                spacing: 8
                Beads { c: nf.c; size: 8; anchors.verticalCenter: parent.verticalCenter }
                Text {
                    textFormat: Text.PlainText
                    anchors.verticalCenter: parent.verticalCenter
                    text: {
                        var parts = [], n = nf.c.peers.length, k = nf.c.p.comments
                        if (n > 0) parts.push(n + " here")
                        if (k > 0) parts.push(k + (k === 1 ? " comment" : " comments"))
                        return parts.join(" · ")
                    }
                    visible: text !== ""
                    color: cv.muted
                    font.family: cv.proseFont; font.pixelSize: 12
                }
            }
            Row {
                anchors.right: parent.right
                anchors.verticalCenter: parent.verticalCenter
                spacing: 12
                Text {
                    visible: nf.c.p.posConflict
                    text: "moved by two people"
                    color: cv.muted
                    font.family: cv.proseFont; font.pixelSize: 12
                    anchors.verticalCenter: parent.verticalCenter
                }
                AlsoOn { c: nf.c; font.pixelSize: 12; anchors.verticalCenter: parent.verticalCenter }
                Rectangle {
                    width: openRow.implicitWidth + 26
                    height: 32
                    radius: 9
                    color: openArea.containsMouse ? Qt.darker(cv.accent, cv.light ? 1.08 : 1.06) : cv.accent
                    Row {
                        id: openRow
                        anchors.centerIn: parent
                        spacing: 8
                        Text {
                            text: "Open to write"
                            color: cv.accentInk
                            font.family: cv.proseFont; font.pixelSize: 13; font.weight: Font.DemiBold
                        }
                        Text {
                            text: "↵"
                            color: cv.accentInk
                            opacity: 0.75
                            font.family: cv.proseFont; font.pixelSize: 13; font.weight: Font.Medium
                        }
                    }
                    MouseArea {
                        id: openArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: cv.enterEditor(nf.c.p)
                    }
                }
            }
        }
    }

    // A quiet button for the canvas chrome: grey text, a soft fill on hover.
    component ChromeButton: Rectangle {
        id: cb
        property string text: ""
        property string tip: ""
        property bool current: false
        signal clicked()
        width: cbText.implicitWidth + 18
        height: 28
        radius: 8
        opacity: enabled ? 1 : 0.45
        color: (cbArea.containsMouse && enabled) || current ? cv.soft : "transparent"
        Text {
            textFormat: Text.PlainText
            id: cbText
            anchors.centerIn: parent
            text: cb.text
            color: cb.current || (cbArea.containsMouse && cb.enabled) ? cv.fg : cv.muted
            font.family: cv.proseFont
            font.pixelSize: 13
            font.weight: cb.current ? Font.DemiBold : Font.Medium
        }
        // A MouseArea, not a handler: it keeps the press from the board underneath.
        MouseArea {
            id: cbArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: cb.enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: if (cb.enabled) cb.clicked()
        }
        ToolTip.visible: cb.tip !== "" && cbArea.containsMouse
        ToolTip.delay: 600
        ToolTip.text: cb.tip
    }

    // The zoom control's round extras: shown while the control is hovered.
    component HudRound: Item {
        id: hr
        property string text: ""
        property string glyph: ""
        property string tip: ""
        signal clicked()
        width: 24; height: 24
        anchors.verticalCenter: parent.verticalCenter
        opacity: hud.open ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 110 } }
        Text {
            textFormat: Text.PlainText
            anchors.centerIn: parent
            visible: hr.glyph === ""
            text: hr.text
            color: hrArea.containsMouse ? cv.fg : cv.muted
            font.family: cv.proseFont; font.pixelSize: 15; font.weight: Font.Medium
        }
        Glyph {
            anchors.centerIn: parent
            visible: hr.glyph !== ""
            width: 12; height: 12; box: 14; stroke: 1.5
            d: hr.glyph
            ink: hrArea.containsMouse ? cv.fg : cv.muted
        }
        MouseArea {
            id: hrArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: hr.clicked()
        }
        ToolTip.visible: hr.tip !== "" && hrArea.containsMouse
        ToolTip.delay: 600
        ToolTip.text: hr.tip
    }

    // The flag's mark: a teal disc with "!". Used for nothing else.
    component FlagBadge: Rectangle {
        property int size: 14
        width: size; height: size; radius: size / 2
        color: cv.flag
        Text {
            anchors.centerIn: parent
            text: "!"
            color: cv.flagInk
            font.family: cv.proseFont; font.pixelSize: parent.size - 4; font.weight: Font.ExtraBold
        }
    }

    // A choice in a flag row.
    component FlagButton: Rectangle {
        id: fb
        property string text: ""
        signal clicked()
        width: fbText.implicitWidth + 16
        height: 22
        radius: 6
        color: fbArea.containsMouse ? cv.flagWash : "transparent"
        border.width: 1
        border.color: cv.flagLine
        Text {
            textFormat: Text.PlainText
            id: fbText
            anchors.centerIn: parent
            text: fb.text
            color: cv.fg
            font.family: cv.proseFont; font.pixelSize: 12; font.weight: Font.Medium
        }
        MouseArea {
            id: fbArea
            anchors.fill: parent
            hoverEnabled: true
            cursorShape: Qt.PointingHandCursor
            onClicked: fb.clicked()
        }
    }

    // A small line glyph from an SVG path in a `box` x `boxH` viewBox.
    component Glyph: Shape {
        id: gl
        property string d: ""
        property color ink: cv.muted
        property real stroke: 1.4
        property real box: 14
        property real boxH: box
        preferredRendererType: Shape.CurveRenderer
        ShapePath {
            strokeColor: gl.ink
            fillColor: "transparent"
            strokeWidth: gl.stroke
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            scale: Qt.size(gl.width / gl.box, gl.height / gl.boxH)
            PathSvg { path: gl.d }
        }
    }
}
