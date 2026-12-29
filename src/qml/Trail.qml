import QtQuick

// The way back, and forward again. Whatever is about to go somewhere says so first (`leave`), and
// where that was is kept: a page and how far down it was read, or how the canvas was looked at.
QtObject {
    id: trail
    property var view
    property var past: []
    property var ahead: []
    readonly property bool back: past.length > 0
    readonly property bool forward: ahead.length > 0
    // The page that is on its way.
    property string heading: ""
    property string returning: ""
    // How far down a page to go once there is that much of it.
    property real down: -1
    // The block to go to, wherever it is as the page grows.
    property string block: ""
    property bool going: false
    // How far down each page was read when it was left.
    property var downs: ({})

    // Nothing to go back to: one begins here.
    function begin() { past = []; ahead = [] }
    function forget() { begin(); heading = ""; down = -1; block = ""; downs = ({}) }
    function here() {
        if (view.canvasOpen) return { look: view.canvasView.looking() }
        var page = heading || view.currentPage
        return page === "" ? null : { page: page, down: down >= 0 ? down : view.docScroll.contentItem.contentY }
    }
    // For another side to begin there.
    function whereabouts() { return Object.assign({ page: view.currentPage }, here()) }
    function same(a, b) {
        if (!a || !b || !a.page !== !b.page) return false
        if (a.page) return a.page === b.page && Math.abs(a.down - b.down) < 40
        var z = b.look.z, near = function(x, y) { return Math.abs(x - y) * z < 8 }
        return Math.abs(Math.log(a.look.z / z)) < 0.03 && near(a.look.x, b.look.x) && near(a.look.y, b.look.y)
    }
    function leave() {
        block = ""
        var now = here()
        if (now && now.page) downs[now.page] = now.down
        if (going || !now) return
        ahead = []
        if (!same(now, past[past.length - 1])) past = past.concat([now]).slice(-100)
    }
    function goBack() { var to = step(past, ahead); past = to.from; ahead = to.onto }
    function goForward() { var to = step(ahead, past); ahead = to.from; past = to.onto }
    function step(from, onto) {
        var now = here(), to = null
        from = from.slice()
        // Not to where one is already, nor to a page that is deleted since.
        do to = from.pop(); while (to && (same(to, now) || to.page && !view.titleOf(to.page)))
        if (!to) return { from: from, onto: onto }
        going = true
        block = ""
        show(to)
        going = false
        return { from: from, onto: now ? onto.concat([now]) : onto }
    }
    function show(to) {
        if (to.look) { view.lookAgain(to.look); return }
        if (to.found) { view.showFound(to.found, to.onCanvas); return }
        returning = to.page
        view.readPage(to.page)
        heading = to.page === view.currentPage ? "" : to.page
        giveUp.restart()
        down = to.down === undefined ? -1 : to.down
        reach()
        if (to.block) seek(to.block)
    }
    // To a page by its name: where it was read last.
    function resume(page) {
        if (going || !downs[page] || page === view.currentPage) return
        heading = returning = page
        down = downs[page]
        giveUp.restart()
    }
    function seek(obj) {
        block = obj
        down = -1
        if (returning) returning = ""
        giveUp.restart()
        reach()
    }
    // Someone writes, or reads on by hand: the page is theirs now.
    function stay() { down = -1; block = "" }
    // Called again as the page grows.
    function reach() {
        if (block !== "") { view.bring(block); return }
        if (down < 0 || heading !== "") return
        var f = view.docScroll.contentItem, end = Math.max(0, f.contentHeight - f.height)
        f.contentY = Math.min(down, end)
        if (down <= end) down = -1
    }
    function arrived() {
        if (heading === view.currentPage) heading = ""
        reach()
        // The caret is where it was left.
        var back = returning === view.currentPage
        returning = ""
        if (back && view.maps.carets[view.currentPage]) view.goOn()
    }
    property Timer giveUp: Timer { interval: 3000; onTriggered: { trail.stay(); trail.heading = "" } }
    property Connections growing: Connections {
        target: trail.view.docScroll.contentItem
        function onContentHeightChanged() { Qt.callLater(trail.reach) }
        // Someone scrolls: they know better.
        function onMovementStarted() { trail.stay() }
    }
}
