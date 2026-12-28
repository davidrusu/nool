import QtQuick

// Shows the code of a block of Typst, or puts it away.
SideButton {
    property var leaf
    code: true
    words: leaf.opened ? "hide code" : "code"
    onAct: leaf.turnCode()
}
