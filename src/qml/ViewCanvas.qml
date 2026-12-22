import QtQuick

// A PanZoom's drawing. Turning shapes into pixels is what costs (tens of milliseconds on a
// large screen), so while the view moves the picture already made is moved and scaled with it,
// and it is made again once the view rests, or when the view runs past it. A margin all around
// is drawn too, so that a short move uncovers nothing.
//
// draw(ctx, d): d = { z, cx, cy, w, h, mx, my }: as if the view were w × h with its top left at
// (cx, cy) in zoomed points; mx, my is how much of that is margin on each side.
Canvas {
    id: canvas
    property var view
    property var draw
    readonly property int mx: Math.round(view.width * 0.12)
    readonly property int my: Math.round(view.height * 0.12)
    width: view.width + 2 * mx
    height: view.height + 2 * my
    // The viewport of the picture there is.
    property real madeZoom: 1
    property real madeX: 0
    property real madeY: 0
    property int paints: 0
    property int restAfter: 120  // ms without moving
    readonly property alias moving: rest.running
    readonly property real grown: view.zoom / madeZoom
    transform: [
        Scale { xScale: canvas.grown; yScale: canvas.grown },
        Translate { x: canvas.madeX * canvas.grown - view.contentX; y: canvas.madeY * canvas.grown - view.contentY }
    ]

    // What is drawn changed.
    function refresh() { rest.stop(); requestPaint() }
    // The view moved.
    function follow() {
        rest.restart()
        if (soon.running) return
        var x = madeX * grown - view.contentX, y = madeY * grown - view.contentY
        if (grown > 2 || grown < 0.6 || x > 0 || y > 0 || x + width * grown < view.width || y + height * grown < view.height) soon.start()
    }
    Timer { id: rest; interval: canvas.restAfter; onTriggered: canvas.requestPaint() }
    Timer { id: soon; interval: 150; onTriggered: canvas.requestPaint() }
    Connections {
        target: canvas.view
        function onZoomChanged() { canvas.follow() }
        function onContentXChanged() { canvas.follow() }
        function onContentYChanged() { canvas.follow() }
    }
    onWidthChanged: refresh()
    onHeightChanged: refresh()

    onPaint: {
        soon.stop()  // this is it
        var ctx = getContext("2d")
        ctx.reset()
        madeZoom = view.zoom
        madeX = view.contentX - mx
        madeY = view.contentY - my
        paints++
        if (draw) draw(ctx, { z: madeZoom, cx: madeX, cy: madeY, w: width, h: height, mx: mx, my: my })
    }
}
