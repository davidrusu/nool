import QtQuick
import QtQuick.Shapes
import "Brand.js" as Brand
import "Pop.js" as Pop

// "nool", its two o's linked rings of thread. `xHeight` is the o's height: 12 in the top bar,
// 48 on the landing page. open() starts from a knot, with the n and l threaded through the rings,
// and lets the two of them pop out. They hop half the xHeight above it.
Item {
    id: word
    property var view
    property real xHeight: 48
    property color ink: view.th.text
    property color clay: view.th.accent2
    readonly property alias opening: popping.running
    function open() { if (!small) popping.restart() }

    readonly property bool small: xHeight <= 18
    readonly property real unit: xHeight / (small ? 12 : 120)              // px per unit of the drawing
    readonly property var art: small ? Brand.small : Brand.large
    readonly property var threads: small ? null : Pop.ready(art)
    property real t: Pop.TIME                                              // the opening's time, in seconds
    readonly property var now: t < Pop.TIME ? Pop.frame(threads, t) : Pop.still(art)
    width: (small ? 34 : 337.5) * unit
    height: (small ? 17 : 170) * unit
    NumberAnimation { id: popping; target: word; property: "t"; from: 0; to: Pop.TIME; duration: Pop.TIME * 1000 }

    // One layer, smoothed as a whole, with room for the hop.
    Item {
        readonly property int room: word.small ? 1 : Math.ceil(66 * word.unit)
        anchors.fill: parent; anchors.margins: -room
        layer.enabled: true; layer.samples: 8
        Shape {
            x: parent.room; y: parent.room
            scale: word.unit; transformOrigin: Item.TopLeft
            preferredRendererType: Shape.GeometryRenderer
            component Threads: ShapePath { strokeWidth: -1; fillRule: ShapePath.WindingFill }
            Threads { fillColor: word.ink; PathMultiline { paths: word.now.ink } }
            Threads { fillColor: word.clay; PathMultiline { paths: word.now.clay } }
        }
    }
}
