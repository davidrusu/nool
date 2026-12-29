import QtQuick
import QtQuick.Controls.Basic

// The keys there are, by where they do what they do.
Panel {
    id: kp
    objectName: "keysPanel"
    wide: 620
    readonly property bool mac: view.emacsKeys
    readonly property string cmd: mac ? "⌘" : "Ctrl "
    readonly property var groups: [
        { name: "writing", keys: [
            ["/", "what can be put in"], ["@", "refer to a figure, an equation, a source"], ["#", "Typst code"],
            [cmd + "B  " + cmd + "I  " + cmd + "E", "bold, italic, code"], [cmd + "/", "show the code of a block, and back"],
            ["Tab", "the next cell; a list item further in"], ["⇧ Return", "a new line in the same block"],
            [cmd + "Return", "out of code or a table"], [cmd + "⇧ V", "paste as plain words"]] },
        { name: "getting around", keys: [
            [cmd + "K", "find a page or board"], [cmd + "F", "find on this page"],
            [mac ? "⌘[  ⌘]" : "Alt ←  Alt →", "back and forward"], ["Esc", "out: to the card, then its board"],
            [cmd + "Z  " + cmd + "⇧ Z", "undo and redo"]] },
        { name: "boards", keys: [
            ["← ↑ ↓ →", "from card to card"], ["Return", "open it"], [(mac ? "⌥" : "Alt ") + "← ↑ ↓ →", "move it"],
            ["N  B", "a new page, a new board"], ["⌫", "delete it"], ["0", "all of the board in view"], ["?", "these keys"]] }
    ].concat(!mac ? [] : [{ name: "Emacs", keys: [
            ["⌃F ⌃B ⌃N ⌃P  ⌥F ⌥B", "by letter, line and word"], ["⌃A ⌃E  ⌥< ⌥>", "ends of the line, of the page"],
            ["⌃Space  ⌃W  ⌥W", "mark, cut, copy"], ["⌃K  ⌃Y  ⌥Y", "cut the line, put back, an earlier one"],
            ["⌃S ⌃R", "search on, search back"], ["⌃X 2  ⌃X O  ⌃X 1", "two sides, the other one, only this"]] }])

    contentItem: Flickable {
        implicitHeight: body.height + 40
        contentHeight: body.height + 40
        clip: true
        boundsBehavior: Flickable.StopAtBounds
        ScrollBar.vertical: ScrollBar { policy: ScrollBar.AsNeeded }
        Flow {
            id: body
            x: 24; y: 20
            width: parent.width - 48
            spacing: 20
            Repeater {
                model: kp.groups
                Column {
                    required property var modelData
                    width: body.width >= 520 ? (body.width - 20) / 2 : body.width
                    spacing: 7
                    Text {
                        text: modelData.name
                        color: kp.th.text
                        font.family: kp.proseFont; font.pixelSize: 14; font.weight: Font.DemiBold
                        bottomPadding: 2
                    }
                    Repeater {
                        model: modelData.keys
                        Item {
                            required property var modelData
                            width: parent.width
                            height: Math.max(what.height, 17)
                            Text {
                                id: key
                                width: 112
                                text: modelData[0]
                                textFormat: Text.PlainText
                                color: kp.th.text; wrapMode: Text.Wrap
                                font.family: kp.proseFont; font.pixelSize: 12; font.weight: Font.Medium
                            }
                            Text {
                                id: what
                                x: 120
                                width: parent.width - 120
                                text: modelData[1]
                                textFormat: Text.PlainText
                                color: kp.th.dim; wrapMode: Text.Wrap
                                font.family: kp.proseFont; font.pixelSize: 12
                                height: Math.max(implicitHeight, key.implicitHeight)
                            }
                        }
                    }
                }
            }
        }
    }
}
