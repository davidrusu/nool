import QtQuick
import QtQuick.Controls
import "KbText.js" as KbText

// A table: a grid of cells, each a text of its own that saves as it is typed in.
Item {
    id: tbl
    property var view
    property var leaf
    property var table
    property real room
    readonly property int nRows: tbl.table.rows ? tbl.table.rows.length : 0
    readonly property int nCols: nRows > 0 && tbl.table.rows[0] ? tbl.table.rows[0].length : 0
    // Columns share the width by content: each gets at
    // least its longest word, then the rest goes where
    // the text is longest. Equal columns broke words
    // mid-word next to a near-empty "Year".
    readonly property var colWs: {
        var avail = tbl.room - 1, pad = 22
        var n = nCols, mins = [], maxs = [], i, r
        if (n === 0 || avail <= 0) return []
        for (i = 0; i < n; i++) { mins.push(48); maxs.push(48) }
        for (r = 0; r < nRows; r++) {
            var row = tbl.table.rows[r] || []
            for (i = 0; i < n && i < row.length; i++) {
                var t = (row[i] && row[i].text) || ""
                maxs[i] = Math.max(maxs[i], cellFm.advanceWidth(t) + pad)
                var words = t.split(/\s+/)
                for (var w = 0; w < words.length; w++)
                    mins[i] = Math.max(mins[i], cellFm.advanceWidth(words[w]) + pad)
            }
        }
        var sum = function(a) { var s = 0; for (var k = 0; k < a.length; k++) s += a[k]; return s }
        var out = []
        if (sum(maxs) <= avail) {
            var g = avail / sum(maxs)
            for (i = 0; i < n; i++) out.push(maxs[i] * g)
        } else if (sum(mins) >= avail) {
            var sh = avail / sum(mins)
            for (i = 0; i < n; i++) out.push(mins[i] * sh)
        } else {
            var spare = avail - sum(mins), want = sum(maxs) - sum(mins)
            for (i = 0; i < n; i++) out.push(mins[i] + spare * (maxs[i] - mins[i]) / want)
        }
        for (i = 0; i < n; i++) out[i] = Math.floor(out[i])
        return out
    }
    // The caret to a cell, once it is there.
    property var going: null
    function go(row, col) {
        var line = rowsOf.itemAt(row), cell = line ? line.cellAt(col) : null
        going = cell ? null : { row: row, col: col }
        if (!cell) return
        cell.forceActiveFocus()
        cell.selectAll()
        view.revealCaret(cell)
    }
    // On from a cell; behind the last one, a new row.
    function goOn(row, col, by) {
        var n = row * nCols + col + by
        if (n < 0) { view.focusNeighbor(leaf.object, -1, 1e9); return }
        if (n >= nRows * nCols) view.hub.tableAddRow(table.payload)
        go(Math.floor(n / nCols), n % nCols)
    }
    // Cells from elsewhere, from here on: rows on lines, columns by tabs. What there is no row for yet waits.
    property var poured: null
    function pour(row, col, text) {
        var lines = text.replace(/\r/g, "").replace(/\n+$/, "").split("\n").map(function(l) { return l.split("\t") })
        poured = { row: row, col: col, lines: lines }
        for (var i = nRows; i < row + lines.length; i++) view.hub.tableAddRow(table.payload)
        for (i = nCols; i < wide(); i++) view.hub.tableAddCol(table.payload)
        settle()
    }
    function wide() { return Math.min(poured.col + poured.lines.reduce(function(n, l) { return Math.max(n, l.length) }, 0), Math.max(nCols, 20)) }
    onNColsChanged: Qt.callLater(settle)
    function settle() {
        if (poured && nCols >= wide() && nRows >= poured.row + poured.lines.length && rowSlots.count >= nRows) {
            var p = poured
            poured = null
            p.lines.forEach(function(cells, r) {
                cells.forEach(function(s, c) { var f = rowsOf.itemAt(p.row + r).cellAt(p.col + c); if (f) { f.text = s; f.commit() } })
            })
        }
        if (going && rowSlots.count > going.row) go(going.row, going.col)
    }
    function colW(i) { return colWs[i] || 0 }
    readonly property real gridW: { var s = 0; for (var k = 0; k < colWs.length; k++) s += colWs[k]; return s }
    FontMetrics { id: cellFm; font.family: view.proseFont; font.pixelSize: 14; font.weight: Font.Medium }
    // The rows, made a few at a time like the page's blocks (view.build):
    // a big table is hundreds of editors. One added or taken away at the
    // end leaves the others, and the cell being typed in, alone.
    ListModel { id: rowSlots }
    function build(ms) {
        if (rowSlots.count > nRows) rowSlots.remove(nRows, rowSlots.count - nRows)
        var until = Date.now() + ms
        do if (rowSlots.count < nRows) rowSlots.append({ made: true })
        while (rowSlots.count < nRows && Date.now() < until)
        if (rowSlots.count < nRows) rowTimer.start(); else rowTimer.stop()
        Qt.callLater(settle)
    }
    onNRowsChanged: build(6)
    Component.onCompleted: build(6)
    Timer { id: rowTimer; interval: 4; repeat: true; onTriggered: tbl.build(6) }
    width: gridW + 1
    implicitWidth: width
    implicitHeight: grid.height + 24
    HoverHandler { id: tblHover }
    Rectangle {
        id: grid
        width: tbl.gridW + 1
        height: gridCol.height + 1
        radius: 4
        color: "transparent"
        border.color: view.th.border
        Column {
            id: gridCol
            x: 0; y: 0
            Repeater {
                id: rowsOf
                model: rowSlots
                Row {
                    id: tableRow
                    required property int index
                    readonly property var cells: (tbl.table.rows && tbl.table.rows[index]) || []
                    // Every cell in a row is as tall as its tallest
                    // (wrapped) cell, so the grid lines stay straight.
                    property real rowH: 34
                    function relayout() {
                        var h = 34
                        for (var i = 0; i < children.length; i++)
                            if (children[i].naturalH !== undefined)
                                h = Math.max(h, children[i].naturalH)
                        rowH = h
                    }
                    function cellAt(i) { return cellsOf.itemAt(i) }
                    Repeater {
                        id: cellsOf
                        model: tableRow.cells.length
                        TextArea {
                            id: cellField
                            readOnly: view.pageReadOnly
                            required property int index
                            readonly property var cell: tableRow.cells[index] || ({ obj: "", text: "" })
                            // The text this cell's edit diffs from: the
                            // hub's, as of the last commit.
                            property string base: ""
                            readonly property real naturalH: Math.ceil(contentHeight) + topPadding + bottomPadding
                            onNaturalHChanged: tableRow.relayout()
                            width: tbl.colW(index)
                            height: tableRow.rowH
                            wrapMode: TextEdit.Wrap
                            leftPadding: 10; rightPadding: 10; topPadding: 8; bottomPadding: 8
                            verticalAlignment: TextEdit.AlignVCenter
                            font.family: view.proseFont
                            font.pixelSize: 14
                            font.weight: tableRow.index === 0 ? Font.Medium : Font.Normal
                            color: view.th.text
                            selectionColor: view.th.sel
                            selectedTextColor: view.th.text
                            background: Rectangle {
                                color: tableRow.index === 0 ? view.th.panel : "transparent"
                                Rectangle { anchors.right: parent.right; width: 1; height: parent.height
                                            color: view.th.border
                                            visible: cellField.index < tableRow.cells.length - 1 }
                                Rectangle { anchors.bottom: parent.bottom; width: parent.width; height: 1
                                            color: view.th.border
                                            visible: tableRow.index < tbl.nRows - 1 }
                                Rectangle { anchors.fill: parent; color: "transparent"
                                            border.color: view.th.accent; border.width: 1.5
                                            visible: cellField.activeFocus }
                            }
                            function sync() {
                                // As a block's editor: not before the hub's
                                // text includes what was typed here.
                                if (text !== base || !view.editCaughtUp(cell.obj, cell))
                                    return
                                view.took(cell.obj, cell.rev)
                                if (text === cell.text)
                                    return
                                var c = KbText.moved(text, cell.text, cursorPosition)
                                base = cell.text
                                text = cell.text
                                cursorPosition = c
                            }
                            // Commits as you type (debounced), on leaving the
                            // cell, and when the cell is torn down — adding a
                            // row rebuilds the grid under a focused cell.
                            function commit() {
                                cellCommit.stop()
                                if (text === base || !view.session.ready || cell.obj === "")
                                    return
                                var dd = KbText.diff(base, text, cursorPosition)
                                view.hub.applyBlockEdit(cell.obj, dd.pos, dd.removed, dd.inserted)
                                base = text
                            }
                            Timer { id: cellCommit; interval: 250; onTriggered: cellField.commit() }
                            onTextChanged: if (activeFocus && text !== base) cellCommit.restart()
                            onCellChanged: sync()
                            readonly property int refusals: view.refusals
                            onRefusalsChanged: sync()
                            Component.onCompleted: { sync(); tableRow.relayout() }
                            Component.onDestruction: commit()
                            onActiveFocusChanged: if (!activeFocus) commit()
                            // A cell is one line of meaning: Enter goes to the one below
                            // instead of breaking the line, and from the last out of the table.
                            Keys.onReturnPressed: function(event) {
                                event.accepted = true
                                commit()
                                if (tableRow.index + 1 < tbl.nRows) tbl.go(tableRow.index + 1, index)
                                else if (!view.focusNeighbor(tbl.leaf.object, 1, 0) && view.mayEdit()) view.hub.addBlockAtEnd()
                            }
                            Keys.onPressed: function(event) {
                                var tab = event.key === Qt.Key_Tab ? 1 : event.key === Qt.Key_Backtab ? -1 : 0, on = cursorPosition
                                if (tab !== 0) { commit(); tbl.goOn(tableRow.index, index, tab); event.accepted = true; return }
                                if (event.key === Qt.Key_Escape) { event.accepted = true; commit(); view.zoomOutToCanvas(); return }
                                if (event.matches(StandardKey.Paste) && !readOnly) {
                                    var clip = view.fromClipboard()
                                    if (/[\t\n]/.test(clip.trim())) { event.accepted = true; tbl.pour(tableRow.index, index, clip); return }
                                }
                                if ((event.key === Qt.Key_Down || event.key === Qt.Key_Up) && (event.modifiers & ~Qt.KeypadModifier) === 0) {
                                    var by = event.key === Qt.Key_Down ? 1 : -1, r = positionToRectangle(on), edge = positionToRectangle(by > 0 ? length : 0)
                                    if (r.y === edge.y) {
                                        event.accepted = true
                                        var to = tableRow.index + by
                                        if (to >= 0 && to < tbl.nRows) tbl.go(to, index)
                                        else view.focusNeighbor(tbl.leaf.object, by, by > 0 ? 0 : 1e9)
                                        return
                                    }
                                }
                                event.accepted = view.fields.press(cellField, event)
                            }
                            Keys.onEnterPressed: function(event) { Keys.returnPressed(event) }
                        }
                    }
                }
            }
        }
    }
    // + row: a strip under the table
    Rectangle {
        objectName: "tableAddRow"
        y: grid.height + 4
        width: grid.width; height: 18; radius: 4
        color: addRowArea.containsMouse ? view.th.hover : "transparent"
        opacity: tblHover.hovered ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
        Label { anchors.centerIn: parent; text: "+"; color: view.th.dim; font.pixelSize: 14 }
        MouseArea { id: addRowArea; anchors.fill: parent; hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view.hub.tableAddRow(tbl.table.payload) }
        ToolTip.visible: addRowArea.containsMouse
        ToolTip.delay: 600
        ToolTip.text: "add a row"
    }
    // + column: a strip on the right
    Rectangle {
        objectName: "tableAddCol"
        x: grid.width + 4
        width: 18; height: grid.height; radius: 4
        color: addColArea.containsMouse ? view.th.hover : "transparent"
        opacity: tblHover.hovered ? 1 : 0
        Behavior on opacity { NumberAnimation { duration: 120 } }
        Label { anchors.centerIn: parent; text: "+"; color: view.th.dim; font.pixelSize: 14 }
        MouseArea { id: addColArea; anchors.fill: parent; hoverEnabled: true
                    cursorShape: Qt.PointingHandCursor
                    onClicked: view.hub.tableAddCol(tbl.table.payload) }
        ToolTip.visible: addColArea.containsMouse
        ToolTip.delay: 600
        ToolTip.text: "add a column"
    }
}
