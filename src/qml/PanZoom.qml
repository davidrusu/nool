import QtQuick

// A drawing's viewport: (contentX, contentY) is the drawing's point at the top-left corner, in
// zoomed points. Drag or two-finger scroll pans; pinch, ⌘/ctrl-scroll or a mouse wheel zooms
// about the pointer.
Item {
    id: view
    // In: the drawing's size, and what is under a point (-1: nothing).
    property real worldW: 0
    property real worldH: 0
    property real minZoom: 0.02
    property real maxZoom: 4
    property var hitTest: function(x, y) { return -1 }
    property real zoom: 1
    property real contentX: 0
    property real contentY: 0
    // Until the user zooms or pans, the drawing keeps fitting the window.
    property bool autoFit: true
    readonly property alias pointerX: panArea.mouseX
    readonly property alias pointerY: panArea.mouseY
    readonly property alias hovered: panArea.containsMouse
    signal tapped(real x, real y)
    signal doubleTapped(real x, real y)
    signal pressed()

    // The world box (x, y, w, h) in the middle, at most at `most`.
    function show(x, y, w, h, most) {
        zoom = Math.max(minZoom, Math.min(most, (width - 48) / w, (height - 48) / h))
        contentX = (x + w / 2) * zoom - width / 2
        contentY = (y + h / 2) * zoom - height / 2
    }
    // Zoom by `f` about the viewport point (cx, cy): the drawing under it stays put.
    function zoomBy(f, cx, cy) {
        autoFit = false
        var old = zoom, z = Math.max(minZoom, Math.min(maxZoom, zoom * f))
        if (z === old) return
        var wx = (contentX + cx) / old, wy = (contentY + cy) / old
        zoom = z
        contentX = wx * z - cx
        contentY = wy * z - cy
        clamp()
    }
    // Pan by a screen delta (positive moves the drawing right/down).
    function panBy(dx, dy) {
        autoFit = false
        contentX -= dx
        contentY -= dy
        clamp()
    }
    // Keep at least a corner of the drawing in view, so it can't be lost off-screen.
    function clamp() {
        var keep = 80
        contentX = Math.max(keep - width, Math.min(worldW * zoom - keep, contentX))
        contentY = Math.max(keep - height, Math.min(worldH * zoom - keep, contentY))
    }
    // The keys that move the view; whether `e` was one (0 fits, and is the owner's).
    function key(e) {
        var step = 60, cx = width / 2, cy = height / 2
        if (e.text === "+" || e.text === "=") zoomBy(1.25, cx, cy)
        else if (e.text === "-" || e.text === "_") zoomBy(1 / 1.25, cx, cy)
        else if (e.key === Qt.Key_Left) panBy(step, 0)
        else if (e.key === Qt.Key_Right) panBy(-step, 0)
        else if (e.key === Qt.Key_Up) panBy(0, step)
        else if (e.key === Qt.Key_Down) panBy(0, -step)
        else return false
        return true
    }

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
                   : view.hitTest(mouseX, mouseY) >= 0 ? Qt.PointingHandCursor : Qt.OpenHandCursor
        onPressed: function(m) {
            pressX = lastX = m.x; pressY = lastY = m.y; dragging = false
            view.pressed()
        }
        onPositionChanged: function(m) {
            if (!pressed) return
            if (!dragging && Math.hypot(m.x - pressX, m.y - pressY) > 4) dragging = true
            if (dragging) { view.panBy(m.x - lastX, m.y - lastY); lastX = m.x; lastY = m.y }
        }
        onReleased: function(m) {
            if (!dragging) view.tapped(m.x, m.y)
            dragging = false
        }
        onDoubleClicked: function(m) {
            view.doubleTapped(m.x, m.y)
        }
        onWheel: function(w) {
            var zoomKey = w.modifiers & (Qt.ControlModifier | Qt.MetaModifier)
            // A trackpad scroll is a gesture (it has a phase): it pans, unless a
            // zoom key is held. A mouse wheel has no phase: it zooms.
            var trackpad = w.phase !== Qt.NoScrollPhase
            var px = w.pixelDelta.x !== 0 || w.pixelDelta.y !== 0
            if (trackpad && !zoomKey) {
                if (px) view.panBy(w.pixelDelta.x, w.pixelDelta.y)
                else view.panBy(w.angleDelta.x / 8, w.angleDelta.y / 8)
            } else {
                var dy = (trackpad && px) ? w.pixelDelta.y / 60 : w.angleDelta.y / 120
                if (dy !== 0) view.zoomBy(Math.pow(1.2, Math.max(-3, Math.min(3, dy))), w.x, w.y)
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
            view.zoomBy(activeScale / lastScale, centroid.position.x, centroid.position.y)
            lastScale = activeScale
        }
    }
}
