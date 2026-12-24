import QtCore
import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import "MathRender.js" as MathJS
import "FuzzyFind.js" as Fuzzy
import "KbText.js" as KbText
import "Blocks.js" as Blocks
import "Emacs.js" as Emacs
import "Brand.js" as Brand
import "Maps.js" as Maps

// Nool: notes you write together (the kb.js editor, Qt-native), a Basecamp app
// over HashWeb.
// nool_module (the hub) owns the documents and every editing gesture;
// nool_backend holds this view's session (open space and page, page
// list, presence, uploads) and is reached as logos.module(...). The model
// is kb.js's: a workspace kv, pages on containment registers, per-page
// layout TREES of leaf blocks (containers alternate orientation by depth:
// the split layout), blockKind registers for lists, marks for formatting.
// The layout replicates as a view-state property that changes ONLY
// structurally; per-keystroke content rides block_updated events, so
// typing never rebuilds delegates. Positions are UTF-16 code units
// throughout, the editor's own unit.
Rectangle {
    id: root
    color: root.th.bg

    // ── theme ─────────────────────────────────────────────────────────────
    // Every color in the view routes through `th`, so the whole UI reskins
    // on this one bool. Neutrals plus one accent; accent2..4 (sun, pink,
    // mint) are for small dots and sparkles only. Values are plain strings:
    // rich-text <font> tags and Canvas fill styles consume them as-is.
    property bool light: true
    readonly property var th: withOverrides(light ? themeLight : themeDark, light ? paletteLight : paletteDark)
    // Token overrides on top of the built-in themes (design review renders the
    // view under candidate palettes; empty in the app).
    property var paletteLight: ({})
    property var paletteDark: ({})
    function withOverrides(base, over) {
        var keys = Object.keys(over || {})
        if (keys.length === 0) return base
        var out = Object.assign({}, base)
        for (var i = 0; i < keys.length; i++) out[keys[i]] = over[keys[i]]
        return out
    }
    // ── the canvas (CanvasView.qml) ───────────────────────────────────────
    // Back in the editor: keys go to the page (Esc works at once; a click places the caret,
    // and the page may still be loading).
    function focusEditor() {
        if (!canvasOpen) docScroll.forceActiveFocus()
    }
    // Zooming out of the editor (Esc, Cmd+minus, pinch, Ctrl+scroll) shows the space as
    // boards of cards; zooming into a card clicks back into the editor. The app still opens
    // in the last document. The old page list is a toggle.
    property bool canvasOpen: false
    property bool sidebarOpen: false
    function zoomOutToCanvas() {
        if (canvasOpen || joinedSpace === "")
            return
        var at = { inset: leaveFrame.inset, corner: leaveFrame.corner }
        dagOpen = false
        canvasOpen = true
        leaving = 0
        canvasView.arrive(currentPage, at)
    }
    // How far a scroll or pinch has zoomed out of the page, 0..1: at 1 it goes (LeaveFrame).
    property real leaving: 0
    function leaveBy(much) {
        leaving = Math.max(0, Math.min(1, much))
        if (leaving >= 1) zoomOutToCanvas()
    }
    // A wheel has no end of its own: at rest short of the way out, the page settles back.
    Timer {
        id: leaveRest
        interval: 450
        onTriggered: root.leaving = 0
    }
    // A peer's page: the canvas zooms to it; the editor just opens it.
    function followPeer(peer) {
        if (!peer || !peer.page) return
        if (canvasOpen) canvasView.follow(peer)
        else hub.openPage(peer.page)
    }
    Connections {
        target: d.backend
        ignoreUnknownSignals: true
        // Read later, never inside the event.
        function onCanvasChanged(ev) {
            if (root.canvasOpen) canvasView.requestRefresh()
            if (root.spaceDagOpen && !spaceDagRefresh.running) spaceDagRefresh.start()
        }
    }

    // The op-DAG visualizer replaces the document while open (DagView.qml).
    property bool dagOpen: false
    // One read in flight at most: a big page takes a second or two to lay out, so
    // edits during it queue one more read rather than a pile of them.
    property bool dagAgain: false
    function refreshDag() {
        if (!dagOpen || currentPage === "") {
            dagView.dag = null
            return
        }
        if (dagView.loading) {
            dagAgain = true
            return
        }
        dagView.loading = true
        function done() {
            dagView.loading = false
            if (dagAgain) {
                dagAgain = false
                Qt.callLater(refreshDag)
            }
        }
        hub.direct("page_dag", {}, function(r) {
            dagView.error = ""
            dagView.dag = r && r.dag ? r.dag : null
            done()
        }, function(e) {
            dagView.error = "couldn't draw this page's graph: " + root.errText(e)
            done()
        })
    }
    onDagOpenChanged: refreshDag()
    // Edits (ours and peers') land as layout and block pushes: re-read, debounced.
    Timer {
        id: dagRefresh
        interval: 500
        onTriggered: root.refreshDag()
    }
    Connections {
        target: root.dagOpen && d.backend ? d.backend : null
        ignoreUnknownSignals: true
        function onLayoutChanged() { dagRefresh.restart() }
        function onBlockUpdated(ev) { dagRefresh.restart() }
        function onPageTitleChanged() { dagRefresh.restart() }
        function onCurrentPageChanged() { root.refreshDag() }
    }

    // The whole space's DAG, over the canvas (SpaceDagView.qml). Read again after changes, but
    // no more than every ten seconds: it reads every page (a quarter of a second for four million
    // edits), and a space being synced changes all the time.
    property bool spaceDagOpen: false
    onSpaceDagOpenChanged: if (spaceDagOpen) refreshSpaceDag(); else if (canvasOpen) canvasView.forceActiveFocus()
    onCanvasOpenChanged: if (!canvasOpen) spaceDagOpen = false
    function refreshSpaceDag() {
        if (!spaceDagOpen || spaceDagView.loading) return
        spaceDagView.loading = true
        hub.direct("space_dag", {}, function(r) {
            spaceDagView.loading = false
            spaceDagView.error = ""
            spaceDagView.pages = r && r.pages ? r.pages : []
        }, function(e) {
            spaceDagView.loading = false
            spaceDagView.error = "couldn't draw the space's graph: " + root.errText(e)
        })
    }
    Timer {
        id: spaceDagRefresh
        interval: 10000
        onTriggered: root.refreshSpaceDag()
    }

    // ── handle ────────────────────────────────────────────────────────────
    // The alias peers see in presence. Deliberately NEVER derived from the
    // OS account — presence broadcasts to the whole space, and joining a
    // space must not reveal who you are. Defaults to a rolled alias.
    property string handle: ""
    function rollHandle() {
        var adjectives = [
            "plucky", "velvet", "mossy", "amber", "quiet", "zesty", "dapper",
            "breezy", "cosmic", "dusty", "electric", "fuzzy", "gentle",
            "hasty", "ivory", "jolly", "keen", "lunar", "minty", "nimble",
            "opal", "prickly", "rusty", "silky", "tidal", "umber", "vivid",
            "wobbly", "young", "zigzag", "arctic", "bouncy", "crisp",
            "drowsy", "eager", "foggy", "glossy", "humble"]
        var animals = [
            "otter", "lynx", "heron", "badger", "quokka", "newt", "marmot",
            "puffin", "gecko", "wombat", "ibis", "jackal", "kiwi", "lemur",
            "mole", "narwhal", "ocelot", "pika", "raven", "seal", "tapir",
            "urchin", "vole", "walrus", "yak", "zebra", "axolotl", "bison",
            "crane", "dingo", "egret", "ferret", "gull", "hare"]
        return adjectives[Math.floor(Math.random() * adjectives.length)]
               + "-" + animals[Math.floor(Math.random() * animals.length)]
    }
    // Each set_handle re-announces presence to the space: once typing pauses.
    onHandleChanged: handleTimer.restart()
    Timer {
        id: handleTimer
        interval: 600
        onTriggered: if (d.ready && d.hydrated) hub.setHandle(root.handle)
    }
    Component.onCompleted: {
        if (handle === "")
            handle = rollHandle()
        if (d.ready)
            d.hydrate()
    }

    Settings {
        category: "nool"
        property alias lightTheme: root.light
        property alias handle: root.handle
        property alias lastSpace: root.lastSpace
        property alias lastPage: root.lastPage
    }
    // Where the user was: rejoined on launch, and a joined space opens its
    // last page (or its first) instead of an empty canvas.
    property string lastSpace: ""
    property string lastPage: ""
    property bool restorePage: false
    onJoinedSpaceChanged: {
        if (joinedSpace === "") canvasOpen = false
        Maps.m.seenPeers = ({})
        Maps.m.knownPages = ({})
        joinedAt = Date.now()
        queueAnnounce("", 0)
        if (joinedSpace !== "") {
            if (joinedSpace !== lastSpace) lastPage = ""
            lastSpace = joinedSpace
            restorePage = true
            Qt.callLater(maybeRestorePage)
        }
    }
    function maybeRestorePage() {
        if (!restorePage || joinedSpace === "" || pageProbe.count === 0)
            return
        // The backend reopened a board (a page with pages under it): show it on the canvas.
        if (currentPage !== "") {
            restorePage = false
            for (var j = 0; j < pageProbe.count; j++)
                if (pageProbe.itemAt(j).modelData.parent === currentPage) { Qt.callLater(zoomOutToCanvas); break }
            return
        }
        restorePage = false
        // The last page, else the first one: a document (no pages under it) either way,
        // since a board opens as the canvas, not as an empty page.
        var pick = "", parents = {}, i
        for (i = 0; i < pageProbe.count; i++) parents[pageProbe.itemAt(i).modelData.parent] = true
        for (i = 0; i < pageProbe.count; i++) {
            var row = pageProbe.itemAt(i).modelData
            if (row.obj === lastPage && !parents[row.obj]) { pick = lastPage; break }
            if (pick === "" && !parents[row.obj]) pick = row.obj
        }
        if (pick !== "") hub.openPage(pick)
        else Qt.callLater(zoomOutToCanvas)
    }
    Repeater {
        id: pageProbe
        model: d.pagesView
        delegate: Item { required property var modelData }
        onCountChanged: Qt.callLater(root.maybeRestorePage)
    }
    readonly property var themeLight: ({
        bg: "#fffefc", panel: "#fbf9f5", header: "#fffefc", card: "#f6f3ee", hover: "#efebe4", border: "#e8e3da",
        sel: "#c9eee6", selDown: "#abe2d6", off: "#ece8e1",
        text: "#1f1b17", textMid: "#3b3530", textSoft: "#544d46",
        dim: "#675f57", dimmer: "#786f66", faint: "#bbb3a8", handle: "#d8d1c7",
        green: "#17773e", greenBg: "#e0f5e5",
        red: "#c93333", redBg: "#fde7e5", redText: "#a02626",
        amber: "#8a5808", amberBg: "#fff1cf", amberText: "#764a05",
        math: "#0b6a85", codeInk: "#b4441f", codeBlockInk: "#2a2521",
        kw: "#0a7265", str: "#b0432a", cmt: "#6b635b", num: "#855600",
        accent: "#08776a", onAccent: "#ffffff", accentSoft: "#dcf4ee",
        accent2: "#ff7a59", accent3: "#ffb03a", accent4: "#2fc7a5"
    })
    readonly property var themeDark: ({
        bg: "#191715", panel: "#1e1b19", header: "#191715", card: "#262320", hover: "#2f2b27", border: "#37322d",
        sel: "#123f37", selDown: "#1c6a5b", off: "#2a2623",
        text: "#f2ede7", textMid: "#d8d1c8", textSoft: "#bdb5ab",
        dim: "#9e958b", dimmer: "#91887e", faint: "#514a43", handle: "#423c36",
        green: "#56d98a", greenBg: "#1a3324",
        red: "#ff7468", redBg: "#45201e", redText: "#ffd5d1",
        amber: "#f2bb4d", amberBg: "#3a2e12", amberText: "#f6dfa6",
        math: "#6fcdea", codeInk: "#ff9b80", codeBlockInk: "#e4ddd4",
        kw: "#55d8bd", str: "#ff9b80", cmt: "#b0a69b", num: "#f2bb4d",
        accent: "#4fd8bc", onAccent: "#191715", accentSoft: "#173a33",
        accent2: "#ff8d6e", accent3: "#ffc257", accent4: "#7be8d0"
    })
    // Peers get a stable tint from their name, so a friend is the same colour
    // on every screen.
    // No orange, red, teal or purple: those mean the accent, a flag, or the brand.
    readonly property var peerTints: ["#3b82d6", "#5a9e3a", "#d9468f", "#66707f", "#2f63b0", "#7d8c2a", "#b3487f", "#4d6f8f"]
    function peerTint(name) {
        var h = 0
        name = name || ""
        for (var i = 0; i < name.length; i++) h = (h * 31 + name.charCodeAt(i)) >>> 0
        return peerTints[h % peerTints.length]
    }
    function peerCaretTint(name) {
        var c = peerTint(name)
        return light ? c : Qt.lighter(c, 1.35)
    }
    // Prose reads in the platform's text face; monospace is reserved for
    // code (panels + inline `code` spans, applied by the highlighter).
    readonly property string proseFont: Qt.application.font.family

    // The backend replica and the page list, from the host's `logos` bridge.
    QtObject {
        id: d
        readonly property bool bridged: typeof logos !== "undefined" && !!logos
        // Basecamp 0.4.x (bc04/): no logosd. Its bridge has no streamUpload; the backend is
        // the app's own module, `nool`, which hosts Nool's modules and says when they
        // are up (hostReady). The surface is otherwise the same.
        readonly property bool bc04: bridged && typeof logos.streamUpload !== "function"
        readonly property string moduleName: bc04 ? "nool" : "nool_backend"
        readonly property var backend: bridged ? logos.module(moduleName) : null
        readonly property var pages: bridged ? logos.model(moduleName, "pages", true) : null
        // What the views show. Basecamp 0.4.x's model replica drops rows that land while it
        // starts, so there the backend hands over the rows as a property instead.
        readonly property var pagesView: bc04 ? (backend && backend.pageRows ? backend.pageRows : []) : pages
        property bool ready: backend !== null && bridged && logos.isViewModuleReady(moduleName)
                             && (!bc04 || backend.hostReady === true)
        // The backend opens its hub route on `start` (never at load), then
        // takes the handle; both are idempotent.
        property bool hydrated: false
        function hydrate() {
            if (hydrated)
                return
            hydrated = true
            hub.call("start", {}, function() {
                if (root.joinedSpace === "" && root.lastSpace !== "")
                    hub.joinSpace(root.lastSpace)
            })
            hub.setHandle(root.handle)
        }
    }
    Connections {
        target: d.bridged ? logos : null
        ignoreUnknownSignals: true
        function onViewModuleReadyChanged(mod, isReady) {
            if (mod !== d.moduleName && mod !== "nool")
                return
            d.ready = isReady && d.backend !== null && (!d.bc04 || d.backend.hostReady === true)
            hub.reset()
            d.hydrated = false
            if (d.ready)
                d.hydrate()
        }
        function onViewModuleCrashed(mod) {
            if (mod !== d.moduleName && mod !== "nool")
                return
            d.ready = false
            d.hydrated = false
            hub.reset()
            errorBar.show("nool stopped unexpectedly — reopen it")
        }
    }

    Connections {
        target: d.bc04 ? d.backend : null
        ignoreUnknownSignals: true
        function onHostReadyChanged() {
            var up = d.backend !== null && d.backend.hostReady === true
                     && logos.isViewModuleReady(d.moduleName)
            if (up === d.ready)
                return
            d.ready = up
            hub.reset()
            d.hydrated = false
            if (d.ready)
                d.hydrate()
        }
    }

    // Every backend call, by the contract's names and fields. Gesture
    // failures also arrive as error events (shown in the error bar), so the
    // per-call error path stays quiet unless the call is a query.
    //
    // Mutations go through ONE ordered queue, one call in flight at a time:
    // the backend runs calls concurrently, and keystrokes, input rules and
    // gestures are only correct in the order typed. Queued keystrokes merge,
    // so a fast typist sends a few calls per round trip, not one per key.
    // Queries and presence (order-free) go direct.
    QtObject {
        id: hub
        property var queue: []
        property var inflight: null
        property double inflightAt: 0
        function direct(method, args, onOk, onErr) {
            if (!d.ready || !d.backend || typeof d.backend[method] !== "function")
                return
            logos.watch(d.backend[method](args),
                        function(r) { hub.answer(r, onOk, onErr) },
                        function(e) { hub.rejected(method, e, onErr) })
        }
        // A call the transport refused (bad params, no such method): the backend never ran
        // it, so no error event follows. Unhandled, it would vanish.
        function rejected(method, e, onErr) {
            if (onErr) { onErr(e); return }
            var why = e && (e.message || e.detail || e.code) || String(e)
            root.reportError(method.replace(/_/g, " ") + " was refused: " + why)
        }
        // The methods that change the space.
        readonly property var edits: /^(withdraw|commit|new|delete|rename|drop|canvas|title|apply|split|join_block|open_block|set_block|mark|unmark|upload|add|reply|resolve|insert|table|move|make|paste|undo)_?/
        // Those that change the open document.
        readonly property var pageEdits: /^(rename_page|open_block|delete_block|apply_|split_|join_block|set_block|mark_block|unmark|upload|add_|insert|table|move_block|drop_block|drop_to|make|paste|undo)/
        function call(method, args, onOk, onErr) {
            if (!d.ready || !d.backend || typeof d.backend[method] !== "function")
                return
            // Refused here: the hub would only say so after the change had shown.
            if ((root.readOnly && edits.test(method)) || (root.shownVersion !== "" && pageEdits.test(method))) {
                root.sayReadOnly()
                if (onErr) onErr({ kind: "domain", code: "read-only", message: "", detail: "" })
                return
            }
            queue.push({ method: method, args: args, onOk: onOk, onErr: onErr })
            pump()
        }
        function pump() {
            if (inflight || queue.length === 0 || !d.ready)
                return
            var job = queue.shift()
            inflight = job
            inflightAt = Date.now()
            logos.watch(d.backend[job.method](job.args),
                        function(r) { hub.settle(job); hub.answer(r, job.onOk, job.onErr) },
                        function(e) { hub.settle(job); hub.rejected(job.method, e, job.onErr) })
        }
        // A `{ failure }` arm is an error, as logos-core-nim's bridge reports it; Basecamp
        // 0.4.x hands it over as the answer.
        function answer(r, onOk, onErr) {
            if (r && r.failure) {
                if (onErr)
                    onErr({ kind: "domain", code: r.failure.code || "failed",
                            message: r.failure.detail || "", detail: r.failure.detail || "" })
            } else if (onOk) {
                onOk(r)
            }
        }
        function settle(job) {
            if (inflight !== job)
                return  // already abandoned by the watchdog
            inflight = null
            Qt.callLater(pump)
        }
        // Drops the queue (backend gone, or restarted).
        function reset() {
            queue = []
            inflight = null
            // A new backend has seen none of our edits, and will report none.
            Maps.m.lastEditSeq = {}
            pageState.reset()
        }
        // `args` with the version of the block's text its positions count in:
        // the one the editor last took from the hub (root.took).
        function based(args) {
            var rev = Maps.m.tookRev[args.object]
            if (rev !== undefined)
                args.base = rev
            return args
        }
        // What `f` does is one step to undo (with `really` false, no more than itself).
        property bool grouped: false
        function together(f, really) {
            if (grouped || really === false) { f(); return }
            grouped = true
            call("undo_group", { on: true })
            f()
            call("undo_group", { on: false })
            grouped = false
        }
        // Takes out what is still to be done and `f` picks, and answers it.
        function takeBack(f) {
            var out = queue.filter(f)
            queue = queue.filter(function(j) { return !f(j) })
            return out
        }
        function setHandle(h) { direct("set_handle", { handle: h }) }
        function announcePresence(page, block, caret) {
            direct("announce_presence", { page: page, block: block, caret: caret })
        }
        function joinSpace(space, channel) {
            titleField.commit()
            call("join_space", channel ? { space: space, channel: channel } : { space: space })
        }
        function leaveSpace() { titleField.commit(); call("leave_space", {}) }
        function setOffline(off) { call("set_offline", { offline: off }) }
        // A title still being typed belongs to the page it was typed on.
        function openPage(page) { titleField.commit(); call("open_page", { page: page }) }
        function newPage() { titleField.commit(); call("new_page", {}) }
        function newSubpage() { titleField.commit(); call("new_subpage", {}) }
        function deletePage() {
            call("delete_page", {}, function() {
                root.deletedAt = root.editSeq
                toast.show("page deleted — " + canvasView.undoKey + " brings it back", root.th.amber)
            })
        }
        function renameNode(node, title) { call("canvas_rename", { node: node, title: title }) }
        // By its title above the page: undone there.
        function renamePage(page, title) { call("canvas_rename", { node: page, title: title, in_page: true }) }
        function dropPage(src, target, zone) {
            call("drop_page", { src: src, target: target, zone: zone })
        }
        // A version of the open document, "" for the draft.
        function showVersion(v) { titleField.commit(); call("show_version", v ? { version: v } : {}) }
        // Each edit carries a sequence number; block_updated says which of
        // ours it includes (root.editCaughtUp).
        function applyBlockEdit(object, pos, removed, inserted) {
            if (root.pageReadOnly) { root.sayReadOnly(); return }
            var seq = ++root.editSeq
            Maps.m.lastEditSeq[object] = seq
            var last = queue.length > 0 ? queue[queue.length - 1] : null
            if (last && last.method === "apply_block_edit" && last.args.object === object) {
                var a = last.args
                if (removed === 0 && a.pos + a.inserted.length === pos) {
                    a.inserted += inserted          // typing on
                    a.seq = seq
                    return
                }
                if (inserted === "" && a.inserted === "" && pos + removed === a.pos) {
                    a.pos = pos                     // backspacing on
                    a.removed += removed
                    a.seq = seq
                    return
                }
            }
            var args = based({ object: object, pos: pos, removed: removed, inserted: inserted, seq: seq })
            var again = root.rescuing
            call("apply_block_edit", args, null, function() { root.editRefused(args, again) })
        }
        function markBlockRange(object, start, end, kind, value) {
            call("mark_block_range", based({ object: object, start: start, end: end, kind: kind, value: value }))
        }
        function unmarkBlockRange(object, start, end, kind) {
            call("unmark_block_range", based({ object: object, start: start, end: end, kind: kind }))
        }
        function makeHeading(object) { call("make_heading", { object: object }) }
        function makeBlockRegion(object, kind) { call("make_block_region", { object: object, kind: kind }) }
        // `act`: how it is shaped; a plain one opens here first (root.openBlock).
        function markRanges(ranges, kind, value) {
            call("mark_ranges", { kind: kind, value: value, ranges: ranges.map(function(r) {
                return based({ object: r.obj, start: r.start, end: r.end })
            }) })
        }
        function insertBlockAfter(object, act) { call("insert_block_after", { object: object, act: act }) }
        function addBlockAtEnd() { call("add_block_at_end", {}) }
        function moveBlock(object, delta) { call("move_block", { object: object, delta: delta }) }
        function dropBlock(src, target, dir) { call("drop_block", { src: src, target: target, dir: dir }) }
        function dropToEnd(src) { call("drop_to_end", { src: src }) }
        function pasteMarkdown(object, pos, md) { call("paste_markdown", based({ object: object, pos: pos, md: md })) }
        function insertTable(object, pos) { call("insert_table", based({ object: object, pos: pos })) }
        function tableAddRow(table) { call("table_add_row", { table: table }) }
        function tableAddCol(table) { call("table_add_col", { table: table }) }
        // `at`: { object, pos, base }, taken when the finder opened.
        function insertPageLink(at, page) {
            call("insert_page_link", { object: at.object, pos: at.pos, base: at.base, page: page })
        }
        function addComment(object, start, end) {
            call("add_comment", based({ object: object, start: start, end: end }))
        }
        function replyComment(tag, text) { call("reply_comment", { tag: tag, text: text }) }
        function resolveComment(tag) { call("resolve_comment", { tag: tag }) }

        // An artifact's bytes as a displayable URL ("" until they arrive, or
        // when they are not PNG/JPEG: the sandbox decodes only those).
        function requestImage(artifact) {
            if (Maps.m.imageCache[artifact] || Maps.m.imagePending[artifact])
                return
            Maps.m.imagePending[artifact] = true
            direct("request_image", { artifact: artifact }, function(r) {
                Maps.m.imagePending[artifact] = undefined
                if (Maps.m.originals[artifact] === "shown")
                    return
                var url = r && r.data_url ? root.sandboxUrl(r.data_url) : ""
                if (url === "")
                    return
                Maps.m.imageCache[artifact] = url
                root.imageCacheRev++
            }, function() { Maps.m.imagePending[artifact] = undefined })
        }

        // A big picture's artifact is a preview; its original is in storage.
        // Asked for by the page that shows it, not by cards: "asked" while it
        // is on its way, "shown" once it has taken the preview's place, "none"
        // for a picture that is all here. Unset again when nobody has it.
        function requestOriginal(artifact) {
            if (!d.bc04 || Maps.m.originals[artifact])
                return
            Maps.m.originals[artifact] = "asked"
            direct("request_original", { artifact: artifact }, function(r) {
                if (r && r.state === "ready")
                    root.showOriginal(artifact, r.data_url)
                else if (r && r.state === "none")
                    Maps.m.originals[artifact] = "none"
            }, function() { Maps.m.originals[artifact] = undefined })
        }

        // Image upload: the host's file picker hands back an opaque token
        // (no paths reach the sandbox), and the bridge streams the file to
        // upload_init / upload_chunk / upload_finalize.
        function insertImage(object) {
            if (!d.ready)
                return
            if (root.pageReadOnly) { root.sayReadOnly(); return }
            if (d.bc04) {
                imagePicker.pick(object)
                return
            }
            logos.request("pickFile", { title: "Insert image",
                                        filter: "Images (*.png *.jpg *.jpeg)" }, function(res) {
                var data = res && res.ok ? res.data : null
                var token = data ? (data.token || data.fileToken) : ""
                if (!token)
                    return
                root.uploading = true
                logos.streamUpload(token, d.moduleName, { initParams: { object: object } },
                                   function() { root.uploading = false },
                                   function(err) {
                                       root.uploading = false
                                       errorBar.show("image upload failed (" + root.errText(err) + ")")
                                   })
            })
        }
    }
    property bool uploading: false
    // The hub has answered all that was done here.
    readonly property bool quiet: hub.inflight === null && hub.queue.length === 0

    // A new comment takes the keyboard: the editor would otherwise keep its
    // selection, and the first keystrokes replaced the commented text. Keys
    // typed before the thread's card exists are held here and handed over.
    property real commentArmedAt: 0
    property var commentTagsBefore: ({})
    property string commentBuffer: ""
    // Reply drafts and the focused reply survive the rail rebuilding its
    // cards (every comments update replaces the model).
    property string replyFocusTag: ""
    function armCommentFocus() {
        var before = {}
        for (var i = 0; i < root.comments.length; i++) before[root.comments[i].tag] = true
        commentTagsBefore = before
        commentBuffer = ""
        commentArmedAt = Date.now()
        commentCatcher.forceActiveFocus()
    }
    // Focus left a reply field: a rebuild hands it straight to the new card
    // (so it's back by now); anything else means the user moved on.
    function dropReplyFocusIfGone() {
        var f = root.Window.activeFocusItem
        if (!f || f.objectName !== "replyField") replyFocusTag = ""
    }
    function claimsNewComment(thread) {
        return commentArmedAt > 0 && Date.now() - commentArmedAt < 5000
            && thread.messages.length === 0 && !commentTagsBefore[thread.tag]
    }
    Item {
        id: commentCatcher
        Keys.onPressed: function(event) {
            if (event.key === Qt.Key_Escape) {
                root.commentArmedAt = 0
            } else if (event.key === Qt.Key_Backspace) {
                root.commentBuffer = root.commentBuffer.slice(0, -1)
            } else if (event.text.length > 0 && event.text.charCodeAt(0) >= 32) {
                root.commentBuffer += event.text
            } else {
                return
            }
            event.accepted = true
        }
    }
    // Basecamp 0.4.x: the system file dialog, and the backend reads the file it names.
    // The dialog has no parent object: Qt Quick Dialogs parent a native dialog to the
    // window of the item it sits under, and on 0.4.x that is the offscreen window the
    // view renders into, which Qt then shows as a blank "Offscreen" window.
    QtObject {
        id: imagePicker
        property string object: ""
        property var item: null
        function pick(obj) {
            object = obj
            if (!d.bc04)
                return
            if (!item) {
                var c = Qt.createComponent(Qt.resolvedUrl("ImagePicker.qml"))
                if (c.status !== Component.Ready) {
                    errorBar.show("no file dialog here (" + c.errorString() + ")")
                    return
                }
                item = c.createObject(null)
            }
            item.open()
        }
    }
    Connections {
            target: imagePicker.item
            ignoreUnknownSignals: true
            function onPicked(url) {
                root.uploading = true
                hub.direct("upload_image", { object: imagePicker.object, url: url },
                           null,  // under way: uploadFinished ends it
                           function(err) {
                               root.uploading = false
                               errorBar.show("image upload failed (" + root.errText(err) + ")")
                           })
            }
    }
    // A call that never answers (bridge trouble) must not wedge the queue.
    Timer {
        interval: 2000; repeat: true; running: hub.inflight !== null
        onTriggered: if (hub.inflight && Date.now() - hub.inflightAt > 15000) {
            hub.inflight = null
            hub.pump()
        }
    }
    // Edit sequence numbers: the last one sent per block object, and whether
    // an authority push already includes it.
    // Starts from the clock so a reloaded view never reuses numbers a
    // still-running backend has seen.
    property double editSeq: Date.now() * 1000
    function editCaughtUp(object, auth) {
        var mine = Maps.m.lastEditSeq[object] || 0
        return mine === 0 || (auth ? (auth.seq || 0) : 0) >= mine
    }
    // The editor of `object` shows the text of this version: its edits from
    // here on count in it (hub.based).
    function took(object, rev) { Maps.m.tookRev[object] = rev || 0 }
    function errText(e) {
        if (!e) return "unknown error"
        if (typeof e === "string") return e
        if (e.failure) e = e.failure
        return e.detail || e.message || e.code || JSON.stringify(e)
    }
    Connections {
        target: d.bc04 ? d.backend : null
        ignoreUnknownSignals: true
        function onUploadFinished(ev) {
            root.uploading = false
            if (ev && ev.failure)
                errorBar.show("image upload failed (" + root.errText(ev.failure) + ")")
        }
        function onOriginalReady(ev) { root.showOriginal(ev.artifact, ev.data_url) }
        function onOriginalMissing(ev) { Maps.m.originals[ev.artifact] = undefined }
    }
    // Only for a picture this page still shows: the cache empties with the page.
    function showOriginal(artifact, dataUrl) {
        if (Maps.m.originals[artifact] !== "asked")
            return
        var url = dataUrl ? sandboxUrl(dataUrl) : ""
        if (url === "")
            return
        var preview = Maps.m.imageCache[artifact]
        Maps.m.originals[artifact] = "shown"
        Maps.m.imageCache[artifact] = url
        imageCacheRev++
        if (preview && preview !== url && typeof SandboxImages !== "undefined" && SandboxImages)
            SandboxImages.release(preview)
    }
    // A data:image/png|jpeg URL as something this sandboxed engine loads.
    function sandboxUrl(dataUrl) {
        if (typeof SandboxImages === "undefined" || !SandboxImages)
            return dataUrl  // outside Basecamp (a plain qml runner)
        return SandboxImages.sourceFor(dataUrl)
    }
    // Embed atoms render as sized transparent images.
    readonly property string blankImage: sandboxUrl(KbText.BLANK_PNG)

    readonly property string hubStatus: d.backend ? d.backend.hubStatus : "stopped"
    readonly property string joinedSpace: d.backend ? d.backend.spaceId : ""
    readonly property string currentPage: d.backend ? d.backend.currentPage : ""
    readonly property var comments: (d.ready && d.backend && d.backend.comments) || []

    // ── presence (live peers; ephemeral, delivery-layer) ──────────────────
    readonly property var presence: (d.ready && d.backend && d.backend.presence) || []
    // The open space is still arriving from a peer.
    readonly property bool catchingUp: !!(d.ready && d.backend && d.backend.catchingUp)
    // The space has an editor list, and this Nool is not on it.
    readonly property bool readOnly: !!(d.ready && d.backend && d.backend.readOnly)
    readonly property int asking: d.ready && d.backend ? Number(d.backend.asking || 0) : 0
    // The version of the open document that is shown; "" is the draft, the one that is written in.
    readonly property string shownVersion: (d.ready && d.backend && d.backend.shownVersion) || ""
    readonly property var review: (d.ready && d.backend && d.backend.review) || ({ draft: true, commits: 0 })
    readonly property bool pageReadOnly: readOnly || shownVersion !== ""
    function sayReadOnly() {
        toast.show(readOnly ? "you can read this space, not change it: ask on its people page" : "this is a committed version — go back to the draft to change it", th.amber)
    }
    // A blank page's first line: one of a few, stable per page.
    readonly property var blankLines: [
        "type, or / for headings, lists and code",
        "press / for headings, lists, code, math, tables"
    ]
    function blankLine(pageId) {
        var h = 0
        pageId = pageId || ""
        for (var i = 0; i < pageId.length; i++) h = (h * 31 + pageId.charCodeAt(i)) >>> 0
        return blankLines[h % blankLines.length]
    }
    // The open page's ancestors, outermost first (the page list is a
    // depth-annotated pre-order walk).
    readonly property var parentTrail: {
        var rows = []
        for (var i = 0; i < pageProbe.count; i++) {
            var it = pageProbe.itemAt(i)
            if (it) rows.push(it.modelData)
        }
        var at = -1
        for (var j = 0; j < rows.length; j++) if (rows[j].obj === currentPage) at = j
        if (at < 0) return []
        var out = [], want = rows[at].depth - 1
        for (var k = at - 1; k >= 0 && want >= 0; k--)
            if (rows[k].depth === want) { out.unshift(rows[k]); want-- }
        return out
    }

    // Whose ink: the peer whose caret is in the block, else the accent.
    function inkFor(origin) {
        for (var i = 0; i < presence.length; i++)
            if (presence[i].block === origin) return peerCaretTint(presence[i].name)
        return th.accent
    }
    property double pageOpenedAt: 0
    // Latency instrumentation, off unless QT_LOGGING_RULES="nool.timing.debug=true":
    // `echo→paint` is a keystroke's text change to the next frame this view renders
    // (what typing feels like); `update stall` is how long a hub push holds the UI thread.
    LoggingCategory { id: timingLog; name: "nool.timing"; defaultLogLevel: LoggingCategory.Warning }
    property double echoAt: 0
    function painted() {
        if (root.echoAt > 0) {
            root.timing("echo→paint", Date.now() - root.echoAt)
            root.echoAt = 0
        }
    }
    function timing(what, ms, extra) { console.debug(timingLog, "[nool-timing] view", what, ms, "ms", extra || "") }
    Connections {
        target: root.Window.window
        ignoreUnknownSignals: true
        // Whichever the window has: an offscreen (render-control) view never swaps.
        function onFrameSwapped() { root.painted() }
        function onAfterFrameEnd() { root.painted() }
        function onAfterRendering() { root.painted() }
    }
    // A backend list as a plain JS array of plain objects, converted once.
    function plainList(xs) {
        var out = []
        if (!xs) return out
        for (var i = 0, n = xs.length; i < n; i++) {
            var x = xs[i], o = {}
            for (var k in x) o[k] = x[k]
            out.push(o)
        }
        return out
    }
    // `s` cut to at most `max` UTF-8 bytes, on a character boundary (CDDL `tstr .size`
    // counts bytes).
    function clipUtf8(s, max) {
        var bytes = 0
        for (var i = 0; i < s.length; i++) {
            var c = s.charCodeAt(i)
            var n = c < 0x80 ? 1 : c < 0x800 ? 2 : (c >= 0xD800 && c < 0xDC00) ? 4 : 3
            if (bytes + n > max) return s.slice(0, i)
            bytes += n
            if (n === 4) i++
        }
        return s
    }
    // One block and nothing in it.
    readonly property bool blankPage: {
        var leaves = flatLeaves || []
        if (leaves.length !== 1) return false
        var rev = authorityRev
        var a = Maps.m.blockAuthority[leaves[0].obj]
        return (a ? a.text : leaves[0].text || "") === ""
    }

    // Peers seen this session: a newcomer gets a pop and a toast, once. Peers
    // already here when we join just appear.
    property bool justJoined: false
    property double joinedAt: 0
    function greetPeer(name) {
        if (Maps.m.seenPeers[name]) return false
        Maps.m.seenPeers[name] = true
        if (Date.now() - joinedAt < 3000) return false
        toast.show(name + " dropped in", peerTint(name))
        return true
    }
    // Where we are, for the others in the space: the open document (and the caret, once
    // placed), or no document while the canvas shows. Said on arriving, on moving between
    // documents, and as the caret moves; the hub decides how often the network hears it.
    property string announceBlock: ""
    property int announceCaret: 0
    readonly property string announcePage: canvasOpen ? "" : currentPage
    onAnnouncePageChanged: queueAnnounce("", 0)
    function queueAnnounce(block, caret) {
        announceBlock = block
        announceCaret = caret
        announceTimer.restart()
    }
    Timer {
        id: announceTimer
        interval: 400
        onTriggered: if (root.joinedSpace !== "")
                         hub.announcePresence(root.announcePage, root.announceBlock,
                                              root.announceCaret)
    }
    readonly property var titleConflicts: (d.ready && d.backend && d.backend.titleConflict) || []

    // ── the layout tree (structure-only updates) ──────────────────────────
    // Held still while a block is being dragged: a structural change under
    // the cursor rebuilt the slots, cancelling the drag. It lands on drop.
    PageState {
        id: pageState
        hub: (d.ready && d.backend && d.backend.layout) || null
        held: root.dragOrigin !== ""
        name: root.currentPage
    }
    readonly property var layoutTree: pageState.nodes

    // ── the page's gestures ───────────────────────────────────────────────
    // Enter, Backspace at a block's start, a new block, a list item: made here at once, like
    // typing, and then by the hub. The next key finds the page as it will be, so none waits and
    // none is lost. `touched`: the blocks left whose text it changes; pushes of theirs from before it
    // are passed over (editCaughtUp).
    function gesture(method, args, op, touched) {
        op.seq = args.seq = ++editSeq
        op.touched = touched
        op.before = touched.map(function(o) { return Maps.m.lastEditSeq[o] || 0 })
        touched.forEach(function(o) { Maps.m.lastEditSeq[o] = op.seq })
        hub.call(method, args, null, function() { root.undone(op.seq) })
    }
    // Where no text has the keyboard (a picture, or nothing).
    Shortcut {
        sequences: [StandardKey.Undo]
        enabled: !root.canvasOpen && !root.spaceDagOpen && root.currentPage !== ""
        onActivated: root.undo(false)
    }
    Shortcut {
        sequences: [StandardKey.Redo]
        enabled: !root.canvasOpen && !root.spaceDagOpen && root.currentPage !== ""
        onActivated: root.undo(true)
    }
    PageSelection {
        id: picked
        page: root
        // Scrolls along with the page. Not beside `docColumn`: a ScrollView sizes itself by
        // the one item in it.
        parent: pageTop
        width: docColumn.width
    }
    // Over the page's text, so that it sees a press which a block then keeps to itself.
    Item {
        parent: docScroll
        anchors.fill: parent
        z: 1000
        PointHandler {
            id: pagePress
            acceptedButtons: Qt.LeftButton
            acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
            function at() { return root.mapFromItem(null, point.scenePosition.x, point.scenePosition.y) }
            onActiveChanged: {
                if (active) picked.press(at().x, at().y, (point.modifiers & Qt.ShiftModifier) !== 0)
                else picked.release()
            }
            onPointChanged: if (active && root.dragOrigin === "") picked.drag(at().x, at().y)
        }
        // Held at the page's edge, it goes on.
        Timer {
            interval: 16
            repeat: true
            running: pagePress.active && picked.active
            onTriggered: {
                var f = docScroll.contentItem, y = pagePress.at().y - docScroll.mapToItem(root, 0, 0).y
                var by = y < 24 ? y - 24 : y > docScroll.height - 24 ? y - docScroll.height + 24 : 0
                var to = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), f.contentY + Math.max(-30, Math.min(30, by / 2))))
                if (by === 0 || to === f.contentY) return
                f.contentY = to
                picked.drag(pagePress.at().x, pagePress.at().y)
            }
        }
    }
    // Undoes the last thing done here in the page, whichever block it was in, or does it again:
    // the hub's to work out, as what peers have done since stays (nool-module, undo.rs). It comes
    // as a peer's changes do, with the caret (onFocusBlock) unless there has been typing since.
    property int undoing: 0
    property double undoneAt: -1
    // Edits made when a page was last deleted from here; until the next, undo is of that.
    property double deletedAt: -1
    function undo(redo) {
        if (!mayEdit()) return
        if (!redo && deletedAt === editSeq) {
            deletedAt = -1
            hub.call("undo", { redo: false, canvas: true }, function(r) { if (r && r.node) hub.openPage(r.node) })
            return
        }
        titleField.commit()
        undoing++
        undoneAt = editSeq
        var over = function() { Qt.callLater(function() { root.undoing-- }) }
        hub.call("undo", { redo: redo, canvas: false }, function(r) {
            over()
            if (!r || !r.did) toast.show(redo ? "nothing to redo" : "nothing to undo", root.th.faint)
            else if (r.node && root.undoneAt === root.editSeq && !(Maps.m.leafRegistry[r.node] || { editorFocused: false }).editorFocused)
                root.landAt(r.node, 1e9)
        }, function(e) { over(); root.reportError(root.errText(e)) })
    }
    function mayEdit() {
        if (pageReadOnly) sayReadOnly()
        return d.ready && !pageReadOnly
    }
    function leafOf(object) {
        if (unbuilt && !Maps.m.leafRegistry[object]) build(0)
        return Maps.m.leafRegistry[object] || null
    }
    // Enter.
    function splitBlock(object, caret) {
        var l = leafOf(object)
        if (!l || !mayEdit()) return
        // On an empty list item it ends the list instead.
        if (l.listItem && l.plainText() === "") { setKind(object, ""); return }
        var all = l.content(), origin = Blocks.newOrigin()
        var node = Blocks.leaf(origin, Blocks.nextKind(l.blockKind), Blocks.slice(all, caret, all.text.length))
        var op = { do: "open", after: object, node: node, from: { obj: object, all: all, caret: caret } }
        gesture("split_block", hub.based({ object: object, caret: caret, origin: origin }), op, [object, node.obj])
        l.setContent(Blocks.slice(all, 0, caret))
        pageState.make(op)
        focusBlockAt(node.obj, 0)
    }
    // An empty block after `object`, or first on the page (""), with the caret in it.
    function openBlock(object) {
        if (!mayEdit()) return
        var origin = Blocks.newOrigin()
        var op = { do: "open", after: object, node: Blocks.leaf(origin, "", { text: "", spans: [], embeds: [] }) }
        var args = { origin: origin }
        if (object !== "") args.after = object
        gesture("open_block", args, op, [op.node.obj])
        pageState.make(op)
        focusBlockAt(op.node.obj, 0)
        return op.node.obj
    }
    // Backspace at a block's start: a list item turns plain, a picture goes, text goes to the
    // end of the block above.
    function joinBlock(object) {
        var i = leafIndex(object), l = leafOf(object)
        if (!l || !mayEdit()) return
        if (l.listItem) { setKind(object, ""); return }
        var above = i > 0 ? leafOf(flatLeaves[i - 1].obj) : null, all = l.content()
        var bare = all.text.split(Blocks.OBJ).join("") === ""
        if (bare && all.embeds.length > 0 || above && above.isFigure && bare) {
            if (flatLeaves.length < 2) return
            var to = above ? above.object : flatLeaves[1].obj
            var gone = { do: "close", obj: object }
            gesture("delete_block", { object: object }, gone, [])
            focusBlockAt(to, above ? 1e9 : 0)
            pageState.make(gone)
            return
        }
        if (!above) return
        // Text has no place in a picture or a table: they are only gone to.
        if (above.isFigure) { focusBlockAt(above.object, 1e9); return }
        joinInto(object, above.object)
    }
    // The text of block `object` goes to the end of `into`, with the caret where they meet.
    function joinInto(object, into) {
        var l = leafOf(object), above = leafOf(into)
        if (!l || !above) return
        var all = l.content(), head = above.content(), op = { do: "close", obj: object, all: all, into: { obj: into, all: head } }
        var args = hub.based({ object: object })
        args.into = above.object
        args.into_base = Maps.m.tookRev[above.object]
        if (args.into_base === undefined) delete args.into_base
        gesture("join_block", args, op, [above.object])
        above.setContent(Blocks.concat(head, all))
        focusBlockAt(above.object, head.text.length)
        pageState.make(op)
    }
    // For a selection (PageSelection.qml).
    function together(f) { hub.together(f) }
    function markRanges(ranges, kind, value) {
        if (ranges.length > 0) hub.together(function() { hub.markRanges(ranges, kind, value) }, ranges.length > 1)
    }
    function pasteAt(object, pos, md) { hub.pasteMarkdown(object, pos, md) }
    function deleteBlocks(objects) {
        var op = { do: "close", objs: objects }
        gesture("delete_blocks", { objects: objects }, op, [])
        pageState.make(op)
    }
    function setKinds(kinds) {
        var objects = Object.keys(kinds)
        if (objects.length === 0 || !mayEdit()) return
        var op = { do: "kind", kinds: kinds }
        hub.together(function() {
            gesture("set_block_kinds", { kinds: objects.map(function(o) { return { object: o, kind: kinds[o] } }) }, op, [])
        }, objects.length > 1)
        pageState.make(op)
    }
    function leafAt(object) { return Maps.m.leafRegistry[object] || null }
    // Where a selection from the caret begins.
    function caretAnchor() { var l = caretBlock(); return l ? { obj: l.object, pos: l.selectionAnchor() } : null }
    function revealAt(p) { var l = leafOf(p.obj); if (l) l.reveal(p.pos) }
    // The block at a place in the view, or the nearest to it.
    function leafNear(x, y) {
        var on = leafUnder(x, y), best = null, bd = 1e12
        if (on) return on
        for (var i = 0; i < flatLeaves.length; i++) {
            var l = Maps.m.leafRegistry[flatLeaves[i].obj]
            if (!l) continue
            var p = l.mapFromItem(root, x, y)
            var dx = Math.max(0, -p.x, p.x - l.width), dy = Math.max(0, -p.y, p.y - l.height), far = dx / 4 + dy
            if (far < bd) { bd = far; best = l }
        }
        return best
    }
    function setKind(object, kind) {
        if (!mayEdit()) return
        var op = { do: "kind", kinds: {} }
        op.kinds[object] = kind
        gesture("set_block_kind", { object: object, kind: kind }, op, [])
        pageState.make(op)
    }
    // ── when the hub refuses ──
    // It hardly ever does: a block that is gone, or a hub that is. What was typed stays all the
    // same, in the blocks there are; the rest of what was done goes back.

    // What a block showed when the hub's text took the place of it: { text, at (editSeq) }.
    function overruled(object) {
        var o = Maps.m.overruled[object]
        Maps.m.overruled[object] = undefined
        return o || null
    }
    property bool rescuing: false
    // Text edit `a` was refused, and `again`: it was the second try.
    function editRefused(a, again) {
        var on = pageState.pending.filter(function(op) { return op.seq > a.seq && (op.obj === a.object || op.touched.indexOf(a.object) >= 0) })
        if (on.length > 0) { undone(on[0].seq, a); return }
        var was = overruled(a.object), at = was ? was.at : editSeq
        // They were made on text the hub never had.
        var lost = hub.takeBack(function(j) { return j.method === "apply_block_edit" && j.args.object === a.object && j.args.seq <= at })
        if ((Maps.m.lastEditSeq[a.object] || 0) <= at) Maps.m.lastEditSeq[a.object] = a.seq
        var edits = [a].concat(lost.map(function(j) { return j.args }))
        var said = Maps.m.blockAuthority[a.object]
        if (was && !again) rescue([a.object], was.text, edits, a.object, -1)
        // (Typed and taken away again, it is as the hub has it.)
        else if (again || !said || !said.forced || said.seq < a.seq) unsaved(typedIn(edits))
        Maps.m.overruled = {}
    }
    // Gesture `seq` was, or text edit `edit` that it counted on: nor is what was done after it.
    function undone(seq, edit) {
        var lost = pageState.pending.filter(function(op) { return op.seq >= seq })
        if (lost.length === 0) return
        // Blocks whose text went from one to another belong together: { olds: those there were
        // before, news: made since, near }.
        var groups = [], groupOf = {}, was = {}, first = {}, before = {}
        function group(obj, text) {
            if (!groupOf[obj]) { groups.push(groupOf[obj] = { olds: [obj], news: [], near: obj }); was[obj] = text }
            return groupOf[obj]
        }
        if (edit) before[edit.object] = first[edit.object] = edit.seq
        lost.forEach(function(op) {
            op.touched.forEach(function(o, i) { if (first[o] === undefined) { first[o] = op.seq; before[o] = op.before[i] } })
            if (op.do === "open") {
                var g = op.from ? group(op.from.obj, op.from.all) : { olds: [], news: [], near: op.after }
                if (!op.from) groups.push(g)
                g.news.push({ obj: op.node.obj, apart: !op.from || g.news.length > 0 })
                groupOf[op.node.obj] = g
            } else if (op.into) {
                var a = group(op.into.obj, op.into.all), b = group(op.obj, op.all)
                if (a === b) return
                a.olds = a.olds.concat(b.olds)
                a.news = a.news.concat(b.news)
                groups.splice(groups.indexOf(b), 1)
                Object.keys(groupOf).forEach(function(o) { if (groupOf[o] === b) groupOf[o] = a })
            }
        })
        // What each group shows, and where the caret is in it.
        groups.forEach(function(g) {
            g.shown = ""
            g.caret = -1
            g.at = editSeq
            flatLeaves.forEach(function(n) {
                if (groupOf[n.obj] !== g) return
                var l = Maps.m.leafRegistry[n.obj], made = g.news.filter(function(m) { return m.obj === n.obj })[0], o = overruled(n.obj)
                if (!l) return
                if (o) g.at = Math.min(g.at, o.at)
                if (made && made.apart && l.plainText() !== "") g.shown += "\n"
                if (l.editorFocused) g.caret = g.shown.length + l.caretPos()
                g.shown += o ? o.text : l.plainText()
            })
        })
        var order = flatLeaves.map(function(n) { return n.obj })
        var jobs = hub.takeBack(function(j) {
            var a = j.args, edit = j.method === "apply_block_edit"
            if (!edit && j.method !== "paste_markdown") return a.seq !== undefined && a.seq >= seq
            var g = groupOf[a.object]
            return g !== undefined && (!edit || (a.seq <= g.at && a.seq >= first[a.object]))
        })
        Object.keys(first).forEach(function(o) {
            Maps.m.lastEditSeq[o] = hub.queue.reduce(function(n, j) {
                return j.method === "apply_block_edit" && j.args.object === o ? Math.max(n, j.args.seq) : n
            }, before[o])
        })
        pageState.refused(seq)
        groups.forEach(function(g) {
            g.olds.forEach(function(o) {
                var l = leafOf(o), a = Maps.m.blockAuthority[o]
                var passed = Maps.m.passedOver[o]
                if (l && passed && !(a && a.forced) && editCaughtUp(o, passed)) pushes.onBlockUpdated(passed)
                else if (l && was[o] && !(a && a.forced)) l.setContent(was[o])
                else if (l) {
                    if (a) l.auth = a  // it may have come while the block was not shown
                    l.syncAuth()
                }
            })
            var mine = jobs.filter(function(j) { return groupOf[j.args.object] === g })
            var edits = mine.filter(function(j) { return j.method === "apply_block_edit" }).map(function(j) { return j.args })
            if (edit && groupOf[edit.object] === g) edits.unshift(edit)
            if (g.olds.length === 0 && g.near === "" && typedIn(edits) !== "") {
                titleField.forceActiveFocus()
                titleField.insert(titleField.cursorPosition, typedIn(edits).replace(/\n/g, " "))
                titleField.edited = true
                titleField.commit()
            } else rescue(g.olds, g.shown, edits, g.near, g.caret, order)
            mine.filter(function(j) { return j.method === "paste_markdown" }).forEach(function(j) {
                var l = homeNear(g.near, order)
                if (l) hub.pasteMarkdown(l.object, l.plainText().length, j.args.md); else unsaved(j.args.md)
            })
        })
        Maps.m.overruled = {}
        errorBar.show("That didn't go through, so the page went back. What you typed is still here.")
    }
    function typedIn(edits) { return edits.map(function(a) { return a.inserted }).join("") }
    // `edits` were made in blocks `olds`, which showed `shown` when put together and are now as
    // the hub has them. They are made again there, or as near as can be; `caret`: in `shown`.
    function rescue(olds, shown, edits, near, caret, order) {
        var typed = typedIn(edits), cut = edits.reduce(function(n, a) { return n + a.removed }, 0)
        var ls = olds.map(leafOf).filter(function(l) { return l && !l.isFigure })
        var texts = ls.map(function(l) { return l.plainText() }), now = texts.join("")
        var chs = typed === "" && cut === 0 ? [] : KbText.pieces(now, shown)
        // Not what peers wrote meanwhile, nor what they took.
        if (ls.length < olds.length) chs = [{ pos: KbText.diff(now, shown).pos, removed: 0, inserted: typed }]
        else if (chs.reduce(function(n, c) { return n + c.removed }, 0) > cut) chs.forEach(function(c) { c.removed = 0 })
        rescuing = true
        if (ls.length > 0) {
            // From the last on, so that the places of the others stay.
            chs.reverse().forEach(function(ch) {
                var from = 0, put = false
                ls.forEach(function(l, i) {
                    var to = from + texts[i].length, a = Math.max(ch.pos, from), b = Math.min(ch.pos + ch.removed, to)
                    var here = !put && ch.pos <= to, e = { pos: a - from, removed: Math.max(0, b - a), inserted: here ? ch.inserted : "" }
                    if (e.removed > 0 || e.inserted !== "") l.edit(e)
                    put = put || here
                    from = to
                })
            })
            for (var i = 0; caret >= 0 && i < ls.length; i++) {
                var n = ls[i].plainText().length
                if (caret <= n || i === ls.length - 1) { focusBlockAt(ls[i].object, Math.min(caret, n)); break }
                caret -= n
            }
        } else if (typed !== "") {
            var home = homeNear(near, order)
            if (home) {
                var end = home.plainText().length
                home.edit({ pos: end, removed: 0, inserted: (end > 0 ? "\n" : "") + typed })
                focusBlockAt(home.object, home.plainText().length)
            } else unsaved(typed)
        }
        rescuing = false
    }
    // The block of text nearest to where `object` was in `order`.
    function homeNear(object, order) {
        var i = order ? order.indexOf(object) : leafIndex(object), best = null, far = 1e9
        flatLeaves.forEach(function(n, k) {
            var l = leafOf(n.obj), at = order ? order.indexOf(n.obj) : k
            var d = Math.abs((at < 0 ? k : at) - Math.max(0, i))
            if (l && !l.isFigure && !l.isCodePanel && d < far) { best = l; far = d }
        })
        return best
    }
    // `text` has no place left: it is on the clipboard, all that was lost in one go together.
    property string lostText: ""
    Timer { id: lostTextOver; interval: 10000; onTriggered: root.lostText = "" }
    function unsaved(text) {
        if (text === "") return
        lostText += text
        lostTextOver.restart()
        putOnClipboard(lostText)
        errorBar.show("Nool could not save what you just typed. It is on the clipboard, to paste where you want it.")
    }

    // Per-block content authority: block_updated pushes text/spans/embeds
    // (with the edit seq they include) for live blocks. The backend emits a
    // block's update before any layout patch from the same read, so an
    // entry is never older than the tree's copy and survives structural
    // changes; the tree's content only seeds blocks without one.
    property int authorityRev: 0
    property var pendingFocusRestore: null
    // Set while the caret is placed without following it.
    property bool keepScroll: false
    // The block last dropped, until the hub puts the caret in it: it is under the
    // pointer, so the page stays where it is.
    property string droppedObj: ""
    // New rows have no place until the next frame: a caret in one reads as at the
    // page's top, and following it went there.
    property var revealLater: null
    FrameAnimation {
        id: placing
        onTriggered: if (currentFrame >= 2) {
            stop()
            var ed = root.revealLater
            root.revealLater = null
            if (ed && ed.activeFocus) root.revealCaret(ed)
        }
    }
    // Every layout node by origin, for the keyed slot models.
    property var nodeByOrigin: ({})
    property int layoutRev: 0
    // Brings a keyed slot model in line with `nodes` by origin: moves,
    // inserts and removes only, so surviving slots (and their leaves) stay.
    // With `until` (a time), stops there with the rest still to come: false.
    function syncKeyed(model, nodes, until) {
        for (var i = 0; i < nodes.length; i++) {
            var k = nodes[i].origin
            if (i < model.count && model.get(i).key === k)
                continue
            if (until && Date.now() >= until)
                return false
            var j = -1
            for (var m = i + 1; m < model.count; m++)
                if (model.get(m).key === k) { j = m; break }
            if (j >= 0) model.move(j, i, 1)
            else model.insert(i, { key: k })
        }
        if (model.count > nodes.length)
            model.remove(nodes.length, model.count - nodes.length)
        return true
    }
    // A long page's blocks take most of a second to make: they are made from the top, a few
    // at a time, so that the page opens at once and what moves meanwhile keeps moving. An
    // edit's few blocks are all made in the first go.
    property bool unbuilt: false
    Timer { id: buildTimer; interval: 4; repeat: true; running: root.unbuilt; onTriggered: root.build(6) }
    // For `ms`, or with 0 to the end (for what needs a block that is not made yet).
    function build(ms) {
        unbuilt = !syncKeyed(topSlots, layoutTree, ms > 0 ? Date.now() + ms : 0)
    }
    onLayoutTreeChanged: {
        var byOrigin = {}
        ;(function index(nodes) {
            for (var n = 0; n < nodes.length; n++) {
                byOrigin[nodes[n].origin] = nodes[n]
                if (nodes[n].children) index(nodes[n].children)
            }
        })(layoutTree)
        var l0 = caretBlock()
        if (l0 && byOrigin[l0.origin]) pendingFocusRestore = { obj: l0.object, caret: l0.caretPos() }
        else if (l0) {
            // A peer took the block the caret was in: on to the one now in its place.
            var was = leafIndex(l0.object), now = Blocks.leaves(layoutTree)
            pendingFocusRestore = now.length > 0 ? { obj: now[Math.max(0, Math.min(was, now.length - 1))].obj, caret: 1e9 } : null
        }
        placing.restart()
        nodeByOrigin = byOrigin
        Qt.callLater(picked.relaid)
        layoutRev++
        // First what left the page, so that none of it stands among the new blocks.
        for (var g = topSlots.count - 1; g >= 0; g--)
            if (!byOrigin[topSlots.get(g).key]) topSlots.remove(g)
        build(12)
        var live = {}
        var leaves = Blocks.leaves(layoutTree)  // `flatLeaves` may still be the last ones
        for (var i = 0; i < leaves.length; i++)
            live[leaves[i].obj] = true
        // Nor are those that wait for the hub to agree they are gone.
        pageState.pending.forEach(function(op) { if (op.do === "close") (op.objs || [op.obj]).forEach(function(o) { live[o] = true }) })
        for (var o0 in Maps.m.blockAuthority)
            if (!live[o0]) Maps.m.blockAuthority[o0] = undefined
        // Slots that were rebuilt can cost the editor its focus; give it back, unless
        // the caret has gone elsewhere since.
        if (pendingFocusRestore)
            Qt.callLater(function() {
                var f = root.pendingFocusRestore
                root.pendingFocusRestore = null
                if (!f) return
                // A block that became a picture has a hidden editor: the picture takes over.
                var l = Maps.m.leafRegistry[f.obj]
                if (!(l && l.isImageBlock && l.editorFocused) && !root.focusIsLost()) return
                root.keepScroll = true
                root.focusBlockAt(f.obj, f.caret)
                root.keepScroll = false
            })
    }
    function caretBlock() {
        for (var o in Maps.m.leafPool) {
            var l = Maps.m.leafPool[o]
            if (l && l.editorFocused) return l
        }
        return null
    }
    // Nothing that takes keys has the focus: not a block (a picture's has no caret), a
    // field or the finder.
    function focusIsLost() {
        for (var o in Maps.m.leafPool)
            if (Maps.m.leafPool[o] && Maps.m.leafPool[o].activeFocus) return false
        var w = root.Window.window
        var it = w ? w.activeFocusItem : null
        return !it || it.cursorPosition === undefined
    }

    // Live leaf editors, keyed by block object id (delegates register).

    // kb.js prevLeaves, Qt edition: leaf items PERSIST across structural
    // re-renders, keyed by origin — slots adopt pooled editors instead of
    // recreating them, so focus, caret, and in-flight keystrokes survive
    // splits/joins/kind changes (delegate recreation was eating keystrokes
    // typed during the QtRO round trip).
    // visible:false would strip focus from a stashed editor mid-reparent;
    // a zero-size clipped host keeps focus alive through the hop.
    Item { id: leafStash; width: 0; height: 0; clip: true }

    function adoptLeaf(node, slot) {
        var l = Maps.m.leafPool[node.origin]
        if (!l) {
            l = leafComp.createObject(leafStash, { node: node })
            Maps.m.leafPool[node.origin] = l
        } else {
            l.node = node
        }
        l.parent = slot
        l.width = slot.width
        return l
    }
    function stashLeaf(l) {
        l.parent = leafStash
    }
    // Drop pool entries whose origin left the document.
    onFlatLeavesChanged: {
        var live = {}
        for (var i = 0; i < flatLeaves.length; i++)
            live[flatLeaves[i].origin] = true
        for (var o in Maps.m.leafPool) {
            if (!live[o]) {
                var l = Maps.m.leafPool[o]
                Maps.m.leafPool[o] = undefined
                if (l) l.destroy()
            }
        }
    }
    // Document-order leaves, for cross-block caret flow.
    readonly property var flatLeaves: {
        var out = []
        function walk(nodes) {
            for (var i = 0; i < nodes.length; i++) {
                if (nodes[i].t === "cont") walk(nodes[i].children)
                else out.push(nodes[i])
            }
        }
        walk(layoutTree)
        return out
    }

    // Keep the caret on screen as it moves. The editors sit deep inside the
    // page's ScrollView, so TextEdit's own follow-the-caret (direct Flickable
    // children only) never fires: arrowing or typing past the fold scrolled nothing.
    function revealCaret(ed) { revealRect(ed, ed.cursorRectangle) }
    function revealRect(ed, r) {
        var f = docScroll.contentItem
        if (keepScroll || !f || f.contentY === undefined || !ed.visible) return
        if (placing.running) { revealLater = ed; return }
        var p = ed.mapToItem(f.contentItem, r.x, r.y)
        var m = 32
        if (p.y < f.contentY + m)
            f.contentY = Math.max(0, p.y - m)
        else if (p.y + r.height > f.contentY + f.height - m)
            f.contentY = Math.max(0, Math.min(f.contentHeight - f.height, p.y + r.height - f.height + m))
    }
    // ── Emacs keys (Emacs.js) ─────────────────────────────────────────────
    readonly property bool emacsKeys: finder.mac
    // What the last key did ("kill", "yank", "vertical" or ""), as the next one may carry it on.
    property string emacsLast: ""
    property bool emacsPrefix: false     // C-x was pressed
    property real emacsX: 0              // the column C-n and C-p keep to
    property var kills: []               // newest first; the newest is also the clipboard
    property int killAt: 0
    property var yanked: null            // {obj, pos, len}: what M-y replaces
    TextEdit { id: clip; visible: false; textFormat: TextEdit.PlainText }
    function putOnClipboard(t) { clip.text = t; clip.selectAll(); clip.copy(); clip.text = "" }
    function fromClipboard() { clip.text = ""; clip.paste(); var t = clip.text; clip.text = ""; return t }
    // `t` joins the last kill when that was the key before.
    function kill(t, before) {
        if (t === "") return
        if (emacsLast === "kill" && kills.length > 0)
            kills[0] = before ? t + kills[0] : kills[0] + t
        else {
            kills.unshift(t)
            if (kills.length > 60) kills.pop()
        }
        killAt = 0
        putOnClipboard(kills[0])
    }
    // The caret to the leaf at `i`, on its first or last line, at the column kept.
    function landOnLeaf(i, last) {
        var n = flatLeaves[i]
        if (!n) return false
        if (unbuilt && !Maps.m.leafRegistry[n.obj]) build(0)
        var l = Maps.m.leafRegistry[n.obj]
        if (l) l.landAt(emacsX, last)
        return !!l
    }
    function leafIndex(object) {
        for (var i = 0; i < flatLeaves.length; i++) if (flatLeaves[i].obj === object) return i
        return -1
    }
    // C-v and M-v: a screen on, two lines kept, and the caret with it.
    function pageBy(dir) {
        var f = docScroll.contentItem
        var most = Math.max(0, f.contentHeight - f.height), to = Math.max(0, Math.min(most, f.contentY + dir * (f.height - 48)))
        if (to === f.contentY) {
            focusBlockAt(flatLeaves[dir > 0 ? flatLeaves.length - 1 : 0].obj, dir > 0 ? 1e9 : 0)
            return
        }
        f.contentY = to
        var top = docScroll.mapToItem(root, 0, 0).y
        for (var y = top + 40; y < top + f.height; y += 12) {
            var l = leafUnder(emacsX, y)
            if (l) { l.landAt(emacsX, false, y); return }
        }
    }
    function centre(ed) {
        var f = docScroll.contentItem, p = ed.mapToItem(f.contentItem, 0, ed.cursorRectangle.y)
        f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), p.y - f.height / 2))
    }
    function focusBlockAt(object, caret) {
        if (unbuilt && !Maps.m.leafRegistry[object]) build(0)
        var it = Maps.m.leafRegistry[object]
        if (!it) return false
        it.focusAt(caret)
        return true
    }
    function focusNeighbor(object, delta, caret) {
        for (var i = 0; i < flatLeaves.length; i++) {
            if (flatLeaves[i].obj === object) {
                var t = flatLeaves[i + delta]
                if (!t) return false
                return focusBlockAt(t.obj, caret)
            }
        }
        return false
    }

    // The block being dragged by its handle ("" = no drag in flight).
    property string dragOrigin: ""
    // The page being dragged in the sidebar ("" = none).
    property string pageDragObj: ""
    // Current drop-hover target: {kind:"leaf",origin,edge} or
    // {kind:"page",obj,zone} — drives the indicator lines. QML's Drag/
    // DropArea machinery never saw our programmatically-moved ghost, so
    // targeting is manual hit-testing over the registries instead.
    property var hoverDrop: null

    function leafUnder(x, y) {
        for (var o in Maps.m.leafPool) {
            var l = Maps.m.leafPool[o]
            if (!l || !l.parent || l.parent === leafStash)
                continue
            var pt = l.mapFromItem(root, x, y)
            if (pt.x >= 0 && pt.y >= 0 && pt.x <= l.width && pt.y <= l.height)
                return l
        }
        return null
    }
    function leafEdgeFor(l, x, y) {
        // Rows are wide and short: nearest-edge math makes the sides
        // unreachable. Outer fifths = side drop (split), middle = above/
        // below by half.
        var pt = l.mapFromItem(root, x, y)
        if (pt.x < l.width * 0.2) return "left"
        if (pt.x > l.width * 0.8) return "right"
        return pt.y < l.height / 2 ? "top" : "bottom"
    }
    function updateBlockDragHover(x, y) {
        var l = leafUnder(x, y)
        hoverDrop = (l && l.origin !== dragOrigin)
                    ? { kind: "leaf", origin: l.origin, edge: leafEdgeFor(l, x, y) }
                    : null
    }
    function finishBlockDrag(x, y) {
        var src = dragOrigin
        // Hit-test against the layout the user is looking at, before ending
        // the drag releases any held-back layout change.
        var l = src !== "" ? leafUnder(x, y) : null
        var edge = l ? leafEdgeFor(l, x, y) : ""
        var pt = blocksHost.mapFromItem(root, x, y)
        var below = pt.x >= -40 && pt.x <= blocksHost.width + 40 && pt.y > blocksHost.height
        dragOrigin = ""
        hoverDrop = null
        if (src === "" || !d.ready)
            return
        droppedObj = nodeByOrigin[src] ? nodeByOrigin[src].obj : ""
        if (l && l.origin !== src)
            hub.dropBlock(src, l.origin, edge)
        else if (!l && below)
            hub.dropToEnd(src)  // below the last block, inside the document column
    }
    function pageRowUnder(x, y) {
        var hit = null
        Maps.m.pageRowRegistry.forEach(function(r) {
            if (hit || !r) return
            var pt = r.mapFromItem(root, x, y)
            if (pt.x >= 0 && pt.y >= 0 && pt.x <= r.width && pt.y <= r.height)
                hit = r
        })
        return hit
    }
    function pageZoneFor(r, x, y) {
        var pt = r.mapFromItem(root, x, y)
        if (pt.y < r.height * 0.3) return "above"
        if (pt.y > r.height * 0.7) return "below"
        return "into"
    }
    function updatePageDragHover(x, y) {
        var r = pageRowUnder(x, y)
        hoverDrop = (r && r.pageObj !== pageDragObj)
                    ? { kind: "page", obj: r.pageObj, zone: pageZoneFor(r, x, y) }
                    : null
    }
    function finishPageDrag(x, y) {
        var src = pageDragObj
        pageDragObj = ""
        hoverDrop = null
        if (src === "" || !d.ready)
            return
        var r = pageRowUnder(x, y)
        if (r && r.pageObj !== src)
            hub.dropPage(src, r.pageObj, pageZoneFor(r, x, y))
    }

    // Content-addressed image cache: an artifact's bytes can never change
    // under its id. Entries hold SandboxImages budget (64 MB per app), so
    // they are released when the page changes; math renders are small and
    // stay.
    property int imageCacheRev: 0
    onCurrentPageChanged: {
        pageOpenedAt = Date.now()
        // Another page starts at its top, not where the last one was read to.
        if (docScroll.contentItem && docScroll.contentItem.contentY !== undefined) docScroll.contentItem.contentY = 0
        if (currentPage !== "") {
            lastPage = currentPage
            noteOpened(currentPage)
            restorePage = false
        }
        for (var a in Maps.m.imageCache)
            if (typeof SandboxImages !== "undefined" && SandboxImages)
                SandboxImages.release(Maps.m.imageCache[a])
        Maps.m.imageCache = {}
        Maps.m.imagePending = {}
        Maps.m.originals = {}
        imageCacheRev++
    }

    // Rendered math, keyed by theme + ("D:"|"I:") + tex → {url,w,h}. The
    // theme tag keeps the two inks in separate cache slots so flipping the
    // theme re-renders rather than serving the other palette's pixels.
    property int mathCacheRev: 0
    property var mathQueue: []
    function mathKey(tex, display) {
        return (light ? "L:" : "K:") + (display ? "D:" : "I:") + tex.trim()
    }
    // Called from inside styledHtml BINDINGS — must never synchronously
    // touch anything a binding depends on (that recursed the binding until
    // the stack blew). Everything defers through the zero-interval timer.
    function requestMath(tex, display) {
        var key = mathKey(tex, display)
        if (tex.trim() === "" || Maps.m.mathCache[key] || Maps.m.mathPending[key])
            return
        Maps.m.mathPending[key] = true
        mathQueue.push({ key: key, tex: tex.trim(), display: display, ink: th.math })
        mathKickTimer.start()
    }
    Timer {
        id: mathKickTimer
        interval: 0
        onTriggered: mathCanvas.kick()
    }

    // Showing a formula restyles every block: the finished ones go in together.
    Timer { id: mathShow; interval: 150; onTriggered: root.mathCacheRev++ }

    // Offscreen renderer: the plugin's host process has no QGuiApplication
    // (no fonts for QPainter), but the QML scene does — a Canvas measures,
    // draws, and exports each formula as a data URL, one at a time.
    Canvas {
        id: mathCanvas
        x: -100000
        width: 4
        height: 4
        renderStrategy: Canvas.Immediate
        renderTarget: Canvas.Image
        property var job: null
        property var jobLayout: null
        // Requests queued before the canvas could draw would wait for the
        // next request otherwise.
        onAvailableChanged: if (available) mathKickTimer.start()
        function kick() {
            if (job || root.mathQueue.length === 0 || !available)
                return
            job = root.mathQueue.shift()
            var ctx = getContext("2d")
            if (!ctx) {
                root.mathQueue.unshift(job)
                job = null
                return
            }
            try {
                var size = job.display ? 20 : 15
                jobLayout = MathJS.layout(ctx, job.tex, size * 2, job.display)
                // Wider than the page's column: set it smaller, so it fits.
                var most = 1400
                if (jobLayout.w > most)
                    jobLayout = MathJS.layout(ctx, job.tex, size * 2 * Math.max(0.4, most / jobLayout.w), job.display)
            } catch (e) {
                console.warn("mathrender: layout failed for", job.tex, ":", e)
                Maps.m.mathPending[job.key] = undefined
                job = null
                jobLayout = null
                mathKickTimer.start()
                return
            }
            width = jobLayout.w
            height = jobLayout.h
            requestPaint()
        }
        onPaint: {
            if (!job || !jobLayout)
                return
            var ctx = getContext("2d")
            ctx.save()
            ctx.clearRect(0, 0, width, height)
            ctx.fillStyle = job.ink
            jobLayout.draw(ctx)
            ctx.restore()
        }
        onPainted: {
            if (!job)
                return
            var key = job.key
            var w = Math.ceil(jobLayout.w / 2)
            var h = Math.ceil(jobLayout.h / 2)
            var asc = jobLayout.asc / 2
            job = null
            jobLayout = null
            // Export on the next turn of the event loop: toDataURL() from
            // inside the paint path corrupts the context heap
            // (QQuickContext2D::flush double-free). The sandbox loads
            // neither files nor data: URLs; SandboxImages serves the PNG.
            Qt.callLater(function() {
                var url = root.sandboxUrl(mathCanvas.toDataURL("image/png"))
                Maps.m.mathPending[key] = undefined
                if (url !== "") {
                    Maps.m.mathCache[key] = { url: url, w: w, h: h, asc: asc }
                    mathShow.start()
                }
                mathKickTimer.start()
            })
        }
    }

    // Ghost button: transparent until hovered, lowercase system text.
    component KbTool: Button {
        id: kbTool
        property color tint: root.th.textSoft
        property bool active: false
        flat: true
        font.family: root.proseFont
        font.pixelSize: 13
        font.weight: Font.Medium
        implicitHeight: 28
        leftPadding: 10; rightPadding: 10; topPadding: 0; bottomPadding: 0
        contentItem: Label {
            textFormat: Text.PlainText
            text: kbTool.text
            color: kbTool.active ? root.th.accent : kbTool.hovered ? root.th.text : kbTool.tint
            font: kbTool.font
            horizontalAlignment: Text.AlignHCenter
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            radius: 8
            color: kbTool.active ? root.th.accentSoft
                                 : kbTool.down ? root.th.selDown
                                 : kbTool.hovered ? root.th.hover : "transparent"
            Behavior on color { ColorAnimation { duration: 120 } }
        }
    }

    // Text input: page-coloured with a hairline, accent ring on focus.
    component NoolField: TextField {
        id: nf
        // A disabled field must look it: a click there goes nowhere.
        opacity: enabled ? 1 : 0.5
        implicitHeight: 36
        leftPadding: 12; rightPadding: 12; topPadding: 0; bottomPadding: 0
        verticalAlignment: TextInput.AlignVCenter
        font.family: root.proseFont
        font.pixelSize: 14
        color: root.th.text
        placeholderTextColor: root.th.dimmer
        selectionColor: root.th.sel
        selectedTextColor: root.th.text
        background: Rectangle {
            color: nf.enabled ? root.th.bg : root.th.card
            radius: 8
            border.color: nf.activeFocus ? root.th.accent : root.th.border
            border.width: nf.activeFocus ? 1.5 : 1
        }
    }

    // Menus: a soft card, rounded rows, lowercase.
    component NoolMenu: Menu {
        padding: 4
        background: Rectangle {
            implicitWidth: 180
            color: root.th.bg; radius: 8; border.color: root.th.border
            Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                        radius: 9; z: -1; color: "#000000"; opacity: root.light ? 0.06 : 0.3 }
        }
    }
    component NoolMenuItem: MenuItem {
        id: nmi
        property color tint: root.th.text
        implicitHeight: 30
        leftPadding: 10; rightPadding: 10
        contentItem: Label {
            textFormat: Text.PlainText
            text: nmi.text
            color: !nmi.enabled ? root.th.faint : nmi.tint
            font.family: root.proseFont
            font.pixelSize: 13
            verticalAlignment: Text.AlignVCenter
        }
        background: Rectangle {
            radius: 6
            color: nmi.highlighted ? root.th.hover : "transparent"
        }
    }

    // ── small joys ─────────────────────────────────────────────────────────
    // Every flourish is a one-shot on an event: when it ends nothing animates
    // and nothing repaints, so an idle app costs nothing.

    // A burst of dots flying out and fading (450ms).
    component Sparkle: Item {
        id: sp
        property int count: 6
        property real reach: 14
        property real t: 0
        width: 0; height: 0
        visible: sparkAnim.running
        function burst() { sparkAnim.restart() }
        NumberAnimation { id: sparkAnim; target: sp; property: "t"; from: 0; to: 1
                          duration: 450; easing.type: Easing.OutCubic }
        Repeater {
            model: sp.count
            delegate: Rectangle {
                required property int index
                readonly property real a: index / sp.count * 2 * Math.PI + 0.5
                readonly property real far: sp.reach * (index % 2 ? 1 : 0.7)
                width: index % 2 ? 3 : 4; height: width; radius: width / 2
                color: [root.th.accent, root.th.accent2, root.th.accent3, root.th.accent4][index % 4]
                x: Math.cos(a) * far * sp.t - width / 2
                y: Math.sin(a) * far * sp.t - height / 2
                opacity: 1 - sp.t * sp.t
            }
        }
    }

    // One expanding ring (500ms), centred on its parent.
    component Ripple: Rectangle {
        id: rp
        property color tint: root.th.accent
        property real from: 8
        property real to: 24
        anchors.centerIn: parent
        width: from; height: width; radius: width / 2
        color: "transparent"; border.color: tint; border.width: 1.5
        opacity: 0
        visible: rippleAnim.running
        function ping() { rippleAnim.restart() }
        ParallelAnimation {
            id: rippleAnim
            NumberAnimation { target: rp; property: "width"; from: rp.from; to: rp.to
                              duration: 500; easing.type: Easing.OutCubic }
            NumberAnimation { target: rp; property: "opacity"; from: 0.6; to: 0; duration: 500 }
        }
    }

    // The Nool mark: two linked rings of thread, teal over coral, tilted 5°
    // up and to the right. Paths come from the brand SVGs (Brand.js); at
    // 24px and under the heavier small cut is drawn.
    component NoolMark: Item {
        id: mark
        property real size: 16
        property real spin: 0                  // extra turn, for the landing intro
        property color ringA: root.th.accent
        property color ringB: root.th.accent2
        readonly property bool small: size <= 24
        width: size; height: size
        Item {
            width: 16; height: 16
            scale: mark.size / 16
            transformOrigin: Item.TopLeft
            Shape {
                anchors.fill: parent
                rotation: -5 + mark.spin
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    fillColor: mark.ringA; strokeColor: "transparent"
                    fillRule: ShapePath.OddEvenFill
                    PathSvg { path: mark.small ? Brand.ringASmall : Brand.ringA }
                }
                ShapePath {
                    fillColor: mark.ringB; strokeColor: "transparent"
                    fillRule: ShapePath.OddEvenFill
                    PathSvg { path: mark.small ? Brand.ringBSmall : Brand.ringB }
                }
            }
        }
    }

    // "nool" in the brand's monoline letters. Letter units: x-height 0..32,
    // the l rises to -13, strokes are 6.4; `unit` is px per letter unit.
    // rings: the oo is the mark itself (large sizes only; it squeezes small).
    // The full stop is a dot in the sun colour; the header uses it as the
    // status light.
    component NoolWord: Item {
        id: word
        property real unit: 1
        property bool rings: false
        property bool dot: true
        property real dotScale: 1
        property color ink: root.th.text
        property color dotColor: root.th.accent3
        property alias dotItem: dotIt
        property alias ringsItem: ringMark
        readonly property real lx: rings ? 81.94 : 112.4      // the l's stem
        readonly property real dotR: 4.5 * dotScale
        width: (lx + (dot ? 8.2 + 2 * dotR : 3.2)) * unit
        height: 45 * unit
        Item {
            y: 13 * word.unit
            scale: word.unit
            transformOrigin: Item.TopLeft
            Shape {
                preferredRendererType: Shape.CurveRenderer
                ShapePath {
                    strokeColor: word.ink; strokeWidth: 6.4
                    fillColor: "transparent"; capStyle: ShapePath.FlatCap
                    PathSvg {
                        path: "M3.2,32 V0 M3.2,12.5 A9.5,9.5 0 0 1 22.2,12.5 V32 M" + word.lx + ",32 V-13"
                              + (word.rings ? "" : " M34.8,16 A13.1,13.1 0 1 0 61,16 A13.1,13.1 0 1 0 34.8,16"
                                                 + " M73.6,16 A13.1,13.1 0 1 0 99.8,16 A13.1,13.1 0 1 0 73.6,16")
                    }
                }
            }
        }
        // The rings sit at o height between n and l, kerned in close.
        NoolMark {
            id: ringMark
            visible: word.rings
            x: (28.4 - 1.322 * 3.5285) * word.unit
            y: (13 - 0.3 - 3.396 * 3.5285) * word.unit
            size: 16 * 3.5285 * word.unit
        }
        Shape {
            id: dotIt
            visible: word.dot
            readonly property real r: word.dotR * word.unit
            width: 2 * r; height: width
            x: (word.lx + 8.2) * word.unit               // sits on the baseline
            y: (13 + 32 - 2 * word.dotR) * word.unit
            preferredRendererType: Shape.CurveRenderer
            ShapePath {
                fillColor: word.dotColor; strokeColor: "transparent"
                PathAngleArc { centerX: dotIt.r; centerY: dotIt.r; radiusX: dotIt.r; radiusY: dotIt.r
                               startAngle: 0; sweepAngle: 360 }
            }
        }
    }

    // Small sizes: the mark, then the word. The word's x-height is centred on
    // the mark. `size` is the mark's height.
    component NoolLockup: Item {
        id: lockup
        property real size: 20
        property real dotScale: 1
        property color dotColor: root.th.accent3
        readonly property Item word: lockupWord
        readonly property Item dot: lockupWord.dotItem
        readonly property real unit: size * 0.62 / 45
        width: lockupWord.x + lockupWord.width
        height: size
        NoolMark { size: lockup.size }
        NoolWord {
            id: lockupWord
            unit: lockup.unit
            dotScale: lockup.dotScale
            dotColor: lockup.dotColor
            x: lockup.size * 1.08
            y: lockup.size / 2 - 29 * lockup.unit
        }
    }

    // A wavy thread with a bead, for empty places.
    component Squiggle: Canvas {
        property color thread: root.th.faint
        property color bead: root.th.accent2
        width: 56; height: 12
        onThreadChanged: requestPaint()
        onBeadChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.lineWidth = 1.5; c.lineCap = "round"; c.strokeStyle = thread
            c.beginPath(); c.moveTo(2, 6)
            for (var x = 2; x <= 48; x++) c.lineTo(x, 6 + 3 * Math.sin((x - 2) / 44 * 3 * Math.PI))
            c.stroke()
            c.fillStyle = bead
            c.beginPath(); c.arc(51, 6, 3, 0, 2 * Math.PI); c.fill()
        }
    }

    // Three hopping beads: the only loader. Gives up after 12 hops (~11s).
    // A short line that waves while `running`, and lies flat and still when not.
    component Wave: Shape {
        id: wave
        property bool running: false
        property color tint: root.th.accent3
        property real phase: 0
        property real amp: running ? 2.2 : 0
        Behavior on amp { NumberAnimation { duration: 400; easing.type: Easing.InOutQuad } }
        width: 14; height: 8
        preferredRendererType: Shape.CurveRenderer
        NumberAnimation on phase {
            running: wave.running && wave.visible
            from: 0; to: 2 * Math.PI; duration: 1100; loops: Animation.Infinite
        }
        ShapePath {
            strokeColor: wave.tint
            strokeWidth: 1.6
            fillColor: "transparent"
            capStyle: ShapePath.RoundCap
            joinStyle: ShapePath.RoundJoin
            PathPolyline {
                path: {
                    var pts = [], n = 16
                    for (var i = 0; i <= n; i++) {
                        var x = 1 + i * (wave.width - 2) / n
                        pts.push(Qt.point(x, wave.height / 2
                                 + wave.amp * Math.sin(wave.phase + i / n * 2 * Math.PI * 1.25)))
                    }
                    return pts
                }
            }
        }
    }

    // A live peer's caret in `editor`, with their name popping up as it moves. `rev`
    // changes whenever the editor's text may have reflowed.
    component RemoteCaret: Item {
        id: pc
        required property var modelData
        property Item editor
        property int rev: 0
        // Where the editor's own coordinates start in this caret's parent.
        property real ox: editor ? editor.x : 0
        property real oy: editor ? editor.y : 0
        readonly property var r:
            (pc.rev, pc.editor.width,
             pc.editor.positionToRectangle(
                 Math.min(modelData.caret || 0,
                          pc.editor.length)))
        readonly property string who: modelData.name || "peer"
        readonly property color tint: root.peerCaretTint(who)
        x: pc.ox + r.x - 1
        y: pc.oy + r.y
        width: 2; height: r.height
        z: 6
        onXChanged: wake()
        onYChanged: wake()
        Component.onCompleted: wake()
        function wake() { tagAnim.restart() }
        Rectangle { width: 2; height: parent.height; radius: 1; color: pc.tint }
        Rectangle { x: -2; y: -3; width: 6; height: 6; radius: 3; color: pc.tint }
        Rectangle {
            id: tag
            readonly property bool flip: pc.x + width > pc.ox + pc.editor.width
            x: flip ? -width + 4 : -2
            y: -height - 3
            width: tagText.implicitWidth + 10; height: 16; radius: 4
            color: root.peerTint(pc.who)
            opacity: 0; visible: opacity > 0
            transformOrigin: flip ? Item.BottomRight : Item.BottomLeft
            Text { textFormat: Text.PlainText; id: tagText; anchors.centerIn: parent; text: pc.who
                   color: "#ffffff"; font.pixelSize: 10; font.weight: Font.Medium }
        }
        SequentialAnimation {
            id: tagAnim
            ParallelAnimation {
                NumberAnimation { target: tag; property: "opacity"; to: 1; duration: 100 }
                NumberAnimation { target: tag; property: "scale"; from: 0.8; to: 1
                                  duration: 180; easing.type: Easing.OutBack }
            }
            PauseAnimation { duration: 1600 }
            NumberAnimation { target: tag; property: "opacity"; to: 0; duration: 300 }
        }
        HoverHandler { margin: 4; onHoveredChanged: if (hovered) pc.wake() }
    }

    component Beads: Row {
        id: beads
        property bool running: false
        spacing: 4
        Repeater {
            model: 3
            delegate: Item {
                id: beadSlot
                required property int index
                width: 5; height: 9
                Rectangle { id: beadDot; y: 4; width: 5; height: 5; radius: 2.5
                            color: [root.th.accent, root.th.accent2, root.th.accent3][beadSlot.index] }
                SequentialAnimation {
                    running: beads.running && beads.visible
                    loops: 12; alwaysRunToEnd: true
                    PauseAnimation { duration: beadSlot.index * 110 }
                    NumberAnimation { target: beadDot; property: "y"; to: 0; duration: 180; easing.type: Easing.OutQuad }
                    NumberAnimation { target: beadDot; property: "y"; to: 4; duration: 220; easing.type: Easing.InQuad }
                    PauseAnimation { duration: 520 - beadSlot.index * 110 }
                }
            }
        }
    }

    // A peer: a round avatar in their tint, initial in white. `fresh` pops it in.
    component PeerDot: Rectangle {
        id: pd
        property string name: "peer"
        property color tint: root.peerTint(name)
        property bool fresh: false
        property real size: 20
        width: size; height: size; radius: size / 2
        color: tint
        border.width: 2; border.color: root.th.header
        Text { textFormat: Text.PlainText; anchors.centerIn: parent; text: pd.name.charAt(0).toUpperCase()
               color: "#ffffff"; font.pixelSize: Math.round(pd.size / 2); font.weight: Font.DemiBold }
        Ripple { id: hello; tint: pd.tint; from: pd.size - 2; to: pd.size + 14 }
        NumberAnimation { id: pop; target: pd; property: "scale"; from: 0; to: 1
                          duration: 280; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
        Component.onCompleted: if (fresh) { pop.start(); hello.ping() }
    }

    // A crescent moon, cut from whatever colour sits behind it.
    component Moon: Item {
        id: moon
        property color tint: root.th.dimmer
        property color sky: root.th.header
        width: 12; height: 12
        clip: true
        Rectangle { anchors.fill: parent; radius: 6; color: moon.tint }
        Rectangle { x: 4; y: -2; width: 10; height: 10; radius: 5; color: moon.sky }
    }

    // A small sun: a bead with eight short rays.
    component Sun: Canvas {
        property color tint: root.th.accent2
        width: 14; height: 14
        onTintChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.fillStyle = tint; c.strokeStyle = tint; c.lineWidth = 1.4; c.lineCap = "round"
            c.beginPath(); c.arc(7, 7, 3, 0, 2 * Math.PI); c.fill()
            for (var i = 0; i < 8; i++) {
                var a = i * Math.PI / 4
                c.beginPath(); c.moveTo(7 + Math.cos(a) * 5, 7 + Math.sin(a) * 5)
                c.lineTo(7 + Math.cos(a) * 6.5, 7 + Math.sin(a) * 6.5); c.stroke()
            }
        }
    }

    // A check that draws itself.
    component CheckMark: Canvas {
        id: ck
        property real t: 0
        property color tint: root.th.accent4
        property color rest: "transparent"
        width: 16; height: 16
        onTChanged: requestPaint()
        onRestChanged: requestPaint()
        function draw() { ckAnim.restart() }
        NumberAnimation { id: ckAnim; target: ck; property: "t"; from: 0; to: 1
                          duration: 240; easing.type: Easing.OutCubic }
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.lineWidth = 2; c.lineCap = "round"; c.lineJoin = "round"
            if (t <= 0) {
                if (rest == "transparent") return
                c.strokeStyle = rest
                c.beginPath(); c.moveTo(3.5, 8.5); c.lineTo(6.5, 11.5); c.lineTo(12.5, 4.5); c.stroke()
                return
            }
            c.strokeStyle = tint
            var a = Math.min(1, t / 0.4), b = Math.max(0, (t - 0.4) / 0.6)
            c.beginPath(); c.moveTo(3.5, 8.5); c.lineTo(3.5 + 3 * a, 8.5 + 3 * a)
            if (b > 0) c.lineTo(6.5 + 6 * b, 11.5 - 7 * b)
            c.stroke()
        }
    }

    // A speech bubble, for comments.
    component Bubble: Canvas {
        property color tint: root.th.textMid
        width: 14; height: 14
        onTintChanged: requestPaint()
        onPaint: {
            var c = getContext("2d"); c.reset()
            c.strokeStyle = tint; c.lineWidth = 1.4; c.lineJoin = "round"
            c.beginPath()
            c.moveTo(4, 2); c.lineTo(10, 2); c.quadraticCurveTo(13, 2, 13, 5)
            c.lineTo(13, 7.5); c.quadraticCurveTo(13, 10.5, 10, 10.5)
            c.lineTo(6.5, 10.5); c.lineTo(3.5, 13); c.lineTo(4, 10.5)
            c.quadraticCurveTo(1, 10.5, 1, 7.5); c.lineTo(1, 5); c.quadraticCurveTo(1, 2, 4, 2)
            c.stroke()
        }
    }

    // A rolled die: three pips in the bright colours. roll() spins it once.
    component Dice: Rectangle {
        id: dice
        width: 18; height: 18; radius: 5
        color: "transparent"; border.color: root.th.dim; border.width: 1.5
        function roll() { diceSpin.restart() }
        Repeater {
            model: [[3.5, 3.5], [7.5, 7.5], [11.5, 11.5]]
            delegate: Rectangle {
                required property var modelData
                required property int index
                x: modelData[0] - 1.5 + 1; y: modelData[1] - 1.5 + 1; width: 3; height: 3; radius: 1.5
                color: [root.th.accent, root.th.accent3, root.th.accent2][index]
            }
        }
        RotationAnimation { id: diceSpin; target: dice; from: 0; to: 180; duration: 320
                            easing.type: Easing.OutBack; direction: RotationAnimation.Clockwise }
    }

    // ── code-panel language menu ──────────────────────────────────────────
    Popup {
        id: langMenu
        property var target: null
        padding: 4
        background: Rectangle {
            color: root.th.bg; radius: 8; border.color: root.th.border
            Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                        radius: 9; z: -1; color: "#000000"; opacity: root.light ? 0.06 : 0.3 }
        }
        function openFor(leaf, anchor) {
            target = leaf
            parent = anchor
            x = anchor.width - 110
            y = anchor.height + 2
            open()
        }
        contentItem: Column {
            Repeater {
                model: ["plain", "python", "javascript", "rust", "c"]
                delegate: Rectangle {
                    required property var modelData
                    width: 120; height: 28; radius: 6
                    color: langRowArea.containsMouse ? root.th.hover : "transparent"
                    Label {
                        textFormat: Text.PlainText
                        x: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: parent.modelData
                        color: langMenu.target && (langMenu.target.language || "plain") === parent.modelData
                               ? root.th.accent : root.th.text
                        font.family: "Menlo"
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: langRowArea
                        anchors.fill: parent
                        hoverEnabled: true
                        onClicked: {
                            if (d.ready && langMenu.target)
                                root.setKind(
                                    langMenu.target.object,
                                    parent.modelData === "plain"
                                        ? "" : "lang:" + parent.modelData)
                            langMenu.close()
                        }
                    }
                }
            }
        }
    }

    // ── slash menu (kb.js SLASH_ITEMS) ────────────────────────────────────
    Popup {
        id: slashMenu
        objectName: "slashMenu"
        property var target: null   // the leaf that typed "/"
        property var editor: null
        property string query: ""
        property int active: 0
        readonly property var allItems: [
            { key: "H",  label: "heading",       hint: "#",   tint: "accent",  act: "heading", also: "title h1" },
            { key: "{}", label: "code",          hint: "```", tint: "accent",  act: "codeblock", also: "code block" },
            { key: "∑",  label: "equation",      hint: "$$",  tint: "amber",   act: "eqblock", also: "math" },
            { key: "•",  label: "bullet list",   hint: "-",   tint: "accent3", act: "bullet" },
            { key: "1.", label: "numbered list", hint: "1.",  tint: "accent4", act: "number" },
            { key: "▦",  label: "table",         hint: "",    tint: "accent4", act: "table" },
            { key: "◐",  label: "image",         hint: "",    tint: "accent3", act: "image" },
            { key: "→",  label: "page link",     hint: "",    tint: "accent",  act: "pagelink", also: "link" },
        ]
        readonly property var filtered: allItems.filter(function(it) {
            return (it.label + " " + (it.also || "")).toLowerCase().indexOf(query.toLowerCase()) !== -1
        })
        onFilteredChanged: { active = 0; if (visible && filtered.length === 0) close() }
        padding: 4
        background: Rectangle {
            color: root.th.bg; radius: 8; border.color: root.th.border
            Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                        radius: 9; z: -1; color: "#000000"; opacity: root.light ? 0.06 : 0.3 }
        }
        transformOrigin: Popup.TopLeft
        enter: Transition { ParallelAnimation {
            NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 120 }
            NumberAnimation { property: "scale"; from: 0.96; to: 1; duration: 120; easing.type: Easing.OutCubic } } }

        // Where the "/" was typed: the query runs from here to the caret,
        // and inline commands insert at this offset.
        property int startPos: 0
        function openFor(leaf, ed, at) {
            target = leaf
            editor = ed
            startPos = at === undefined ? 0 : at
            query = ""
            active = 0
            parent = ed
            var cr = ed.cursorRectangle
            // Below the line if it fits in the window, else above it; the
            // tiles line up with the text edge.
            var below = ed.mapToItem(root, 0, cr.y + cr.height).y + 4
            var h = implicitHeight > 0 ? implicitHeight : allItems.length * 32 + 8
            caretTop = cr.y
            caretBottom = cr.y + cr.height
            above = below + h > root.height - 8
            x = cr.x - 9
            open()
        }
        // Above the line, the menu's bottom edge stays on it as filtering
        // shrinks the list (it was placed once, for the full list's height).
        property bool above: false
        property real caretTop: 0
        property real caretBottom: 0
        y: above ? caretTop - height - 4 : caretBottom + 4
        function runActive() { if (filtered.length > 0) run(filtered[active]) }
        function run(it) {
            var del = target
            var ed = editor
            var at = startPos
            close()
            if (!del || !d.ready)
                return
            // Strip the typed "/query" (kb.js runSlash).
            var strip = query.length + 1
            var asks = it.act === "image" || it.act === "pagelink"
            hub.together(function() {
                hub.applyBlockEdit(del.object, at, strip, "")
                del.localRemove(at, strip)
                ed.cursorPosition = at
                if (!asks) shape(del, it.act)
            }, !asks)
            if (it.act === "image") hub.insertImage(del.object)
            else if (asks) finder.ask(hub.based({ object: del.object, pos: at }))
        }
        // An empty block turns into it; from mid-text it is a fresh one below (inline commands
        // like the page link stay at the slash).
        function shape(del, act) {
            if (del.plainText().length > 0) hub.insertBlockAfter(del.object, act)
            else if (act === "heading") hub.makeHeading(del.object)
            else if (act === "table") hub.insertTable(del.object, 0)
            else if (act === "bullet" || act === "number") root.setKind(del.object, act)
            else hub.makeBlockRegion(del.object, act)
        }

        contentItem: Column {
            spacing: 0
            Repeater {
                model: slashMenu.filtered
                // Each kind gets a little colour tile; the active one fills in.
                Rectangle {
                    id: slashRow
                    required property var modelData
                    required property int index
                    readonly property bool isActive: index === slashMenu.active
                    readonly property color tint: root.th[modelData.tint]
                    width: 220; height: 32; radius: 6
                    color: isActive ? root.th.hover : "transparent"
                    Rectangle {
                        x: 5
                        anchors.verticalCenter: parent.verticalCenter
                        width: 22; height: 22; radius: 6
                        color: slashRow.isActive ? slashRow.tint
                                                 : Qt.rgba(slashRow.tint.r, slashRow.tint.g, slashRow.tint.b, 0.14)
                        scale: slashRow.isActive ? 1.08 : 1
                        Behavior on scale { NumberAnimation { duration: 120; easing.type: Easing.OutBack } }
                        Label {
                            textFormat: Text.PlainText
                            anchors.centerIn: parent
                            text: slashRow.modelData.key
                            color: slashRow.isActive ? root.th.onAccent : slashRow.tint
                            font.family: root.proseFont
                            font.pixelSize: 11
                            font.weight: Font.DemiBold
                        }
                    }
                    Label {
                        textFormat: Text.PlainText
                        x: 36
                        anchors.verticalCenter: parent.verticalCenter
                        text: slashRow.modelData.label
                        color: root.th.text
                        font.family: root.proseFont
                        font.pixelSize: 13
                    }
                    Label {
                        textFormat: Text.PlainText
                        anchors.right: parent.right
                        anchors.rightMargin: 10
                        anchors.verticalCenter: parent.verticalCenter
                        text: slashRow.modelData.hint
                        color: root.th.dimmer
                        font.family: "Menlo"
                        font.pixelSize: 11
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        onEntered: slashMenu.active = slashRow.index
                        onClicked: slashMenu.run(parent.modelData)
                    }
                }
            }
        }
    }

    // ── finding a document (Cmd+K), and picking one to link to ────────────
    // Opened lately, newest first: what an empty search offers.
    property var lately: []
    function noteOpened(page) {
        if (page === "" || lately[0] === page) return
        lately = [page].concat(lately.filter(function(p) { return p !== page })).slice(0, 12)
    }
    function isBoard(row) {
        var b = canvasView.boards[row.obj]
        return b !== undefined || row.parents
    }
    // Every document and board, with the boards it sits on.
    function findRows() {
        var rows = [], trail = []
        for (var i = 0; i < pageProbe.count; i++) {
            var m = pageProbe.itemAt(i).modelData
            trail = trail.slice(0, m.depth)
            rows.push({ obj: m.obj, title: m.title || "untitled", path: trail.join(" › "), parents: false })
            if (i > 0 && m.depth > pageProbe.itemAt(i - 1).modelData.depth) rows[i - 1].parents = true
            trail.push(m.title || "untitled")
        }
        return rows
    }
    function leaveCanvasFor(obj, dag) {
        canvasOpen = false
        if (obj !== currentPage) hub.openPage(obj)
        dagOpen = dag
        if (!dag) Qt.callLater(focusEditor)
    }
    // A board shows on the canvas; a document opens, or with `onCanvas` shows as its card.
    function showFound(row, onCanvas) {
        if (!isBoard(row) && !onCanvas) {
            dagOpen = false
            canvasOpen = false
            if (row.obj !== currentPage) hub.openPage(row.obj)
            Qt.callLater(focusEditor)
        } else if (canvasOpen) {
            spaceDagOpen = false
            canvasView.showDoc(row.obj)
        } else {
            dagOpen = false
            canvasOpen = true
            canvasView.arrive(row.obj)
        }
    }
    PeoplePanel {
        id: peoplePanel
        parent: root
        x: Math.round((root.width - width) / 2)
        y: Math.round(Math.max(12, Math.min(90, root.height * 0.1)))
        width: Math.min(560, root.width - 32)
        room: root.height - y - 24
        height: Math.min(implicitHeight, room)
        hub: hub
        th: root.th
        light: root.light
        proseFont: root.proseFont
        space: root.joinedSpace
        tintFor: function(name) { return root.peerTint(name) }
        onCopy: function(text) { root.putOnClipboard(text) }
    }
    ReviewPanel {
        id: reviewPanel
        parent: root
        x: Math.round((root.width - width) / 2)
        y: Math.round(Math.max(12, Math.min(90, root.height * 0.1)))
        width: Math.min(620, root.width - 32)
        room: root.height - y - 24
        height: Math.min(implicitHeight, room)
        hub: hub
        th: root.th
        light: root.light
        proseFont: root.proseFont
        review: root.review
        canEdit: !root.readOnly
        shown: root.shownVersion
        page: root.currentPage
        onDone: function(what) { toast.show(what, root.th.accent) }
    }
    Popup {
        id: finder
        objectName: "finder"
        // Picking a page to link to: where the link goes. Else null.
        property var link: null
        property var rows: []
        property var found: []
        property int active: 0
        property bool chose: false
        readonly property bool mac: Qt.platform.os === "osx" || Qt.platform.os === "macos"
        parent: root
        x: Math.round((root.width - width) / 2)
        y: Math.round(Math.max(12, Math.min(110, root.height * 0.13)))
        width: Math.min(560, root.width - 32)
        padding: 6
        modal: true
        focus: true
        background: Rectangle {
            color: root.th.bg; radius: 12; border.color: root.th.border
            Rectangle { anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                        radius: 13; z: -1; color: "#000000"; opacity: root.light ? 0.06 : 0.3 }
        }
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, root.light ? 0.08 : 0.35) }
        enter: Transition { NumberAnimation { property: "opacity"; from: 0; to: 1; duration: 90 } }
        exit: Transition { NumberAnimation { property: "opacity"; from: 1; to: 0; duration: 70 } }

        function ask(linkTo) {
            if (root.joinedSpace === "" || opened) return
            link = linkTo || null
            chose = false
            var all = root.findRows()
            // Lately opened first, the open one last of those; then the space's own order.
            var rank = {}
            for (var i = 0; i < root.lately.length; i++) rank[root.lately[i]] = i
            if (root.currentPage !== "") rank[root.currentPage] = root.lately.length
            var old = all.filter(function(r) { return rank[r.obj] !== undefined })
            old.sort(function(a, b) { return rank[a.obj] - rank[b.obj] })
            rows = old.concat(all.filter(function(r) { return rank[r.obj] === undefined }))
            findField.text = ""
            search()
            open()
            findField.forceActiveFocus()
        }
        function search() {
            found = Fuzzy.find(findField.text, rows, 60)
            active = 0
            foundList.positionViewAtBeginning()
        }
        function step(by) {
            if (found.length === 0) return
            active = Math.max(0, Math.min(found.length - 1, active + by))
            foundList.positionViewAtIndex(active, ListView.Contain)
        }
        function choose(i, onCanvas) {
            var hit = found[i]
            if (!hit || !d.ready) return
            chose = true
            var to = link
            close()
            if (to) hub.insertPageLink(to, hit.row.obj)
            else root.showFound(hit.row, onCanvas)
        }
        // Left without choosing: back to where the keys went before.
        onClosed: {
            if (chose) return
            if (root.canvasOpen) canvasView.forceActiveFocus()
            else if (before) before.forceActiveFocus()
            else root.focusEditor()
        }
        property Item before: null
        onAboutToShow: before = root.Window.window ? root.Window.window.activeFocusItem : null

        contentItem: Column {
            TextField {
                id: findField
                objectName: "findField"
                width: parent.width
                height: 40
                leftPadding: 10; rightPadding: 10
                placeholderText: finder.link ? "Link to…" : "Find a document or board"
                placeholderTextColor: root.th.dimmer
                color: root.th.text
                selectionColor: root.th.sel
                selectedTextColor: root.th.text
                font.family: root.proseFont
                font.pixelSize: 16
                background: null
                onTextEdited: finder.search()
                Keys.onPressed: function(event) {
                    var cmd = (event.modifiers & Qt.ControlModifier) !== 0
                    var ctl = root.emacsKeys && event.modifiers === Qt.MetaModifier
                    if (event.key === Qt.Key_Down || (ctl && (event.key === Qt.Key_N || event.key === Qt.Key_S))) finder.step(1)
                    else if (event.key === Qt.Key_Up || (ctl && (event.key === Qt.Key_P || event.key === Qt.Key_R))) finder.step(-1)
                    else if (ctl && event.key === Qt.Key_G) finder.close()
                    else if (event.key === Qt.Key_PageDown) finder.step(8)
                    else if (event.key === Qt.Key_PageUp) finder.step(-8)
                    else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) finder.choose(finder.active, cmd)
                    else if (event.key === Qt.Key_Escape || (cmd && event.key === Qt.Key_K)) finder.close()
                    else return
                    event.accepted = true
                }
            }
            Rectangle { width: parent.width; height: 1; color: root.th.border }
            Item { width: 1; height: 5 }
            ListView {
                id: foundList
                objectName: "foundList"
                width: parent.width
                height: Math.min(contentHeight, 9 * 44, root.height - finder.y - 110)
                clip: true
                boundsBehavior: Flickable.StopAtBounds
                model: finder.found
                delegate: Rectangle {
                    id: foundRow
                    required property var modelData
                    required property int index
                    readonly property bool board: root.isBoard(modelData.row)
                    width: ListView.view ? ListView.view.width : 0
                    height: 44
                    radius: 8
                    color: index === finder.active ? root.th.hover : "transparent"
                    // A board is a small folder wash, a document a small sheet.
                    Rectangle {
                        x: 12
                        anchors.verticalCenter: parent.verticalCenter
                        width: foundRow.board ? 18 : 14; height: foundRow.board ? 14 : 18
                        radius: 3
                        color: foundRow.board ? root.th.handle : root.th.bg
                        border.width: foundRow.board ? 0 : 1
                        border.color: root.th.faint
                    }
                    Column {
                        x: 42
                        width: parent.width - x - 12
                        anchors.verticalCenter: parent.verticalCenter
                        spacing: 1
                        Label {
                            width: parent.width
                            textFormat: Text.StyledText
                            text: Fuzzy.marked(foundRow.modelData.row.title, foundRow.modelData.at)
                            color: root.th.text
                            elide: Text.ElideRight
                            font.family: root.proseFont; font.pixelSize: 14
                        }
                        Label {
                            width: parent.width
                            visible: text !== ""
                            textFormat: Text.PlainText
                            text: foundRow.modelData.row.path
                            color: root.th.dimmer
                            elide: Text.ElideLeft
                            font.family: root.proseFont; font.pixelSize: 11
                        }
                    }
                    MouseArea {
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        // Not on entering: the list moving under a still pointer is no choice.
                        onPositionChanged: finder.active = foundRow.index
                        onClicked: function(m) { finder.choose(foundRow.index, (m.modifiers & Qt.ControlModifier) !== 0) }
                    }
                }
            }
            Label {
                visible: finder.found.length === 0
                leftPadding: 10; topPadding: 8; bottomPadding: 12
                text: "Nothing by that name"
                color: root.th.dimmer
                font.family: root.proseFont; font.pixelSize: 13
            }
            Label {
                textFormat: Text.PlainText
                visible: !finder.link && finder.found.length > 0
                width: parent.width
                leftPadding: 10; topPadding: 7; bottomPadding: 3
                text: (finder.mac ? "⌘" : "Ctrl ") + "↩ shows it on its board"
                color: root.th.dimmer
                font.family: root.proseFont; font.pixelSize: 11
            }
        }
    }

    // Backend events: each handler takes the event's payload map.
    Connections {
        id: pushes
        target: d.backend
        ignoreUnknownSignals: true
        function onError(ev) { if (ev && ev.message) root.reportError(ev.message) }
        // Per-block content updates with the structure unchanged.
        function onBlockUpdated(ev) {
            if (!ev || !ev.object)
                return
            var t0 = Date.now()
            // `rev` lets a delegate notice a push whose TEXT did not change
            // (a forced one after a rejected edit); assign before bumping
            // authorityRev so re-evaluating bindings see the new record.
            var rev = root.authorityRev + 1
            // Older than a split or join shown here: the one to come covers it.
            var shown = Maps.m.blockAuthority[ev.object]
            Maps.m.passedOver[ev.object] = undefined
            if (shown && shown.ours && !ev.forced && !root.editCaughtUp(ev.object, ev)) {
                Maps.m.passedOver[ev.object] = ev
                return
            }
            Maps.m.blockAuthority[ev.object] = {
                text: ev.text || "",
                // Plain JS copies: the signal's lists arrive as sequence wrappers
                // that re-convert an element (text and all) on every index.
                spans: root.plainList(ev.spans),
                embeds: root.plainList(ev.embeds),
                forced: !!ev.forced,
                seq: ev.seq || 0,
                rev: rev,
                hubRev: ev.rev || 0,
            }
            root.authorityRev = rev
            var leaf = Maps.m.leafRegistry[ev.object]
            if (leaf && leaf.node && leaf.node.obj === ev.object)
                leaf.auth = Maps.m.blockAuthority[ev.object]
            root.timing("update stall", Date.now() - t0, (ev.text || "").length + " chars")
        }
        function onFocusBlock(ev) {
            if (!ev || !ev.object)
                return
            if (root.undoing > 0 && root.undoneAt !== root.editSeq) return
            root.landAt(ev.object, ev.caret || 0)
        }
        function onFocusTitle(ev) {
            titleField.forceActiveFocus()
            if (root.undoing > 0) titleField.cursorPosition = titleField.length
            else titleField.selectAll()
        }
    }

    // Where the hub wants the caret: { obj, caret }, after a gesture that is its own to make (a
    // paste, a drop, a new page). It lands at once if the block is there, else when it is (its
    // onNodeChanged).
    property var awaited: null
    function landAt(object, caret) {
        awaited = { obj: object, caret: caret }
        awaitedTimeout.restart()
        Qt.callLater(landCaret)  // after the layout it came with
    }
    function landCaret() {
        if (awaited && unbuilt && !Maps.m.leafRegistry[awaited.obj]) build(0)
        if (!awaited || !Maps.m.leafRegistry[awaited.obj]) return
        var to = awaited
        awaited = null
        awaitedTimeout.stop()
        keepScroll = to.obj === droppedObj
        focusBlockAt(to.obj, to.caret)
        keepScroll = false
        droppedObj = ""
    }
    // A block that never comes (a peer deleted it meanwhile).
    Timer {
        id: awaitedTimeout
        interval: 5000
        onTriggered: {
            root.awaited = null
            root.droppedObj = ""
        }
    }

    ColumnLayout {
        anchors.fill: parent
        spacing: 0

        // ── header ─────────────────────────────────────────────────────
        Rectangle {
            Layout.fillWidth: true
            implicitHeight: 44
            color: root.th.header
            Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1; color: root.th.border }

            RowLayout {
                anchors.fill: parent
                anchors.leftMargin: 16
                anchors.rightMargin: 10
                spacing: 8

                // The logo's full stop is the status light: sun when online,
                // grey when not, three soft blinks while connecting.
                NoolLockup {
                    id: headerLogo
                    visible: root.joinedSpace !== ""
                    size: 20
                    readonly property string st: root.hubStatus
                    dotScale: 1.5
                    dotColor: st === "online" ? root.th.accent3 : root.th.dimmer
                    Behavior on dotColor { ColorAnimation { duration: 240 } }
                    Item {
                        x: headerLogo.word.x + headerLogo.dot.x + headerLogo.dot.width / 2 - 4
                        y: headerLogo.word.y + headerLogo.dot.y + headerLogo.dot.height / 2 - 4
                        width: 8; height: 8
                        Ripple { id: dotPing; tint: root.th.accent3; from: 6; to: 22 }
                    }
                    onStChanged: {
                        if (st === "online") { blink.stop(); dot.opacity = 1; dotPing.ping() }
                        else if (st !== "offline") blink.restart()
                        else { blink.stop(); dot.opacity = 1 }
                    }
                    SequentialAnimation {
                        id: blink; loops: 3
                        NumberAnimation { target: headerLogo.dot; property: "opacity"; to: 0.3; duration: 500 }
                        NumberAnimation { target: headerLogo.dot; property: "opacity"; to: 1; duration: 500 }
                    }
                    HoverHandler { id: logoHover }
                    ToolTip.visible: logoHover.hovered
                    ToolTip.delay: 600
                    ToolTip.text: headerLogo.st === "online" ? "online"
                                : headerLogo.st === "offline" ? "offline — edits are saved here and sync later"
                                : "connecting…"
                }
                // The space chip doubles as "switch space".
                Rectangle {
                    id: spaceChipHeader
                    visible: root.joinedSpace !== ""
                    Layout.leftMargin: 4
                    implicitWidth: spaceChipLabel.implicitWidth + 32
                    implicitHeight: 24
                    // The space's dot; a waving line in its place while the space catches up.
                    Rectangle { x: 10; width: 6; height: 6; radius: 3
                                anchors.verticalCenter: parent.verticalCenter
                                color: root.peerTint(root.joinedSpace)
                                opacity: root.catchingUp ? 0 : 1
                                Behavior on opacity { NumberAnimation { duration: 300 } } }
                    Wave { x: 5; anchors.verticalCenter: parent.verticalCenter
                           running: root.catchingUp
                           opacity: root.catchingUp ? 1 : 0
                           visible: opacity > 0
                           Behavior on opacity { NumberAnimation { duration: 300 } } }
                    radius: 12
                    color: spaceChipArea.containsMouse ? root.th.hover : root.th.card
                    Behavior on color { ColorAnimation { duration: 120 } }
                    Label {
                        textFormat: Text.PlainText
                        id: spaceChipLabel
                        x: 22
                        anchors.verticalCenter: parent.verticalCenter
                        text: root.joinedSpace
                        color: root.th.textMid
                        font.family: root.proseFont
                        font.pixelSize: 12
                    }
                    MouseArea {
                        id: spaceChipArea
                        anchors.fill: parent
                        hoverEnabled: true
                        cursorShape: Qt.PointingHandCursor
                        onClicked: { root.lastSpace = ""; hub.leaveSpace() }
                    }
                    ToolTip.visible: spaceChipArea.containsMouse
                    ToolTip.delay: 600
                    ToolTip.text: root.catchingUp ? "catching up with others in this space…" : "switch space"
                    // A space joined by hand gets a little burst.
                    Sparkle { id: joinSpark; x: 8; y: parent.height / 2 }
                    NumberAnimation { id: chipPop; target: spaceChipHeader; property: "scale"
                                      from: 0.9; to: 1; duration: 220; easing.type: Easing.OutBack }
                    Connections {
                        target: root
                        function onJoinedSpaceChanged() {
                            if (root.joinedSpace !== "" && root.justJoined) {
                                root.justJoined = false
                                chipPop.start()
                                joinSpark.burst()
                            }
                        }
                    }
                }
                Label {
                    objectName: "readOnlyNote"
                    visible: root.readOnly && root.joinedSpace !== ""
                    Layout.leftMargin: 4
                    text: "read only"
                    color: readOnlyHover.hovered ? root.th.text : root.th.dim
                    font.family: root.proseFont
                    font.pixelSize: 12
                    HoverHandler { id: readOnlyHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: peoplePanel.ask() }
                    ToolTip.visible: readOnlyHover.hovered
                    ToolTip.delay: 600
                    ToolTip.text: "only this space's editors can change it; click to ask"
                }
                // Someone waits for an answer from this user, an admin.
                Label {
                    objectName: "askingNote"
                    visible: root.asking > 0 && root.joinedSpace !== ""
                    Layout.leftMargin: 4
                    text: root.asking === 1 ? "someone asks to edit" : root.asking + " people ask to edit"
                    color: askingHover.hovered ? root.th.text : root.th.dim
                    font.family: root.proseFont
                    font.pixelSize: 12
                    HoverHandler { id: askingHover; cursorShape: Qt.PointingHandCursor }
                    TapHandler { onTapped: peoplePanel.ask() }
                }
                Item { Layout.fillWidth: true }
                Row {
                    visible: root.uploading
                    spacing: 6
                    Beads { running: root.uploading; anchors.verticalCenter: parent.verticalCenter }
                    Label { text: "uploading image…"; color: root.th.dim; font.pixelSize: 12
                            font.family: root.proseFont; anchors.verticalCenter: parent.verticalCenter }
                }
                // Who else is here: overlapping avatar dots; a newcomer pops in.
                Row {
                    id: peerStack
                    spacing: -5
                    Layout.rightMargin: 4
                    visible: root.presence.length > 0
                    Repeater {
                        model: root.presence
                        delegate: PeerDot {
                            required property var modelData
                            size: 22
                            name: modelData.name || "peer"
                            fresh: root.greetPeer(name)
                            HoverHandler { id: peerHover; cursorShape: Qt.PointingHandCursor }
                            TapHandler { onTapped: root.followPeer(parent.modelData) }
                            ToolTip.visible: peerHover.hovered
                            ToolTip.delay: 300
                            ToolTip.text: name
                        }
                    }
                }
                // Offline is a nap, not an alarm.
                Rectangle {
                    visible: opacity > 0
                    opacity: root.hubStatus === "offline" ? 1 : 0
                    Behavior on opacity { NumberAnimation { duration: 200 } }
                    implicitWidth: napRow.implicitWidth + 16
                    implicitHeight: 24
                    radius: 12
                    color: root.th.card
                    Row {
                        id: napRow
                        anchors.centerIn: parent
                        spacing: 6
                        Moon { sky: root.th.card; anchors.verticalCenter: parent.verticalCenter }
                        Label { text: "offline"; color: root.th.dim; font.pixelSize: 12
                                font.family: root.proseFont }
                    }
                    HoverHandler { id: napHover }
                    ToolTip.visible: napHover.hovered
                    ToolTip.delay: 600
                    ToolTip.text: "edits are saved here and sync when you're back"
                }
                KbTool {
                    objectName: "findButton"
                    text: "Find"
                    visible: root.joinedSpace !== ""
                    onClicked: finder.ask(null)
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: "a document or board, by a few letters of its name (" + (finder.mac ? "⌘K" : "Ctrl+K") + ")"
                }
                KbTool {
                    text: "pages"
                    visible: root.joinedSpace !== "" && !root.canvasOpen
                    active: root.sidebarOpen
                    onClicked: root.sidebarOpen = !root.sidebarOpen
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: root.sidebarOpen ? "hide the page list" : "the page list"
                }
                KbTool {
                    text: "zoom out"
                    visible: root.joinedSpace !== "" && !root.canvasOpen
                    onClicked: root.zoomOutToCanvas()
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: "out to the card, then its board (Esc)"
                }
                // The canvas's history: grey with a clock; open, a soft fill (never the accent).
                KbTool {
                    id: historyTool
                    text: "History"
                    visible: root.joinedSpace !== "" && root.canvasOpen
                    active: canvasView.historyOpen
                    leftPadding: 11; rightPadding: 11
                    readonly property color ink: active || hovered ? canvasView.fg : canvasView.muted
                    contentItem: Row {
                        spacing: 6
                        Shape {
                            width: 13; height: 13
                            anchors.verticalCenter: parent.verticalCenter
                            preferredRendererType: Shape.CurveRenderer
                            ShapePath {
                                strokeColor: historyTool.ink; fillColor: "transparent"; strokeWidth: 1.4
                                capStyle: ShapePath.RoundCap; joinStyle: ShapePath.RoundJoin
                                PathSvg { path: "M11.7 6.5A5.2 5.2 0 1 1 1.3 6.5A5.2 5.2 0 1 1 11.7 6.5ZM6.5 3.6v3.1l2 1.3" }
                            }
                        }
                        Label {
                            textFormat: Text.PlainText
                            anchors.verticalCenter: parent.verticalCenter
                            text: historyTool.text
                            color: historyTool.ink
                            font.family: root.proseFont; font.pixelSize: 13; font.weight: Font.Medium
                        }
                    }
                    background: Rectangle {
                        radius: 9
                        color: historyTool.active || historyTool.hovered ? canvasView.soft : "transparent"
                    }
                    onClicked: canvasView.historyOpen = !canvasView.historyOpen
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: "every change to boards and their layout, across the space"
                }
                KbTool {
                    objectName: "spaceDagTool"
                    text: "DAG"
                    visible: root.joinedSpace !== "" && root.canvasOpen
                    active: root.spaceDagOpen
                    onClicked: root.spaceDagOpen = !root.spaceDagOpen
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: root.spaceDagOpen ? "back to the boards" : "every edit in the space, drawn as a graph"
                }
                KbTool {
                    text: "DAG"
                    visible: root.joinedSpace !== "" && root.currentPage !== "" && !root.canvasOpen
                    active: root.dagOpen
                    onClicked: root.dagOpen = !root.dagOpen
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: root.dagOpen ? "back to the page" : "every edit on this page, drawn as a graph"
                }
                // Lights on / lights off.
                KbTool {
                    id: themeButton
                    implicitWidth: 28
                    leftPadding: 0; rightPadding: 0
                    onClicked: { root.light = !root.light; themeTurn.restart() }
                    contentItem: Item {
                        Sun { anchors.centerIn: parent; visible: !root.light; rotation: themeButton.turn }
                        Moon { anchors.centerIn: parent; visible: root.light; tint: root.th.dim
                               sky: themeButton.hovered ? root.th.hover : root.th.header
                               rotation: themeButton.turn }
                    }
                    property real turn: 0
                    NumberAnimation { id: themeTurn; target: themeButton; property: "turn"
                                      from: -90; to: 0; duration: 200; easing.type: Easing.OutCubic }
                    ToolTip.visible: hovered
                    ToolTip.delay: 600
                    ToolTip.text: root.light ? "lights off" : "lights on"
                }
                KbTool {
                    id: moreButton
                    objectName: "moreButton"
                    text: "⋯"
                    font.pixelSize: 16
                    implicitWidth: 28
                    leftPadding: 0; rightPadding: 0
                    onClicked: moreMenu.open()
                    NoolMenu {
                        id: moreMenu
                        y: moreButton.height + 4
                        x: moreButton.width - width
                        NoolMenuItem {
                            objectName: "peopleItem"
                            text: "people"
                            enabled: root.joinedSpace !== ""
                            onTriggered: peoplePanel.ask()
                        }
                        NoolMenuItem {
                            objectName: "networkToggle"
                            text: d.backend && d.backend.offline ? "go online" : "go offline"
                            enabled: d.ready && (root.hubStatus === "online" || root.hubStatus === "offline")
                            onTriggered: hub.setOffline(!(d.backend && d.backend.offline))
                        }
                        NoolMenuItem {
                            text: "switch space"
                            enabled: root.joinedSpace !== ""
                            onTriggered: { root.lastSpace = ""; hub.leaveSpace() }
                        }
                    }
                }
            }
        }

        // ── landing: pick a space and a name ─────────────────────────────
        Item {
            id: landingPage
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.joinedSpace === ""

            readonly property var recentSpaces:
                (d.backend && d.backend.recentSpaces) || []
            // Online or offline the hub takes edits. While delivery is still
            // connecting, the slow-start line promises "you can start writing":
            // past that point joining opens too (the hub is offline-first).
            readonly property bool ready: root.hubStatus === "online"
                                          || root.hubStatus === "offline"
                                          || (wakeTimer.slow && d.ready
                                              && root.hubStatus === "initialising")
            // An invite (People page) is a name and the channel its editor list is in.
            readonly property var invite: /^nool:([A-Za-z0-9._-]{1,64})#([0-9a-f]{64})$/.exec(spaceField.text.trim())
            readonly property string spaceText: invite ? invite[1] : spaceField.text.trim()
            readonly property bool spaceValid: /^[A-Za-z0-9._-]{1,64}$/.test(spaceText)
            function join(space, channel) {
                if (!d.ready) return
                root.justJoined = true
                hub.joinSpace(space, channel)
            }
            // The rings swing into place and the full stop lands each time
            // the landing appears.
            onVisibleChanged: if (visible) landingIntro.restart()

            ColumnLayout {
                id: landing
                anchors.centerIn: parent
                width: Math.min(360, parent.width - 48)
                spacing: 0

                NoolWord {
                    id: landingWord
                    objectName: "landingWord"
                    Layout.alignment: Qt.AlignHCenter
                    rings: true
                    unit: 1.4
                    Component.onCompleted: landingIntro.restart()
                    SequentialAnimation {
                        id: landingIntro
                        ScriptAction { script: { landingWord.ringsItem.spin = -40; landingWord.dotItem.scale = 0 } }
                        NumberAnimation { target: landingWord.ringsItem; property: "spin"; to: 0
                                          duration: 650; easing.type: Easing.OutBack; easing.overshoot: 2.2 }
                        NumberAnimation { target: landingWord.dotItem; property: "scale"; to: 1
                                          duration: 260; easing.type: Easing.OutBack; easing.overshoot: 3 }
                    }
                }
                Label {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 14
                    text: "notes you write together."
                    color: root.th.dim
                    font.family: root.proseFont
                    font.pixelSize: 15
                }

                Label {
                    Layout.topMargin: 32
                    text: "space"
                    color: root.th.dim
                    font.family: root.proseFont
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
                NoolField {
                    id: spaceField
                    objectName: "spaceField"
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    placeholderText: "garden, book-club, anything"
                    enabled: landingPage.ready
                    onAccepted: if (joinButton.enabled) joinButton.clicked()
                }
                Label {
                    textFormat: Text.PlainText
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    text: landingPage.spaceText !== "" && !landingPage.spaceValid
                          ? "letters, numbers, dots and dashes only"
                          : landingPage.invite ? "an invite to " + landingPage.spaceText + ", whose admins choose who can edit."
                          : "anyone who joins the same name shares these notes."
                    color: landingPage.spaceText !== "" && !landingPage.spaceValid
                           ? root.th.amber : root.th.dim
                    wrapMode: Text.Wrap
                    font.family: root.proseFont
                    font.pixelSize: 12
                }

                Label {
                    Layout.topMargin: 20
                    text: "you'll appear as"
                    color: root.th.dim
                    font.family: root.proseFont
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
                Item {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    implicitHeight: handleField.implicitHeight
                    NoolField {
                        id: handleField
                        width: parent.width
                        text: root.handle
                        leftPadding: 38
                        rightPadding: 40
                        PeerDot { name: root.handle || "?"; size: 20; border.width: 0
                                  x: 10; anchors.verticalCenter: parent.verticalCenter }
                        onTextEdited: root.handle = text.trim()
                        onAccepted: if (joinButton.enabled) joinButton.clicked()
                        transform: Translate { id: handleShift }
                        // Roll a new name: the die spins, the old name slips up
                        // and the new one rises into place.
                        Item {
                            anchors.right: parent.right
                            anchors.verticalCenter: parent.verticalCenter
                            width: 36; height: 28
                            Dice { id: die; anchors.centerIn: parent }
                            MouseArea {
                                id: dieArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: { die.roll(); handleRoll.restart() }
                            }
                            ToolTip.visible: dieArea.containsMouse
                            ToolTip.delay: 600
                            ToolTip.text: "roll a new name"
                        }
                        SequentialAnimation {
                            id: handleRoll
                            ParallelAnimation {
                                NumberAnimation { target: handleField; property: "opacity"; to: 0.2; duration: 90 }
                                NumberAnimation { target: handleShift; property: "y"; to: -6; duration: 90 }
                            }
                            ScriptAction { script: root.handle = root.rollHandle() }
                            PropertyAction { target: handleShift; property: "y"; value: 6 }
                            ParallelAnimation {
                                NumberAnimation { target: handleField; property: "opacity"; to: 1; duration: 140 }
                                NumberAnimation { target: handleShift; property: "y"; to: 0; duration: 140
                                                  easing.type: Easing.OutBack }
                            }
                        }
                    }
                }
                Label {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    text: "a random name. roll for another."
                    color: root.th.dim
                    wrapMode: Text.Wrap
                    font.family: root.proseFont
                    font.pixelSize: 12
                }

                Button {
                    id: joinButton
                    objectName: "joinButton"
                    Layout.fillWidth: true
                    Layout.topMargin: 24
                    implicitHeight: 36
                    text: landingPage.recentSpaces.indexOf(landingPage.spaceText) >= 0 ? "open" : "join"
                    enabled: landingPage.ready && landingPage.spaceValid
                    onClicked: landingPage.join(landingPage.spaceText, landingPage.invite ? landingPage.invite[2] : "")
                    font.family: root.proseFont
                    font.pixelSize: 14
                    font.weight: Font.DemiBold
                    opacity: enabled ? 1 : 0.4
                    Behavior on opacity { NumberAnimation { duration: 120 } }
                    background: Rectangle {
                        radius: 8
                        color: joinButton.down ? Qt.darker(root.th.accent, 1.15)
                             : joinButton.hovered ? Qt.lighter(root.th.accent, 1.08) : root.th.accent
                        Behavior on color { ColorAnimation { duration: 120 } }
                    }
                    contentItem: Item {
                        Label {
                            textFormat: Text.PlainText
                            id: joinLabel
                            anchors.centerIn: parent
                            text: joinButton.text
                            color: root.th.onAccent
                            font: joinButton.font
                        }
                        // On hover, an arrow slides in: off you go.
                        Label {
                            text: "→"
                            color: root.th.onAccent
                            font.pixelSize: 14
                            anchors.verticalCenter: parent.verticalCenter
                            opacity: joinButton.hovered && joinButton.enabled ? 1 : 0
                            x: joinLabel.x + joinLabel.width + (opacity > 0.5 ? 8 : 4)
                            Behavior on x { NumberAnimation { duration: 120; easing.type: Easing.OutCubic } }
                            Behavior on opacity { NumberAnimation { duration: 120 } }
                        }
                    }
                }

                // recent spaces: one click opens
                Label {
                    Layout.topMargin: 24
                    visible: landingPage.recentSpaces.length > 0
                    text: "recent"
                    color: root.th.dim
                    font.family: root.proseFont
                    font.pixelSize: 12
                    font.weight: Font.Medium
                }
                Flow {
                    Layout.fillWidth: true
                    Layout.topMargin: 6
                    visible: landingPage.recentSpaces.length > 0
                    spacing: 6
                    Repeater {
                        model: landingPage.recentSpaces
                        Rectangle {
                            id: spaceChip
                            required property string modelData
                            width: chipLabel.implicitWidth + 36
                            height: 26
                            radius: 13
                            Rectangle { x: 12; width: 6; height: 6; radius: 3
                                        anchors.verticalCenter: parent.verticalCenter
                                        color: root.peerTint(spaceChip.modelData) }
                            color: chipArea.containsMouse ? root.th.accentSoft : root.th.card
                            Behavior on color { ColorAnimation { duration: 120 } }
                            Label {
                                textFormat: Text.PlainText
                                id: chipLabel
                                x: 24
                                anchors.verticalCenter: parent.verticalCenter
                                text: spaceChip.modelData
                                color: chipArea.containsMouse ? root.th.accent : root.th.textMid
                                font.family: root.proseFont
                                font.pixelSize: 12
                            }
                            MouseArea {
                                id: chipArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                enabled: landingPage.ready
                                onClicked: landingPage.join(spaceChip.modelData)
                            }
                        }
                    }
                }

                // Only while waking up: beads and a word, nothing once ready.
                Row {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: 28
                    spacing: 8
                    visible: !landingPage.ready
                    Beads {
                        id: wakeBeads
                        running: !landingPage.ready
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Label {
                        textFormat: Text.PlainText
                        text: wakeTimer.slow ? "still connecting — you can start writing" : "waking up…"
                        color: root.th.dim
                        font.family: root.proseFont
                        font.pixelSize: 12
                        anchors.verticalCenter: parent.verticalCenter
                    }
                    Timer {
                        id: wakeTimer
                        property bool slow: false
                        interval: 11000
                        running: !landingPage.ready
                        onRunningChanged: if (running) slow = false
                        onTriggered: slow = true
                    }
                }
                Label {
                    Layout.alignment: Qt.AlignHCenter
                    Layout.topMargin: landingPage.ready ? 32 : 8
                    text: "works offline. syncs peer to peer."
                    color: root.th.dimmer
                    font.family: root.proseFont
                    font.pixelSize: 12
                }
            }
        }

        // ── workspace: sidebar + document + comments ──────────────────────
        Item {
            id: workspaceArea
            Layout.fillWidth: true
            Layout.fillHeight: true
            visible: root.joinedSpace !== ""
            // Cmd+K, from the canvas or the page.
            Keys.onPressed: function(event) {
                var find = event.key === Qt.Key_F && event.modifiers === Qt.ControlModifier
                var ctl = root.emacsKeys && event.modifiers === Qt.MetaModifier
                if ((find || (ctl && (event.key === Qt.Key_S || event.key === Qt.Key_R))) && !root.dagOpen) {
                    event.accepted = true
                    if (root.canvasOpen) { finder.ask(null); return }
                    seeker.ask(event.key === Qt.Key_R ? -1 : 1)
                    return
                }
                if (event.key !== Qt.Key_K || !(event.modifiers & Qt.ControlModifier)) return
                event.accepted = true
                finder.ask(null)
            }

            // Search in the page (Cmd+F, C-s): each key looks on from where it began.
            Rectangle {
                id: seeker
                objectName: "seeker"
                property var from: null      // {i, pos}: where the caret was
                property var at: null        // the match shown
                property var texts: []
                property string before: ""   // the last search
                property bool missing: false
                visible: false
                z: 5
                anchors.right: parent.right; anchors.top: parent.top
                anchors.rightMargin: 20; anchors.topMargin: 10
                width: 270; height: 34; radius: 9
                color: root.th.bg; border.color: root.th.border
                function read() {
                    texts = root.flatLeaves.map(function(n) {
                        var l = Maps.m.leafRegistry[n.obj], au = Maps.m.blockAuthority[n.obj]
                        return l && l.seeded ? l.plainText() : au ? au.text : n.text || ""
                    })
                }
                function ask(dir) {
                    if (visible) { seekField.forceActiveFocus(); seekField.selectAll(); return }
                    from = { i: 0, pos: 0 }
                    for (var i = 0; i < root.flatLeaves.length; i++) {
                        var l = Maps.m.leafRegistry[root.flatLeaves[i].obj]
                        if (l && l.activeFocus) from = { i: i, pos: l.caretPos() }
                    }
                    read()
                    at = null; missing = false
                    visible = true
                    seekField.dir = dir
                    seekField.text = ""
                    seekField.forceActiveFocus()
                }
                function look(begin, dir) {
                    if (at) unshow()
                    var hit = Emacs.find(texts, seekField.text, begin, dir)
                    missing = seekField.text !== "" && !hit
                    if (!hit) return
                    at = hit
                    var obj = root.flatLeaves[hit.i] ? root.flatLeaves[hit.i].obj : ""
                    if (root.unbuilt && !Maps.m.leafRegistry[obj]) root.build(0)
                    var l = Maps.m.leafRegistry[obj]
                    if (l) l.showMatch(hit.pos, seekField.text.length)
                }
                function unshow() {
                    var n = at ? root.flatLeaves[at.i] : null, l = n ? Maps.m.leafRegistry[n.obj] : null
                    if (l) l.showMatch(-1, 0)
                }
                function next(dir) {
                    if (seekField.text === "") { seekField.dir = dir; seekField.text = before; return }
                    seekField.dir = dir
                    read()
                    look(at ? { i: at.i, pos: at.pos + dir } : from, dir)
                }
                // Leaves the caret at the match, or where it was.
                function done(keep) {
                    var to = keep && at ? { i: at.i, pos: at.pos + (seekField.dir > 0 ? seekField.text.length : 0) } : from
                    if (seekField.text !== "") before = seekField.text
                    unshow()
                    visible = false
                    at = null
                    var n = root.flatLeaves[to.i]
                    if (n) root.focusBlockAt(n.obj, to.pos); else root.focusEditor()
                }
                Connections {
                    target: root
                    function onCurrentPageChanged() { seeker.visible = false; seeker.at = null }
                    function onCanvasOpenChanged() { if (root.canvasOpen && seeker.visible) { seeker.unshow(); seeker.visible = false; seeker.at = null } }
                }
                TextField {
                    id: seekField
                    objectName: "seekField"
                    property int dir: 1
                    anchors.fill: parent
                    leftPadding: 12; rightPadding: 12; topPadding: 0; bottomPadding: 0
                    verticalAlignment: TextInput.AlignVCenter
                    background: null
                    font.family: root.proseFont; font.pixelSize: 14
                    color: seeker.missing ? root.th.red : root.th.text
                    selectionColor: root.th.sel; selectedTextColor: root.th.text
                    placeholderText: "search this page"
                    placeholderTextColor: root.th.dimmer
                    onTextChanged: if (seeker.visible) seeker.look(seeker.at || seeker.from, dir)
                    Keys.onPressed: function(event) {
                        var ctl = root.emacsKeys && event.modifiers === Qt.MetaModifier, shift = event.modifiers & Qt.ShiftModifier
                        var again = event.key === Qt.Key_G && (event.modifiers & Qt.ControlModifier)
                        if (event.key === Qt.Key_Escape || (ctl && event.key === Qt.Key_G)) seeker.done(false)
                        else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) seeker.done(true)
                        else if (event.key === Qt.Key_Down || (ctl && event.key === Qt.Key_S) || (again && !shift)) seeker.next(1)
                        else if (event.key === Qt.Key_Up || (ctl && event.key === Qt.Key_R) || again) seeker.next(-1)
                        else return
                        event.accepted = true
                    }
                }
            }

        CanvasView {
            id: canvasView
            objectName: "canvasView"
            anchors.fill: parent
            z: 2
            visible: root.canvasOpen
            active: root.canvasOpen && d.ready
            ready: d.ready
            light: root.light
            proseFont: root.proseFont
            hub: hub
            readOnly: root.readOnly
            space: root.joinedSpace
            currentPage: root.currentPage
            pageRows: d.pagesView
            presence: root.presence
            tintFor: function(name) { return root.peerTint(name) }
            imageFor: function(artifact) { return Maps.m.imageCache[artifact] || "" }
            imageRev: root.imageCacheRev
            onEnterDoc: function(obj) { if (obj !== root.currentPage) hub.openPage(obj) }
            onEditorReached: {
                root.canvasOpen = false
                Qt.callLater(root.focusEditor)
            }
            onNotify: function(message) { toast.show(message, canvasView.accent) }
        }

        SpaceDagView {
            id: spaceDagView
            objectName: "spaceDagView"
            anchors.fill: parent
            z: 3
            visible: root.spaceDagOpen
            th: root.th
            light: root.light
            space: root.joinedSpace
            readPage: function(obj, outline, ok, failed) {
                hub.direct("page_dag", { page: obj, outline: outline }, function(r) { ok(r && r.dag ? r.dag : null) }, failed)
            }
            onRefreshRequested: root.refreshSpaceDag()
            onCloseRequested: root.spaceDagOpen = false
            onOpenPage: function(obj) { root.leaveCanvasFor(obj, false) }
            onOpenPageDag: function(obj) { root.leaveCanvasFor(obj, true) }
        }

        LeaveFrame {
            id: leaveFrame
            objectName: "leaveFrame"
            anchors.fill: parent
            z: 1
            visible: p > 0.001 && !root.canvasOpen
            pull: root.leaving
            outside: canvasView.outside
            shade: canvasView.shadowLift
        }

        RowLayout {
            id: workspace
            anchors.fill: parent
            // Hidden under the canvas (its focus goes with it); shown again for the lens.
            visible: !root.canvasOpen || canvasView.lensBusy
            spacing: 0
            // Esc and Cmd+minus that nothing in the editor took: out to the canvas.
            Keys.onPressed: function(event) {
                var cmd = (event.modifiers & (Qt.ControlModifier | Qt.MetaModifier)) !== 0
                if (event.key === Qt.Key_Escape
                        || (cmd && (event.key === Qt.Key_Minus || event.key === Qt.Key_Underscore))) {
                    event.accepted = true
                    root.zoomOutToCanvas()
                }
            }
            // Narrow windows (half a laptop screen): the side columns give way
            // so the text keeps a readable measure; at full size nothing moves.
            readonly property bool narrow: width < 1000

            // ── page tree sidebar (a toggle: the canvas is the way around now) ──
            Rectangle {
                visible: root.sidebarOpen
                Layout.preferredWidth: workspace.narrow ? 170 : 220
                Layout.fillHeight: true
                color: root.th.panel

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    RowLayout {
                        Layout.fillWidth: true
                        Layout.preferredHeight: 40
                        Layout.leftMargin: 20
                        Layout.rightMargin: 8
                        Label {
                            text: "pages"
                            color: root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                        Item { Layout.fillWidth: true }
                        KbTool {
                            objectName: "newPageButton"
                            text: "+"
                            font.pixelSize: 17
                            font.weight: Font.Normal
                            implicitWidth: 24; implicitHeight: 24
                            leftPadding: 0; rightPadding: 0
                            onClicked: hub.newPage()
                            ToolTip.visible: hovered
                            ToolTip.delay: 600
                            ToolTip.text: "new page"
                        }
                    }
                    Label {
                        Layout.fillWidth: true
                        Layout.leftMargin: 20
                        Layout.rightMargin: 16
                        visible: pageList.count === 0
                        text: "no pages yet"
                        wrapMode: Text.Wrap
                        color: root.th.dim
                        font.family: root.proseFont
                        font.pixelSize: 12
                    }

                    ListView {
                        id: pageList
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        model: d.pagesView
                        clip: true
                        property Item selectedRow: null
                        // The thread follows you: an accent pill slides to the open page.
                        Rectangle {
                            id: threadPill
                            parent: pageList.contentItem
                            readonly property Item row: pageList.selectedRow
                            visible: row !== null && row.isCurrent === true
                            x: 10
                            y: row ? row.y + (row.height - height) / 2 : 0
                            width: 3; height: 14; radius: 1.5; z: 2
                            color: root.th.accent
                            Behavior on y { NumberAnimation { duration: 160; easing.type: Easing.OutCubic } }
                        }

                        delegate: Rectangle {
                            id: pageRow
                            // Roles are the page row's fields; `modelData`
                            // carries them all (a `parent` role would shadow
                            // Item.parent).
                            required property var modelData
                            readonly property string pageObj: modelData.obj
                            readonly property string pageTitle: modelData.title || "untitled"
                            readonly property int pageDepth: modelData.depth
                            readonly property bool pageOrphan: modelData.orphan
                            readonly property bool pageConflicted: modelData.conflicted

                            readonly property bool isCurrent: pageObj === root.currentPage
                            onIsCurrentChanged: if (isCurrent) pageList.selectedRow = pageRow
                            width: ListView.view ? ListView.view.width : 0
                            height: 30
                            color: "transparent"
                            // The selection: a soft rounded rect, inset from the edges.
                            Rectangle {
                                anchors.fill: parent
                                anchors.leftMargin: 8; anchors.rightMargin: 8
                                anchors.topMargin: 1; anchors.bottomMargin: 1
                                radius: 8
                                color: pageRow.isCurrent ? root.th.hover
                                     : pageRowArea.containsMouse ? Qt.rgba(0, 0, 0, root.light ? 0.025 : 0) : "transparent"
                            }

                            RowLayout {
                                anchors.fill: parent
                                anchors.leftMargin: 20 + pageRow.pageDepth * 16
                                anchors.rightMargin: 12
                                spacing: 6
                                Label {
                                    visible: pageRow.pageOrphan
                                    text: "⚑"
                                    color: root.th.amber
                                    font.pixelSize: 11
                                    ToolTip.visible: orphanHover.hovered
                                    ToolTip.delay: 600
                                    ToolTip.text: "its parent page was deleted"
                                    HoverHandler { id: orphanHover }
                                }
                                Label {
                                    textFormat: Text.PlainText
                                    Layout.fillWidth: true
                                    text: pageRow.modelData.title || "untitled"
                                    elide: Text.ElideRight
                                    color: pageRow.isCurrent ? root.th.text
                                         : pageRow.modelData.title ? root.th.textMid : root.th.dimmer
                                    font.family: root.proseFont
                                    font.pixelSize: 13
                                    font.weight: pageRow.isCurrent ? Font.Medium : Font.Normal
                                }
                                KbTool {
                                    text: "⋯"
                                    visible: pageRowArea.containsMouse || hovered || rowMenu.visible
                                    implicitWidth: 22; implicitHeight: 22
                                    leftPadding: 0; rightPadding: 0
                                    font.pixelSize: 14
                                    onClicked: rowMenu.open()
                                    NoolMenu {
                                        id: rowMenu
                                        y: parent.height + 2
                                        NoolMenuItem {
                                            text: "add sub-page"
                                            onTriggered: { hub.openPage(pageRow.pageObj); hub.newSubpage() }
                                        }
                                        NoolMenuItem {
                                            text: "delete"
                                            tint: root.th.red
                                            onTriggered: deleteConfirm.ask(pageRow.pageObj, pageRow.modelData.title || "untitled")
                                        }
                                    }
                                }
                            }
                            // A page born while you watch ties a little knot.
                            Item {
                                x: 11; width: 1; height: parent.height
                                Ripple { id: knot; tint: root.th.accent2; from: 6; to: 18 }
                            }
                            // Registered just after creation, not during it: writing these
                            // tables from onCompleted, while the list rebuilds its rows on a
                            // page change, crashed Qt 6.9's JS engine (a freed object in
                            // QV4::Object::insertMember) when many pages changed at once.
                            function register() {
                                if (!pageObj) return
                                Maps.m.pageRowRegistry.set(pageObj, pageRow)
                                if (!Maps.m.knownPages[pageObj]) {
                                    Maps.m.knownPages[pageObj] = true
                                    if (Date.now() - root.joinedAt > 3000) knot.ping()
                                }
                            }
                            Component.onCompleted: Qt.callLater(register)
                            Component.onDestruction: {
                                if (Maps.m.pageRowRegistry.get(pageObj) === pageRow)
                                    Maps.m.pageRowRegistry.delete(pageObj)
                            }

                            MouseArea {
                                id: pageRowArea
                                anchors.fill: parent
                                z: -1
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                preventStealing: true
                                property point pressPos
                                property bool wasDrag: false
                                function track(mouse) {
                                    var p = pageRowArea.mapToItem(root, mouse.x, mouse.y)
                                    dragGhost.x = p.x
                                    dragGhost.y = p.y
                                    return p
                                }
                                onPressed: function(mouse) {
                                    pressPos = Qt.point(mouse.x, mouse.y)
                                    wasDrag = false
                                }
                                onPositionChanged: function(mouse) {
                                    if (!pressed)
                                        return
                                    if (!wasDrag
                                            && Math.abs(mouse.x - pressPos.x)
                                               + Math.abs(mouse.y - pressPos.y) > 8) {
                                        wasDrag = true
                                        root.pageDragObj = pageRow.pageObj
                                    }
                                    if (wasDrag) {
                                        var p = track(mouse)
                                        root.updatePageDragHover(p.x, p.y)
                                    }
                                }
                                onReleased: function(mouse) {
                                    if (root.pageDragObj !== "") {
                                        var p = pageRowArea.mapToItem(root, mouse.x, mouse.y)
                                        root.finishPageDrag(p.x, p.y)
                                    }
                                }
                                onCanceled: {
                                    root.pageDragObj = ""
                                    root.hoverDrop = null
                                }
                                onClicked: {
                                    if (!wasDrag && d.ready)
                                        hub.openPage(pageRow.pageObj)
                                }
                            }

                            // Three drop zones (kb.js renderTree): top third
                            // = before, bottom third = after, middle = INTO.
                            readonly property bool dropHovered:
                                root.hoverDrop && root.hoverDrop.kind === "page"
                                && root.hoverDrop.obj === pageObj
                            Rectangle {
                                visible: pageRow.dropHovered && root.hoverDrop.zone === "above"
                                anchors.top: parent.top
                                width: parent.width; height: 2; color: root.th.green
                            }
                            Rectangle {
                                visible: pageRow.dropHovered && root.hoverDrop.zone === "below"
                                anchors.bottom: parent.bottom
                                width: parent.width; height: 2; color: root.th.green
                            }
                            Rectangle {
                                visible: pageRow.dropHovered && root.hoverDrop.zone === "into"
                                anchors.fill: parent
                                color: "transparent"
                                border.color: root.th.amber
                                border.width: 1
                                radius: 4
                            }
                        }
                    }

                }
            }

            Rectangle { visible: root.sidebarOpen; width: 1; Layout.fillHeight: true; color: root.th.border }

            // ── document: title + recursive layout tree ──────────────────
            DagView {
                id: dagView
                objectName: "dagView"
                visible: root.dagOpen
                Layout.fillWidth: true
                Layout.fillHeight: true
                th: root.th
                light: root.light
                onRefreshRequested: root.refreshDag()
            }

            ScrollView {
                id: docScroll
                objectName: "docScroll"
                visible: !root.dagOpen
                Layout.fillWidth: true
                Layout.fillHeight: true
                clip: true
                ScrollBar.horizontal.policy: ScrollBar.AlwaysOff
                // Zooming out of the page (Ctrl/Cmd+scroll or a pinch) leaves for the canvas.
                // On the Flickable, so they run before it scrolls.
                // One per key: a handler takes exactly the modifiers it names.
                component ZoomOutWheel: WheelHandler {
                    parent: docScroll.contentItem
                    target: null
                    acceptedDevices: PointerDevice.Mouse | PointerDevice.TouchPad
                    onWheel: function(w) {
                        var dy = w.pixelDelta.y !== 0 ? w.pixelDelta.y / 80 : w.angleDelta.y / 120
                        leaveRest.restart()
                        root.leaveBy(root.leaving - dy / 1.5)
                    }
                }
                ZoomOutWheel { acceptedModifiers: Qt.ControlModifier }
                ZoomOutWheel { acceptedModifiers: Qt.MetaModifier }
                PinchHandler {
                    parent: docScroll.contentItem
                    target: null
                    onActiveScaleChanged: if (active) root.leaveBy((1 - activeScale) / 0.2)
                    onActiveChanged: if (!active) root.leaving = 0
                }

                ScrollBar.vertical.policy: ScrollBar.AsNeeded
                ColumnLayout {
                    id: docColumn
                    // The text edge stays put: it is centred as if the comments
                    // rail were absent, and the width gives way instead.
                    readonly property real free: docScroll.width + (commentsRail.visible ? commentsRail.width + 1 : 0)
                    x: Math.max(workspace.narrow ? 24 : 48, (free - 720) / 2)
                    width: Math.max(200, Math.min(720, docScroll.width - x - (workspace.narrow ? 20 : 32)))
                    spacing: 4

                    Item { id: pageTop; z: 6; implicitHeight: pathRow.visible ? 24 : 40 }

                    // Sub-pages show where they live; then, quietly, the way back out.
                    Row {
                        id: pathRow
                        visible: root.currentPage !== "" && (root.parentTrail.length > 0 || root.joinedSpace !== "")
                        Layout.fillWidth: true
                        Layout.bottomMargin: 4
                        spacing: 4
                        Repeater {
                            model: root.parentTrail
                            Label {
                                textFormat: Text.PlainText
                                required property var modelData
                                required property int index
                                // The chevrons run between the boards; the last one needs none.
                                text: (modelData.title || "untitled") + (index < root.parentTrail.length - 1 ? "  ›" : "")
                                color: crumbArea.containsMouse ? root.th.accent : root.th.dim
                                font.family: root.proseFont
                                font.pixelSize: 12
                                MouseArea { id: crumbArea; anchors.fill: parent; hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: hub.openPage(parent.modelData.obj) }
                            }
                        }
                        Label {
                            id: escLabel
                            leftPadding: root.parentTrail.length > 0 ? 10 : 0
                            visible: root.joinedSpace !== ""
                            text: "Esc back to the card"
                            color: escArea.containsMouse ? root.th.text : root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: escArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.zoomOutToCanvas() }
                        }
                        // Where the document stands; behind it, what changed and the way to commit it.
                        Label {
                            id: standing
                            objectName: "standing"
                            readonly property var last: root.review.committed || null
                            visible: root.joinedSpace !== ""
                            leftPadding: 14
                            textFormat: Text.PlainText
                            text: root.shownVersion !== "" && last && last.version !== root.shownVersion ? "an earlier commit"
                                : root.shownVersion !== "" ? "committed " + reviewPanel.when(last ? last.at_ms : 0)
                                : root.review.ready ? "ready to commit"
                                : !last ? "draft"
                                : root.review.draft ? "changed since the last commit" : "committed " + reviewPanel.when(last.at_ms)
                            color: standingArea.containsMouse ? root.th.text : root.review.ready && root.shownVersion === "" ? root.th.accent : root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: standingArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: { titleField.commit(); reviewPanel.ask() } }
                        }
                        // The other face of it: the draft, or for a reader the committed version.
                        Label {
                            objectName: "otherFace"
                            visible: root.shownVersion !== "" ? root.review.draft || !root.readOnly || !standing.last || standing.last.version !== root.shownVersion
                                                              : root.readOnly && standing.last !== null
                            leftPadding: 14
                            textFormat: Text.PlainText
                            text: root.shownVersion === "" ? "see the committed version" : root.readOnly && root.review.draft ? "see the newer draft" : "back to the draft"
                            color: otherArea.containsMouse ? root.th.text : root.th.accent
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: otherArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: hub.showVersion(root.shownVersion === "" ? standing.last.version : "") }
                        }
                    }

                    // The title is line zero of the document. It wraps: a
                    // one-line field scrolls a long title under its first letters.
                    TextArea {
                        id: titleField
                        readOnly: root.pageReadOnly
                        wrapMode: TextEdit.Wrap
                        topPadding: 0; bottomPadding: 0
                        Layout.fillWidth: true
                        visible: root.currentPage !== ""
                        font.family: root.proseFont
                        font.pixelSize: 30
                        font.bold: true
                        font.letterSpacing: -0.4
                        color: root.th.text
                        placeholderText: "untitled"
                        placeholderTextColor: root.th.faint
                        selectionColor: root.th.sel
                        selectedTextColor: root.th.text
                        leftPadding: 0; rightPadding: 0
                        Layout.bottomMargin: 18
                        background: null
                        property string backendTitle: d.backend ? d.backend.pageTitle : ""
                        // Only typing commits: a focused-but-untouched title
                        // must not write itself back over a peer's rename.
                        property bool edited: false
                        // The page being retitled: it may not be the open one
                        // any more by the time the typing settles.
                        property string editedPage: ""
                        // Writes that come from the hub, not the keyboard.
                        property bool applying: false
                        function show(t) { applying = true; text = t; applying = false }
                        onBackendTitleChanged: if (!activeFocus || !edited || editedPage !== root.currentPage) show(backendTitle)
                        Component.onCompleted: show(backendTitle)
                        onActiveFocusChanged: if (!activeFocus) {
                            commit()
                            show(backendTitle)
                        } else {
                            root.queueAnnounce(root.currentPage, cursorPosition)
                        }
                        // In the title, the "block" a peer sees is the page itself.
                        onCursorPositionChanged: if (activeFocus)
                            root.queueAnnounce(root.currentPage, cursorPosition)
                        Repeater {
                            model: root.presence.filter(function(p) {
                                return p.block === root.currentPage && p.page === root.currentPage
                            })
                            delegate: RemoteCaret {
                                editor: titleField
                                ox: 0; oy: 0  // inside the title itself
                                rev: titleField.length
                            }
                        }
                        function commit() {
                            titleDebounce.stop()
                            var t = root.clipUtf8(text.replace(/\n/g, " "), 1024)  // the contract's cap
                            if (edited && d.ready && editedPage !== ""
                                    && (t !== backendTitle || editedPage !== root.currentPage))
                                hub.renamePage(editedPage, t)
                            edited = false
                        }
                        Timer {
                            id: titleDebounce
                            interval: 350
                            onTriggered: titleField.commit()
                        }
                        onTextChanged: if (!applying) {
                            if (!edited) editedPage = root.currentPage
                            edited = true
                            // Return never reaches the text, so a line break is a paste:
                            // its first line is the title and the rest is the page.
                            var nl = text.indexOf("\n")
                            if (nl !== -1) {
                                var rest = text.slice(nl + 1).replace(/^\s*\n/, "")
                                show(text.slice(0, nl))
                                commit()
                                var first = root.flatLeaves.length > 0 ? root.flatLeaves[0] : null
                                if (first && rest.trim() !== "")
                                    hub.pasteMarkdown(first.obj, 0, rest)
                                return
                            }
                            titleDebounce.restart()
                        }
                        // Enter goes to the page's first block: an empty one
                        // takes the caret, otherwise a new block opens above it.
                        Keys.onPressed: function(event) {
                            var cmd = event.matches(StandardKey.Undo) ? "undo" : event.matches(StandardKey.Redo) ? "redo"
                                    : root.emacsKeys ? Emacs.command(event.key, event.modifiers, false) : ""
                            if (cmd === "undo" || cmd === "redo") {
                                event.accepted = true
                                root.undo(cmd === "redo")
                            } else if (cmd === "down") {
                                root.emacsX = titleField.mapToItem(root, titleField.cursorRectangle.x, 0).x
                                event.accepted = root.landOnLeaf(0, false)
                            }
                        }
                        Keys.onEnterPressed: function(event) { Keys.returnPressed(event) }  // the keypad's
                        Keys.onReturnPressed: function(event) {
                            event.accepted = true
                            commit()
                            var first = root.flatLeaves.length > 0 ? root.flatLeaves[0] : null
                            var leaf = first ? Maps.m.leafRegistry[first.obj] : null
                            if (leaf && leaf.plainText() === "")
                                root.focusBlockAt(first.obj, 0)
                            else
                                root.openBlock("")
                        }
                        Keys.onDownPressed: function(event) {
                            event.accepted = root.flatLeaves.length > 0
                            if (event.accepted)
                                root.focusBlockAt(root.flatLeaves[0].obj, 0)
                        }
                    }


                    // MVR conflict bar: concurrent titles; click one to agree.
                    Flow {
                        Layout.fillWidth: true
                        visible: root.currentPage !== "" && root.titleConflicts.length > 1
                        spacing: 6
                        Label {
                            text: "two names at once — pick one:"
                            color: root.th.amber; font.family: root.proseFont; font.pixelSize: 12
                            height: 24; verticalAlignment: Text.AlignVCenter
                        }
                        Repeater {
                            model: root.titleConflicts
                            Rectangle {
                                required property string modelData
                                width: altLabel.implicitWidth + 20; height: 24; radius: 12
                                color: root.th.amberBg
                                Label {
                                    textFormat: Text.PlainText
                                    id: altLabel
                                    anchors.centerIn: parent
                                    text: parent.modelData
                                    color: root.th.amberText; font.pixelSize: 12
                                    font.family: root.proseFont
                                }
                                MouseArea {
                                    anchors.fill: parent
                                    onClicked: hub.renamePage(root.currentPage, parent.modelData)
                                }
                            }
                        }
                    }

                    // No page open: a thread, a line, a button. No editor.
                    ColumnLayout {
                        visible: root.currentPage === ""
                        Layout.fillWidth: true
                        Layout.preferredWidth: docColumn.width
                        Layout.topMargin: 120
                        spacing: 14
                        Squiggle { Layout.alignment: Qt.AlignHCenter; scale: 1.5; Layout.bottomMargin: 6 }
                        Label {
                            textFormat: Text.PlainText
                            Layout.alignment: Qt.AlignHCenter
                            text: pageList.count > 0 ? "zoom out to pick a page, or start a new one"
                                                     : "no pages in this space yet"
                            color: root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 15
                        }
                        KbTool {
                            Layout.alignment: Qt.AlignHCenter
                            text: "zoom out to the boards (Esc)"
                            onClicked: root.zoomOutToCanvas()
                        }
                        Button {
                            id: emptyNewPage
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 4
                            implicitHeight: 32
                            text: "new page"
                            onClicked: hub.newPage()
                            font.family: root.proseFont
                            font.pixelSize: 13
                            font.weight: Font.DemiBold
                            leftPadding: 16; rightPadding: 16
                            background: Rectangle {
                                radius: 8
                                color: emptyNewPage.down ? Qt.darker(root.th.accent, 1.15)
                                     : emptyNewPage.hovered ? Qt.lighter(root.th.accent, 1.08) : root.th.accent
                            }
                            contentItem: Label {
                                textFormat: Text.PlainText
                                text: emptyNewPage.text; color: root.th.onAccent; font: emptyNewPage.font
                                horizontalAlignment: Text.AlignHCenter; verticalAlignment: Text.AlignVCenter
                            }
                        }
                    }

                    // ── the layout tree, top level (vertical) ─────────────
                    ColumnLayout {
                        id: blocksHost
                        visible: root.currentPage !== ""
                        Layout.fillWidth: true
                        spacing: 2
                        // Keyed by origin (root.syncKeyed): an Enter inserts one
                        // slot instead of rebuilding them all.
                        ListModel { id: topSlots }
                        Repeater {
                            model: topSlots
                            delegate: Loader {
                                required property string key
                                readonly property var nodeData: (root.layoutRev, root.nodeByOrigin[key])
                                Layout.fillWidth: true
                                sourceComponent: nodeData && nodeData.t === "cont" ? containerComp : leafSlotComp
                                onLoaded: if (nodeData) item.node = nodeData
                                onNodeDataChanged: if (item && nodeData) item.node = nodeData
                            }
                        }
                    }

                    // A blank page: a little thread under the first line, gone
                    // the moment there's anything written.
                    Squiggle {
                        visible: root.currentPage !== "" && root.blankPage
                        Layout.topMargin: 20
                    }

                    // Below the last block: a click continues the page (the last
                    // block if it's empty, else a new one). Drop-below-last-block
                    // is hit-tested in finishBlockDrag.
                    Item {
                        Layout.fillWidth: true
                        implicitHeight: Math.max(160, docScroll.availableHeight - blocksHost.height - 200)
                        visible: root.currentPage !== ""
                        MouseArea {
                            objectName: "pageTail"
                            anchors.fill: parent
                            cursorShape: Qt.IBeamCursor
                            onClicked: {
                                if (root.unbuilt) root.build(0)
                                var leaves = root.flatLeaves
                                var last = leaves.length > 0 ? leaves[leaves.length - 1] : null
                                var leaf = last ? Maps.m.leafRegistry[last.obj] : null
                                if (leaf && leaf.plainText() === "" && !leaf.isTableBlock && !leaf.isImageBlock)
                                    root.focusBlockAt(last.obj, 0)
                                else
                                    hub.addBlockAtEnd()
                            }
                        }
                    }
                }
            }

            // ── comments rail (kb.js right rail; only when there are some) ──
            Rectangle { width: 1; Layout.fillHeight: true; color: root.th.border
                        visible: root.comments.length > 0 }
            Rectangle {
                id: commentsRail
                Layout.preferredWidth: workspace.narrow ? 200 : 260
                Layout.fillHeight: true
                visible: root.comments.length > 0
                color: root.th.panel

                ColumnLayout {
                    anchors.fill: parent
                    spacing: 0

                    RowLayout {
                        Layout.preferredHeight: 40
                        Layout.leftMargin: 22
                        spacing: 6
                        Label {
                            text: "comments"
                            color: root.th.dim
                            font.family: root.proseFont; font.pixelSize: 12
                            font.weight: Font.Medium
                        }
                        Label {
                            textFormat: Text.PlainText
                            text: root.comments.length
                            color: root.th.dimmer
                            font.family: root.proseFont; font.pixelSize: 12
                        }
                    }

                    ListView {
                        Layout.fillWidth: true
                        Layout.fillHeight: true
                        model: root.comments
                        clip: true
                        spacing: 8
                        leftMargin: 10
                        rightMargin: 10

                        delegate: Rectangle {
                            id: commentCard
                            required property var modelData
                            width: ListView.view ? ListView.view.width - 20 : 0
                            implicitHeight: cardCol.implicitHeight + 24
                            radius: 8
                            color: root.th.bg
                            border.color: root.th.border
                            clip: true
                            // Resolving is the win: the check draws itself, a
                            // little burst, the card folds away — then it's sent.
                            SequentialAnimation {
                                id: resolveAnim
                                ScriptAction { script: { resolveCheck.draw(); resolveSpark.burst() } }
                                PauseAnimation { duration: 380 }
                                ParallelAnimation {
                                    NumberAnimation { target: commentCard; property: "opacity"; to: 0; duration: 180 }
                                    NumberAnimation { target: commentCard; property: "implicitHeight"; to: 0
                                                      duration: 200; easing.type: Easing.OutCubic }
                                }
                                ScriptAction { script: commentCard.send() }
                            }
                            // Once, and also when the rail rebuilds mid-animation.
                            property bool resolving: false
                            function send() {
                                if (resolving && d.ready) hub.resolveComment(modelData.tag)
                                resolving = false
                            }
                            Component.onDestruction: send()

                            ColumnLayout {
                                id: cardCol
                                x: 12; y: 12
                                width: parent.width - 24
                                spacing: 6

                                RowLayout {
                                    Layout.fillWidth: true
                                    spacing: 8
                                    // The quoted text, as a highlighter stroke.
                                    Label {
                                        textFormat: Text.PlainText
                                        id: quoteLabel
                                        Layout.fillWidth: true
                                        text: commentCard.modelData.fragments.length > 0
                                              ? commentCard.modelData.fragments[0].quote : ""
                                        elide: Text.ElideRight
                                        color: root.th.amberText
                                        font.family: root.proseFont
                                        font.pixelSize: 12
                                        font.weight: Font.Medium
                                        leftPadding: 6; rightPadding: 6; topPadding: 1; bottomPadding: 1
                                        background: Rectangle {
                                            color: root.th.amberBg; radius: 3
                                            width: Math.min(parent.width, quoteLabel.implicitWidth)
                                            Rectangle { anchors.bottom: parent.bottom; width: parent.width
                                                        height: 2; radius: 1; color: root.th.accent2 }
                                        }
                                        MouseArea {
                                            anchors.fill: parent
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: {
                                                var f = commentCard.modelData.fragments[0]
                                                if (f) root.focusBlockAt(f.obj, f.start)
                                            }
                                        }
                                    }
                                    Rectangle {
                                        objectName: "resolveButton"
                                        implicitWidth: 24; implicitHeight: 24; radius: 12
                                        color: resolveArea.containsMouse ? root.th.greenBg : "transparent"
                                        Behavior on color { ColorAnimation { duration: 120 } }
                                        CheckMark {
                                            id: resolveCheck
                                            anchors.centerIn: parent
                                            rest: resolveArea.containsMouse ? root.th.green : root.th.faint
                                        }
                                        Sparkle { id: resolveSpark; x: 12; y: 12 }
                                        MouseArea {
                                            id: resolveArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: if (!commentCard.resolving) { commentCard.resolving = true; resolveAnim.start() }
                                        }
                                        ToolTip.visible: resolveArea.containsMouse
                                        ToolTip.delay: 600
                                        ToolTip.text: "resolve"
                                    }
                                }
                                Repeater {
                                    model: commentCard.modelData.messages
                                    ColumnLayout {
                                        id: msg
                                        required property var modelData
                                        required property int index
                                        // The name heads each run of one person's messages;
                                        // unsigned messages (older threads) show bare.
                                        readonly property string author: modelData.author || ""
                                        readonly property bool heads: author !== "" && (index === 0
                                            || (commentCard.modelData.messages[index - 1].author || "") !== author)
                                        Layout.fillWidth: true
                                        Layout.topMargin: heads && index > 0 ? 4 : 0
                                        spacing: 1
                                        Label {
                                            textFormat: Text.PlainText
                                            objectName: "commentAuthor"
                                            visible: msg.heads
                                            text: msg.author
                                            elide: Text.ElideRight
                                            Layout.fillWidth: true
                                            color: root.th.dim
                                            font.family: root.proseFont
                                            font.pixelSize: 11
                                            font.weight: Font.Medium
                                        }
                                        Label {
                                            textFormat: Text.PlainText
                                            Layout.fillWidth: true
                                            text: msg.modelData.text
                                            wrapMode: Text.Wrap
                                            color: root.th.text
                                            font.family: root.proseFont
                                            font.pixelSize: 13
                                            lineHeight: 1.25
                                        }
                                    }
                                }
                                TextField {
                                    id: replyField
                                    Layout.fillWidth: true
                                    Layout.topMargin: 2
                                    placeholderText: commentCard.modelData.messages.length
                                                     ? "reply…" : "comment…"
                                    placeholderTextColor: root.th.dimmer
                                    font.family: root.proseFont
                                    font.pixelSize: 13
                                    color: root.th.text
                                    leftPadding: 8; rightPadding: 8; topPadding: 5; bottomPadding: 5
                                    background: Rectangle {
                                        radius: 6
                                        color: replyField.activeFocus ? root.th.bg : root.th.card
                                        border.color: replyField.activeFocus ? root.th.accent : "transparent"
                                    }
                                    onAccepted: {
                                        if (d.ready && text.trim() !== "") {
                                            hub.replyComment(commentCard.modelData.tag, text)
                                            text = ""
                                        }
                                    }
                                    onTextChanged: Maps.m.replyDrafts[commentCard.modelData.tag] = text
                                    objectName: "replyField"
                                    onActiveFocusChanged: {
                                        if (activeFocus) root.replyFocusTag = commentCard.modelData.tag
                                        else Qt.callLater(root.dropReplyFocusIfGone)
                                    }
                                    Keys.onEscapePressed: { root.replyFocusTag = ""; focus = false }
                                    Component.onCompleted: {
                                        var tag = commentCard.modelData.tag
                                        text = Maps.m.replyDrafts[tag] || ""
                                        var take = false
                                        if (root.claimsNewComment(commentCard.modelData)) {
                                            root.commentArmedAt = 0
                                            text = root.commentBuffer
                                            root.commentBuffer = ""
                                            take = true
                                        } else if (root.replyFocusTag === tag) {
                                            take = true
                                        }
                                        cursorPosition = text.length
                                        // Later: the rail may only now be turning visible.
                                        if (take) Qt.callLater(function() { replyField.forceActiveFocus() })
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        }
    }

    // ── drag ghost (shared; handles drag it, DropAreas hear it) ──────────
    // The drag chip: purely visual — targeting is manual hit-testing.
    Item {
        id: dragGhost
        width: 1
        height: 1
        visible: root.dragOrigin !== "" || root.pageDragObj !== ""
        z: 1000
        Rectangle {
            x: 14
            y: 18
            width: ghostLabel.implicitWidth + 20
            height: 26
            radius: 13
            color: root.th.accent
            visible: dragGhost.visible
            Label {
                textFormat: Text.PlainText
                id: ghostLabel
                anchors.centerIn: parent
                text: root.pageDragObj !== "" ? "moving page" : "moving block"
                color: root.th.onAccent; font.family: root.proseFont; font.pixelSize: 12
                font.weight: Font.Medium
            }
        }
    }

    // ── recursive layout components ───────────────────────────────────────

    // A leaf SLOT: adopts the pooled leaf for its origin. The slot is the
    // disposable part of the tree; the editor it hosts is not.
    Component {
        id: leafSlotComp
        Item {
            id: slot
            property var node
            property Item leaf
            implicitHeight: leaf ? leaf.implicitHeight : 0
            onNodeChanged: if (node) leaf = root.adoptLeaf(node, slot)
            onWidthChanged: if (leaf && leaf.parent === slot) leaf.width = width
            Component.onDestruction: {
                if (leaf && leaf.parent === slot)
                    root.stashLeaf(leaf)
            }
        }
    }

    // A container: children arrange perpendicular to the parent axis —
    // depth % 2 == 0 lays out vertically, else horizontally (kb.js
    // renderNodeInto flexDirection).
    Component {
        id: containerComp
        GridLayout {
            id: cont
            property var node
            readonly property bool horizontal: node ? node.depth % 2 !== 0 : false
            columns: horizontal ? (node ? node.children.length : 1) : 1
            rowSpacing: 2
            columnSpacing: 32
            ListModel { id: kidSlots }
            onNodeChanged: root.syncKeyed(kidSlots, node ? node.children : [])
            Repeater {
                model: kidSlots
                delegate: Loader {
                    required property string key
                    readonly property var nodeData: (root.layoutRev, root.nodeByOrigin[key])
                    Layout.fillWidth: true
                    Layout.preferredWidth: cont.horizontal ? 100 : -1
                    Layout.alignment: Qt.AlignTop
                    sourceComponent: nodeData && nodeData.t === "cont" ? containerComp : leafSlotComp
                    onLoaded: if (nodeData) item.node = nodeData
                    onNodeDataChanged: if (item && nodeData) item.node = nodeData
                }
            }
        }
    }

    // A leaf block: gutter (handle + list marker) + editor + styled overlay
    // + embeds, with drag-drop edges.
    Component {
        id: leafComp
        FocusScope {
            id: leafRoot
            property var node
            // Headings start a section: room above, except at the very top.
            readonly property real topGap: isHeading && root.flatLeaves.length > 0
                                           && root.flatLeaves[0].obj !== object ? 18 - 4 * headingLevel : 0
            implicitHeight: leafCol.implicitHeight + 4 + topGap
            readonly property real firstLineH: edFm.height + 6
            HoverHandler { id: leafHover; margin: 24 }

            readonly property string object: node ? node.obj : ""
            readonly property string origin: node ? node.origin : ""
            readonly property string blockKind: node ? (node.kind || "") : ""  // optional: absent = plain
            readonly property bool editorFocused: blockEditor.activeFocus
            function caretPos() { return blockEditor.cursorPosition }

            // Content authority: blockUpdated pushes newer text/spans/embeds
            // than the (structure-frozen) tree carries.
            // Set by hand (onNodeChanged, root.onBlockUpdated via Maps.m.leafRegistry), not bound
            // to a page-wide counter: a push then wakes only its own block, so typing
            // costs the same on a 10-block page as on a 1000-block one.
            property var auth: undefined
            readonly property string authText: auth ? auth.text : (node ? node.text || "" : "")
            readonly property var spansParsed: auth ? auth.spans : (node ? node.spans || [] : [])
            readonly property var embedsParsed: auth ? auth.embeds : (node ? node.embeds || [] : [])
            // Bumps on EVERY push for this block, text change or not.
            readonly property double authHubRev: auth ? auth.hubRev : (node ? node.rev || 0 : 0)
            readonly property int authRev: auth ? (auth.rev || 0) : 0

            // Shadow of the last hub-confirmed text; edits diff against it.
            // Set imperatively so nothing slips past onTextChanged unguarded.
            property string shadow: ""
            property bool applyingRemote: false
            // The editor shows the authority only once it includes every
            // edit we sent (root.editCaughtUp); until then a push is older
            // than the editor and waits for the next one, which the backend
            // guarantees (it reports each applied seq).
            property bool seeded: false
            property int forcedRevSeen: 0
            // Set on the paste shortcut; the next text change is the paste.
            property bool pasteArmed: false
            // Where the paste lands, taken at the shortcut: [start, end) of the
            // selection it replaces and the text length before it.
            property var pasteAt: null
            property int pendingCaret: -1

            // Heading styling is for BARE text blocks only: a code/equation
            // region starting with a "#" comment is not a title, nor is a
            // list item.
            readonly property int headingLevel: {
                if (isCodePanel || blockKind !== "") return 0
                var m = authText.match(/^(#{1,3}) /)
                return m ? m[1].length : 0
            }
            readonly property bool isHeading: headingLevel > 0
            // A list item's kind is "bullet" or "number", then ":<level>" when
            // nested and "@<n>" when its number is given (the hub counts).
            readonly property var listItem: blockKind.match(/^(bullet|number)(?::(\d))?(?:@\d+)?$/)
            readonly property int listLevel: listItem ? Number(listItem[2] || 0) : 0
            function indentItem(by) {
                var level = Math.max(0, Math.min(7, listLevel + by))
                if (level !== listLevel)
                    root.setKind(object, listItem[1] + (level > 0 ? ":" + level : ""))
            }
            // An image block: nothing but one image (or still-fetching)
            // embed. Renders as a picture, not an editor.
            readonly property bool isImageBlock: {
                if (embedsParsed.length !== 1)
                    return false
                var k = embedsParsed[0].kind
                if (k !== "image" && k !== "pending")
                    return false
                return authText.replace(/\uFFFC/g, "").trim() === ""
            }
            readonly property bool hasEqblock: eqTex !== ""
            // A block that is only a table: the table is its face.
            readonly property bool isTableBlock: embedsParsed.length === 1
                                                 && embedsParsed[0].kind === "table"
                                                 && authText.replace(/\uFFFC/g, "").trim() === ""

            // Nothing in it to write in or after.
            readonly property bool isFigure: isImageBlock || isTableBlock

            // What the block holds as shown: the hub's last word with the typing since.
            function content() {
                var c = { text: authText, spans: root.plainList(spansParsed), embeds: root.plainList(embedsParsed) }, t = plainText()
                return Blocks.typed(c, t, KbText.diff(authText, t))
            }
            // Shows `c` ahead of the hub (root.splitBlock, root.joinBlock).
            function setContent(c) {
                var ch = KbText.diff(plainText(), c.text)
                mark = mark < 0 ? -1 : KbText.shift(ch, mark)
                Maps.m.blockAuthority[object] = {
                    text: c.text, spans: c.spans, embeds: c.embeds, ours: true, forced: false,
                    seq: auth ? auth.seq : 0, rev: ++root.authorityRev, hubRev: Maps.m.tookRev[object] || 0,
                }
                auth = Maps.m.blockAuthority[object]
                renderAuth(true)
            }

            // Is [start,end) entirely covered by `kind`? Drives toggling:
            // fully-marked selections unmark, anything else marks.
            function rangeHasMark(start, end, kind) {
                var off = 0
                var covered = 0
                for (var i = 0; i < spansParsed.length; i++) {
                    var sp = spansParsed[i]
                    var s0 = off
                    var s1 = off + sp.text.length
                    off = s1
                    var has = false
                    for (var m = 0; m < sp.marks.length; m++)
                        if (sp.marks[m].kind === kind)
                            has = true
                    if (has)
                        covered += Math.max(0, Math.min(end, s1) - Math.max(start, s0))
                }
                return covered >= end - start
            }
            function toggleMark(kind) {
                var s = blockEditor.selectionStart
                var e = blockEditor.selectionEnd
                if (s === e || !d.ready)
                    return
                if (rangeHasMark(s, e, kind))
                    hub.unmarkBlockRange(object, s, e, kind)
                else
                    hub.markBlockRange(object, s, e, kind, "on")
            }

            // Inline `math` spans with editor-layout geometry: text offsets,
            // boundary points, and line box, in EDITOR coordinates. Feeds
            // the math overlay (rendered image over concealed spans; $
            // ghosts on the one being edited). Recomputes when the layout
            // reflows — including highlighter conceal changes (revision).
            readonly property var inlineMathSpans: {
                var reflowDeps = [leafRoot.textRev, blockEditor.width,
                                  leafRoot.renderRev]
                var out = []
                var off = 0
                for (var i = 0; i < spansParsed.length; i++) {
                    var sp = spansParsed[i]
                    var isMath = false
                    for (var m = 0; m < sp.marks.length; m++)
                        if (sp.marks[m].kind === "math")
                            isMath = true
                    if (isMath && sp.text.length > 0
                        && off + sp.text.length <= blockEditor.length) {
                        var r0 = blockEditor.positionToRectangle(off)
                        var r1 = blockEditor.positionToRectangle(off + sp.text.length)
                        out.push({ start: off, end: off + sp.text.length,
                                   tex: sp.text.trim(),
                                   x0: r0.x, y0: r0.y, x1: r1.x, y1: r1.y,
                                   h: Math.max(r0.height, r1.height),
                                   wraps: Math.abs(r0.y - r1.y) > 1 })
                    }
                    off += sp.text.length
                }
                return out
            }
            readonly property string eqTex: {
                for (var i = 0; i < spansParsed.length; i++)
                    for (var m = 0; m < spansParsed[i].marks.length; m++)
                        if (spansParsed[i].marks[m].kind === "eqblock")
                            return spansParsed[i].text.trim()
                return ""
            }
            // A code / equation region anywhere in the block: render the
            // whole block on a panel, monospace-faithful.
            readonly property bool isCodePanel: {
                for (var i = 0; i < spansParsed.length; i++)
                    for (var m = 0; m < spansParsed[i].marks.length; m++) {
                        var k = spansParsed[i].marks[m].kind
                        if (k === "codeblock" || k === "eqblock") return true
                    }
                return false
            }
            // The editor's face is rich text built from the spans (KbText.js);
            // its plain text is the block text exactly, so positions are
            // document positions.
            readonly property string language: blockKind.indexOf("lang:") === 0
                                               ? blockKind.substring(5) : ""
            function plainText() {
                return KbText.plain(blockEditor.getText(0, blockEditor.length))
            }
            // Whether `pos` sits on the block's last (or first) visual line: Down
            // (Up) there leaves the block. Waiting for the caret to reach the very
            // end first cost a press per block, and some platforms never move it there.
            // Shift/Cmd/Ctrl arrows select or jump within the block; only bare
            // arrows walk to a neighbour.
            function modded(event) {
                return (event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.MetaModifier)) !== 0
            }
            function onEdgeLine(pos, last) {
                var r = blockEditor.positionToRectangle(pos)
                var edge = blockEditor.positionToRectangle(last ? blockEditor.length : 0)
                return Math.abs(r.y - edge.y) < Math.max(2, r.height / 2)
            }
            // Whether a marked span of the authority starts or ends at `pos`.
            function atMarkEdge(pos) {
                var off = 0
                for (var i = 0; i < spansParsed.length; i++) {
                    var len = spansParsed[i].text.length
                    if (spansParsed[i].marks.length > 0 && (off === pos || off + len === pos))
                        return true
                    off += len
                }
                return false
            }
            // A search match, lit behind the text, line by line.
            property var match: null
            function showMatch(pos, n) {
                match = pos < 0 ? null : { pos: pos, n: n }
                if (!match) return
                var f = docScroll.contentItem, r = blockEditor.positionToRectangle(pos)
                var y = blockEditor.mapToItem(f.contentItem, 0, r.y).y
                if (y < f.contentY + 60 || y > f.contentY + f.height - 80)
                    f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), y - f.height / 3))
            }
            readonly property var matchRects: {
                if (!match) return []
                var dep = [textRev, renderRev, blockEditor.width], out = [], end = Math.min(blockEditor.length, match.pos + match.n)
                for (var i = match.pos; i < end; i++) {
                    var r = blockEditor.positionToRectangle(i), e = blockEditor.positionToRectangle(i + 1), last = out[out.length - 1]
                    var w = Math.abs(e.y - r.y) < 2 ? e.x - r.x : 6
                    if (last && Math.abs(last.y - r.y) < 2) last.w = r.x + w - last.x
                    else out.push({ x: r.x, y: r.y, w: w, h: r.height })
                }
                return out
            }

            // ── Emacs keys ──
            property int mark: -1            // -1 none
            property bool marking: false     // moves select from the mark
            property bool stepping: false    // the caret is being moved by a command
            readonly property bool isCode: isCodePanel && !hasEqblock
            // One edit of our own, straight to the hub.
            function edit(e) {
                if (!e || !d.ready) return false
                if (root.pageReadOnly) { root.sayReadOnly(); return false }
                if (e.removed > 0) localRemove(e.pos, e.removed)
                if (e.inserted !== "") localInsert(e.pos, e.inserted)
                forceRender = true
                marking = false
                hub.applyBlockEdit(object, e.pos, e.removed, e.inserted)
                stepping = true
                if (e.select) blockEditor.select(e.pos, e.pos + e.inserted.length)
                else blockEditor.cursorPosition = e.caret === undefined ? e.pos + e.inserted.length : e.caret
                stepping = false
                return true
            }
            function moveTo(p) {
                stepping = true
                if (marking && mark >= 0) blockEditor.select(Math.min(mark, blockEditor.length), p)
                else blockEditor.cursorPosition = p
                stepping = false
            }
            // The caret to the column at `x`, on the first or last line or the one at `y` (both
            // in the view's coordinates).
            function landAt(x, last, y) {
                if (isImageBlock) { focusAt(0); return }
                blockEditor.forceActiveFocus()
                var r = blockEditor.positionToRectangle(last ? blockEditor.length : 0), at = blockEditor.mapFromItem(root, x, y || 0)
                moveTo(blockEditor.positionAt(at.x, y === undefined ? r.y + r.height / 2 : at.y))
                pendingCaret = -1
            }
            // Whether the block after this one is text that can come up into it.
            function textBelow() {
                var n = root.flatLeaves[root.leafIndex(object) + 1], l = n ? Maps.m.leafRegistry[n.obj] : null
                return l && !isCodePanel && !l.isCodePanel && !l.isImageBlock ? n.obj : ""
            }
            // ── for a selection across blocks (PageSelection.qml) ──
            property bool chosen: false      // some or all of it is in one
            function choose(from, to) {
                var was = chosen
                chosen = from >= 0
                if (isFigure || (!chosen && !was)) return
                applyingRemote = true
                if (chosen) blockEditor.select(from, to)
                else blockEditor.deselect()
                applyingRemote = false
            }
            // It is all in this block after all.
            function selectFrom(from, to, on) {
                blockEditor.forceActiveFocus()
                stepping = true
                blockEditor.select(from, to)
                stepping = false
                mark = on ? from : -1
                marking = on
            }
            function selectionAnchor() {
                return blockEditor.cursorPosition === blockEditor.selectionStart ? blockEditor.selectionEnd : blockEditor.selectionStart
            }
            function inText(x, y) {
                var p = blockEditor.mapFromItem(root, x, y)
                return p.x >= 0 && p.y >= 0 && p.x <= blockEditor.width && p.y <= blockEditor.height
            }
            function posAt(x, y) { var p = blockEditor.mapFromItem(root, x, y); return blockEditor.positionAt(p.x, p.y) }
            function spotOf(pos, item) {
                var r = blockEditor.positionToRectangle(isFigure ? 0 : pos)
                return blockEditor.mapToItem(item, r.x, r.y)
            }
            function reveal(pos) { if (isFigure) root.revealRect(leafRoot, Qt.rect(0, 0, 1, height)); else root.revealRect(blockEditor, blockEditor.positionToRectangle(pos)) }
            // Lines as they are wrapped; columns are the view's.
            function columnOf(pos) { return blockEditor.mapToItem(root, blockEditor.positionToRectangle(pos).x, 0).x }
            function lineBeside(pos, column, down) {
                var r = blockEditor.positionToRectangle(pos)
                return blockEditor.positionAt(blockEditor.mapFromItem(root, column, 0).x, down ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
            }
            function lineAt(column, last) {
                var r = blockEditor.positionToRectangle(last ? blockEditor.length : 0)
                return blockEditor.positionAt(blockEditor.mapFromItem(root, column, 0).x, r.y + r.height / 2)
            }
            function lineEdge(pos, end) {
                var r = blockEditor.positionToRectangle(pos)
                return blockEditor.positionAt(end ? blockEditor.width : 0, r.y + r.height / 2)
            }
            // Carries out what `event` asks for; false when it is no Emacs key.
            function emacs(event) {
                if (Emacs.isModifier(event.key)) return false
                var cmd = Emacs.command(event.key, event.modifiers, root.emacsPrefix)
                root.emacsPrefix = false
                var ed = blockEditor, bare = (event.modifiers & ~Qt.KeypadModifier) === 0
                // Plain arrows carry the region along too.
                if (cmd === "" && marking && bare)
                    cmd = event.key === Qt.Key_Left ? "left" : event.key === Qt.Key_Right ? "right"
                        : event.key === Qt.Key_Up ? "up" : event.key === Qt.Key_Down ? "down" : ""
                if (cmd === "" && isCode && (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)) cmd = "tab"
                if (cmd === "" && isCode && bare | (event.modifiers === Qt.ShiftModifier) && ")]}".indexOf(event.text) >= 0
                        && event.text !== "" && ed.selectionStart === ed.selectionEnd) {
                    var close = Emacs.closer(plainText(), ed.cursorPosition, event.text, KbText.langOf(language))
                    root.emacsLast = ""
                    return close !== null && edit(close)
                }
                var prev = root.emacsLast
                if (cmd === "") { root.emacsLast = ""; return false }
                var t = plainText(), p = ed.cursorPosition, a = ed.selectionStart, b = ed.selectionEnd
                var lang = KbText.langOf(language), here = root.leafIndex(object), last = "", q, r
                if (prev === "kill" && root.yanked && (root.yanked.obj !== object || root.yanked.pos !== p)) prev = root.emacsLast = ""
                function killed(from, to, before) {
                    if (from === to) return
                    root.kill(t.substring(from, to), before)
                    edit({ pos: from, removed: to - from, inserted: "" })
                    last = "kill"
                    root.yanked = { obj: object, pos: from, len: 0 }
                }
                // The region goes on into the next block.
                if (marking && mark >= 0 && picked.over(leafRoot, cmd, Math.min(mark, t.length), p)) {
                    picked.carry = true
                    root.emacsLast = ""
                    return true
                }
                switch (cmd) {
                case "right": if (p === t.length && !marking) root.focusNeighbor(object, 1, 0); else moveTo(Emacs.right(t, p)); break
                case "left": if (p === 0 && !marking) root.focusNeighbor(object, -1, 1e9); else moveTo(Emacs.left(t, p)); break
                case "down": case "up":
                    var dn = cmd === "down"
                    r = ed.positionToRectangle(p)
                    if (prev !== "vertical") root.emacsX = ed.mapToItem(root, r.x, 0).x
                    last = "vertical"
                    if (onEdgeLine(p, dn)) {
                        if (marking) moveTo(dn ? t.length : 0)
                        else if (!root.landOnLeaf(here + (dn ? 1 : -1), !dn) && !dn && here === 0) titleField.forceActiveFocus()
                    } else {
                        q = ed.positionAt(ed.mapFromItem(root, root.emacsX, 0).x, dn ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
                        moveTo(q)
                    }
                    break
                case "lineStart": moveTo(Emacs.lineStart(t, p)); break
                case "lineEnd": moveTo(Emacs.lineEnd(t, p)); break
                case "indentStart": moveTo(Emacs.indentStart(t, p)); break
                case "wordRight":
                    q = Emacs.wordRight(t, p)
                    if (q === p && !marking) root.focusNeighbor(object, 1, 0); else moveTo(q)
                    break
                case "wordLeft":
                    q = Emacs.wordLeft(t, p)
                    if (q === p && !marking) root.focusNeighbor(object, -1, 1e9); else moveTo(q)
                    break
                case "bracketRight": moveTo(Emacs.bracket(t, p, 1)); break
                case "bracketLeft": moveTo(Emacs.bracket(t, p, -1)); break
                case "blockDown": case "blockUp":
                    var dir = cmd === "blockDown" ? 1 : -1
                    q = isCode ? Emacs.blankLine(t, p, dir) : dir > 0 ? t.length : 0
                    if (q !== p) moveTo(q)
                    else if (!marking) root.focusNeighbor(object, dir, dir > 0 ? 0 : 1e9)
                    break
                case "docStart": if (marking) moveTo(0); else root.focusBlockAt(root.flatLeaves[0].obj, 0); break
                case "docEnd":
                    if (marking) moveTo(t.length)
                    else root.focusBlockAt(root.flatLeaves[root.flatLeaves.length - 1].obj, 1e9)
                    break
                case "pageDown": case "pageUp":
                    if (prev !== "vertical") root.emacsX = ed.mapToItem(root, ed.positionToRectangle(p).x, 0).x
                    last = "vertical"; marking = false
                    root.pageBy(cmd === "pageDown" ? 1 : -1)
                    break
                case "recenter": root.centre(ed); break
                case "prefix": root.emacsPrefix = true; break
                case "mark": mark = p; marking = true; stepping = true; ed.deselect(); stepping = false; break
                case "cancel": marking = false; stepping = true; ed.cursorPosition = p; ed.deselect(); stepping = false; break
                case "exchange":
                    if (mark < 0) break
                    q = Math.min(mark, t.length); mark = p; marking = true
                    moveTo(q)
                    break
                case "markBlock": mark = t.length; marking = true; moveTo(0); break
                case "copyRegion": if (a !== b) { root.kill(t.substring(a, b)); marking = false; stepping = true; ed.cursorPosition = p; ed.deselect(); stepping = false } break
                case "killRegion": killed(a, b); break
                case "killWord": killed(p, Emacs.wordRight(t, p)); break
                case "killWordBack": killed(Emacs.wordLeft(t, p), p, true); break
                case "killLine":
                    if (p < t.length) { killed(p, Emacs.killLineEnd(t, p)); break }
                    // The end of a block: the next one comes up, as a line would.
                    q = textBelow()
                    if (q !== "") root.joinBlock(q)
                    break
                case "delete":
                    if (a !== b) edit({ pos: a, removed: b - a, inserted: "" })
                    else if (p < t.length) edit({ pos: p, removed: Emacs.right(t, p) - p, inserted: "" })
                    else if ((q = textBelow()) !== "") root.joinBlock(q)
                    break
                case "yank":
                    q = root.fromClipboard()
                    if (q !== "" && q !== root.kills[0]) { root.kills.unshift(q); if (root.kills.length > 60) root.kills.pop() }
                    root.killAt = 0
                    if (q === "" || (q.indexOf("\n") >= 0 && !isCodePanel)) {
                        // Not text, or text that makes blocks: as Cmd+V.
                        pasteArmed = true
                        pasteAt = { start: a, end: b, len: shadow.length }
                        ed.paste()
                    } else if (edit({ pos: a, removed: b - a, inserted: q })) {
                        root.yanked = { obj: object, pos: a, len: q.length }
                        last = "yank"
                    }
                    break
                case "yankPop":
                    if (prev !== "yank" || !root.yanked || root.yanked.obj !== object || root.kills.length === 0) break
                    last = "yank"
                    for (r = 0; r < root.kills.length; r++) {
                        root.killAt = (root.killAt + 1) % root.kills.length
                        if (isCodePanel || root.kills[root.killAt].indexOf("\n") < 0) break
                    }
                    q = root.kills[root.killAt]
                    if ((isCodePanel || q.indexOf("\n") < 0)
                            && edit({ pos: root.yanked.pos, removed: root.yanked.len, inserted: q }))
                        root.yanked = { obj: object, pos: root.yanked.pos, len: q.length }
                    break
                case "undo": root.undo(false); break
                case "redo": root.undo(true); break
                case "search": seeker.ask(1); break
                case "searchBack": seeker.ask(-1); break
                case "transpose": edit(Emacs.transpose(t, p)); break
                case "upper": case "lower": case "capital": edit(Emacs.recase(t, p, cmd)); break
                case "openLine": edit({ pos: p, removed: 0, inserted: "\n", caret: p }); break
                case "newline":
                    if (isCodePanel) edit(isCode ? Emacs.newline(t, a, b, lang) : { pos: a, removed: b - a, inserted: "\n" })
                    else ed.Keys.returnPressed(event)
                    break
                case "tab": edit(Emacs.tab(t, a, b, event.key === Qt.Key_Backtab, lang)); break
                case "comment": if (isCode) edit(Emacs.comment(t, a, b, lang)); break
                }
                root.emacsLast = last
                return true
            }

            // Optimistic local edits that keep the editor's formatting.
            function localRemove(at, n) {
                applyingRemote = true
                blockEditor.remove(at, at + n)
                shadow = plainText()
                applyingRemote = false
            }
            function localInsert(at, str) {
                applyingRemote = true
                blockEditor.insert(at, "<span style=\"white-space:pre-wrap\">" + KbText.esc(str).replace(/\n/g, "<br>") + "</span>")
                shadow = plainText()
                applyingRemote = false
            }

            // Inline math the caret is outside of, by span index → the
            // rendered image's width: the span squeezes to exactly that and
            // the overlay draws the image over it. Requests renders as a
            // side effect (deferred), re-binding through mathCacheRev.
            readonly property var concealMap: {
                var rev = root.mathCacheRev
                var caret = blockEditor.activeFocus ? blockEditor.cursorPosition : -1
                var out = {}
                var off = 0
                for (var i = 0; i < spansParsed.length; i++) {
                    var sp = spansParsed[i]
                    var len = sp.text.length
                    var isMath = false, isEq = false
                    for (var m = 0; m < sp.marks.length; m++) {
                        if (sp.marks[m].kind === "math") isMath = true
                        if (sp.marks[m].kind === "eqblock") isEq = true
                    }
                    if (sp.text.trim() !== "") {
                        if (isEq) {
                            root.requestMath(sp.text, true)
                        } else if (isMath) {
                            var hit = Maps.m.mathCache[root.mathKey(sp.text, false)]
                            if (!hit) root.requestMath(sp.text, false)
                            else if (!(caret >= off && caret <= off + len)) out[i] = hit.w
                        }
                    }
                    off += len
                }
                return out
            }

            // Inline page-link chips: every U+FFFC atom pairs with its
            // embeds entry in document order; page links widen to chip width
            // (the atom is a sized transparent image, the overlay draws the
            // chip). Other embed kinds keep the strip below the block.
            function chipLabel(e) { return e.title || "untitled" }
            // Page links render inline; the rest sit in the strip below.
            readonly property var stripEmbeds: embedsParsed.filter(function(e) { return e.kind !== "page" })
            readonly property var atomWidths: {
                var out = {}
                var txt = authText
                var n = 0
                for (var i = 0; i < txt.length; i++) {
                    if (txt[i] !== "\uFFFC")
                        continue
                    var e = embedsParsed[n]; n++
                    if (e && e.kind === "page")
                        out[i] = chipFm.advanceWidth(chipLabel(e)) + 16
                }
                return out
            }

            function renderOpts() {
                return { lang: language, ink: root.th, blank: root.blankImage,
                         atomW: atomWidths, conceal: concealMap,
                         dim: isHeading ? headingLevel + 1 : 0,
                         hideDim: isHeading && !(blockEditor.activeFocus && blockEditor.cursorPosition <= headingLevel),
                         advance: function(t) { return edFm.advanceWidth(t) },
                         inkKey: root.light ? "light" : "ink" }
            }
            readonly property string wantSig: KbText.signature(spansParsed, renderOpts())
            property string renderedSig: ""
            // Bumps on every render: geometry readers (chips, math, carets)
            // re-measure off it.
            property int renderRev: 0
            // Bumps on every change to the editor's text. Geometry bindings key
            // off this, never off `blockEditor.text`: reading that serialises the
            // whole rich-text document to HTML, ms per change on a long block.
            property int textRev: 0
            property bool forceRender: false
            property bool editorReady: false
            // Rewrites the editor from the authority (spans for authText),
            // keeping the caret and selection. Skipped when the face would
            // not change, so typing keeps the editor's IME state.
            function renderAuth(force) {
                // A RichText editor defers setText until it completes; a seed
                // before then would land later, unguarded, and diff as an
                // insertion of the whole block.
                if (!editorReady)
                    return
                var sig = wantSig
                if (!force && sig === renderedSig)
                    return
                applyingRemote = true
                var a = blockEditor.selectionStart
                var b = blockEditor.selectionEnd
                var c = blockEditor.cursorPosition
                var code = isCodePanel ? KbText.codeLines(spansParsed, renderOpts(), codeMemo) : null
                if (!code)
                    blockEditor.text = KbText.html(spansParsed, renderOpts())
                else if (!spliceCode(code.lines))
                    blockEditor.text = KbText.codeDoc(code.lines)
                shadow = plainText()
                root.took(object, authHubRev)
                codeShown = code ? code.lines : null
                codeMemo = code ? code.memo : null
                codeShownPlain = code ? shadow : ""
                if (a !== b)
                    blockEditor.select(c === a ? Math.min(b, blockEditor.length) : Math.min(a, blockEditor.length),
                                       Math.min(c, blockEditor.length))
                else
                    blockEditor.cursorPosition = Math.min(c, blockEditor.length)
                applyingRemote = false
                renderedSig = sig
                seeded = true
                renderRev++
            }
            // A code panel's lines as last rendered ({text, key, html}), their
            // line HTML by key, and the plain text then: the next render
            // rewrites only the lines whose key moved (KbText.codeLines).
            property var codeShown: null
            property var codeMemo: null
            property string codeShownPlain: ""
            // Rewrites the changed lines of a code panel in place. Lines the
            // user typed into since the last render count as changed (the
            // editor's own text there carries no styling we chose). False when
            // there is nothing to splice against or the result is off, for the
            // caller to set the whole text.
            function spliceCode(lines) {
                var shown = codeShown
                if (!shown || !seeded)
                    return false
                var cur = plainText()
                var curLines = cur.split("\n")
                // Lines before the typed region and after it are as rendered.
                var d = KbText.diff(codeShownPlain, cur)
                var headOk = d.removed === 0 && d.inserted === "" ? Infinity
                           : codeShownPlain.substring(0, d.pos).split("\n").length - 1
                var tailOk = d.removed === 0 && d.inserted === "" ? Infinity
                           : codeShownPlain.substring(d.pos + d.removed).split("\n").length - 1
                var nc = curLines.length, nn = lines.length, ns = shown.length
                var p = 0
                while (p < nc && p < nn && p < ns && p < headOk && shown[p].key === lines[p].key)
                    p++
                var q = 0
                while (q < nc - p && q < nn - p && q < ns - p && q < tailOk
                       && shown[ns - 1 - q].key === lines[nn - 1 - q].key)
                    q++
                if (p + q === nc && p + q === nn)
                    return cur === lines.map(function(l) { return l.text }).join("\n")
                // Both sides need a line to stand on: widen over a neighbour.
                if (p + q === nc || p + q === nn) {
                    if (p > 0) p--
                    else q--
                }
                var start = 0
                for (var i = 0; i < p; i++) start += curLines[i].length + 1
                var end = start
                for (i = p; i < nc - q; i++) end += curLines[i].length + 1
                blockEditor.remove(start, end - 1)
                blockEditor.insert(start, KbText.codeDoc(lines, p, nn - q))
                return plainText() === lines.map(function(l) { return l.text }).join("\n")
            }
            // Styling moved (a mark, a conceal flip, the theme) with the text
            // in agreement: restyle in place. Deferred: rendering moves the
            // caret, which wantSig itself reads.
            onWantSigChanged: Qt.callLater(restyle)
            function restyle() {
                if (node && plainText() === authText)
                    renderAuth(false)
            }

            readonly property var pageChipSpots: {
                var reflowDeps = [leafRoot.textRev, blockEditor.width,
                                  leafRoot.renderRev]
                var out = []
                if (!embedsParsed || embedsParsed.length === 0)
                    return out
                var txt = leafRoot.plainText()
                var n = 0
                for (var i = 0; i < txt.length; i++) {
                    if (txt[i] !== "\uFFFC")
                        continue
                    var e = embedsParsed[n]; n++
                    if (!e || e.kind !== "page")
                        continue
                    var r = blockEditor.positionToRectangle(i)
                    out.push({ x: r.x, y: r.y, h: r.height,
                               label: chipLabel(e), target: e.payload,
                               w: chipFm.advanceWidth(chipLabel(e)) + 16 })
                }
                return out
            }

            // The Loader assigns `node` AFTER Component.onCompleted fires
            // (onLoaded ordering), so registration and the editor seed hang
            // off the node assignment — keying them off onCompleted
            // registered every leaf under "" and focus targeting silently
            // found nothing (caught live: title Enter never moved focus
            // into the new block).
            onNodeChanged: {
                auth = node ? Maps.m.blockAuthority[node.obj] : undefined
                if (!node)
                    return
                Maps.m.leafRegistry[node.obj] = leafRoot
                if (root.awaited && root.awaited.obj === node.obj)
                    Qt.callLater(root.landCaret)
                // A structural change hands every pooled leaf a new node;
                // only an unseeded editor renders here, the rest sync (a
                // no-op when the editor already shows this text).
                if (!seeded)
                    renderAuth(true)
                else
                    syncAuth()
            }
            Component.onDestruction: {
                if (node && Maps.m.leafRegistry[node.obj] === leafRoot)
                    Maps.m.leafRegistry[node.obj] = undefined
            }

            // Every push, text changed or not (a push may only advance the
            // seq, releasing an earlier one that was waiting).
            onAuthRevChanged: syncAuth()

            function syncAuth() {
                if (!editorReady || !node)
                    return
                // FORCED: the hub refused one of our edits; its text is the
                // truth whatever the editor holds.
                if (auth && auth.forced && auth.rev !== forcedRevSeen) {
                    forcedRevSeen = auth.rev
                    if (plainText() !== authText) Maps.m.overruled[object] = { text: plainText(), at: root.editSeq }
                    applyRemote(authText)
                    return
                }
                if (!root.editCaughtUp(object, auth))
                    return
                if (plainText() !== authText) {
                    applyRemote(authText)
                } else {
                    shadow = authText
                    root.took(object, authHubRev)
                    renderAuth(forceRender)
                }
                forceRender = false
            }

            function focusAt(caret) {
                if (isImageBlock) {
                    // The scope itself, not its (hidden) editor: a FocusScope hands
                    // focus on to the child that last had it, and keys typed there
                    // went into the image block's text unseen.
                    blockEditor.focus = false
                    leafRoot.forceActiveFocus()
                    return
                }
                blockEditor.forceActiveFocus()
                blockEditor.cursorPosition = Math.max(0, Math.min(caret, blockEditor.length))
                // Text the caret belongs in may still be on its way; the end
                // (1e9) is wherever it is now.
                pendingCaret = caret > blockEditor.length && caret < 1e9 ? caret : -1
            }

            // Keyboard on a selected image block: delete + caret flow.
            Keys.onPressed: function(event) {
                if (!isImageBlock)
                    return
                var cmd = root.emacsKeys ? Emacs.command(event.key, event.modifiers, false) : ""
                if (cmd === "up" || cmd === "left" || cmd === "down" || cmd === "right") {
                    event.accepted = true
                    root.focusNeighbor(object, cmd === "up" || cmd === "left" ? -1 : 1, cmd === "up" || cmd === "left" ? 1e9 : 0)
                    return
                }
                if (event.key === Qt.Key_Backspace || event.key === Qt.Key_Delete) {
                    event.accepted = true
                    root.joinBlock(object)
                } else if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) {
                    // A fresh paragraph below, as under any block: an image at the
                    // page's end otherwise had no way to write after it by keyboard.
                    event.accepted = true
                    root.openBlock(object)
                } else if (event.key === Qt.Key_Up || event.key === Qt.Key_Left) {
                    event.accepted = root.focusNeighbor(object, -1, 1e9)
                } else if (event.key === Qt.Key_Down || event.key === Qt.Key_Right) {
                    event.accepted = root.focusNeighbor(object, +1, 0)
                }
            }

            // `t` is always authText: the editor takes the authority's face.
            // The caret follows the change (a peer's insert before it pushes
            // it along), and a focus request past the old end lands now.
            function applyRemote(t) {
                var old = plainText()
                if (old === t) {
                    renderAuth(false)
                    shadow = t
                    root.took(object, authHubRev)
                    return
                }
                var ch = KbText.diff(old, t)
                var a = KbText.shift(ch, blockEditor.selectionStart)
                var b = KbText.shift(ch, blockEditor.selectionEnd)
                var backwards = blockEditor.cursorPosition === blockEditor.selectionStart
                var c = KbText.shift(ch, blockEditor.cursorPosition)
                mark = mark < 0 ? -1 : KbText.shift(ch, mark)
                picked.shift(object, ch)
                if (slashMenu.visible && slashMenu.target === leafRoot)
                    slashMenu.startPos = KbText.shift(ch, slashMenu.startPos)
                // Someone else wrote here: a short ink mark in the gutter.
                if (seeded && root.undoing === 0 && Date.now() - root.pageOpenedAt > 1500)
                    inkBar.flash(root.inkFor(origin))
                renderAuth(true)
                if (pendingCaret >= 0) {
                    c = pendingCaret
                    pendingCaret = -1
                }
                applyingRemote = true
                if (a !== b)
                    blockEditor.select(backwards ? b : a, backwards ? a : b)
                else
                    blockEditor.cursorPosition = Math.max(0, Math.min(c, blockEditor.length))
                applyingRemote = false
            }

            // drop-edge indicator lines (driven by root.hoverDrop)
            readonly property bool dropHovered:
                root.hoverDrop && root.hoverDrop.kind === "leaf"
                && root.hoverDrop.origin === origin
            Rectangle {
                visible: leafRoot.dropHovered && root.hoverDrop.edge === "top"
                anchors.top: parent.top; width: parent.width; height: 2; color: root.th.green
            }
            Rectangle {
                visible: leafRoot.dropHovered && root.hoverDrop.edge === "bottom"
                anchors.bottom: parent.bottom; width: parent.width; height: 2; color: root.th.green
            }
            Rectangle {
                visible: leafRoot.dropHovered && root.hoverDrop.edge === "left"
                anchors.left: parent.left; height: parent.height; width: 2; color: root.th.amber
            }
            Rectangle {
                visible: leafRoot.dropHovered && root.hoverDrop.edge === "right"
                anchors.right: parent.right; height: parent.height; width: 2; color: root.th.amber
            }

            // A picture or a table that is in a selection.
            Rectangle {
                visible: leafRoot.chosen && leafRoot.isFigure
                anchors.fill: parent
                z: 5
                radius: 6
                color: root.th.sel
                opacity: 0.45
            }

            Column {
                id: leafCol
                width: parent.width
                y: leafRoot.topGap

                RowLayout {
                    id: blockRow
                    width: parent.width
                    spacing: 0

                    // Landed ink: a peer-coloured bar beside a block that
                    // just changed under someone else's hands; fades out.
                    Rectangle {
                        id: inkBar
                        parent: leafRoot
                        x: -6; y: leafRoot.topGap + 2
                        width: 3; radius: 1.5
                        height: Math.max(8, leafCol.height - 4)
                        opacity: 0
                        visible: inkAnim.running
                        function flash(c) { color = c; inkAnim.restart() }
                        NumberAnimation { id: inkAnim; target: inkBar; property: "opacity"; from: 0.9; to: 0
                                          duration: 900; easing.type: Easing.InQuad }
                    }
                    // drag handle (kb.js ⠿): out in the gutter, there when
                    // the block is hovered.
                    Label {
                        id: handle
                        visible: !root.pageReadOnly
                        text: "⠿"
                        parent: leafRoot
                        x: -20
                        width: 16
                        height: 20
                        y: leafRoot.topGap + Math.max(0, (leafRoot.firstLineH - height) / 2)
                           + (leafRoot.isCodePanel ? 10 : 0)
                        horizontalAlignment: Text.AlignHCenter
                        verticalAlignment: Text.AlignVCenter
                        color: handleArea.containsMouse || root.dragOrigin === leafRoot.origin
                               ? root.th.dim : root.th.handle
                        opacity: leafHover.hovered || handleArea.containsMouse
                                 || root.dragOrigin === leafRoot.origin ? 1 : 0
                        Behavior on opacity { NumberAnimation { duration: 120 } }
                        font.pixelSize: 12
                        MouseArea {
                            id: handleArea
                            anchors.fill: parent
                            hoverEnabled: true
                            cursorShape: Qt.OpenHandCursor
                            preventStealing: true
                            function track(mouse) {
                                var p = handleArea.mapToItem(root, mouse.x, mouse.y)
                                dragGhost.x = p.x
                                dragGhost.y = p.y
                                return p
                            }
                            onPressed: function(mouse) {
                                track(mouse)
                                root.dragOrigin = leafRoot.origin
                            }
                            onPositionChanged: function(mouse) {
                                if (!pressed)
                                    return
                                var p = track(mouse)
                                root.updateBlockDragHover(p.x, p.y)
                            }
                            onReleased: function(mouse) {
                                var p = handleArea.mapToItem(root, mouse.x, mouse.y)
                                root.finishBlockDrag(p.x, p.y)
                            }
                            onCanceled: {
                                root.dragOrigin = ""
                                root.hoverDrop = null
                            }
                        }
                    }

                    // Contested placement: frozen at last-agreed, badged;
                    // the next drag names both heads and resolves.
                    Label {
                        visible: leafRoot.node ? !!leafRoot.node.conflicted : false
                        text: "⚑"
                        color: root.th.amber
                        font.pixelSize: 11
                        Layout.alignment: Qt.AlignTop
                        topPadding: 6
                        rightPadding: 2
                        ToolTip.visible: conflictHover.hovered
                        ToolTip.text: "placement contested by a concurrent move — drag to resolve"
                        HoverHandler { id: conflictHover }
                    }

                    // A quote's bar.
                    Rectangle {
                        visible: leafRoot.blockKind === "quote"
                        Layout.fillHeight: true
                        Layout.leftMargin: 6
                        Layout.rightMargin: 12
                        implicitWidth: 3
                        radius: 1.5
                        color: root.th.dimmer
                        opacity: 0.5
                    }

                    // list bullet / number gutter
                    Item {
                        visible: !leafRoot.isImageBlock && !!leafRoot.listItem
                        Layout.alignment: Qt.AlignTop
                        Layout.leftMargin: leafRoot.listLevel * 24
                        implicitWidth: 24
                        implicitHeight: leafRoot.firstLineH
                        Rectangle {
                            visible: !!leafRoot.listItem && leafRoot.listItem[1] === "bullet"
                            x: 6; anchors.verticalCenter: parent.verticalCenter
                            width: 5; height: 5; radius: 2.5
                            // Open dots on every other level tell them apart.
                            readonly property bool open: leafRoot.listLevel % 2 === 1
                            color: open ? "transparent" : root.th.dimmer
                            border.width: open ? 1 : 0
                            border.color: root.th.dimmer
                        }
                        Label {
                            textFormat: Text.PlainText
                            visible: !!leafRoot.listItem && leafRoot.listItem[1] === "number"
                            width: 16
                            anchors.verticalCenter: parent.verticalCenter
                            horizontalAlignment: Text.AlignRight
                            text: (leafRoot.node && leafRoot.node.num ? leafRoot.node.num : 1) + "."
                            color: root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 15
                            font.features: { "tnum": 1 }
                        }
                    }

                    Item {
                        visible: !leafRoot.isImageBlock && !leafRoot.isTableBlock
                        Layout.fillWidth: true
                        implicitHeight: leafRoot.isImageBlock || leafRoot.isTableBlock ? 0
                                        : Math.max(blockEditor.implicitHeight,
                                                   eqFace.visible ? eqFace.height + 6 : 0)
                                          + (leafRoot.isCodePanel ? (leafRoot.hasEqblock ? 8 : 20) : 0)

                        // Code sits on a soft card; an equation is bare until
                        // you reach for it.
                        Rectangle {
                            anchors.fill: parent
                            visible: leafRoot.isCodePanel
                            color: root.th.card
                            radius: 8
                            opacity: !leafRoot.hasEqblock || leafHover.hovered || blockEditor.activeFocus ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 120 } }
                        }

                        TextArea {
                            id: blockEditor
                            readOnly: root.pageReadOnly
                            // An empty line in a selection.
                            Rectangle {
                                visible: leafRoot.chosen && blockEditor.length === 0
                                x: blockEditor.leftPadding; y: blockEditor.topPadding
                                width: 5; height: edFm.height
                                color: root.th.sel
                            }
                            Repeater {
                                model: leafRoot.matchRects
                                Rectangle {
                                    required property var modelData
                                    x: modelData.x - 1; y: modelData.y; width: modelData.w + 2; height: modelData.h
                                    radius: 3; color: root.th.accent3; opacity: 0.35
                                }
                            }
                            width: parent.width
                            // Centred on its panel: the panel adds the same
                            // inset above as below.
                            y: leafRoot.isCodePanel ? (leafRoot.hasEqblock ? 4 : 10) : 0
                            textFormat: TextEdit.RichText
                            Component.onCompleted: {
                                leafRoot.editorReady = true
                                if (leafRoot.node)
                                    leafRoot.renderAuth(true)
                            }
                            wrapMode: TextArea.Wrap
                            font.family: leafRoot.isCodePanel && !leafRoot.hasEqblock
                                         ? "Menlo" : root.proseFont
                            font.pixelSize: leafRoot.isHeading ? [22, 18, 16][leafRoot.headingLevel - 1]
                                            : leafRoot.isCodePanel ? 13 : 15
                            font.weight: leafRoot.isHeading ? Font.DemiBold : Font.Normal
                            // The codeblock region mark anchors on ONE seed
                            // character (typed text lands outside the closed
                            // mark), so code styling is block-level, like the
                            // panel itself — not a per-span format.
                            color: leafRoot.isCodePanel && !leafRoot.hasEqblock
                                   ? root.th.codeBlockInk : root.th.text
                            selectionColor: root.th.sel
                            selectedTextColor: root.th.text
                            selectByMouse: true
                            persistentSelection: leafRoot.chosen
                            background: null
                            leftPadding: leafRoot.isCodePanel ? 14 : 0
                            // Code keeps clear of the language chip in the corner.
                            rightPadding: leafRoot.isCodePanel && !leafRoot.hasEqblock ? 64
                                        : leafRoot.isCodePanel ? 14 : 0
                            topPadding: 3; bottomPadding: 3
                            // The editor is the block's ONE face: marks are
                            // styled in-place by SpanHighlighter, so nothing
                            // swaps (or reflows) on focus/blur. Only the
                            // display-equation face still replaces it.
                            opacity: eqFace.visible ? 0 : 1
                            placeholderText: root.pageReadOnly ? "" : root.flatLeaves.length === 1 ? root.blankLine(root.currentPage)
                                             : (activeFocus ? "type / for blocks" : "")
                            placeholderTextColor: root.th.dimmer

                            onActiveFocusChanged: if (activeFocus) {
                                root.replyFocusTag = ""
                                if (leafRoot.isImageBlock) {  // a click or a peer's edit put us here
                                    Qt.callLater(leafRoot.focusAt, 0)  // not mid focus change
                                    return
                                }
                                root.queueAnnounce(leafRoot.origin, cursorPosition)
                                root.revealCaret(blockEditor)
                            }
                            onCursorPositionChanged: if (activeFocus) {
                                if (!leafRoot.applyingRemote) {
                                    leafRoot.pendingCaret = -1  // moved on by hand
                                    if (!leafRoot.stepping) leafRoot.marking = false
                                }
                                root.queueAnnounce(leafRoot.origin, cursorPosition)
                                root.revealCaret(blockEditor)
                            }

                            onTextChanged: {
                                leafRoot.textRev++
                                if (leafRoot.applyingRemote || !leafRoot.editorReady || !d.ready)
                                    return
                                leafRoot.pendingCaret = -1
                                if (root.echoAt === 0) root.echoAt = Date.now()
                                var newText = leafRoot.plainText()
                                if (newText === leafRoot.shadow)
                                    return
                                var oldText = leafRoot.shadow
                                var dd = KbText.diff(oldText, newText)
                                var prefix = dd.pos
                                var removed = dd.removed
                                var inserted = dd.inserted
                                // A minimal diff can't tell where a paste went: text
                                // that repeats its surroundings (a table pasted over
                                // itself, "ab" pasted after "a") comes back trimmed or
                                // rotated. The selection at the shortcut anchors it.
                                var pa = leafRoot.pasteArmed ? leafRoot.pasteAt : null
                                if (pa && pa.len === oldText.length) {
                                    var n = newText.length - (pa.len - (pa.end - pa.start))
                                    if (n >= 0 && newText.substring(0, pa.start) === oldText.substring(0, pa.start)
                                            && newText.substring(pa.start + n) === oldText.substring(pa.end)) {
                                        prefix = pa.start
                                        removed = pa.end - pa.start
                                        inserted = newText.substr(pa.start, n)
                                    }
                                }
                                leafRoot.pasteAt = null
                                // A paste: rich content can carry formats and
                                // objects the model doesn't have. Multi-line
                                // text becomes markdown blocks (hub-side);
                                // otherwise it lands as plain text.
                                if (leafRoot.pasteArmed && inserted.length > 0) {
                                    leafRoot.pasteArmed = false
                                    var clean = inserted.replace(/\uFFFC/g, "")
                                    var multi = clean.indexOf("\n") !== -1 && !leafRoot.isCodePanel
                                    if (multi || clean !== inserted) {
                                        leafRoot.applyingRemote = true
                                        remove(prefix, prefix + inserted.length)
                                        leafRoot.applyingRemote = false
                                        leafRoot.shadow = leafRoot.plainText()
                                        if (multi) {
                                            hub.together(function() {
                                                if (removed > 0) hub.applyBlockEdit(leafRoot.object, prefix, removed, "")
                                                hub.pasteMarkdown(leafRoot.object, prefix, clean)
                                            })
                                            return
                                        }
                                        leafRoot.localInsert(prefix, clean)
                                        cursorPosition = prefix + clean.length
                                        inserted = clean
                                        newText = leafRoot.shadow
                                        if (inserted === "" && removed === 0)
                                            return
                                    }
                                    leafRoot.forceRender = true
                                }
                                // Typed at a mark's edge, the editor gives the new
                                // text the neighbour's format (italic, a comment's
                                // highlight); the hub may not. The signature only
                                // tracks marked spans, so it can't see that: force
                                // the authority's face once the edit lands.
                                if (inserted.length > 0 && leafRoot.atMarkEdge(prefix))
                                    leafRoot.forceRender = true
                                leafRoot.shadow = newText
                                leafRoot.marking = false
                                hub.applyBlockEdit(leafRoot.object, prefix, removed, inserted)
                                updateSlash()
                                maybeInputRule(inserted)
                            }

                            function updateSlash() {
                                var text = leafRoot.plainText()
                                if (!slashMenu.visible) {
                                    // "/" opens the menu anywhere at a word
                                    // start — not just in an empty block.
                                    var cp = cursorPosition
                                    if (cp > 0 && text[cp - 1] === "/"
                                            && (cp === 1 || text[cp - 2] === " "
                                                || text[cp - 2] === "\n"))
                                        slashMenu.openFor(leafRoot, blockEditor, cp - 1)
                                    return
                                }
                                if (slashMenu.target !== leafRoot
                                        || slashMenu.startPos >= text.length
                                        || text[slashMenu.startPos] !== "/"
                                        || cursorPosition <= slashMenu.startPos) {
                                    slashMenu.close()
                                    return
                                }
                                var q = text.substring(slashMenu.startPos + 1,
                                                       cursorPosition)
                                // A space may be part of a label ("page link");
                                // the menu closes on its own once nothing matches.
                                if (q.indexOf("\n") !== -1 || q.indexOf("  ") !== -1
                                        || q.charAt(0) === " ") {
                                    slashMenu.close()
                                    return
                                }
                                slashMenu.query = q
                            }

                            // Input rules: '- ' / '* ' / 'N. ' at block start
                            // make a list item; **b**, *i*, _i_, `c` and $tex$
                            // mark their content; $$tex$$ makes an equation
                            // block. The typed delimiters tombstone; the mark
                            // carries the meaning.
                            function maybeInputRule(inserted) {
                                var text = leafRoot.plainText()
                                if (leafRoot.isCodePanel)
                                    return
                                if (inserted === "$") {
                                    var p0 = cursorPosition - 1
                                    if (p0 >= 1 && text[p0 - 1] === "$") mathRule()
                                    else delimRule("$", "math")
                                    return
                                }
                                if (inserted === "`") { delimRule("`", "code"); return }
                                if (inserted === "_") { delimRule("_", "italic"); return }
                                if (inserted === "*") {
                                    var p1 = cursorPosition - 1
                                    if (p1 >= 1 && text[p1 - 1] === "*") delimRule("**", "bold")
                                    else delimRule("*", "italic")
                                    return
                                }
                                if (inserted !== " " || leafRoot.blockKind !== "")
                                    return
                                var head = text.substring(0, cursorPosition)
                                var kind = ""
                                if (head === "- " || head === "* ") kind = "bullet"
                                else if (/^\d{1,2}\. $/.test(head)) kind = "number"
                                if (kind === "")
                                    return
                                hub.together(function() {
                                    hub.applyBlockEdit(leafRoot.object, 0, head.length, "")
                                    leafRoot.localRemove(0, head.length)
                                    blockEditor.cursorPosition = 0
                                    root.setKind(leafRoot.object, kind)
                                })
                            }

                            function mathRule() {
                                var text = leafRoot.plainText()
                                var p = cursorPosition - 1 // the typed $
                                if (p < 1 || text[p] !== "$")
                                    return
                                function bad(c) {
                                    return c === "" || c.indexOf("\n") !== -1
                                           || c.indexOf("\uFFFC") !== -1
                                }
                                var start, len, content, mkind
                                if (text[p - 1] === "$") {
                                    // $$content$$ → equation block
                                    var k = text.lastIndexOf("$$", p - 2)
                                    if (k === -1)
                                        return
                                    content = text.substring(k + 2, p - 1)
                                    if (bad(content) || content.indexOf("$") !== -1)
                                        return
                                    hub.together(function() {
                                        hub.markBlockRange(leafRoot.object, k + 2, p - 1, "eqblock", "on")
                                        hub.applyBlockEdit(leafRoot.object, p - 1, 2, "")
                                        hub.applyBlockEdit(leafRoot.object, k, 2, "")
                                    })
                                    leafRoot.localRemove(p - 1, 2)
                                    leafRoot.localRemove(k, 2)
                                    start = k
                                    len = 2
                                } else {
                                    return
                                }
                                blockEditor.cursorPosition = start + content.length
                            }

                            // `d`content`d` just closed at the caret → `kind`
                            // over content, delimiters removed. Like markdown:
                            // no space inside either delimiter, the opener
                            // not glued to a longer run of its character,
                            // and `_` only at word boundaries.
                            function delimRule(d, kind) {
                                var text = leafRoot.plainText()
                                var close = cursorPosition - d.length
                                if (close < 1 || text.substring(close, cursorPosition) !== d)
                                    return
                                var ch = d[0]
                                var open = text.lastIndexOf(d, close - 1)
                                while (open > 0 && text[open - 1] === ch && d.length === 1)
                                    open = text.lastIndexOf(d, open - 2)  // part of a ** run
                                if (open < 0 || open + d.length >= close)
                                    return
                                if (text[open + d.length] === ch || text[close - 1] === ch)
                                    return
                                var content = text.substring(open + d.length, close)
                                if (/^\s|\s$/.test(content) || /[\n\uFFFC]/.test(content))
                                    return
                                if (kind !== "math" && kind !== "code" && /[`$]/.test(content))
                                    return  // a code or math span is still open
                                if (ch === "_" && open > 0 && /\w/.test(text[open - 1]))
                                    return  // snake_case
                                hub.together(function() {
                                    hub.markBlockRange(leafRoot.object, open + d.length, close, kind, "on")
                                    hub.applyBlockEdit(leafRoot.object, close, d.length, "")
                                    hub.applyBlockEdit(leafRoot.object, open, d.length, "")
                                })
                                leafRoot.localRemove(close, d.length)
                                leafRoot.localRemove(open, d.length)
                                blockEditor.cursorPosition = open + content.length
                            }

                            Keys.onEnterPressed: function(event) { Keys.returnPressed(event) }  // the keypad's
                            Keys.onReturnPressed: function(event) {
                                if (slashMenu.visible && slashMenu.target === leafRoot) {
                                    event.accepted = true
                                    slashMenu.runActive()
                                    return
                                }
                                if (event.modifiers & (Qt.ShiftModifier | Qt.ControlModifier | Qt.MetaModifier)) {
                                    // modifier-Enter: newline in a text block,
                                    // BREAK OUT of a code/equation block.
                                    if (!leafRoot.isCodePanel) {
                                        event.accepted = false
                                        return
                                    }
                                } else if (leafRoot.isCodePanel) {
                                    // plain Enter inside code: a newline, indented as
                                    // the code is — code flows as one block.
                                    event.accepted = leafRoot.isCode
                                    if (event.accepted)
                                        leafRoot.edit(Emacs.newline(leafRoot.plainText(), selectionStart, selectionEnd,
                                                                    KbText.langOf(leafRoot.language)))
                                    return
                                }
                                event.accepted = true
                                hub.together(function() {
                                    if (selectionStart !== selectionEnd)
                                        leafRoot.edit({ pos: selectionStart, removed: selectionEnd - selectionStart, inserted: "" })
                                    root.splitBlock(leafRoot.object, cursorPosition)
                                }, selectionStart !== selectionEnd)
                            }
                            Keys.onPressed: function(event) {
                                if (event.matches(StandardKey.Undo) || event.matches(StandardKey.Redo)) {
                                    event.accepted = true
                                    root.undo(event.matches(StandardKey.Redo))
                                    return
                                }
                                if (picked.goesOver(leafRoot, event, leafRoot.selectionAnchor(), cursorPosition)) {
                                    event.accepted = true
                                    return
                                }
                                // Once more, and it is the whole page.
                                if (event.matches(StandardKey.SelectAll) && selectionStart === 0 && selectionEnd === length
                                        && root.flatLeaves.length > 1) {
                                    event.accepted = true
                                    picked.all()
                                    return
                                }
                                if (slashMenu.visible && slashMenu.target === leafRoot) {
                                    var ctl = root.emacsKeys && event.modifiers === Qt.MetaModifier
                                    if (event.key === Qt.Key_Down || (ctl && event.key === Qt.Key_N)) {
                                        event.accepted = true
                                        slashMenu.active = (slashMenu.active + 1) % slashMenu.filtered.length
                                        return
                                    }
                                    if (event.key === Qt.Key_Up || (ctl && event.key === Qt.Key_P)) {
                                        event.accepted = true
                                        slashMenu.active = (slashMenu.active + slashMenu.filtered.length - 1)
                                                           % slashMenu.filtered.length
                                        return
                                    }
                                    if (event.key === Qt.Key_Escape || event.key === Qt.Key_Tab || (ctl && event.key === Qt.Key_G)) {
                                        event.accepted = true
                                        if (event.key === Qt.Key_Tab) slashMenu.runActive()
                                        else slashMenu.close()
                                        return
                                    }
                                }
                                if (root.emacsKeys && leafRoot.emacs(event)) {
                                    event.accepted = true
                                    return
                                }
                                if ((event.modifiers & Qt.AltModifier)
                                        && (event.key === Qt.Key_Up || event.key === Qt.Key_Down)) {
                                    event.accepted = true
                                    if (d.ready)
                                        hub.moveBlock(leafRoot.object,
                                                            event.key === Qt.Key_Up ? -1 : 1)
                                    return
                                }
                                // Tab nests a list item, Shift-Tab brings it back out.
                                if ((event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab)
                                        && leafRoot.listItem) {
                                    event.accepted = true
                                    if (d.ready)
                                        leafRoot.indentItem(event.key === Qt.Key_Tab ? 1 : -1)
                                    return
                                }
                                if (event.key === Qt.Key_Backspace && cursorPosition === 0
                                        && selectionStart === selectionEnd) {
                                    event.accepted = true
                                    root.joinBlock(leafRoot.object)
                                } else if (event.key === Qt.Key_Up && selectionStart === selectionEnd && !leafRoot.modded(event)
                                           && leafRoot.onEdgeLine(cursorPosition, false)) {
                                    event.accepted = root.focusNeighbor(leafRoot.object, -1, 1e9)
                                    if (!event.accepted && root.flatLeaves.length > 0
                                            && root.flatLeaves[0].obj === leafRoot.object) {
                                        titleField.forceActiveFocus()
                                        event.accepted = true
                                    }
                                } else if (event.key === Qt.Key_Down && selectionStart === selectionEnd && !leafRoot.modded(event)
                                           && leafRoot.onEdgeLine(cursorPosition, true)) {
                                    event.accepted = root.focusNeighbor(leafRoot.object, +1, 0)
                                } else if (event.key === Qt.Key_Left && cursorPosition === 0
                                           && selectionStart === selectionEnd && !leafRoot.modded(event)) {
                                    event.accepted = root.focusNeighbor(leafRoot.object, -1, 1e9)
                                } else if (event.key === Qt.Key_Right && cursorPosition === length
                                           && selectionStart === selectionEnd && !leafRoot.modded(event)) {
                                    event.accepted = root.focusNeighbor(leafRoot.object, +1, 0)
                                } else if (event.key === Qt.Key_V
                                           && (event.modifiers & Qt.ControlModifier)) {
                                    // The editor pastes; onTextChanged sees the
                                    // insertion and routes it (QML has no
                                    // clipboard API of its own).
                                    leafRoot.pasteArmed = true
                                    leafRoot.pasteAt = { start: selectionStart, end: selectionEnd,
                                                         len: leafRoot.shadow.length }
                                } else if (event.key === Qt.Key_B
                                           && (event.modifiers & Qt.ControlModifier)
                                           && selectionStart !== selectionEnd) {
                                    event.accepted = true
                                    leafRoot.toggleMark("bold")
                                } else if (event.key === Qt.Key_I
                                           && (event.modifiers & Qt.ControlModifier)
                                           && selectionStart !== selectionEnd) {
                                    event.accepted = true
                                    leafRoot.toggleMark("italic")
                                } else if (event.key === Qt.Key_E
                                           && (event.modifiers & Qt.ControlModifier)
                                           && selectionStart !== selectionEnd) {
                                    event.accepted = true
                                    leafRoot.toggleMark("code")
                                } else if (event.key === Qt.Key_M
                                           && (event.modifiers & Qt.ControlModifier)
                                           && selectionStart !== selectionEnd) {
                                    event.accepted = true
                                    if (d.ready) {
                                        var cs = selectionStart, ce = selectionEnd  // before focus moves
                                        root.armCommentFocus()
                                        hub.addComment(leafRoot.object, cs, ce)
                                    }
                                }
                            }
                        }

                        // Display equations get a dedicated CENTERED face:
                        // QQuickText's rich text ignores alignment around
                        // <img>, so centering happens at the item level.
                        Image {
                            id: eqFace
                            readonly property var hit:
                                (root.mathCacheRev,
                                 Maps.m.mathCache[root.mathKey(leafRoot.eqTex, true)])
                            visible: !blockEditor.activeFocus
                                     && leafRoot.hasEqblock && !!hit
                            anchors.horizontalCenter: parent.horizontalCenter
                            y: 7
                            source: hit ? hit.url : ""
                            // Wider than the column: scale down to fit rather
                            // than spill over the sidebar and off the right.
                            readonly property real fit: hit && hit.w > parent.width && parent.width > 0
                                                        ? parent.width / hit.w : 1
                            width: hit ? hit.w * fit : 0
                            height: hit ? hit.h * fit : 0
                            fillMode: Image.PreserveAspectFit
                            smooth: true; mipmap: true
                            // The editor's raw text is left-aligned while
                            // this face is centered, so clicks on the
                            // RENDERED equation (and only it) would miss
                            // the editor — hand focus over explicitly.
                            MouseArea {
                                anchors.fill: parent
                                cursorShape: Qt.IBeamCursor
                                onClicked: {
                                    blockEditor.forceActiveFocus()
                                    blockEditor.cursorPosition = blockEditor.length
                                }
                            }
                        }

                        // Marks styled straight into the editor's document:
                        // character formats only, so text and offsets stay
                        // byte-identical to the CRDT model and the editor is
                        // the block's single face in view AND edit.
                        FontMetrics { id: edFm; font: blockEditor.font }

                        FontMetrics { id: chipFm; font.family: root.proseFont; font.pixelSize: 12 }

                        // Inline math: the highlighter conceals a span the
                        // caret is outside of (transparent ink, squeezed to
                        // the image's width) and this overlay draws the
                        // rendered image over it — text flows around the
                        // equation with no gap, focused or not. Clicking the
                        // image lands the caret inside the hidden span,
                        // which lifts the conceal and expands the source in
                        // place, with translucent ghost $ delimiters at the
                        // mark's edges. Offsets can lag the editor by an
                        // in-flight keystroke; they settle with the echo.
                        Repeater {
                            model: leafRoot.inlineMathSpans
                            delegate: Item {
                                id: mathOverlay
                                readonly property bool editing:
                                    blockEditor.activeFocus
                                    && blockEditor.cursorPosition >= modelData.start
                                    && blockEditor.cursorPosition <= modelData.end
                                readonly property var hit:
                                    (root.mathCacheRev,
                                     Maps.m.mathCache[root.mathKey(modelData.tex, false)])

                                Image {
                                    visible: !mathOverlay.editing && !!mathOverlay.hit
                                    x: modelData.x0
                                    // renders are tight (no margins); align
                                    // the render's baseline with the line's
                                    y: modelData.y0 + edFm.ascent
                                       - (mathOverlay.hit ? mathOverlay.hit.asc : 0)
                                    source: mathOverlay.hit ? mathOverlay.hit.url : ""
                                    width: mathOverlay.hit ? mathOverlay.hit.w : 0
                                    height: mathOverlay.hit ? mathOverlay.hit.h : 0
                                }

                                Text {
                                    visible: mathOverlay.editing
                                    x: modelData.x0 - implicitWidth
                                    y: modelData.y0
                                    text: "$"
                                    opacity: 0.4
                                    color: root.th.math
                                    font.family: blockEditor.font.family
                                    font.pixelSize: blockEditor.font.pixelSize
                                }
                                Text {
                                    visible: mathOverlay.editing
                                    x: modelData.x1
                                    y: modelData.y1
                                    text: "$"
                                    opacity: 0.4
                                    color: root.th.math
                                    font.family: blockEditor.font.family
                                    font.pixelSize: blockEditor.font.pixelSize
                                }
                            }
                        }

                        // Inline page-link chips over concealed embed atoms.
                        Repeater {
                            model: leafRoot.pageChipSpots
                            delegate: Rectangle {
                                required property var modelData
                                x: modelData.x + 1
                                y: modelData.y + modelData.h / 2 - height / 2
                                width: modelData.w - 2
                                height: 20
                                radius: 4
                                color: pageChipArea.containsMouse ? Qt.darker(root.th.accentSoft, root.light ? 1.04 : 0.85)
                                                                  : root.th.accentSoft
                                Label {
                                    textFormat: Text.PlainText
                                    anchors.centerIn: parent
                                    text: parent.modelData.label
                                    color: root.th.accent
                                    font.family: root.proseFont
                                    font.pixelSize: 12
                                    font.weight: Font.Medium
                                }
                                MouseArea {
                                    id: pageChipArea
                                    anchors.fill: parent
                                    hoverEnabled: true
                                    cursorShape: Qt.PointingHandCursor
                                    onClicked: if (d.ready)
                                                   hub.openPage(parent.modelData.target)
                                }
                            }
                        }

                        // Remote carets: where each live peer is editing. The name
                        // pops up when they move, then gets out of the way.
                        Repeater {
                            model: root.presence.filter(function(p) {
                                return p.block === leafRoot.origin
                                       && p.page === root.currentPage
                            })
                            delegate: RemoteCaret {
                                editor: blockEditor
                                rev: leafRoot.textRev + leafRoot.renderRev
                            }
                        }

                        // Floating selection toolbar: mark toggles + comment.
                        Rectangle {
                            id: selBar
                            visible: blockEditor.activeFocus
                                     && blockEditor.selectionStart !== blockEditor.selectionEnd
                            readonly property var anchorRect:
                                (blockEditor.selectionStart,
                                 blockEditor.positionToRectangle(
                                     blockEditor.selectionStart))
                            x: Math.max(0, Math.min(anchorRect.x,
                                                    parent.width - implicitWidth))
                            y: anchorRect.y - implicitHeight - 4
                            z: 10
                            radius: 8
                            implicitWidth: selRow.implicitWidth + 8
                            implicitHeight: 34
                            color: root.th.bg
                            border.color: root.th.border
                            Rectangle {
                                anchors.fill: parent; anchors.margins: -1; anchors.topMargin: 1
                                radius: parent.radius + 1; z: -1
                                color: "#000000"; opacity: root.light ? 0.06 : 0.3
                            }
                            Row {
                                id: selRow
                                anchors.centerIn: parent
                                spacing: 2
                                Repeater {
                                    model: [
                                        { t: "B",  kind: "bold" },
                                        { t: "I",  kind: "italic" },
                                        { t: "</>", kind: "code" },
                                        { t: "∑",  kind: "math" },
                                        { t: "", kind: "comment" },
                                    ]
                                    delegate: Rectangle {
                                        required property var modelData
                                        width: 28; height: 26; radius: 6
                                        color: selBtnArea.containsMouse ? root.th.hover
                                                                        : "transparent"
                                        Label {
                                            textFormat: Text.PlainText
                                            anchors.centerIn: parent
                                            text: parent.modelData.t
                                            color: root.th.textMid
                                            font.family: parent.modelData.kind === "code" ? "Menlo" : root.proseFont
                                            font.pixelSize: parent.modelData.kind === "code" ? 11 : 14
                                            font.bold: parent.modelData.t === "B"
                                            font.italic: parent.modelData.t === "I"
                                            visible: parent.modelData.kind !== "comment"
                                        }
                                        Bubble {
                                            anchors.centerIn: parent
                                            visible: parent.modelData.kind === "comment"
                                            tint: root.th.textMid
                                        }
                                        MouseArea {
                                            id: selBtnArea
                                            anchors.fill: parent
                                            hoverEnabled: true
                                            onClicked: {
                                                var k = parent.modelData.kind
                                                if (k === "comment") {
                                                    if (d.ready) {
                                                        var cs = blockEditor.selectionStart, ce = blockEditor.selectionEnd
                                                        root.armCommentFocus()
                                                        hub.addComment(leafRoot.object, cs, ce)
                                                    }
                                                } else {
                                                    leafRoot.toggleMark(k)
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // Language selector chip on code panels.
                        Rectangle {
                            visible: leafRoot.isCodePanel && !leafRoot.hasEqblock
                            opacity: leafHover.hovered || blockEditor.activeFocus || langMenu.visible ? 1 : 0
                            Behavior on opacity { NumberAnimation { duration: 120 } }
                            anchors.top: parent.top
                            anchors.right: parent.right
                            anchors.topMargin: 8
                            anchors.rightMargin: 10
                            implicitHeight: 18
                            implicitWidth: langLabel.implicitWidth + 12
                            radius: 4
                            z: 5
                            color: langChipArea.containsMouse ? root.th.hover
                                                              : "transparent"
                            border.color: langChipArea.containsMouse
                                          ? root.th.border : "transparent"
                            Label {
                                textFormat: Text.PlainText
                                id: langLabel
                                anchors.centerIn: parent
                                text: leafRoot.language !== "" ? leafRoot.language : "plain"
                                color: root.th.dim
                                font.family: "Menlo"
                                font.pixelSize: 10
                            }
                            MouseArea {
                                id: langChipArea
                                anchors.fill: parent
                                hoverEnabled: true
                                cursorShape: Qt.PointingHandCursor
                                onClicked: langMenu.openFor(leafRoot, parent)
                            }
                        }
                    }

                }

                // Embedded objects (kb.js renderEmbed).
                Column {
                    id: embedStrip
                    x: 0
                    width: parent.width - x
                    spacing: 4

                    Repeater {
                        // Page links render INLINE (chip over the concealed
                        // atom); everything else keeps the strip.
                        // A count, not the array: each push is a fresh array,
                        // which would recreate every embed (and the table cell
                        // being edited) on every keystroke's echo.
                        model: leafRoot.stripEmbeds.length
                        delegate: Loader {
                            required property int index
                            readonly property var modelData: leafRoot.stripEmbeds[index] || ({ kind: "chip", payload: "" })
                            sourceComponent: modelData.kind === "image" ? imageEmbed
                                           : modelData.kind === "pending" ? pendingEmbed
                                           : modelData.kind === "page" ? pageEmbed
                                           : modelData.kind === "table" ? tableEmbed
                                           : chipEmbed
                            property string payload: modelData.payload
                            property var embedData: modelData
                        }
                    }

                    Component {
                        id: imageEmbed
                        Item {
                            width: img.width + 8
                            height: img.height + 8
                            Rectangle {
                                anchors.fill: parent
                                radius: 6
                                color: "transparent"
                                border.width: 2
                                border.color: leafRoot.activeFocus && leafRoot.isImageBlock
                                              ? root.th.sel : "transparent"
                            }
                            Image {
                                id: img
                                x: 4; y: 4
                                source: (root.imageCacheRev, Maps.m.imageCache[payload] || "")
                                fillMode: Image.PreserveAspectFit
                                width: Math.min(implicitWidth, embedStrip.width - 8)
                                asynchronous: true
                                retainWhileLoading: true  // preview to original, no blank between
                                function ask() {
                                    if (!d.ready)
                                        return
                                    if (!Maps.m.imageCache[payload])
                                        hub.requestImage(payload)
                                    hub.requestOriginal(payload)
                                }
                                Component.onCompleted: ask()
                                // Whoever has the original may come online later.
                                Timer { interval: 60000; repeat: true; running: d.bc04; onTriggered: img.ask() }
                            }
                            MouseArea {
                                anchors.fill: parent
                                onClicked: if (leafRoot.isImageBlock) leafRoot.focusAt(0)
                            }
                        }
                    }
                    Component {
                        id: pendingEmbed
                        Rectangle {
                            width: 180; height: 60; radius: 8
                            color: root.th.card
                            Row {
                                anchors.centerIn: parent
                                spacing: 8
                                Beads { running: true; anchors.verticalCenter: parent.verticalCenter }
                                Label { text: "fetching…"; color: root.th.dim; font.pixelSize: 12
                                        font.family: root.proseFont; anchors.verticalCenter: parent.verticalCenter }
                            }
                        }
                    }
                    Component {
                        id: pageEmbed
                        Rectangle {
                            width: pageEmbedLabel.implicitWidth + 16; height: 24; radius: 4
                            color: pageEmbedArea.containsMouse ? Qt.darker(root.th.accentSoft, root.light ? 1.04 : 0.85)
                                                               : root.th.accentSoft
                            Label {
                                textFormat: Text.PlainText
                                id: pageEmbedLabel
                                anchors.centerIn: parent
                                text: (embedData.title || "untitled") + "  →"
                                color: root.th.accent
                                font.family: root.proseFont; font.pixelSize: 13; font.weight: Font.Medium
                            }
                            MouseArea { id: pageEmbedArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: hub.openPage(payload) }
                        }
                    }
                    Component {
                        id: chipEmbed
                        Label {
                            textFormat: Text.PlainText
                            text: "⟨" + payload.substring(0, 8) + "…⟩"
                            color: root.th.dimmer; font.family: "Menlo"; font.pixelSize: 11
                        }
                    }
                    Component {
                        id: tableEmbed
                        // One hairline grid: an outer rounded rule, single inner
                        // lines, the first row as a quiet header. Add row / column
                        // strips appear on hover.
                        Item {
                            id: tbl
                            readonly property int nRows: embedData.rows ? embedData.rows.length : 0
                            readonly property int nCols: nRows > 0 && embedData.rows[0] ? embedData.rows[0].length : 0
                            // Columns share the width by content: each gets at
                            // least its longest word, then the rest goes where
                            // the text is longest. Equal columns broke words
                            // mid-word next to a near-empty "Year".
                            readonly property var colWs: {
                                var avail = embedStrip.width - 1, pad = 22
                                var n = nCols, mins = [], maxs = [], i, r
                                if (n === 0 || avail <= 0) return []
                                for (i = 0; i < n; i++) { mins.push(48); maxs.push(48) }
                                for (r = 0; r < nRows; r++) {
                                    var row = embedData.rows[r] || []
                                    for (i = 0; i < n && i < row.length; i++) {
                                        var t = (row[i] && row[i].text) || ""
                                        maxs[i] = Math.max(maxs[i], cellFm.advanceWidth(t) + pad)
                                        var words = t.split(/\s+/)
                                        for (var w = 0; w < words.length; w++)
                                            mins[i] = Math.max(mins[i], cellFm.advanceWidth(words[w]) + pad)
                                    }
                                }
                                var sum = function(a) { var s = 0; for (var k = 0; k < a.length; k++) s += a[k]; return s }
                                var out = []
                                if (sum(maxs) <= avail) {
                                    var g = avail / sum(maxs)
                                    for (i = 0; i < n; i++) out.push(maxs[i] * g)
                                } else if (sum(mins) >= avail) {
                                    var sh = avail / sum(mins)
                                    for (i = 0; i < n; i++) out.push(mins[i] * sh)
                                } else {
                                    var spare = avail - sum(mins), want = sum(maxs) - sum(mins)
                                    for (i = 0; i < n; i++) out.push(mins[i] + spare * (maxs[i] - mins[i]) / want)
                                }
                                for (i = 0; i < n; i++) out[i] = Math.floor(out[i])
                                return out
                            }
                            function colW(i) { return colWs[i] || 0 }
                            readonly property real gridW: { var s = 0; for (var k = 0; k < colWs.length; k++) s += colWs[k]; return s }
                            FontMetrics { id: cellFm; font.family: root.proseFont; font.pixelSize: 14; font.weight: Font.Medium }
                            // The rows, made a few at a time like the page's blocks (root.build):
                            // a big table is hundreds of editors. One added or taken away at the
                            // end leaves the others, and the cell being typed in, alone.
                            ListModel { id: rowSlots }
                            function build(ms) {
                                if (rowSlots.count > nRows) rowSlots.remove(nRows, rowSlots.count - nRows)
                                var until = Date.now() + ms
                                do if (rowSlots.count < nRows) rowSlots.append({ made: true })
                                while (rowSlots.count < nRows && Date.now() < until)
                                if (rowSlots.count < nRows) rowTimer.start(); else rowTimer.stop()
                            }
                            onNRowsChanged: build(6)
                            Component.onCompleted: build(6)
                            Timer { id: rowTimer; interval: 4; repeat: true; onTriggered: tbl.build(6) }
                            width: gridW + 1
                            implicitWidth: width
                            implicitHeight: grid.height + 24
                            HoverHandler { id: tblHover }
                            Rectangle {
                                id: grid
                                width: tbl.gridW + 1
                                height: gridCol.height + 1
                                radius: 4
                                color: "transparent"
                                border.color: root.th.border
                                Column {
                                    id: gridCol
                                    x: 0; y: 0
                                    Repeater {
                                        model: rowSlots
                                        Row {
                                            id: tableRow
                                            required property int index
                                            readonly property var cells: (embedData.rows && embedData.rows[index]) || []
                                            // Every cell in a row is as tall as its tallest
                                            // (wrapped) cell, so the grid lines stay straight.
                                            property real rowH: 34
                                            function relayout() {
                                                var h = 34
                                                for (var i = 0; i < children.length; i++)
                                                    if (children[i].naturalH !== undefined)
                                                        h = Math.max(h, children[i].naturalH)
                                                rowH = h
                                            }
                                            Repeater {
                                                model: tableRow.cells.length
                                                TextArea {
                                                    id: cellField
                                                    readOnly: root.pageReadOnly
                                                    required property int index
                                                    readonly property var cell: tableRow.cells[index] || ({ obj: "", text: "" })
                                                    // The text this cell's edit diffs from: the
                                                    // hub's, as of the last commit.
                                                    property string base: ""
                                                    readonly property real naturalH: Math.ceil(contentHeight) + topPadding + bottomPadding
                                                    onNaturalHChanged: tableRow.relayout()
                                                    width: tbl.colW(index)
                                                    height: tableRow.rowH
                                                    wrapMode: TextEdit.Wrap
                                                    leftPadding: 10; rightPadding: 10; topPadding: 8; bottomPadding: 8
                                                    verticalAlignment: TextEdit.AlignVCenter
                                                    font.family: root.proseFont
                                                    font.pixelSize: 14
                                                    font.weight: tableRow.index === 0 ? Font.Medium : Font.Normal
                                                    color: root.th.text
                                                    selectionColor: root.th.sel
                                                    selectedTextColor: root.th.text
                                                    background: Rectangle {
                                                        color: tableRow.index === 0 ? root.th.panel : "transparent"
                                                        Rectangle { anchors.right: parent.right; width: 1; height: parent.height
                                                                    color: root.th.border
                                                                    visible: cellField.index < tableRow.cells.length - 1 }
                                                        Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1
                                                                    color: root.th.border
                                                                    visible: tableRow.index < tbl.nRows - 1 }
                                                        Rectangle { anchors.fill: parent; color: "transparent"
                                                                    border.color: root.th.accent; border.width: 1.5
                                                                    visible: cellField.activeFocus }
                                                    }
                                                    function sync() {
                                                        // As a block's editor: not before the hub's
                                                        // text includes what was typed here.
                                                        if (text !== base || !root.editCaughtUp(cell.obj, cell))
                                                            return
                                                        root.took(cell.obj, cell.rev)
                                                        if (text === cell.text)
                                                            return
                                                        var c = KbText.shift(KbText.diff(text, cell.text), cursorPosition)
                                                        base = cell.text
                                                        text = cell.text
                                                        cursorPosition = c
                                                    }
                                                    // Commits as you type (debounced), on leaving the
                                                    // cell, and when the cell is torn down — adding a
                                                    // row rebuilds the grid under a focused cell.
                                                    function commit() {
                                                        cellCommit.stop()
                                                        if (text === base || !d.ready || cell.obj === "")
                                                            return
                                                        var dd = KbText.diff(base, text)
                                                        hub.applyBlockEdit(cell.obj, dd.pos, dd.removed, dd.inserted)
                                                        base = text
                                                    }
                                                    Timer { id: cellCommit; interval: 250; onTriggered: cellField.commit() }
                                                    onTextChanged: if (activeFocus && text !== base) cellCommit.restart()
                                                    onCellChanged: sync()
                                                    Component.onCompleted: { sync(); tableRow.relayout() }
                                                    Component.onDestruction: commit()
                                                    onActiveFocusChanged: if (!activeFocus) commit()
                                                    // A cell is one line of meaning: Enter commits
                                                    // instead of breaking the line.
                                                    Keys.onReturnPressed: function(event) { event.accepted = true; commit() }
                                                    Keys.onEnterPressed: function(event) { event.accepted = true; commit() }
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                            // + row: a strip under the table
                            Rectangle {
                                objectName: "tableAddRow"
                                y: grid.height + 4
                                width: grid.width; height: 18; radius: 4
                                color: addRowArea.containsMouse ? root.th.hover : "transparent"
                                opacity: tblHover.hovered ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                                Label { anchors.centerIn: parent; text: "+"; color: root.th.dim; font.pixelSize: 14 }
                                MouseArea { id: addRowArea; anchors.fill: parent; hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: hub.tableAddRow(payload) }
                                ToolTip.visible: addRowArea.containsMouse
                                ToolTip.delay: 600
                                ToolTip.text: "add a row"
                            }
                            // + column: a strip on the right
                            Rectangle {
                                objectName: "tableAddCol"
                                x: grid.width + 4
                                width: 18; height: grid.height; radius: 4
                                color: addColArea.containsMouse ? root.th.hover : "transparent"
                                opacity: tblHover.hovered ? 1 : 0
                                Behavior on opacity { NumberAnimation { duration: 120 } }
                                Label { anchors.centerIn: parent; text: "+"; color: root.th.dim; font.pixelSize: 14 }
                                MouseArea { id: addColArea; anchors.fill: parent; hoverEnabled: true
                                            cursorShape: Qt.PointingHandCursor
                                            onClicked: hub.tableAddCol(payload) }
                                ToolTip.visible: addColArea.containsMouse
                                ToolTip.delay: 600
                                ToolTip.text: "add a column"
                            }
                        }
                    }
                }
            }
        }
    }

    // ── toasts and faults ─────────────────────────────────────────────────
    // A pill toast bottom-left of the page: peers arriving, connectivity.
    Rectangle {
        id: toast
        objectName: "toast"
        x: 236
        y: parent.height - height - 16
        z: 900
        property color tint: root.th.accent
        property string message: ""
        function show(msg, c) { message = msg; tint = c || root.th.accent; toastAnim.restart() }
        width: toastRow.implicitWidth + 24; height: 32; radius: 16
        color: root.th.card; border.color: root.th.border
        opacity: 0; visible: opacity > 0
        transform: Translate { id: toastLift; y: 6 }
        Row {
            id: toastRow
            anchors.centerIn: parent; spacing: 8
            Rectangle { width: 8; height: 8; radius: 4; color: toast.tint
                        anchors.verticalCenter: parent.verticalCenter }
            Text { textFormat: Text.PlainText; text: toast.message; color: root.th.textMid; font.pixelSize: 12
                   font.family: root.proseFont }
        }
        SequentialAnimation {
            id: toastAnim
            ParallelAnimation {
                NumberAnimation { target: toast; property: "opacity"; to: 1; duration: 160 }
                NumberAnimation { target: toastLift; property: "y"; from: 6; to: 0
                                  duration: 220; easing.type: Easing.OutBack }
            }
            PauseAnimation { duration: 2400 }
            NumberAnimation { target: toast; property: "opacity"; to: 0; duration: 260 }
        }
    }
    // Connectivity comes and goes and the app is fine with it: say so once
    // per outage, and say when it's back.
    property string lastHubStatus: ""
    property bool toldUnreachable: false
    onHubStatusChanged: {
        if (hubStatus === "online" && lastHubStatus === "offline" && joinedSpace !== "")
            toast.show("back online — all caught up", th.accent4)
        if (hubStatus === "online") toldUnreachable = false
        lastHubStatus = hubStatus
    }
    function reportError(message) {
        if (/reach|deliver|connect|route|network|timed? ?out/i.test(message)) {
            // Offline by choice: the pill already says so.
            if (d.backend && d.backend.offline) return
            if (!toldUnreachable) {
                toldUnreachable = true
                toast.show("can't reach peers — retrying", th.amber)
            }
            return
        }
        errorBar.show(message)
    }

    // Real faults: a soft red pill you can dismiss.
    Rectangle {
        id: errorBar
        objectName: "errorBar"
        visible: false
        z: 901
        anchors.bottom: parent.bottom
        anchors.bottomMargin: 16
        anchors.horizontalCenter: parent.horizontalCenter
        width: Math.min(parent.width - 48, errorRow.implicitWidth + 28)
        height: Math.max(34, errorLabel.implicitHeight + 14)
        radius: 17
        color: root.th.redBg
        function show(message) { errorLabel.text = message; visible = true; errorTimer.restart() }
        Row {
            id: errorRow
            anchors.verticalCenter: parent.verticalCenter
            x: 16
            spacing: 10
            Label {
                id: errorLabel
                anchors.verticalCenter: parent.verticalCenter
                width: Math.min(implicitWidth, errorBar.parent.width - 120)
                wrapMode: Text.Wrap
                color: root.th.redText; font.family: root.proseFont; font.pixelSize: 13
            }
            Label {
                text: "×"
                anchors.verticalCenter: parent.verticalCenter
                color: root.th.redText; font.pixelSize: 16
                MouseArea { anchors.fill: parent; anchors.margins: -6
                            cursorShape: Qt.PointingHandCursor
                            onClicked: errorBar.visible = false }
            }
        }
        Timer { id: errorTimer; interval: 6000; onTriggered: errorBar.visible = false }
    }

    // Deleting a page asks first, by name.
    Popup {
        id: deleteConfirm
        objectName: "deleteConfirm"
        property string obj: ""
        property string title: ""
        function ask(o, t) { obj = o; title = t; open() }
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        padding: 20
        background: Rectangle { color: root.th.bg; radius: 8; border.color: root.th.border }
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, root.light ? 0.12 : 0.4) }
        contentItem: ColumnLayout {
            spacing: 16
            Label {
                textFormat: Text.PlainText
                text: "delete “" + deleteConfirm.title + "”? its sub-pages go too."
                color: root.th.text
                font.family: root.proseFont
                font.pixelSize: 14
            }
            RowLayout {
                Layout.alignment: Qt.AlignRight
                spacing: 8
                KbTool { text: "keep"; onClicked: deleteConfirm.close() }
                KbTool {
                    objectName: "confirmDelete"
                    text: "delete"
                    tint: root.th.red
                    onClicked: {
                        deleteConfirm.close()
                        hub.openPage(deleteConfirm.obj)
                        hub.deletePage()
                    }
                }
            }
        }
    }
}
