import QtQuick
import QtQuick.Shapes

// Zooming out of the page, before it lets go: the page's edges draw in and round off into the
// card it is about to become, lifted off the canvas around it. Follows the fingers; eases back if
// they stop short. Drawn over the page, which is neither scaled nor redrawn.
Item {
    id: lf
    // How far along the way out, 0..1; at 1 the page lets go.
    property real pull: 0
    property color outside
    property color shade
    // On whole points, or the shadow's pieces show their seams. Where the frame is now: the canvas's shrinking card starts from here.
    readonly property real inset: Math.round(22 * p)
    readonly property real corner: Math.round(18 * Math.min(1, p * 2))
    property real p: pull
    // Wheel notches come in lumps, and back is slower than out.
    Behavior on p { NumberAnimation { duration: lf.pull > lf.p ? 90 : 220; easing.type: Easing.OutCubic } }
    clip: true
    visible: p > 0.001

    // The canvas showing around the page: one thick border, its hole the page's new shape.
    Rectangle {
        readonly property real over: lf.inset + lf.corner  // the outer corners stay off screen
        x: -over; y: -over
        width: lf.width + 2 * over; height: lf.height + 2 * over
        color: "transparent"
        border.pixelAligned: false
        border.color: lf.outside
        border.width: over + lf.inset
        radius: border.width + lf.corner
    }
    // No line and no colour: a shadow under the page, gone by the window's edge, growing
    // as the page comes loose. Four sides and four corners, one gradient, so nothing overlaps.
    function dim(a) { return Qt.rgba(shade.r, shade.g, shade.b, a * shade.a * 0.5 * p) }
    // How much is left at a share of the way out; soft at both ends.
    readonly property var fall: [[0, 1], [0.12, 0.86], [0.25, 0.67], [0.4, 0.44], [0.55, 0.25], [0.7, 0.11], [0.85, 0.03], [1, 0]]
    component Side: Rectangle {
        id: side
        property bool upright: false   // runs down the page
        property bool ahead: false     // the page comes first, the shadow after it
        function at(i) { return side.ahead ? lf.fall[i][0] : 1 - lf.fall[7 - i][0] }
        function lit(i) { return lf.dim(lf.fall[side.ahead ? i : 7 - i][1]) }
        gradient: Gradient {
            orientation: side.upright ? Gradient.Horizontal : Gradient.Vertical
            GradientStop { position: side.at(0); color: side.lit(0) }
            GradientStop { position: side.at(1); color: side.lit(1) }
            GradientStop { position: side.at(2); color: side.lit(2) }
            GradientStop { position: side.at(3); color: side.lit(3) }
            GradientStop { position: side.at(4); color: side.lit(4) }
            GradientStop { position: side.at(5); color: side.lit(5) }
            GradientStop { position: side.at(6); color: side.lit(6) }
            GradientStop { position: side.at(7); color: side.lit(7) }
        }
    }
    readonly property real bend: inset + corner
    Side { x: lf.bend; width: lf.width - 2 * x; height: lf.inset }
    Side { x: lf.bend; width: lf.width - 2 * x; height: lf.inset; y: lf.height - height; ahead: true }
    Side { y: lf.bend; height: lf.height - 2 * y; width: lf.inset; upright: true }
    Side { y: lf.bend; height: lf.height - 2 * y; width: lf.inset; x: lf.width - width; upright: true; ahead: true }
    // A quarter ring, turned to its corner. It runs on past its straight ends and is cut there:
    // ending on them, it would fade a little and leave a seam.
    component Corner: Shape {
        id: ring
        width: lf.bend; height: lf.bend
        clip: true
        preferredRendererType: Shape.CurveRenderer
        function at(i) { return lf.bend > 0 ? (lf.corner + lf.inset * lf.fall[i][0]) / lf.bend : 0 }
        ShapePath {
            strokeWidth: -1
            startX: -2; startY: lf.bend + 4
            PathLine { x: -2; y: -2 }
            PathLine { x: lf.bend + 4; y: -2 }
            PathLine { x: lf.bend + 4; y: lf.inset }
            PathLine { x: lf.bend; y: lf.inset }
            PathArc { x: lf.inset; y: lf.bend; radiusX: lf.corner; radiusY: lf.corner; direction: PathArc.Counterclockwise }
            PathLine { x: lf.inset; y: lf.bend + 4 }
            PathLine { x: -2; y: lf.bend + 4 }
            fillGradient: RadialGradient {
                centerX: lf.bend; centerY: lf.bend; focalX: lf.bend; focalY: lf.bend
                centerRadius: Math.max(1, lf.bend); focalRadius: 0
                GradientStop { position: ring.at(0); color: lf.dim(lf.fall[0][1]) }
                GradientStop { position: ring.at(1); color: lf.dim(lf.fall[1][1]) }
                GradientStop { position: ring.at(2); color: lf.dim(lf.fall[2][1]) }
                GradientStop { position: ring.at(3); color: lf.dim(lf.fall[3][1]) }
                GradientStop { position: ring.at(4); color: lf.dim(lf.fall[4][1]) }
                GradientStop { position: ring.at(5); color: lf.dim(lf.fall[5][1]) }
                GradientStop { position: ring.at(6); color: lf.dim(lf.fall[6][1]) }
                GradientStop { position: ring.at(7); color: lf.dim(lf.fall[7][1]) }
            }
        }
    }
    Corner { }
    Corner { x: lf.width - width; rotation: 90 }
    Corner { x: lf.width - width; y: lf.height - height; rotation: 180 }
    Corner { y: lf.height - height; rotation: 270 }
}
