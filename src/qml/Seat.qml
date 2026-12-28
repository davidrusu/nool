import QtQuick

// Where a side of the window (Side.qml) sits, if there is one.
Loader {
    id: place
    property int seat: 0
    property var win    // NoolView
    property rect at
    property bool shown: false
    // It is closed, and the hub does not have all that was done in it yet.
    readonly property bool busy: active && !shown
    property var from: null

    x: at.x; y: at.y; width: at.width; height: at.height
    visible: shown
    active: false
    sourceComponent: Component { Side { whole: place.win; seat: place.seat; from: place.from } }

    // `from`: where it begins (Trail.whereabouts).
    function open(where) {
        from = where
        active = true
        shown = true
    }
    function leave() {
        shown = false
        item.goAway(function() { gone.start() })
    }
    // Once what it had put off is done too.
    Timer { id: gone; interval: 50; onTriggered: place.active = false }
}
