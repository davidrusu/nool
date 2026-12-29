import QtQuick
import QtQuick.Controls
import QtQuick.Layouts
import QtQuick.Shapes
import "Markup.js" as Markup
import "MathRender.js" as MathJS
import "FuzzyFind.js" as Fuzzy
import "KbText.js" as KbText
import "Blocks.js" as Blocks
import "Emacs.js" as Emacs
import "Maps.js" as Maps

// One side of the window (NoolView.qml), a whole Nool in itself: the pages, the canvas and the DAG
// of the open space, with a caret, a zoom and a way back of its own.
// nool_module (the hub) owns the documents and every editing gesture;
// nool_backend holds this side's session (open space and page, page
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
    // For the files this one is made of, which have it as `view`.
    readonly property alias canvasView: canvasView
    readonly property alias session: d
    readonly property alias dagView: dagView
    readonly property alias deleteConfirm: deleteConfirm
    readonly property alias docScroll: docScroll
    readonly property alias blocksHost: blocksHost
    readonly property alias dragGhost: dragGhost
    readonly property alias errorBar: errorBar
    readonly property alias finder: finder
    readonly property alias hub: hub
    readonly property alias imagePicker: imagePicker
    readonly property alias cellMenu: cellMenu
    readonly property alias langMenu: langMenu
    readonly property alias pageState: pageState
    readonly property alias peoplePanel: peoplePanel
    readonly property alias picked: picked
    readonly property alias reviewPanel: reviewPanel
    readonly property alias trashPanel: trashPanel
    readonly property alias keysPanel: keysPanel
    readonly property alias agentsPanel: agentsPanel
    readonly property alias seeker: seeker
    readonly property alias slashMenu: slashMenu
    readonly property alias spelling: spelling
    readonly property alias hints: hints
    readonly property alias spaceDagView: spaceDagView
    readonly property alias titleField: titleField
    readonly property alias toast: toast
    readonly property alias workspace: workspace
    color: root.th.bg

    // The window it is in (NoolView.qml), and its seat there: 0 or 1, each with a session of its own.
    required property var whole
    property int seat: 0
    property var from: null  // where to begin, if not where one was last (Trail.whereabouts)
    property double joinedAt: 0
    // Keys go here: the other side, if there is one, waits.
    readonly property bool active: whole.side === root
    // This side's tables. The library module keeps hold of them.
    readonly property var maps: Maps.fresh(seat)
    readonly property bool light: whole.light
    readonly property var th: whole.th
    readonly property string proseFont: whole.proseFont
    function peerTint(name) { return whole.peerTint(name) }
    function peerCaretTint(name) { return whole.peerCaretTint(name) }

    // ── the canvas (CanvasView.qml) ───────────────────────────────────────
    // Back in the editor: keys go to the page (Esc works at once; a click places the caret,
    // and the page may still be loading).
    function focusEditor() {
        if (!canvasOpen && active) docScroll.forceActiveFocus()
    }
    // A page was opened: one with nothing on it yet is there to be written.
    function enterPage() {
        focusEditor()
        toEnter = flatLeaves.length === 0
        if (canvasOpen || dagOpen || !active || pageReadOnly || trail.heading !== "" || flatLeaves.length === 0) return
        if (titleField.text === "" && flatLeaves.length === 1 && blankPage) { titleField.forceActiveFocus(); writeAhead(); return }
        // Where it was left, or at the start, and there only if that is text: code would open. (A cell it was left in is written in as it stands.)
        var was = maps.carets[currentPage], leaf = was && leafIndex(was.obj) >= 0 ? leafOf(was.obj) : leafOf(flatLeaves[0].obj)
        toEnter = !!leaf && leaf.awaited
        if (!leaf || leaf.isFigure || !leaf.isText && !(was && was.obj === leaf.object && leaf.inPlace)) return
        keepScroll = true
        leaf.focusAt(was && leaf.object === was.obj ? was.pos : 0)
        writeAhead()
        Qt.callLater(function() { root.keepScroll = false })
    }
    property bool toEnter: false  // once it is there
    // What is typed while a page opens is written in it then.
    property string ahead: ""
    property string aheadOn: ""  // the page it is for; none for one that is only being made
    // Never in another page, nor when one has long gone on to something else.
    Timer {
        id: aheadLimit
        interval: 1500; repeat: true; running: root.ahead !== ""
        onTriggered: if (!canvasView.opening) root.ahead = ""
    }
    function typeAhead(event) {
        if (ahead === "") aheadOn = canvasView.opening ? "" : trail.heading || currentPage
        aheadLimit.restart()
        if (event.text === "" || event.modifiers & (Qt.ControlModifier | Qt.MetaModifier | Qt.AltModifier)) return false
        if (event.key === Qt.Key_Backspace) ahead = ahead.slice(0, -1)
        else if (event.text >= " " && event.text !== "\u007f" || ahead !== "" && event.text === "\r") ahead += event.text.replace("\r", "\n")
        else return false
        Qt.callLater(writeAhead)
        return true
    }
    function writeAhead() {
        while (ahead !== "" && !canvasOpen && !dagOpen) {
            var c = ahead[0], leaf = titleField.activeFocus ? null : caretBlock()
            if (!leaf && !titleField.activeFocus) return
            ahead = ahead.slice(1)
            if (leaf) leaf.write(c)
            else if (c === "\n") titleField.goDown()
            else titleField.insert(titleField.cursorPosition, c)
        }
    }
    Connections {
        target: root.ahead !== "" ? root.Window.window : null
        function onActiveFocusItemChanged() { root.writeAhead() }
    }
    // By keys, to be written in at once.
    function goOn() { if (!canvasOpen && !dagOpen && !spaceDagOpen && currentPage !== "" && !caretBlock() && !titleField.activeFocus) enterPage() }
    // The block that had the caret last.
    property Item caretIn: null
    // Out of what is written, the page still open. The page alone would give the keys back to it.
    function leaveWriting() {
        var it = root.Window.window ? root.Window.window.activeFocusItem : null
        if (it) it.focus = false
        focusEditor()
    }
    // Keys come here: to what had them last, else to what is shown.
    function takeKeys() {
        if (!active || joinedSpace === "") return
        var it = root.Window.activeFocusItem
        if (it && it !== root && it !== root.parent && whole.holds(root, it)) return
        if (spaceDagOpen) spaceDagView.forceActiveFocus()
        else if (canvasOpen) canvasView.forceActiveFocus()
        else if (caretIn && caretIn.visible && maps.leafRegistry[caretIn.object] === caretIn) {
            // Where one reads is not left for the caret.
            keepScroll = true
            enterPage()
            Qt.callLater(function() { root.keepScroll = false })
        }
        else docScroll.forceActiveFocus()
    }
    // Once the hub has all that was done here, `then`.
    function goAway(then) {
        leaveWriting()
        titleField.commit()
        var over = function() {
            typst.letGo()
            faces.letGo()
            dropImages()
            for (var m in maps.mathCache) if (maps.mathCache[m]) pictures.drop(maps.mathCache[m].url)
            pictures.drop(blankImage)
            then()
        }
        hub.call("leave_space", { here: true }, over, over)
    }
    // Zooming out of the editor (Esc, Cmd+minus, pinch, Ctrl+scroll) shows the space as
    // boards of cards; zooming into a card clicks back into the editor. The app still opens
    // in the last document. The old page list is a toggle.
    property bool canvasOpen: false
    property bool sidebarOpen: false
    property string filling: ""  // the block that dropped notes go into: the caret is to be behind them
    function zoomOutToCanvas() {
        if (canvasOpen || joinedSpace === "")
            return
        trail.leave()
        var at = { inset: leaveFrame.inset, corner: leaveFrame.corner }
        dagOpen = false
        canvasOpen = true
        leaving = 0
        canvasView.arrive(currentPage, at)
    }
    // The whole space.
    function goHome() {
        trail.leave()
        dagOpen = spaceDagOpen = false
        canvasOpen = true
        canvasView.goHome()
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
    property var awaitedPeer: null
    Timer { id: peerDue; interval: 8000; onTriggered: root.awaitedPeer = null }
    Connections {
        target: pageProbe
        function onCountChanged() { if (root.awaitedPeer && root.titleOf(root.awaitedPeer.page) !== "") Qt.callLater(root.followPeer, root.awaitedPeer) }
    }
    // Who is in a page that is about to be deleted, in words.
    function whoIsIn(obj) {
        var all = presence.filter(function(p) { return p.page === obj }).map(function(p) { return p.name || "somebody" })
        return all.length === 0 ? "" : " " + all.join(" and ") + (all.length > 1 ? " are" : " is") + " in it right now."
    }
    function followPeer(peer) {
        if (!peer || !peer.page) return
        if (titleOf(peer.page) === "") {
            // They made it only just: there as soon as it is here.
            awaitedPeer = peer
            peerDue.restart()
            toast.show((peer.name || "their") + "’s page is still on its way", peerTint(peer.name))
            return
        }
        awaitedPeer = null
        if (canvasOpen) { canvasView.follow(peer); return }
        sought = { page: peer.page, name: peer.name, until: Date.now() + 4000 }
        if (peer.page !== currentPage) hub.openPage(peer.page)
        seek()
    }
    // To where they write, once the page is there and has its size.
    property var sought: null
    Timer { id: seekAgain; interval: 120; onTriggered: root.seek() }
    function seek() {
        if (!sought) return
        var there = currentPage === sought.page && !awaited && Date.now() - pageOpenedAt > 250
        var peer = there ? plainList(presence).find(function(p) { return p.name === sought.name && p.page === currentPage }) : null
        var leaf = peer && flatLeaves.find(function(l) { return l.origin === peer.block }), it = leaf && leafOf(leaf.obj)
        if (it) { held = null; revealTop(it, -120) }
        if (it || Date.now() > sought.until) sought = null
        else seekAgain.start()
    }
    Connections {
        target: d.backend
        ignoreUnknownSignals: true
        // Read later, never inside the event.
        function onCanvasChanged(ev) {
            if (root.canvasOpen) canvasView.requestRefresh()
            if (trashPanel.opened) trashPanel.read()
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
    onDagOpenChanged: { refreshDag(); typst.tidy() }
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
    onCanvasOpenChanged: {
        rested.restart()
        if (!canvasOpen) { spaceDagOpen = false; typst.tidy() }
    }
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

    // Each set_handle re-announces presence to the space: once typing pauses.
    Timer {
        id: handleTimer
        interval: 600
        onTriggered: if (d.ready && d.hydrated) hub.setHandle(root.whole.handle)
    }
    Connections { target: root.whole; function onHandleChanged() { handleTimer.restart() } }
    Component.onCompleted: { sidebarOpen = seat === 0 && whole.listed; if (d.ready) d.hydrate() }


    // Where the user was: rejoined on launch, and a joined space opens its
    // last page (or its first) instead of an empty canvas.
    property bool restorePage: false
    onRestorePageChanged: if (!restorePage && active && joinedSpace !== "") Qt.callLater(whole.putBeside)
    // Told before the page the backend opens is.
    property string wasAt: whole.lastPage
    onJoinedSpaceChanged: {
        if (joinedSpace === "") canvasOpen = false
        trail.forget()
        maps.knownPages = ({})
        joinedAt = Date.now()
        queueAnnounce("", 0)
        if (joinedSpace !== "") {
            if (joinedSpace !== whole.lastSpace) {
                whole.lastPage = wasAt = ""
                if (!from) from = whole.placeIn(joinedSpace)
            } else if (active && !from) from = whole.placeIn(joinedSpace)
            whole.lastSpace = joinedSpace
            restorePage = true
            Qt.callLater(maybeRestorePage)
            Qt.callLater(takeKeys)
        }
    }
    // What was looked at is come back to after a restart, a page as far down as it was read.
    Timer { id: rested; interval: 600; onTriggered: if (root.active && root.joinedSpace !== "" && !root.restorePage) {
        root.whole.keepPlace(trail.here())
        if (root.currentPage !== "") root.whole.lastPage = root.currentPage
    } }
    onActiveChanged: rested.restart()
    Connections {
        target: canvasView
        function onZoomChanged() { rested.restart() }
        function onTxChanged() { rested.restart() }
        function onTyChanged() { rested.restart() }
        function onActiveChanged() { rested.restart() }
    }
    Connections { target: docScroll.contentItem; function onContentYChanged() { rested.restart() } }
    // Not one that is deleted since, or has become a board.
    function mayRead(obj) {
        for (var i = 0; i < pageProbe.count; i++) if (pageProbe.itemAt(i).modelData.obj === obj) return !isBoard(pageProbe.itemAt(i).modelData)
        return false
    }
    function maybeRestorePage() {
        if (!restorePage || joinedSpace === "" || pageProbe.count === 0)
            return
        if (from && from.page && !mayRead(from.page)) from = null
        var at = whole.lastCaret.split(" ")
        if (wasAt !== "" && at.length === 2 && !maps.carets[wasAt]) maps.carets[wasAt] = { obj: at[0], pos: Number(at[1]) }
        if (from) {
            var to = from
            from = null
            wasAt = ""
            restorePage = false
            var mine = active
            trail.show(to)
            trail.begin()
            if (active && !mine) whole.across()
            return
        }
        // The backend opens the first page there is.
        if (currentPage !== "" && wasAt !== "" && wasAt !== currentPage) {
            for (var k = 0; k < pageProbe.count; k++) if (pageProbe.itemAt(k).modelData.obj === wasAt) {
                var last = wasAt
                wasAt = ""
                trail.going = true
                entering = true
                hub.openPage(last)
                trail.going = false
                return
            }
        }
        wasAt = ""
        // The backend reopened a board (a page with pages under it): show it on the canvas.
        if (currentPage !== "") {
            restorePage = false
            if (active) whole.lastPage = currentPage
            noteOpened(currentPage)
            for (var j = 0; j < pageProbe.count; j++)
                if (pageProbe.itemAt(j).modelData.parent === currentPage || pageProbe.itemAt(j).modelData.obj === currentPage && isBoard(pageProbe.itemAt(j).modelData)) { Qt.callLater(function() { zoomOutToCanvas(); trail.forget() }); return }
            Qt.callLater(goOn)
            return
        }
        restorePage = false
        // The last page, else the first one: a document (no pages under it) either way,
        // since a board opens as the canvas, not as an empty page.
        var pick = "", parents = {}, i
        for (i = 0; i < pageProbe.count; i++) parents[pageProbe.itemAt(i).modelData.parent] = true
        for (i = 0; i < pageProbe.count; i++) {
            var row = pageProbe.itemAt(i).modelData
            if (isBoard(row)) continue
            if (row.obj === whole.lastPage && !parents[row.obj]) { pick = row.obj; break }
            if (pick === "" && !parents[row.obj] && row.kind !== "formatting") pick = row.obj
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
    // The backend replica and the page list, from the host's `logos` bridge.
    QtObject {
        id: d
        readonly property bool bridged: typeof logos !== "undefined" && !!logos
        // Basecamp 0.4.x (bc04/): no logosd. Its bridge has no streamUpload; the backend is
        // the app's own module, `nool`, which hosts Nool's modules and says when they
        // are up (hostReady). The surface is otherwise the same.
        readonly property bool bc04: bridged && typeof logos.streamUpload !== "function"
        readonly property string moduleName: bc04 ? "nool" : "nool_backend"
        readonly property var first: bridged ? logos.module(moduleName) : null
        readonly property var backend: root.seat === 0 ? first : secondSession.item
        readonly property var pages: bridged && root.seat === 0 ? logos.model(moduleName, "pages", true) : null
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
                // By its id alone: a mere name would make a new, empty space of that name.
                if (root.joinedSpace === "" && root.whole.lastSpace.includes("~"))
                    hub.joinSpace(root.whole.lastSpace, root.from && root.from.page ? { page: root.from.page } : {})
            })
            hub.setHandle(root.whole.handle)
        }
    }
    Loader {
        id: secondSession
        active: root.seat > 0 && d.first !== null
        sourceComponent: Component { Beside { first: d.first } }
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
            // Its own binding may have been first.
            if (up === d.ready && up === d.hydrated)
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
    Hub { id: hub; view: root }
    readonly property alias typst: typst
    Typst {
        id: typst
        view: root
        column: blocksHost.width
        margin: docColumn.x - 40
        beyond: docScroll.width - docColumn.x - docColumn.width
    }
    Faces { id: faces; view: root }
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
        whole.commentsShut = commentsWait = false
        commentArmedAt = Date.now()
        commentCatcher.forceActiveFocus()
    }
    // Focus left a reply field: a rebuild hands it straight to the new card
    // (so it's back by now); anything else means the user moved on.
    function dropReplyFocusIfGone() {
        var f = root.Window.activeFocusItem
        if (f && f.objectName === "replyField") return
        replyFocusTag = ""
        var begun = newComment !== "" && unsent.indexOf(newComment) < 0 ? unsent.concat([newComment]) : unsent
        unsent = begun.filter(function(tag) {
            if (!plainList(comments).some(function(c) { return c.tag === tag && !c.resolved && c.messages.length === 0 })) return false
            if ((root.maps.replyDrafts[tag] || "").trim()) return true
            // Nothing was said after all.
            hub.resolveComment(tag)
            return false
        })
        newComment = ""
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
            } else if ((event.key === Qt.Key_Return || event.key === Qt.Key_Enter) && (event.modifiers & Qt.ShiftModifier)) {
                root.commentBuffer += "\n"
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
            item.anyFile = typst.source
            item.open()
        }
    }
    Connections {
            target: imagePicker.item
            ignoreUnknownSignals: true
            function onPicked(url) {
                var l = root.leafAt(imagePicker.object)
                if (l && l.plainText() === "") root.filling = imagePicker.object
                root.insertFiles(imagePicker.object, [url])
            }
    }
    // Files that are to follow a block, or go into it if it is empty, one after another.
    property var filesDue: []
    function insertFiles(object, urls) {
        if (urls.length > 1 && !several) { several = true; hub.call("undo_group", { on: true }) }
        filesDue = filesDue.concat(urls.map(function(u, i) { return { object: object, url: String(u), next: i > 0 } }))
        if (!uploading) insertNext()
    }
    property bool several: false  // several, to be undone as one
    property string uploadingUrl: ""
    property string fileEnd: ""   // the last block that came of a file
    property var filesRefused: []
    function insertNext() {
        if (filesDue.length === 0) {
            if (several) { several = false; hub.call("undo_group", { on: false }) }
            fileEnd = ""
            return
        }
        var it = filesDue[0]
        // Behind the last block of the one before it.
        if (it.next && fileEnd !== "") it.object = fileEnd
        filesDue = filesDue.slice(1)
        uploadingUrl = it.url
        uploading = true
        hub.direct("upload_image", it,
                   null,  // under way: uploadFinished ends it
                   function(err) { if (root.uploading && root.uploadingUrl === it.url) root.inserted(err) })  // (told already, mostly)
    }
    function inserted(failure, last) {
        uploading = false
        if (last) fileEnd = last
        // The others are taken all the same.
        if (failure) filesRefused = filesRefused.concat([decodeURIComponent(uploadingUrl.split("/").pop()) + ": " + errText(failure)])
        if (filesDue.length === 0 && filesRefused.length > 0) {
            errorBar.show("not inserted. " + filesRefused.join("; "))
            filesRefused = []
        }
        insertNext()
    }
    // Pictures, and data for a Typst document, dropped on the page from outside: the line shows
    // where they go.
    DropArea {
        id: dropped
        objectName: "fileDrop"
        anchors.fill: parent
        function files(drag) { return Array.prototype.filter.call(drag.urls, function(u) { return /^file:/.test(String(u)) }) }
        // After `object`; `first`: before it, `last`: below all there is.
        function place(x, y) {
            var l = root.leafUnder(x, y), all = root.flatLeaves, top = root.leafOf(all[0].obj)
            if (!l && top && top.mapFromItem(root, x, y).y < 0) l = top
            if (!l) return { origin: "", edge: "", object: all[all.length - 1].obj, last: true }
            var i = root.leafIndex(l.object), above = l.mapFromItem(root, x, y).y < l.height / 2
            return { origin: l.origin, edge: above ? "top" : "bottom", object: above && i > 0 ? all[i - 1].obj : l.object, first: above && i === 0 }
        }
        function over(x, y) { var p = place(x, y); root.hoverDrop = p.origin !== "" ? { kind: "leaf", origin: p.origin, edge: p.edge } : null }
        // An empty block is filled by the first.
        function put(object, urls) {
            var l = root.leafAt(object), into = l && l.plainText() === ""
            // Seen from its top, however tall it is.
            root.moved = { obj: "", at: 0 }
            root.stands = { obj: object, at: Date.now() }
            root.filling = into && /\.(md|markdown|csv|tsv|json|ya?ml|toml|txt)$/i.test(String(urls[0])) ? object : ""
            root.insertFiles(object, urls)
        }
        // Below all there is, once the empty block for them is there.
        property var due: []
        property string into: ""   // the page they are for, if it is still to come
        // On the canvas they make a page, called as the first of them is.
        // What cannot be shown yet is said, by its name.
        function shown(urls) {
            var no = urls.filter(function(u) { return /\.(pdf|docx?|xlsx?|pptx?|odt|ods|pages|numbers|key|zip|heic|mov|mp4)$/i.test(String(u)) })
            if (no.length > 0) errorBar.show("not inserted. " + no.map(function(u) {
                return decodeURIComponent(String(u).split("/").pop()) + ": Nool cannot show ." + String(u).split(".").pop().toLowerCase() + " files yet"
            }).join("; "))
            return urls.filter(function(u) { return no.indexOf(u) < 0 })
        }
        function onCanvas(x, y, all) {
            var urls = shown(all)
            if (urls.length === 0) return
            var name = decodeURIComponent(String(urls[0]).split("/").pop()).replace(/\.[^.]*$/, ""), at = canvasView.mapFromItem(root, x, y)
            due = urls
            canvasView.newFor(at.x, at.y, name, function(obj) { dropped.into = obj; dropped.atEnd() })
        }
        readonly property string end: root.flatLeaves.length > 0 ? root.flatLeaves[root.flatLeaves.length - 1].obj : ""
        onEndChanged: atEnd()
        Connections { target: root; function onCurrentPageChanged() { Qt.callLater(dropped.atEnd) } }
        function atEnd() {
            if (into !== "" && into !== root.currentPage) return
            var l = due.length > 0 ? root.leafAt(end) : null, urls = due
            if (!l || l.plainText() !== "") return
            due = []
            into = ""
            put(end, urls)
        }
        function take(x, y, all) {
            var urls = shown(all)
            if (urls.length === 0) return
            var to = place(x, y), on = root.leafAt(to.object)
            if (on && on.plainText() !== "" && root.mayEdit()) {
                if (to.first) root.splitBlock(to.object, 0)  // the empty one above takes it
                else if (to.last) { hub.call("add_block_at_end", {}, function() { dropped.due = urls; dropped.atEnd() }); return }
            }
            put(to.object, urls)
        }
        onEntered: function(drag) { drag.accepted = d.ready && d.bc04 && (canvasOpen || currentPage !== "") && files(drag).length > 0 }
        onPositionChanged: function(drag) { if (!canvasOpen) over(drag.x, drag.y) }
        onExited: root.hoverDrop = null
        onDropped: function(drop) {
            root.hoverDrop = null
            if (canvasOpen ? root.readOnly : root.pageReadOnly) { root.sayReadOnly(); return }
            if (canvasOpen) onCanvas(drop.x, drop.y, files(drop))
            else take(drop.x, drop.y, files(drop))
            drop.accept(Qt.CopyAction)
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
        var mine = root.maps.lastEditSeq[object] || 0
        return mine === 0 || (auth ? (auth.seq || 0) : 0) >= mine
    }
    // The editor of `object` shows the text of this version: its edits from
    // here on count in it (hub.based).
    function took(object, rev) { root.maps.tookRev[object] = rev || 0 }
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
            root.inserted(ev && ev.failure, ev && ev.last)
        }
        function onOriginalReady(ev) { root.showOriginal(ev.artifact, ev.data_url) }
        function onOriginalMissing(ev) { root.maps.originals[ev.artifact] = undefined }
    }
    // Only for a picture this page still shows: the cache empties with the page.
    function showOriginal(artifact, dataUrl) {
        if (root.maps.originals[artifact] !== "asked")
            return
        var url = pictures.take(dataUrl)
        if (url === "")
            return
        var preview = root.maps.imageCache[artifact]
        root.maps.originals[artifact] = "shown"
        root.maps.imageCache[artifact] = url
        imageCacheRev++
        pictures.drop(preview)
    }
    readonly property Pictures pictures: whole.pictures
    function forgetOne() { return typst.forgetOne() || faces.forgetOne() }
    // Embed atoms render as sized transparent images.
    readonly property string blankImage: pictures.take(KbText.BLANK_PNG)

    readonly property string hubStatus: d.backend ? d.backend.hubStatus : "stopped"
    readonly property string joinedSpace: d.backend ? d.backend.spaceId : ""
    // A space is its name and an id, and one with a list its channel: only between two of one name
    // does the rest matter.
    function spaceName(space, among) {
        var parts = space.split("~"), name = parts[0]
        var twice = (among || []).some(function(s) { return s !== space && s.split("~")[0] === name })
        return twice ? name + " " + parts[parts.length - 1].slice(0, 4) : name
    }
    readonly property string currentPage: d.backend ? d.backend.currentPage : ""
    readonly property var comments: (d.ready && d.backend && d.backend.comments) || []
    property var openWere: []
    property var resolved: ({})
    // Those beside the page: what is open, and, when they are asked for, what is resolved. One in which
    // nothing is said yet is only for whom is about to.
    property var stayed: ({})
    readonly property bool commentsShut: whole.commentsShut || commentsWait
    // Who was writing in one is back on the page.
    onCommentsShutChanged: {
        var it = root.Window.activeFocusItem
        if (commentsShut && it && it.objectName === "replyField") { leaveWriting(); takeKeys() }
    }
    property bool commentsWait: false  // on this page, until they are asked for
    property string threadLit: ""  // the one that is pointed at
    property bool showResolved: false
    property string newComment: ""
    property var unsent: []        // those begun here and not said yet
    readonly property int resolvedCount: plainList(comments).filter(function(c) { return c.resolved }).length
    readonly property var threads: plainList(comments).filter(function(c) {
        return c.resolved ? showResolved || stayed[c.tag] : c.messages.length > 0 || c.tag === newComment || unsent.indexOf(c.tag) >= 0
    })
    readonly property var threadTags: { var on = {}; threads.forEach(function(c) { if (!c.resolved) on[c.tag] = true }); return on }
    // The one with this tag, beside the page; "" for none. Not at once, where the page makes room for
    // it: the click may be the first of two.
    property string threadAsked: ""
    function showThread(tag) {
        threadLit = threadAsked = tag
        if (tag !== "" && commentsShut) opening.restart()
        else opening.stop()
    }
    Timer { id: opening; interval: 250; onTriggered: whole.commentsShut = commentsWait = false }
    // They come back, or those that are resolved are there too, if there is nothing else to show.
    function askComments() {
        var open = comments.length > resolvedCount
        showResolved = commentsShut || !open ? !open : !showResolved
        whole.commentsShut = commentsWait = false
    }
    onCommentsChanged: {
        var all = plainList(comments), stay = {}
        var mine = all.filter(claimsNewComment)[0]
        if (mine) newComment = mine.tag
        // One that somebody else resolves stays to be read, until the page is left.
        all.forEach(function(c) {
            if (c.resolved && (stayed[c.tag] || !resolved[c.tag] && openWere.indexOf(c.tag) >= 0)) stay[c.tag] = true
        })
        stayed = stay
        // The first, by somebody else, is told above the page: it does not take room from who writes there.
        if (openWere.length === 0 && all.length > resolvedCount && newComment === "" && !showResolved && Date.now() - pageOpenedAt > 1500 && caretBlock()) commentsWait = true
        openWere = all.filter(function(c) { return !c.resolved }).map(function(c) { return c.tag })
    }

    // ── presence (live peers; ephemeral, delivery-layer) ──────────────────
    readonly property var presence: (d.ready && d.backend && d.backend.presence) || []
    // The open space is still arriving from a peer.
    readonly property bool catchingUp: !!(d.ready && d.backend && d.backend.catchingUp)
    // The space has an editor list, and this Nool is not on it.
    readonly property bool readOnly: !!(d.ready && d.backend && d.backend.readOnly)
    // And a key that this Nool was not given yet.
    readonly property bool locked: !!(d.ready && d.backend && d.backend.locked)
    readonly property string pageName: (d.backend && d.backend.pageTitle) || ""
    readonly property int asking: d.ready && d.backend ? Number(d.backend.asking || 0) : 0
    // The version of the open document that is shown; "" is the draft, the one that is written in.
    property var shownCommit: null
    readonly property string shownVersion: (d.ready && d.backend && d.backend.shownVersion) || ""
    readonly property var review: (d.ready && d.backend && d.backend.review) || ({ draft: true, commits: 0 })
    // The open page is in the trash: who put it there, and when.
    readonly property var trashed: (d.ready && d.backend && d.backend.trashed) || ({ on: false, author: "", at_ms: 0 })
    readonly property bool pageReadOnly: readOnly || shownVersion !== "" || trashed.on
    function sayReadOnly() {
        toast.show(readOnly ? (locked ? "this space is not open to you yet: see its people page" : "you can read this space, not change it: ask on its people page")
                 : trashed.on ? (trashed.author || "someone") + " deleted this page — put it back to change it"
                 : "this is a committed version — go back to the draft to change it", th.amber)
    }
    function putBack(page, title, onOk, onErr) {
        hub.call("put_back", { page: page }, function() {
            toast.show("“" + (title || "untitled") + "” is back", th.accent)
            if (onOk) onOk()
        }, onErr)
    }
    function putBackThis() { putBack(currentPage, d.backend.pageTitle, null, function(e) { reportError(errText(e)) }) }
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
        return th.dimmer  // who it was is not known yet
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
        var a = root.maps.blockAuthority[leaves[0].obj]
        return (a ? a.text : leaves[0].text || "") === ""
    }

    // Where we are, for the others in the space: the open document (and the caret, once
    // placed), or no document while the canvas shows. Said on arriving, on moving between
    // documents, and as the caret moves; the hub decides how often the network hears it.
    property string announceBlock: ""
    property int announceCaret: 0
    property string announceObject: ""
    readonly property string announcePage: canvasOpen ? "" : currentPage
    onAnnouncePageChanged: queueAnnounce("", 0)
    function queueAnnounce(block, caret, object) {
        announceBlock = block
        announceCaret = caret
        announceObject = object || ""
        if (!announceTimer.running) announceTimer.start()
    }
    Timer {
        id: announceTimer
        interval: 400
        onTriggered: {
            if (root.joinedSpace === "") return
            // The hub has to have the text the caret is in.
            if (hub.inflight || hub.queue.length > 0) { start(); return }
            hub.announcePresence(root.announcePage, root.announceBlock, root.announceCaret, root.announceObject)
        }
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
        touched.forEach(function(o) { root.maps.lastEditSeq[o] = op.seq })
        hub.call(method, args, null, function() { root.refused(args) })
    }
    // Where no text has the keyboard (a picture, or nothing).
    Shortcut {
        sequences: [StandardKey.Undo]
        enabled: root.active && !root.canvasOpen && !root.spaceDagOpen && root.currentPage !== ""
        onActivated: root.undo(false)
    }
    Shortcut {
        sequences: [StandardKey.Redo]
        enabled: root.active && !root.canvasOpen && !root.spaceDagOpen && root.currentPage !== ""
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
            // The block that is written in, when the press is beside it. Not in the margin of
            // definitions, which are read while writing.
            property Item left: null
            function beside(leaf) {
                var p = leaf.mapFromItem(root, at().x, at().y)
                if (p.x < 0) return !typst.source || p.x < -32 && p.x > -leaf.defs.inset
                if (leaf.onButtons) return false
                return p.x > leaf.width || p.y < 0 || p.y > leaf.height
            }
            onActiveChanged: {
                if (active) {
                    var leaf = root.caretBlock()
                    left = leaf && beside(leaf) ? leaf : null
                    picked.press(at().x, at().y, (point.modifiers & Qt.ShiftModifier) !== 0)
                }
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
    // A page that has become shorter has no more to scroll to.
    Connections {
        target: docScroll.contentItem
        property real tall: 0
        function onContentHeightChanged() { tall = docScroll.contentItem.contentHeight; Qt.callLater(root.stayOnPage) }
        // (It is moved up to its end before it says that it is shorter: that is no scrolling.)
        function onContentYChanged() { if (root.keeping || docScroll.contentItem.contentHeight !== tall) return; root.held = null; root.arrived = 0; if (docScroll.contentItem.moving) holding.restart(); else Qt.callLater(root.hold) }
    }
    // What is under the eye stays there when something above it grows or goes, here, on the other
    // side or by a peer: the block with the caret, if it is on the screen, or else the topmost.
    property double fromTop: 0  // when it was changed as a whole, from its top
    property var held: null      // [{ obj, y }], the first of these that is still there
    property var moved: ({ obj: "", at: 0 })  // what was dropped last
    property var stands: ({ obj: "", at: 0 }) // what is written into or below now
    onCaretInChanged: { writeAhead(); hold() }
    // Not while the page is still growing: it is looked at once that is over.
    Timer { id: holding; interval: 80; onTriggered: { root.keep(); root.hold() } }
    function hold() {
        var f = docScroll.contentItem
        if (holding.running) return
        held = null
        if (canvasOpen || dagOpen || !f || Date.now() - fromTop < 3000) return
        function at(l) { return l && !l.hidden && l.parent !== leafStash ? l.mapToItem(docScroll, 0, 0).y : NaN }
        // What was just dropped is on its way.
        function seen(l) { var y = at(l); return !!l && !(l.object === moved.obj && Date.now() - moved.at < 1000) && y + l.height > 0 && y <= f.height }
        var l = Date.now() - stands.at < 5000 && leafOf(stands.obj) || caretBlock()
        // At the top of the page one sees what comes there.
        for (var i = 0; f.contentY > 0 && !seen(l) && i < flatLeaves.length; i++) l = leafOf(flatLeaves[i].obj)
        if (!seen(l)) return
        // And what comes after it, for when it is that which goes.
        held = [{ obj: l.object, y: at(l) }]
        for (i = leafIndex(l.object) + 1; i > 0 && i < flatLeaves.length && seen(leafOf(flatLeaves[i].obj)); i++)
            held.push({ obj: flatLeaves[i].obj, y: at(leafOf(flatLeaves[i].obj)) })
    }
    // Scrolls what is held back to where it was, as far as the page goes.
    function keep() {
        var f = docScroll.contentItem, by = 0
        if (!f || f.moving) return
        if (held) held.some(function(h) {
            var l = leafOf(h.obj)
            if (leafIndex(h.obj) < 0) return false
            // (One that is only on its way to its place is waited for.)
            if (l && !l.hidden && l.parent !== leafStash) by = l.mapToItem(docScroll, 0, 0).y - h.y
            return true
        })
        keeping = true
        f.contentY = Math.max(0, Math.min(f.contentHeight - f.height, f.contentY + (Math.abs(by) > 0.5 ? by : 0)))
        keeping = false
    }
    function stayOnPage() {
        var f = docScroll.contentItem
        keep()
        // Just arrived: the caret comes into view as the page gets its size.
        var here = Date.now() - arrived < 5000 && !f.moving ? caretBlock() : null, was = f.contentY
        keeping = true
        if (here) revealRect(here.ground, here.ground.positionToRectangle(here.caretPos()))
        keeping = false
        if (f.contentY !== was) held = null
        holding.restart()
    }
    // The page is in the trash: said above it, and here as long as that is scrolled away.
    Rectangle {
        objectName: "trashedPill"
        parent: docScroll
        visible: root.trashed.on && !root.canvasOpen && !!docScroll.contentItem && docScroll.contentItem.contentY > 40
        z: 900
        x: docColumn.x - 10; y: 12
        width: pillRow.width + 20; height: 28; radius: 6
        color: root.th.bg
        border.color: root.th.border
        Row {
            id: pillRow
            x: 10; anchors.verticalCenter: parent.verticalCenter
            spacing: 12
            Label { textFormat: Text.PlainText; text: (root.trashed.author || "someone") + " deleted this page"; color: root.th.text; font.family: root.proseFont; font.pixelSize: 12 }
            Label {
                visible: !root.readOnly
                text: "put it back"
                color: pillArea.containsMouse ? root.th.text : root.th.accent
                font.family: root.proseFont; font.pixelSize: 12
                MouseArea { id: pillArea; anchors.fill: parent; anchors.margins: -6; hoverEnabled: true; cursorShape: Qt.PointingHandCursor; onClicked: root.putBackThis() }
            }
        }
    }
    // What a Typst page is at, where the margin does not show it: that line is off the screen, or
    // there is no margin. A click goes to it.
    Rectangle {
        id: working
        objectName: "working"
        parent: docScroll
        readonly property var leaf: typst.at ? root.maps.leafRegistry[typst.at.object] || null : null
        readonly property bool seen: {
            var f = docScroll.contentItem, dep = [f.contentY, f.contentHeight]
            if (!leaf || !typst.roomy || !leaf.defs.visible) return false
            var y = leaf.mapToItem(docScroll, 0, leaf.defs.y + leaf.defs.doingY).y
            return y > 0 && y < docScroll.height - 17
        }
        readonly property bool on: typst.document && !root.canvasOpen && typst.status !== "" && !seen
        onOnChanged: if (on) late.restart(); else { late.stop(); shown = false }
        property bool shown: false
        Timer { id: late; interval: 350; onTriggered: working.shown = true }
        visible: on && shown
        z: 900
        x: typst.roomy ? docColumn.x - 28 - Math.min(320, typst.margin) - 6 : docColumn.x - 6
        y: typst.roomy ? 12 : docScroll.height - height - 12
        width: said.implicitWidth + 30
        height: 24
        radius: 6
        color: root.th.bg
        Parts.Wave { view: root; x: 2; y: 8; running: working.visible }
        Label {
            id: said
            x: 18
            width: Math.min(implicitWidth, 300)
            height: parent.height
            verticalAlignment: Text.AlignVCenter
            textFormat: Text.PlainText
            text: typst.status
            elide: Text.ElideMiddle
            color: root.th.dim
            font.family: "Menlo"; font.pixelSize: 11
        }
        MouseArea {
            anchors.fill: parent
            enabled: !!working.leaf && typst.roomy
            cursorShape: enabled ? Qt.PointingHandCursor : Qt.ArrowCursor
            onClicked: {
                var f = docScroll.contentItem, y = working.leaf.mapToItem(f.contentItem, 0, working.leaf.defs.y + working.leaf.defs.doingY).y
                f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), y - f.height / 3))
            }
        }
    }
    // Undoes the last thing done here in the page, whichever block it was in, or does it again:
    // the hub's to work out, as what peers have done since stays (nool-module, undo.rs). It comes
    // as a peer's changes do, with the caret (onFocusBlock) unless there has been typing since.
    property int undoing: 0
    property double undoneAt: -1
    // What was done in the list of pages since the last edit (`at`): undo is of that first.
    property var listed: ({ at: -1, done: 0, undone: 0 })
    function listChanged() { listed = { at: editSeq, done: (listed.at === editSeq ? listed.done : 0) + 1, undone: 0 } }
    function undoListed(redo) {
        if (listed.at !== editSeq || (redo ? listed.undone : listed.done) === 0) return false
        var by = redo ? 1 : -1, had = {}
        listed = { at: editSeq, done: listed.done + by, undone: listed.undone - by }
        findRows().forEach(function(r) { had[r.obj] = r.title })
        hub.call("undo", { redo: redo, canvas: true }, function(r) {
            if (!r || !r.did) { toast.show(r && r.overruled ? "that has been changed since: nothing was undone" : redo ? "nothing to redo" : "nothing to undo", root.th.faint); return }
            toast.show((redo ? "done again" : "taken back") + (had[r.node] ? ": “" + had[r.node] + "”" : ""), root.th.accent)
            // The open page was made there, and is gone.
            Qt.callLater(function() { if (currentPage === "") trail.goBack() })
            // Back out of the trash.
            if (r.node && !had[r.node]) Qt.callLater(function() { showFound(findRows().find(function(f) { return f.obj === r.node }) || { obj: r.node }) })
        })
        return true
    }
    function undo(redo) {
        if (!mayEdit() || undoListed(redo)) return
        titleField.commit()
        undoing++
        undoneAt = editSeq
        var over = function() { Qt.callLater(function() { root.undoing-- }) }
        hub.call("undo", { redo: redo, canvas: false }, function(r) {
            over()
            if (!r || !r.did) toast.show(r && r.overruled ? "that has been changed since: nothing was undone" : redo ? "nothing to redo" : "nothing to undo", root.th.faint)
            else if (r.node && root.undoneAt === root.editSeq && !(root.maps.leafRegistry[r.node] || { editorFocused: false }).editorFocused)
                root.landAt(r.node, 1e9)
        }, function(e) { over(); root.reportError(root.errText(e)) })
    }
    function mayEdit() {
        if (pageReadOnly) sayReadOnly()
        return d.ready && !pageReadOnly
    }
    function leafOf(object) {
        if (unbuilt && !root.maps.leafRegistry[object]) build(0)
        return root.maps.leafRegistry[object] || null
    }
    // Enter.
    function splitBlock(object, caret) {
        var l = leafOf(object)
        if (!l || !mayEdit()) return
        if (l.atEnd && caret === l.caretPos()) caret = l.plainText().length
        // On an empty list item it ends the list instead.
        if (l.listItem && l.plainText() === "") { setKind(object, ""); return }
        var all = l.content(), origin = Blocks.newOrigin()
        var node = Blocks.leaf(origin, Blocks.nextKind(l.blockKind), Blocks.slice(all, caret, all.text.length))
        var op = { do: "open", after: object, node: node }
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
    // Several, with text in them: what is pasted.
    function openBlocks(object, texts) {
        if (texts.length === 0 || !mayEdit()) return
        var blocks = texts.map(function(t) { return { origin: Blocks.newOrigin(), text: t } })
        var op = { do: "open", after: object, nodes: blocks.map(function(b) {
            return Blocks.leaf(b.origin, "", { text: b.text, spans: [{ text: b.text, marks: [] }], embeds: [] })
        }) }
        // New to everybody: there is no text of before for them to wait past.
        gesture("open_blocks", { after: object, blocks: blocks }, op, [])
        pageState.make(op)
    }
    // Backspace at a block's start: a list item turns plain, as do empty code and equations, a picture goes, text goes to the
    // end of the block above.
    function joinBlock(object) {
        var i = leafIndex(object), l = leafOf(object)
        if (!l || !mayEdit()) return
        if (l.listItem || l.isCodePanel && !l.isSource && l.plainText() === "") { setKind(object, ""); return }
        var above = i > 0 ? leafOf(flatLeaves[i - 1].obj) : null, all = l.content()
        var bare = all.text.split(Blocks.OBJ).join("") === ""
        if (l.typeset) {
            // Not into what is out of the document, nor what code makes: only to it.
            for (var j = i - 1; above && above.passed; ) above = --j >= 0 ? leafOf(flatLeaves[j].obj) : null
            if (above && !bare && (j < i - 1 || !above.isText || above.endsInCode() || Markup.beginsAlone(all.text) && above.plainText() !== "")) { focusBlockAt(above.object, 1e9); return }
        }
        if (bare && all.embeds.length > 0 || (!above || above.isFigure || l.typeset) && bare) {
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
        var all = l.content(), head = above.content(), op = { do: "close", obj: object }
        var args = hub.based({ object: object })
        args.into = above.object
        args.into_base = root.maps.tookRev[above.object]
        if (args.into_base === undefined) delete args.into_base
        gesture("join_block", args, op, [above.object])
        above.setContent(Blocks.concat(head, all))
        focusBlockAt(above.object, head.text.length)
        pageState.make(op)
    }
    // For a selection (PageSelection.qml).
    readonly property bool pressing: pagePress.active
    function together(f) { hub.together(f) }
    function markRanges(ranges, kind, value) {
        if (ranges.length > 0) hub.together(function() { hub.markRanges(ranges, kind, value) }, ranges.length > 1)
    }
    function pasteAt(object, pos, md) { hub.pasteMarkdown(object, pos, md) }
    // Scrolls so that a place in `item`, `y` down, is near the top.
    function revealTop(item, y) {
        var f = docScroll.contentItem, at = item.mapToItem(f.contentItem, 0, y).y
        f.contentY = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), at - 60))
    }
    function deleteBlocks(objects) {
        var op = { do: "close", objs: objects }
        gesture("delete_blocks", { objects: objects, bases: objects.map(function(o) { return root.maps.tookRev[o] || 0 }) }, op, [])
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
    function leafAt(object) { return root.maps.leafRegistry[object] || null }
    // Where a selection from the caret begins.
    function caretAnchor() { var l = caretBlock(); return l ? { obj: l.object, pos: l.selectionAnchor() } : null }
    function revealAt(p) { var l = leafOf(p.obj); if (l) l.reveal(p.pos) }
    // The block at a place in the view, or the nearest to it.
    function leafNear(x, y) {
        var on = leafUnder(x, y), best = null, bd = 1e12
        if (on) return on
        for (var i = 0; i < flatLeaves.length; i++) {
            var l = root.maps.leafRegistry[flatLeaves[i].obj]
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
    // It hardly ever does: a block that is gone, or a hub that is. All it has not taken goes back,
    // and what was typed is typed again where it stood.
    property int refusals: 0        // a table's cells sync again on it
    property bool retyping: false
    // The page's blocks of text, and all they hold: a \0 between two.
    function textLeaves() { return flatLeaves.map(function(n) { return leafOf(n.obj) }).filter(function(l) { return l && !l.isFigure }) }
    function pageText() { return textLeaves().map(function(l) { return l.plainText() }).join("\0") }
    // `args`: what it refused; `again`: that was typed again already.
    function refused(args, again) {
        var shown = pageText(), caret = -1, from = 0
        textLeaves().forEach(function(l) {
            if (l.editorFocused) caret = from + l.caretPos()
            from += l.plainText().length + 1
        })
        // Not a table's cell, nor a block that went by itself.
        var here = {}
        flatLeaves.forEach(function(n) { here[n.obj] = true })
        pageState.pending.forEach(function(op) { Blocks.closed(op).forEach(function(o) { here[o] = true }) })
        var lost = [args].concat(hub.takeBack(function(j) {
            var o = j.args.object
            return j.method === "apply_block_edit" ? here[o] || o === args.object : j.args.seq !== undefined || j.method === "paste_markdown"
        }).map(function(j) { return j.args }))
        var away = lost.filter(function(a) { return a.inserted !== undefined && !here[a.object] })
        if (!again && !pageReadOnly) lost = lost.filter(function(a) { return away.indexOf(a) < 0 })
        else away = lost.splice(0)
        function all(list, key) { return list.map(function(a) { return a[key] || "" }).join("") }
        // The page as the hub has it.
        root.maps.lastEditSeq = {}
        hub.queue.forEach(function(j) { if (j.method === "apply_block_edit") root.maps.lastEditSeq[j.args.object] = j.args.seq })
        flatLeaves.forEach(function(n) { root.maps.blockAuthority[n.obj] = root.maps.said[n.obj] })
        pageState.takeBack()
        flatLeaves.forEach(function(n) {
            var l = leafOf(n.obj)
            l.auth = root.maps.blockAuthority[n.obj] = root.maps.said[n.obj]
            l.syncAuth()
        })
        refusals++
        errorBar.show("That didn't go through, so the page went back. What you typed is still here.")
        // Enter in the title opened a block to write in: there is the title.
        var first = lost.some(function(a) { return a.origin && !a.object && !a.after })
        retype(shown, all(lost, "inserted"), lost.reduce(function(n, a) { return n + (a.removed || 0) }, 0), caret, first)
        unsaved(all(away, "inserted") + all(lost, "md"))
    }
    // Makes the page read as `shown` again, where that is by `typed` and `cut` characters less.
    function retype(shown, typed, cut, caret, first) {
        var ls = textLeaves(), now = pageText()
        var chs = typed === "" && cut === 0 ? [] : KbText.pieces(now, shown)
        var gone = chs.reduce(function(n, c) { return n + now.substr(c.pos, c.removed).replace(/\0/g, "").length }, 0)
        retyping = true
        // From the last on, so that the places of the others stay.
        chs.reverse().forEach(function(c) {
            if (c.pos === 0 && first && typed !== "") {
                titleField.forceActiveFocus()
                titleField.insert(titleField.cursorPosition, c.inserted.replace(/\0/g, " ").trim())
                titleField.edited = true
                titleField.commit()
                caret = -1
                return
            }
            if (ls.length === 0) { unsaved(typed); return }
            // A new block's text goes under the one before it, not on top of the next.
            if (c.removed === 0 && c.pos > 0 && now[c.pos - 1] === "\0" && c.inserted.slice(-1) === "\0")
                c = { pos: c.pos - 1, removed: 0, inserted: "\0" + c.inserted.slice(0, -1) }
            var from = 0, put = c.inserted.replace(/\0/g, "\n")
            now.split("\0").forEach(function(t, i) {
                var a = Math.max(c.pos, from), to = from + t.length
                // What is there and was not is a peer's, unless as much was taken out here.
                var e = { pos: a - from, removed: gone > cut ? 0 : Math.max(0, Math.min(c.pos + c.removed, to) - a), inserted: a <= to ? put : "" }
                if (a <= to) put = ""
                if (e.removed > 0 || e.inserted !== "") ls[i].edit(e)
                from = to + 1
            })
        })
        retyping = false
        if (caret < 0) return
        caret = KbText.shift(KbText.diff(shown, pageText().replace(/\0/g, "\n")), caret)
        ls.some(function(l) {
            var n = l.plainText().length
            if (caret > n) { caret -= n + 1; return false }
            return focusBlockAt(l.object, caret)
        })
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
    // The keyboard goes back to where the caret is, and the page is not taken there.
    function stayPut() { keepScroll = true; putting.restart() }
    Timer { id: putting; interval: 60; onTriggered: root.keepScroll = false }
    // The block last dropped, until the hub puts the caret in it: it is under the
    // pointer, so the page stays where it is.
    property string droppedObj: ""
    // New rows have no place until the next frame: a caret in one reads as at the
    // page's top, and following it went there.
    property var revealLater: null
    property bool keeping: false  // the page is scrolled for that
    property double arrived: 0   // when: those above it have their size only later still
    FrameAnimation {
        id: placing
        onTriggered: if (currentFrame >= 2) {
            stop()
            var ed = root.revealLater
            root.revealLater = null
            // (What is written on the page it makes is drawn by another than has the keys.)
            var on = root.caretBlock()
            if (ed && (ed.activeFocus || on && on.ground === ed)) root.revealCaret(ed)
            if (ed) root.arrived = Date.now()
            root.hold()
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
    onUnbuiltChanged: buildOn()
    function buildOn() { if (unbuilt) Qt.callLater(buildMore) }
    function buildMore() { if (unbuilt) { build(6); buildOn() } }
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
            stray(l0.object, root.maps.tookRev[l0.object] || 0, l0.caretPos())
            strayed.at = ""
            strayed.lost = d.ready && typeof d.backend.follow_caret === "function"
            if (strayed.lost) between.forceActiveFocus()
            pendingFocusRestore = now.length > 0 ? { obj: now[Math.max(0, Math.min(was, now.length - 1))].obj, caret: 1e9 } : null
        }
        placing.restart()
        nodeByOrigin = byOrigin
        Qt.callLater(picked.relaid)
        layoutRev++
        // First what left the page, so that none of it stands among the new blocks.
        for (var g = topSlots.count - 1; g >= 0; g--)
            if (!byOrigin[topSlots.get(g).key]) topSlots.remove(g)
        build(8)
        var live = {}
        var leaves = Blocks.leaves(layoutTree)  // `flatLeaves` may still be the last ones
        for (var i = 0; i < leaves.length; i++)
            live[leaves[i].obj] = true
        // Nor are those that wait for the hub to agree they are gone.
        pageState.pending.forEach(function(op) { Blocks.closed(op).forEach(function(o) { live[o] = true }) })
        ;[root.maps.blockAuthority, root.maps.said].forEach(function(m) { for (var o in m) if (!live[o]) m[o] = undefined })
        // Slots that were rebuilt can cost the editor its focus; give it back, unless
        // the caret has gone elsewhere since.
        if (pendingFocusRestore)
            Qt.callLater(function() {
                var f = root.pendingFocusRestore
                root.pendingFocusRestore = null
                if (!f) return
                // A block that became a picture has a hidden editor: the picture takes over.
                var l = root.maps.leafRegistry[f.obj]
                if (!(l && l.isImageBlock && l.editorFocused) && !root.focusIsLost()) return
                root.keepScroll = true
                root.focusBlockAt(f.obj, f.caret)
                root.keepScroll = false
                root.strayedTo()
            })
        if (strayed) Qt.callLater(followCaret)
    }
    // Somebody split the block the caret was in, or joined it to another: the hub knows where the
    // text before the caret went, and takes what is written on here after it. Its word on the texts
    // and on the blocks comes in any order, so it is asked again on each, until the caret goes there,
    // or is moved. { object, base, caret: where it was; at, pos: where it is until then }
    property var strayed: null
    function stray(object, base, caret) {
        // From where it was, unless more was written on from there: somebody may have carried that off too.
        if (strayed && !strayed.on && strayed.at === object && strayed.pos === caret && Date.now() < strayed.since + 1000) return
        strayed = { object: object, base: base, caret: caret, at: "", pos: 0, asked: 0, since: Date.now(), until: Date.now() + 3000 }
    }
    // Where the block went nobody knows yet, and the caret is in another till then, in which nothing
    // is to be written: what is typed waits for that. Whether it does.
    property string waiting: ""
    function waits(event) {
        if (!strayed || !strayed.lost) return false
        if (event.key === Qt.Key_Backspace && waiting !== "") { waiting = waiting.slice(0, -1); return true }
        if (event.text === "" || event.text < " " || event.text === "\u007f" || event.modifiers & (Qt.ControlModifier | Qt.AltModifier | Qt.MetaModifier)) { typeWaiting(); return false }
        waiting += event.text
        if (!unwait.running) unwait.start()
        return true
    }
    function typeWaiting() {
        var t = waiting, on = caretBlock()
        unwait.stop()
        waiting = ""
        if (strayed) strayed.lost = false
        if (t !== "" && on) on.edit({ pos: on.caretPos(), removed: 0, inserted: t })
    }
    // Has the keys while no block does.
    Item { id: between; Keys.onPressed: function(event) { event.accepted = root.waits(event) } }
    Timer { id: unwait; interval: 1500; onTriggered: root.typeWaiting() }
    Timer { id: askAgain; interval: 60; onTriggered: root.followCaret() }
    function strayedTo() {
        var on = caretBlock()
        if (!strayed || !on) return
        strayed.at = on.object
        strayed.pos = on.caretPos()
        Qt.callLater(followCaret)
    }
    // Writing on is no moving of it.
    function strayOn(object, pos, removed, inserted) {
        var s = strayed
        if (!s) return
        if (s.at !== object || s.pos !== pos || removed > 0) { strayed = null; return }
        s.pos += inserted.length
        s.on = true
        s.until = Date.now() + 3000
    }
    function followCaret() {
        var s = strayed, on = caretBlock()
        if (!s || !s.at || s.asked) return
        if (Date.now() > s.until || !on || on.object !== s.at || on.caretPos() !== s.pos || on.selectionAnchor() !== s.pos) { strayed = null; return }
        var seq = s.asked = editSeq
        hub.call("follow_caret", { object: s.object, base: s.base, caret: s.caret }, function(r) {
            s.asked = 0
            if (strayed !== s || !r) return
            // Two wrote the same where it stood, or in several places at once: where it is the hub tells.
            if (!r.object && !s.on && s.at === s.object && editSeq === seq && r.caret !== undefined && r.rev && root.maps.tookRev[s.object] === r.rev && (on = caretBlock()) && on.object === s.at && on.caretPos() === s.pos && r.caret !== s.pos) {
                on.moveTo(r.caret)
                s.pos = r.caret
            }
            if (!r.object && s.twin && root.maps.tookRev[s.object] === r.rev) { strayed = null; return }
            s.base = r.now || s.base
            // Nowhere: it was not carried off, or the word of that is still to come.
            // Nor was it by now: from here on it goes with what has been written since.
            if (!r.object && s.on && s.at === s.object) { s.base = root.maps.tookRev[s.object] || s.base; s.caret = s.pos }
            if (!r.object) { if (s.lost && Date.now() > s.since + 150) typeWaiting(); else if (s.lost) askAgain.start(); return }
            var to = leafOf(r.object)
            if (editSeq !== seq) followCaret()   // more was written meanwhile
            // Once the text it counts in is here, whose coming asks again.
            else if (to && (!r.rev || root.maps.tookRev[r.object] === r.rev) && to.plainText().length >= r.caret && (on = caretBlock()) && on.object === s.at && on.caretPos() === s.pos) {
                strayed = null
                keepScroll = true
                focusBlockAt(r.object, r.caret)
                keepScroll = false
                typeWaiting()
            }
        }, function() { s.asked = 0 })
    }
    function caretBlock() {
        for (var o in root.maps.leafPool) {
            var l = root.maps.leafPool[o]
            if (l && l.editorFocused) return l
        }
        return null
    }
    // Nothing that takes keys has the focus: not a block (a picture's has no caret), a
    // field or the finder.
    function focusIsLost() {
        for (var o in root.maps.leafPool)
            if (root.maps.leafPool[o] && root.maps.leafPool[o].activeFocus) return false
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
        var l = root.maps.leafPool[node.origin]
        if (!l) {
            l = leafComp.createObject(leafStash, { node: node })
            root.maps.leafPool[node.origin] = l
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
        if (toEnter && flatLeaves.length > 0) Qt.callLater(goOn)
        var live = {}
        for (var i = 0; i < flatLeaves.length; i++)
            live[flatLeaves[i].origin] = true
        for (var o in root.maps.leafPool) {
            if (!live[o]) {
                var l = root.maps.leafPool[o]
                root.maps.leafPool[o] = undefined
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

    readonly property string firstObj: flatLeaves.length > 0 ? flatLeaves[0].obj : ""
    readonly property bool oneLeaf: flatLeaves.length === 1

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
    readonly property FieldKeys fields: FieldKeys { view: root }
    TextEdit { id: clip; visible: false; textFormat: TextEdit.PlainText }
    function putOnClipboard(t) { clip.text = t; clip.selectAll(); clip.copy(); clip.text = "" }
    // `typst`: as it was written, if it was copied from a page here.
    function fromClipboard(typst) {
        clip.text = ""; clip.paste()
        var t = clip.text, own = whole.copied
        clip.text = ""
        return typst && own && own.shown === t ? own.typst : t
    }
    // `t` joins the last kill when that was the key before. Elsewhere, `typst` is but words.
    // `says`: as `Markup.bareText` has it.
    function kill(t, before, typst, says) {
        if (t === "") return
        if (emacsLast === "kill" && kills.length > 0)
            kills[0] = before ? t + kills[0] : kills[0] + t
        else {
            kills.unshift(t)
            if (kills.length > 60) kills.pop()
        }
        killAt = 0
        var shown = typst && Markup.bareText(kills[0], kills[0] === t ? says : null) || kills[0]
        putOnClipboard(shown)
        whole.copied = typst ? { shown: shown, typst: kills[0] } : null
    }
    // The caret to the leaf at `i`, on its first or last line, at the column kept.
    function landOnLeaf(i, last) {
        var n = flatLeaves[i]
        if (!n) return false
        if (unbuilt && !root.maps.leafRegistry[n.obj]) build(0)
        var l = root.maps.leafRegistry[n.obj]
        if (l) l.landAt(emacsX, last)
        return !!l
    }
    // The blocks there are, in the order of the page.
    function leaves() {
        return flatLeaves.map(function(n) { return root.maps.leafRegistry[n.obj] }).filter(function(l) { return !!l })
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
        if (unbuilt && !root.maps.leafRegistry[object]) build(0)
        var it = root.maps.leafRegistry[object]
        if (!it) return false
        it.focusAt(caret)
        return true
    }
    function focusNeighbor(object, delta, caret) {
        var i = leafIndex(object)
        if (i < 0) return false
        // Blocks out of the document are passed over.
        for (var t = flatLeaves[i += delta]; t; t = flatLeaves[i += delta]) {
            var l = leafOf(t.obj)
            if (l && !l.passed) return focusBlockAt(t.obj, caret)
            // Out of it for a mistake: there to be mended.
            if (l && l.told.length > 0) { l.open(); return focusBlockAt(t.obj, caret) }
        }
        return false
    }

    // The block being dragged by its handle ("" = no drag in flight).
    property string dragOrigin: ""
    property real dragFrom: 0
    // The block that has the pointer, or had it last while that is still beside it.
    property Item pointed: null
    // The page being dragged in the sidebar ("" = none).
    property string pageDragObj: ""
    // Current drop-hover target: {kind:"leaf",origin,edge} or
    // {kind:"page",obj,zone} — drives the indicator lines. QML's Drag/
    // DropArea machinery never saw our programmatically-moved ghost, so
    // targeting is manual hit-testing over the registries instead.
    property var hoverDrop: null

    // The block there, or the nearest to it, as between two there is a little room.
    function leafUnder(x, y) {
        var best = null, by = 10
        for (var o in root.maps.leafPool) {
            var l = root.maps.leafPool[o]
            if (!l || !l.parent || l.parent === leafStash)
                continue
            var pt = l.mapFromItem(root, x, y)
            // What is dragged above the first block is to be the first.
            if (dragOrigin !== "" && l.object === flatLeaves[0].obj) pt.y = Math.max(0, pt.y)
            // What is at the left has its handle out there.
            var out = l.mapToItem(blocksHost, 0, 0).x < 1 ? 44 : 0
            var off = Math.max(0, -pt.y, pt.y - l.height)
            if (pt.x >= -out && pt.x <= l.width && off < by) { best = l; by = off }
        }
        return best
    }
    // At an end of the window the page comes along. As the pages of a list do not.
    Timer {
        interval: 16
        repeat: true
        running: root.dragOrigin !== ""
        onTriggered: {
            var f = docScroll.contentItem, y = dragGhost.y - docScroll.mapToItem(root, 0, 0).y
            var by = y < 36 ? y - 36 : y > docScroll.height - 36 ? y - docScroll.height + 36 : 0
            var to = Math.max(0, Math.min(Math.max(0, f.contentHeight - f.height), f.contentY + Math.max(-14, Math.min(14, by / 3))))
            if (by === 0 || to === f.contentY) return
            f.contentY = to
            root.updateBlockDragHover(dragGhost.x, dragGhost.y)
        }
    }
    Shortcut { sequence: "Esc"; enabled: root.dragOrigin !== ""; onActivated: { root.dragOrigin = ""; root.hoverDrop = null } }
    function leafEdgeFor(l, x, y) {
        // Beside it is at its ends, and only once it has been taken sideways:
        // the handle is at the left end, and up and down from there is only that.
        var pt = l.mapFromItem(root, x, y), end = Math.min(l.width * 0.2, 90), it = l.pictureSpan(), by = Math.abs(x - dragFrom) > 60
        // Of a picture they are its own, however small it is.
        if (it && by && pt.x < it.x + it.w * 0.25) return "left"
        if (it && by && pt.x > it.x + it.w * 0.75) return "right"
        if (pt.x < Math.max(end, 90) && by) return "left"
        if (pt.x > l.width - end) return "right"
        return pt.y < l.height / 2 ? "top" : "bottom"
    }
    function updateBlockDragHover(x, y) {
        var l = leafUnder(x, y)
        hoverDrop = (l && l.origin !== dragOrigin && dragged.indexOf(l.origin) < 0)
                    ? { kind: "leaf", origin: l.origin, edge: leafEdgeFor(l, x, y) }
                    : null
    }
    // The blocks that go along: all that are chosen, if the one that is dragged is.
    property var dragged: []
    function finishBlockDrag(x, y) {
        var src = dragOrigin, all = dragged.length > 1 ? dragged : [src]
        dragged = []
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
        moved = { obj: droppedObj, at: Date.now() }
        hold()
        if (l ? all.indexOf(l.origin) >= 0 : !below) return
        // Beside each other, two pictures are as large as they were: of a half they take twice as much.
        var own = nodeByOrigin[src] ? leafOf(nodeByOrigin[src].obj) : null, halves = l && own && all.length === 1 && (edge === "left" || edge === "right") && alone(l) && alone(own) ? [l, own] : []
        hub.together(function() {
            halves.forEach(function(h) { h.halved() })
            all.forEach(function(one, i) {
                if (!l) hub.dropToEnd(one)  // below the last block, inside the document column
                else if (i === 0) hub.dropBlock(one, l.origin, edge)
                else hub.dropBlock(one, all[i - 1], "bottom")
            })
        }, all.length > 1 || halves.length > 0)
    }
    // A picture that has the page's width to itself.
    function alone(l) { return l.pictureSpan() !== null && l.width > blocksHost.width * 0.9 }
    function pageRowUnder(x, y) {
        var hit = null
        root.maps.pageRowRegistry.forEach(function(r) {
            if (hit || !r) return
            var pt = r.mapFromItem(root, x, y)
            if (pt.x >= 0 && pt.y >= 0 && pt.x <= r.width && pt.y <= r.height)
                hit = r
        })
        return hit
    }
    function updatePageDragHover(x, y) {
        var r = pageRowUnder(x, y)
        hoverDrop = r ? pageTree.dropAt(r, r.mapFromItem(root, x, y)) : null
    }
    function finishPageDrag(x, y) {
        updatePageDragHover(x, y)
        var src = pageDragObj, to = hoverDrop
        pageDragObj = ""
        hoverDrop = null
        if (src === "" || !d.ready)
            return
        if (to && to.target !== src) {
            if (to.zone === "into") pageTree.nowBoard(to.target)
            hub.dropPage(src, to.target, to.zone)
        }
    }

    // Content-addressed image cache: an artifact's bytes can never change
    // under its id. Entries hold SandboxImages budget (64 MB per app), so
    // they are released when the page changes; math renders are small and
    // stay.
    property int imageCacheRev: 0
    onCurrentPageChanged: {
        pageOpenedAt = Date.now()
        if (aheadOn !== "" && aheadOn !== currentPage) ahead = ""
        if (titleField.activeFocus) leaveWriting()
        Qt.callLater(trail.arrived)
        Qt.callLater(takeKeys)
        if (entering) Qt.callLater(enterPage)
        entering = false
        stayed = ({}); showResolved = commentsWait = false; newComment = ""; unsent = []
        // A caret in the page before would pass to a block of this one as its own goes.
        if (caretBlock()) leaveWriting()
        // Another page starts at its top, not where the last one was read to.
        if (docScroll.contentItem && docScroll.contentItem.contentY !== undefined) docScroll.contentItem.contentY = 0
        rested.restart()
        if (currentPage !== "") {
            if (wasAt !== "" && wasAt !== currentPage) { Qt.callLater(maybeRestorePage); return }
            if (active) whole.lastPage = currentPage
            noteOpened(currentPage)
            Qt.callLater(maybeRestorePage)
        }
        dropImages()
    }
    function dropImages() {
        for (var a in root.maps.imageCache) pictures.drop(root.maps.imageCache[a])
        root.maps.imageCache = {}
        root.maps.imagePending = {}
        root.maps.originals = {}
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
        if (tex.trim() === "" || root.maps.mathCache[key] || root.maps.mathPending[key])
            return
        root.maps.mathPending[key] = true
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

    // The plugin's host process has no QGuiApplication (no fonts for QPainter), but the QML scene
    // does: this canvas measures a formula, and a sheet made for it draws it, one at a time.
    // A sheet is never used again at another size: a canvas that was just resized may still paint at
    // its old size, and the formula comes out stretched or cut off.
    Canvas {
        id: mathCanvas
        x: -100000
        width: 4
        height: 4
        renderStrategy: Canvas.Immediate
        renderTarget: Canvas.Image
        property bool busy: false
        // Requests queued before the canvas could draw would wait for the
        // next request otherwise.
        onAvailableChanged: if (available) mathKickTimer.start()
        function kick() {
            var ctx = !busy && available && root.mathQueue.length > 0 ? getContext("2d") : null
            if (!ctx) return
            var job = root.mathQueue.shift(), size = job.display ? 40 : 30, layout
            try {
                layout = MathJS.layout(ctx, job.tex, size, job.display)
                // Wider than the page's column: set it smaller, so it fits.
                var most = 1400
                if (layout.w > most)
                    layout = MathJS.layout(ctx, job.tex, size * Math.max(0.4, most / layout.w), job.display)
            } catch (e) {
                console.warn("mathrender: layout failed for", job.tex, ":", e)
                root.maps.mathPending[job.key] = undefined
                mathKickTimer.start()
                return
            }
            busy = true
            mathSheet.createObject(root, { width: layout.w, height: layout.h, job: job, layout: layout })
        }
    }
    Component {
        id: mathSheet
        Canvas {
            id: sheet
            property var job
            property var layout
            property bool drawn: false
            x: -100000
            renderStrategy: Canvas.Immediate
            renderTarget: Canvas.Image
            onPaint: {
                var ctx = getContext("2d")
                ctx.clearRect(0, 0, width, height)
                ctx.fillStyle = job.ink
                layout.draw(ctx)
            }
            onPainted: {
                if (drawn) return
                drawn = true
                // Export on the next turn of the event loop: toDataURL() from
                // inside the paint path corrupts the context heap
                // (QQuickContext2D::flush double-free). The sandbox loads
                // neither files nor data: URLs; SandboxImages serves the PNG.
                Qt.callLater(function() {
                    var url = root.pictures.take(sheet.toDataURL("image/png"))
                    root.maps.mathPending[job.key] = undefined
                    if (url !== "") {
                        root.maps.mathCache[job.key] = { url: url, w: Math.ceil(layout.w / 2), h: Math.ceil(layout.h / 2), asc: layout.asc / 2 }
                        mathShow.start()
                    }
                    mathCanvas.busy = false
                    mathKickTimer.start()
                    sheet.destroy()
                })
            }
        }
    }

    // ── code-panel language menu ──────────────────────────────────────────
    LangMenu { id: langMenu; view: root }
    CellMenu { id: cellMenu; view: root }

    // ── slash menu (kb.js SLASH_ITEMS) ────────────────────────────────────
    SlashMenu { id: slashMenu; view: root }
    Hints { id: hints; view: root; anchors.fill: parent }
    Spelling { id: spelling; view: root }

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
    // The page that says how the others are typeset, if there is one.
    readonly property string formattingPage: {
        for (var i = 0; i < pageProbe.count; i++) {
            var p = pageProbe.itemAt(i)
            if (p && p.modelData.kind === "formatting") return p.modelData.obj
        }
        return ""
    }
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
    function visit(obj) {
        if (obj !== (trail.heading || currentPage)) { hub.openPage(obj); trail.resume(obj) }
        else trail.leave()
    }
    // Where a link leads: a page, or `<page>/<block>`.
    function goTo(link, beside) {
        var to = link.split("/")
        if (beside) { whole.onOther({ page: to[0], block: to[1] }); return }
        visit(to[0])
        if (to[1]) trail.seek(to[1])
    }
    // Scrolls to a block, once it is there.
    function bring(obj) {
        if (unbuilt && !root.maps.leafRegistry[obj]) build(0)
        var leaf = root.maps.leafRegistry[obj]
        if (leaf) revealTop(leaf, 0)
    }
    function leaveCanvasFor(obj, dag) {
        visit(obj)
        canvasOpen = false
        dagOpen = dag
        if (!dag) Qt.callLater(enterPage)
    }
    property bool entering: false  // the page on its way is to be written in
    function readPage(obj) {
        entering = obj !== currentPage
        visit(obj)
        dagOpen = false
        canvasOpen = false
        Qt.callLater(enterPage)
    }
    // The Typst page that was read last, or the first there is.
    function readLast() {
        var typsts = {}, first = ""
        for (var i = 0; i < pageProbe.count; i++) {
            var row = pageProbe.itemAt(i).modelData
            if (row.kind === "typst") { typsts[row.obj] = true; first = first || row.obj }
        }
        for (var j = trail.past.length - 1; j >= 0; j--) if (typsts[trail.past[j].page]) return trail.past[j].page
        return first || currentPage
    }
    function titleOf(obj) {
        for (var i = 0; i < pageProbe.count; i++)
            if (pageProbe.itemAt(i).modelData.obj === obj) return pageProbe.itemAt(i).modelData.title || "untitled"
        return ""
    }
    // A board shows on the canvas; a document opens, or with `onCanvas` shows as its card.
    function showFound(row, onCanvas) {
        if (!isBoard(row) && !onCanvas) {
            readPage(row.obj)
        } else if (canvasOpen) {
            spaceDagOpen = false
            canvasView.showDoc(row.obj)
        } else {
            trail.leave()
            dagOpen = false
            canvasOpen = true
            canvasView.arrive(row.obj)
        }
    }
    // The canvas as it was looked at (CanvasView.looking).
    function lookAgain(look) {
        dagOpen = false
        spaceDagOpen = false
        var from = canvasOpen ? "" : currentPage
        canvasOpen = true
        canvasView.lookAgain(look, from)
    }
    readonly property alias trail: trail
    Trail { id: trail; view: root }
    TapHandler { acceptedButtons: Qt.BackButton; onTapped: trail.goBack() }
    TapHandler { acceptedButtons: Qt.ForwardButton; onTapped: trail.goForward() }
    // Not the platform's keys for it: Backspace is one, in places.
    readonly property bool mac: Qt.platform.os === "osx"
    Shortcut { sequence: root.mac ? "Ctrl+[" : "Alt+Left"; enabled: root.active && trail.back; onActivated: trail.goBack() }
    Shortcut { sequence: root.mac ? "Ctrl+]" : "Alt+Right"; enabled: root.active && trail.forward; onActivated: trail.goForward() }
    PeoplePanel { id: peoplePanel; view: root }
    ReviewPanel { id: reviewPanel; view: root }
    TrashPanel { id: trashPanel; view: root }
    KeysPanel { id: keysPanel; view: root }
    AgentsPanel { id: agentsPanel; view: root }
    Finder { id: finder; view: root }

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
            // (one that covers our last edit); assign before bumping
            // authorityRev so re-evaluating bindings see the new record.
            var rev = root.authorityRev + 1
            var shown = root.maps.blockAuthority[ev.object]
            var said = root.maps.said[ev.object] = {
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
            // Older than a split or join shown here: the one to come covers it.
            if (shown && shown.ours && !ev.forced && !root.editCaughtUp(ev.object, ev)) return
            root.maps.blockAuthority[ev.object] = said
            root.authorityRev = rev
            var leaf = root.maps.leafRegistry[ev.object]
            if (leaf && leaf.node && leaf.node.obj === ev.object)
                leaf.auth = root.maps.blockAuthority[ev.object]
            if (root.strayed) Qt.callLater(root.followCaret)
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
    // The caret comes into view, now and as the page gets its size.
    function follow() { held = null; arrived = Date.now() }
    function landCaret() {
        if (awaited && unbuilt && !root.maps.leafRegistry[awaited.obj]) build(0)
        if (!awaited || !root.maps.leafRegistry[awaited.obj]) return
        var to = awaited
        awaited = null
        awaitedTimeout.stop()
        keepScroll = to.obj === droppedObj
        // Undoing a number that was set in the margin opens no code: the margin shows it.
        var l = root.maps.leafRegistry[to.obj]
        if (!(l.passed && undoneAt === editSeq)) focusBlockAt(to.obj, to.caret)
        // It is shown where it is, also once the page has its new size.
        if (!keepScroll) follow()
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

        SideBar { view: root; visible: root.whole.two; Layout.fillWidth: true }

        // ── workspace: sidebar + document + comments ──────────────────────
        Item {
            id: workspaceArea
            Layout.fillWidth: true
            Layout.fillHeight: true
            // Cmd+K, from the canvas or the page.
            Keys.onPressed: function(event) {
                // Tab would go to a button of the bar, and the keys with it.
                if (event.key === Qt.Key_Tab || event.key === Qt.Key_Backtab) { event.accepted = true; return }
                // C-x and what follows, where nothing is written.
                if (root.emacsKeys && !Emacs.isModifier(event.key)) {
                    var second = root.emacsPrefix, cmd = Emacs.command(event.key, event.modifiers, second)
                    root.emacsPrefix = cmd === "prefix"
                    if (root.emacsPrefix || root.whole.command(cmd)) { event.accepted = true; return }
                    if (second) {
                        event.accepted = true
                        if (cmd === "find") finder.ask(null)
                        else if (cmd === "undo") root.canvasOpen ? canvasView.undo(false) : root.undo(false)
                        return
                    }
                }
                var find = event.key === Qt.Key_F && event.modifiers === Qt.ControlModifier
                var ctl = root.emacsKeys && event.modifiers === Qt.MetaModifier
                if ((find || (ctl && (event.key === Qt.Key_S || event.key === Qt.Key_R))) && !root.dagOpen) {
                    event.accepted = true
                    if (root.canvasOpen) { finder.ask(null); return }
                    seeker.ask(event.key === Qt.Key_R ? -1 : 1, find)
                    return
                }
                if (event.key !== Qt.Key_K || !(event.modifiers & Qt.ControlModifier)) return
                event.accepted = true
                // With words of a Typst page chosen: the page they lead to.
                var leaf = root.canvasOpen ? null : root.caretBlock()
                finder.ask(leaf && leaf.typeset ? leaf.toLink() : null)
            }

            // Search in the page (Cmd+F, C-s): each key looks on from where it began.
            Seeker { id: seeker; view: root }

        CanvasView {
            id: canvasView
            objectName: "canvasView"
            anchors.fill: parent
            z: 2
            visible: root.canvasOpen
            active: root.canvasOpen && d.ready
            bare: root.whole.two
            ready: d.ready
            light: root.light
            proseFont: root.proseFont
            fields: root.fields
            hub: hub
            readOnly: root.readOnly
            locked: root.locked
            space: root.joinedSpace
            currentPage: root.currentPage
            pageRows: d.pagesView
            formatting: root.formattingPage
            presence: root.presence
            across: function(x, y) {
                var o = root.whole.other === root ? root.whole.side : root.whole.other
                if (!o || !o.canvasOpen) return null
                var p = o.canvasView.mapFromItem(canvasView, x, y)
                return p.x >= 0 && p.y >= 0 && p.x < o.canvasView.width && p.y < o.canvasView.height ? { cv: o.canvasView, x: p.x, y: p.y } : null
            }
            tintFor: function(name) { return root.peerTint(name) }
            whoIsIn: root.whoIsIn
            imageFor: function(artifact) { return root.maps.imageCache[artifact] || "" }
            imageRev: root.imageCacheRev
            faces: faces
            onOpenBeside: function(row) { root.whole.onOther({ found: row }) }
            onEnterDoc: function(obj) { root.visit(obj) }
            alone: !root.catchingUp && root.plainList(root.presence).length === 0
            onLeaving: trail.leave()
            onTypedAhead: function(event) { root.typeAhead(event) }
            onEditorReached: {
                root.canvasOpen = false
                root.enterPage()
                Qt.callLater(root.goOn)
            }
            onNotify: function(message) { toast.show(message, canvasView.accent) }
        }

        SpaceDagView {
            id: spaceDagView
            maps: root.maps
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
                    // From an earlier commit back to what one came from.
                    if (event.key === Qt.Key_Escape && root.dagOpen) dagView.back()
                    else if (event.key === Qt.Key_Escape && root.shownVersion !== "") hub.showVersion("")
                    else root.zoomOutToCanvas()
                }
                else if (root.currentPage === "" && !root.dagOpen && !root.readOnly && !event.modifiers
                         && [Qt.Key_Return, Qt.Key_Enter, Qt.Key_N].indexOf(event.key) >= 0) {
                    event.accepted = true
                    pageTree.make("", false)
                }
                else if ((event.key === Qt.Key_PageDown || event.key === Qt.Key_PageUp) && (event.modifiers & ~Qt.KeypadModifier) === 0 && !root.dagOpen) {
                    event.accepted = true
                    var f = docScroll.contentItem
                    f.contentY = Math.max(0, Math.min(f.contentHeight - f.height, f.contentY + (event.key === Qt.Key_PageDown ? 1 : -1) * (f.height - 48)))
                }
                // The page is there and its caret not yet.
                else if (Date.now() - root.pageOpenedAt < 1500 && !root.pageReadOnly && root.typeAhead(event)) event.accepted = true
            }
            // Narrow windows (half a laptop screen): the side columns give way
            // so the text keeps a readable measure; at full size nothing moves.
            readonly property bool narrow: width < 1000

            // ── page tree sidebar (a toggle: the canvas is the way around now) ──
            PageTree { id: pageTree; view: root }

            Rectangle { visible: root.sidebarOpen; width: 1; Layout.fillHeight: true; color: root.th.border }

            // ── document: title + recursive layout tree ──────────────────
            DagView {
                id: dagView
                onCloseRequested: { root.dagOpen = false; root.goOn() }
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

                // A click beside what is written leaves it, unless it went to another block.
                TapHandler {
                    parent: docScroll.contentItem
                    onTapped: if (pagePress.left && root.caretBlock() === pagePress.left) root.leaveWriting()
                }

                ScrollBar.vertical.policy: ScrollBar.AsNeeded
                ColumnLayout {
                    id: docColumn
                    // The text edge stays put: it is centred as if the comments
                    // rail were absent, and the width gives way instead.
                    readonly property real free: docScroll.width + (commentsRail.visible ? commentsRail.width + 1 : 0)
                    x: Math.max(workspace.narrow ? 24 : 48, (free - 720) / 2)
                    width: Math.max(200, Math.min(720, docScroll.width - x - (workspace.narrow ? 36 : 40)))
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
                            model: root.whole.two ? [] : root.parentTrail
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
                                            onClicked: root.showFound({ obj: parent.modelData.obj, parents: true }) }
                            }
                        }
                        Label {
                            id: escLabel
                            leftPadding: root.parentTrail.length > 0 ? 10 : 0
                            visible: root.joinedSpace !== "" && !root.whole.two
                            text: root.trashed.on ? "Esc to the boards" : "Esc back to the card"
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
                            visible: root.joinedSpace !== "" && !root.trashed.on
                            leftPadding: root.whole.two ? 0 : 14
                            textFormat: Text.PlainText
                            text: root.shownVersion !== "" && last && last.version !== root.shownVersion
                                  ? root.shownCommit && root.shownCommit.version === root.shownVersion ? "commit of " + reviewPanel.when(root.shownCommit.at_ms) + (root.shownCommit.note ? ": " + (root.shownCommit.note.length > 40 ? root.shownCommit.note.slice(0, 39) + "…" : root.shownCommit.note) : "") : "an earlier commit"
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
                        Label {
                            objectName: "showCode"
                            visible: typst.document
                            leftPadding: 14
                            text: typst.code ? "hide code" : "show code"
                            color: codeArea.containsMouse ? root.th.text : root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: codeArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: {
                                            // Asked for up here, and not from where the caret is.
                                            root.fromTop = docScroll.contentItem.contentY < 200 ? Date.now() : 0
                                            root.held = null
                                            typst.toggleCode()
                                        } }
                        }
                        // Those that are shut away still wait for an answer.
                        Label {
                            objectName: "openComments"
                            // (One that somebody has only begun is not told yet.)
                            readonly property int count: root.plainList(root.comments).filter(function(c) { return !c.resolved && (c.messages.length > 0 || c.tag === root.newComment) }).length
                            visible: count > 0 ? root.commentsShut && !root.trashed.on : root.resolvedCount > 0 && (root.commentsShut || root.threads.length === 0) && !root.trashed.on
                            leftPadding: 14
                            text: count === 1 ? "1 comment" : count > 0 ? count + " comments" : root.resolvedCount + " resolved"
                            color: talkArea.containsMouse ? root.th.text : root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: talkArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.askComments() }
                        }
                        // What it does, on the page that was read last.
                        Label {
                            objectName: "seeOnPage"
                            visible: root.currentPage !== "" && d.backend !== null && d.backend.pageKind === "formatting" && root.whole.canSplit && !root.whole.two
                            leftPadding: 14
                            text: "see it on a page"
                            color: seeArea.containsMouse ? root.th.text : root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: seeArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.whole.split({ page: root.readLast() }) }
                        }
                        // The other face of it: the draft, or for a reader the committed version.
                        Label {
                            objectName: "otherFace"
                            visible: root.trashed.on ? false : root.shownVersion !== "" ? root.review.draft || !root.readOnly || !standing.last || standing.last.version !== root.shownVersion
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
                        Label {
                            objectName: "trashedNote"
                            visible: root.trashed.on
                            leftPadding: 14
                            textFormat: Text.PlainText
                            text: "deleted by " + (root.trashed.author || "someone") + ", " + trashPanel.when(Number(root.trashed.at_ms))
                            color: root.th.text
                            font.family: root.proseFont
                            font.pixelSize: 12
                        }
                        Label {
                            objectName: "putBackHere"
                            visible: root.trashed.on && !root.readOnly
                            leftPadding: 14
                            text: "put it back"
                            color: backArea.containsMouse ? root.th.text : root.th.accent
                            font.family: root.proseFont
                            font.pixelSize: 12
                            MouseArea { id: backArea; anchors.fill: parent; hoverEnabled: true
                                        cursorShape: Qt.PointingHandCursor
                                        onClicked: root.putBackThis() }
                        }
                    }

                    // The title is line zero of the document. It wraps: a
                    // one-line field scrolls a long title under its first letters.
                    TextArea {
                        id: titleField
                        readOnly: root.pageReadOnly
                        wrapMode: TextEdit.Wrap
                        topPadding: 0; bottomPadding: 18
                        Layout.fillWidth: true
                        visible: root.currentPage !== ""
                        font.family: typst.source ? typst.face(typst.font) : root.proseFont
                        font.pixelSize: 30
                        font.bold: true
                        font.letterSpacing: typst.source ? 0 : -0.4
                        color: root.th.text
                        placeholderText: "untitled"
                        placeholderTextColor: root.th.faint
                        selectionColor: root.th.sel
                        selectedTextColor: root.th.text
                        leftPadding: 0; rightPadding: 0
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
                        // The caret stays by its letters.
                        function show(t) {
                            if (t === text) return
                            var at = KbText.moved(text, t, cursorPosition)
                            applying = true; text = t; cursorPosition = Math.min(at, length); applying = false
                        }
                        // What it was when the writing began, or was last sent.
                        property string began: ""
                        property var sent: ({ from: "", text: "", at: 0 })
                        // Those that were sent and are not back yet: an older one says nothing new.
                        property var out: []
                        function ours(t) {
                            out = out.filter(function(o) { return Date.now() - o.at < 3000 })
                            var i = out.map(function(o) { return o.text }).lastIndexOf(t)
                            if (i < 0) return false
                            out = out.slice(i + 1)
                            return out.length > 0
                        }
                        // What was written here done to `theirs`, which somebody wrote meanwhile.
                        function both(from, mine, theirs) {
                            if (mine === from) return theirs
                            var e = KbText.diff(from, mine), at = KbText.moved(from, theirs, e.pos), was = from.substr(e.pos, e.removed)
                            return theirs.substring(0, at) + e.inserted + theirs.substring(at + (theirs.substr(at, e.removed) === was ? e.removed : 0))
                        }
                        onBackendTitleChanged: {
                            if (ours(backendTitle) && activeFocus && editedPage === root.currentPage) return
                            if (!activeFocus || !edited || editedPage !== root.currentPage) show(backendTitle)
                            else { var t = both(began, text, backendTitle); began = backendTitle; show(t) }
                        }
                        // Two names at once: who wrote the one that is not shown puts it into the other.
                        readonly property var names: root.titleConflicts
                        onNamesChanged: {
                            if (names.length < 2 || edited || Date.now() - sent.at > 8000 || sent.text === backendTitle || names.indexOf(sent.text) < 0) return
                            var t = both(sent.from, sent.text, backendTitle)
                            sent = { from: backendTitle, text: t, at: Date.now() }
                            hub.renamePage(root.currentPage, t)
                        }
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
                            id: inTitle
                            readonly property var here: root.presence.filter(function(p) {
                                return p.block === root.currentPage && p.page === root.currentPage
                            })
                            model: here.length
                            delegate: Parts.RemoteCaret {
                                required property int index
                                view: root
                                peer: inTitle.here[index] || null
                                editor: titleField
                                ox: 0; oy: 0  // inside the title itself
                                rev: titleField.length
                            }
                        }
                        function commit() {
                            titleDebounce.stop()
                            var t = root.clipUtf8(text.replace(/\n/g, " "), 1024)  // the contract's cap
                            if (edited && d.ready && editedPage !== ""
                                    && (t !== backendTitle || editedPage !== root.currentPage)) {
                                sent = { from: began, text: t, at: Date.now() }
                                out = out.concat([{ text: t, at: Date.now() }])
                                hub.renamePage(editedPage, t)
                            }
                            edited = false
                        }
                        Timer {
                            id: titleDebounce
                            // While it is written, and not only at a pause: one may quit right after.
                            interval: 120
                            onTriggered: titleField.commit()
                        }
                        onTextChanged: if (!applying) {
                            if (!edited) { editedPage = root.currentPage; began = Date.now() - sent.at < 3000 ? sent.text : backendTitle }
                            edited = true
                            // Return never reaches the text, so a line break is a paste:
                            // its first line is the title and the rest is the page.
                            var nl = text.indexOf("\n")
                            if (nl !== -1) {
                                var rest = text.slice(nl + 1).replace(/^\s*\n/, "")
                                show(text.slice(0, nl))
                                commit()
                                var first = root.flatLeaves.length > 0 ? root.flatLeaves[0] : null
                                if (!first || rest.trim() === "") return
                                // As if it was pasted there.
                                var into = root.leafOf(first.obj)
                                if (into && into.typeset) { root.focusBlockAt(first.obj, 0); into.paste(rest, false) }
                                else hub.pasteMarkdown(first.obj, 0, rest)
                                return
                            }
                            if (!titleDebounce.running) titleDebounce.start()
                        }
                        // Enter goes to the page's first block: an empty one
                        // takes the caret, otherwise a new block opens above it.
                        Keys.onPressed: function(event) {
                            var cmd = root.emacsKeys && !root.emacsPrefix ? Emacs.command(event.key, event.modifiers, false) : ""
                            if (cmd === "") cmd = event.matches(StandardKey.Undo) ? "undo" : event.matches(StandardKey.Redo) ? "redo" : ""
                            if (cmd === "undo" || cmd === "redo") {
                                event.accepted = true
                                root.undo(cmd === "redo")
                            } else if (cmd === "search" || cmd === "searchBack") {
                                event.accepted = true
                                seeker.ask(cmd === "search" ? 1 : -1)
                            } else if (root.fields.press(titleField, event)) event.accepted = true
                            else if (cmd === "down") {
                                root.emacsX = titleField.mapToItem(root, titleField.cursorRectangle.x, 0).x
                                event.accepted = root.landOnLeaf(0, false)
                            } else if (cmd === "newline") Keys.returnPressed(event)
                        }
                        Keys.onEnterPressed: function(event) { Keys.returnPressed(event) }  // the keypad's
                        Keys.onReturnPressed: function(event) { event.accepted = true; goDown() }
                        function goDown() {
                            commit()
                            var first = root.flatLeaves.length > 0 ? root.flatLeaves[0] : null
                            var leaf = first ? root.maps.leafRegistry[first.obj] : null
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
                        Parts.Squiggle { view: root; Layout.alignment: Qt.AlignHCenter; scale: 1.5; Layout.bottomMargin: 6 }
                        Label {
                            textFormat: Text.PlainText
                            Layout.alignment: Qt.AlignHCenter
                            text: pageTree.count > 0 ? "zoom out to pick a page, or start a new one"
                                                     : "no pages in this space yet"
                            color: root.th.dim
                            font.family: root.proseFont
                            font.pixelSize: 15
                        }
                        Label {
                            objectName: "nobodyHere"
                            visible: pageTree.count === 0 && !root.catchingUp && root.plainList(root.presence).length === 0
                            Layout.alignment: Qt.AlignHCenter
                            text: "if somebody shared it with you, its pages come once one of them is online"
                            color: root.th.dimmer
                            font.family: root.proseFont
                            font.pixelSize: 13
                        }
                        Parts.KbTool {
                            view: root
                            Layout.alignment: Qt.AlignHCenter
                            text: "zoom out to the boards, which hold the pages (Esc)"
                            onClicked: root.zoomOutToCanvas()
                        }
                        Panel.Act {
                            panel: root
                            visible: !root.readOnly
                            Layout.alignment: Qt.AlignHCenter
                            Layout.topMargin: 4
                            strong: true
                            text: "new page (Return)"
                            onClicked: pageTree.make("", false)
                        }
                    }

                    Label {
                        textFormat: Text.PlainText
                        visible: typst.document && typst.trouble !== ""
                        Layout.fillWidth: true
                        Layout.bottomMargin: 12
                        text: typst.trouble
                        wrapMode: Text.Wrap
                        color: root.th.amber; font.family: root.proseFont; font.pixelSize: 13
                    }

                    // ── the layout tree, top level (vertical) ─────────────
                    ColumnLayout {
                        id: blocksHost
                        objectName: "blocksHost"
                        visible: root.currentPage !== ""
                        Layout.fillWidth: true
                        spacing: typst.document ? 0 : 2
                        // Keyed by origin (root.syncKeyed): an Enter inserts one
                        // slot instead of rebuilding them all.
                        ListModel { id: topSlots }
                        Repeater {
                            model: topSlots
                            delegate: Loader {
                                onYChanged: typst.tidy()
                                // Said outright, as a layout takes 0 for not known.
                                Layout.preferredHeight: item ? item.implicitHeight : -1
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
                    Parts.Squiggle {
                        view: root
                        visible: root.currentPage !== "" && root.blankPage
                        Layout.topMargin: 20
                    }

                    // Below the last block: a click continues the page (the last
                    // block if it's empty, else a new one). Drop-below-last-block
                    // is hit-tested in finishBlockDrag.
                    Item {
                        Layout.fillWidth: true
                        // Down to the foot of the window, and no further: a short page does not scroll.
                        implicitHeight: Math.max(160, docScroll.availableHeight - y, typst.reach - blocksHost.height + 40)
                        visible: root.currentPage !== ""
                        MouseArea {
                            objectName: "pageTail"
                            anchors.fill: parent
                            // From the last block on, with the room between.
                            anchors.topMargin: Math.min(0, blocksHost.y + blocksHost.height - parent.y)
                            cursorShape: Qt.IBeamCursor
                            onClicked: {
                                if (root.unbuilt) root.build(0)
                                var leaves = root.flatLeaves
                                var last = leaves.length > 0 ? leaves[leaves.length - 1] : null
                                var leaf = last ? root.maps.leafRegistry[last.obj] : null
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
                        visible: commentsRail.visible }
            Comments { id: commentsRail; view: root }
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
                text: root.pageDragObj !== "" ? root.titleOf(root.pageDragObj) : (root.dragged.length > 1 ? "moving " + root.dragged.length + " blocks" : "moving block")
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
            onNodeChanged: if (node && !(leaf && leaf.node === node && leaf.parent === slot)) leaf = root.adoptLeaf(node, slot)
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
                    onYChanged: typst.tidy()
                    onXChanged: typst.tidy()
                    Layout.preferredHeight: item ? item.implicitHeight : -1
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
        TextBlock { view: root }
    }

    // A click anywhere in this side makes it the one that keys go to.
    Item {
        anchors.fill: parent
        z: 2000
        PointHandler {
            acceptedButtons: Qt.LeftButton | Qt.RightButton
            enabled: root.whole.two
            onActiveChanged: if (active && !root.active) {
                root.whole.here = root.seat
                Qt.callLater(root.whole.takeKeys)
            }
        }
    }

    // ── toasts and faults ─────────────────────────────────────────────────
    // A pill toast at the foot, in the middle: peers arriving, connectivity.
    Rectangle {
        id: toast
        objectName: "toast"
        anchors.horizontalCenter: parent.horizontalCenter
        // Over the levels at the foot of the canvas, where there is no room beside them.
        y: parent.height - height - (errorBar.visible ? errorBar.height + 24 : root.canvasOpen && root.width - width < 640 ? 56 : 16)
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
            Rectangle { width: 12; height: 2; radius: 1; color: toast.tint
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
            { whole.joinedAt = Date.now(); toast.show("back online", th.accent2) }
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
        property bool board: false  // it has pages of its own
        focus: true
        function ask(o, t) {
            obj = o
            title = t
            board = root.findRows().some(function(r) { return r.obj === o && r.parents })
            open()
        }
        parent: Overlay.overlay
        anchors.centerIn: parent
        modal: true
        padding: 20
        background: Rectangle { color: root.th.bg; radius: 8; border.color: root.th.border }
        Overlay.modal: Rectangle { color: Qt.rgba(0, 0, 0, root.light ? 0.08 : 0.35) }
        onClosed: root.takeKeys()
        function commit() {
            close()
            hub.deletePage(obj)
        }
        contentItem: ColumnLayout {
            spacing: 16
            // Nothing reaches what is behind.
            focus: true
            Keys.onPressed: function(event) {
                event.accepted = true
                if (event.key === Qt.Key_Return || event.key === Qt.Key_Enter) deleteConfirm.commit()
                else if (event.key === Qt.Key_Escape) deleteConfirm.close()
            }
            Label {
                textFormat: Text.PlainText
                text: "delete “" + deleteConfirm.title + "”? it goes to the trash." + root.whoIsIn(deleteConfirm.obj) + (deleteConfirm.board ? " what is on it stays, on " + canvasView.rootName + "." : "")
                      + (deleteConfirm.obj === root.formattingPage ? " every page is then shown without it." : "")
                color: root.th.text
                font.family: root.proseFont
                font.pixelSize: 14
            }
            RowLayout {
                spacing: 8
                Panel.Act { panel: root; objectName: "confirmDelete"; text: "delete"; tint: root.th.red; onClicked: deleteConfirm.commit() }
                Panel.Act { panel: root; text: "keep"; onClicked: deleteConfirm.close() }
            }
        }
    }
}
