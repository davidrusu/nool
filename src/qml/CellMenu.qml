import QtQuick
import "Markup.js" as Markup

// What can be done to the row and the column of a cell, on a right click.
Parts.NoolMenu {
    id: menu
    objectName: "cellMenu"
    property var leaf: null
    property int at: 0
    function openFor(leaf, pos, item, x, y) {
        menu.leaf = leaf
        at = pos
        popup(item, x, y)
    }
    component Does: Parts.NoolMenuItem {
        property string what
        property bool out: false
        view: menu.view
        onTriggered: {
            if (!menu.view.mayEdit()) return
            var e = Markup.reshape(menu.leaf.plainText(), menu.at, what, out)
            menu.leaf.apply(e)
            if (e) menu.view.focusBlockAt(menu.leaf.object, e.caret)
        }
    }
    Does { text: "add a row above"; what: "above" }
    Does { text: "add a row below"; what: "row" }
    Does { text: "add a column before"; what: "before" }
    Does { text: "add a column after"; what: "column" }
    Does { text: "remove this row"; what: "row"; out: true }
    Does { text: "remove this column"; what: "column"; out: true }
}
