import QtQuick
import "Emacs.js" as Emacs

// Emacs keys in the fields that are not blocks: titles, names, searches. A field hands its keys to
// `press`; the kills are those of the page.
QtObject {
    id: keys
    property var view
    property Item field: null
    // The region goes from here to the caret, for as long as only commands move that.
    property int mark: -1
    property int left: -1       // where the last one left the caret
    property real column: 0     // what C-n and C-p keep to

    // Whether `event` was a command, and is done. Up and down out of a field are not.
    function press(f, event) {
        if (!view.emacsKeys || Emacs.isModifier(event.key)) return false
        var t = f.text, p = f.cursorPosition, q = -1, last = ""
        if (f !== field) { field = f; mark = -1; view.emacsLast = "" }
        else if (p !== left) { mark = -1; view.emacsLast = "" }
        var cmd = Emacs.command(event.key, event.modifiers, view.emacsPrefix), prev = view.emacsLast
        view.emacsPrefix = false
        if (view.whole.command(cmd)) return true
        if (cmd === "" && mark >= 0 && (event.modifiers & ~Qt.KeypadModifier) === 0)
            cmd = event.key === Qt.Key_Left ? "left" : event.key === Qt.Key_Right ? "right" : ""
        // Only what wraps has another line.
        var a = f.selectionStart, b = f.selectionEnd, wraps = f.lineCount !== undefined

        function go(to) {
            if (mark < 0) f.cursorPosition = to
            else f.select(Math.min(mark, t.length), to)
        }
        // `e` as those of Emacs.js. The field's own say of an edit is not given for one made here.
        function edit(e) {
            mark = -1
            if (!e || f.readOnly || (e.removed === 0 && e.inserted === "")) return
            f.deselect()
            if (e.removed > 0) f.remove(e.pos, e.pos + e.removed)
            if (e.inserted !== "") f.insert(e.pos, e.inserted)
            f.cursorPosition = Math.min(f.length, e.caret !== undefined ? e.caret : e.pos + e.inserted.length)
            edited()
        }
        function edited() { if (typeof f.textEdited === "function") f.textEdited() }
        function kill(from, to, before) {
            if (from === to || f.readOnly) return
            view.kill(t.substring(from, to), before)
            edit({ pos: from, removed: to - from, inserted: "" })
            last = "kill"
        }
        function put(from, to, s) {
            s = s.replace(/\s*\n\s*/g, " ")  // a field is one line
            edit({ pos: from, removed: to - from, inserted: s })
            view.yanked = { obj: f, pos: from, len: f.cursorPosition - from }
            last = "yank"
        }

        switch (cmd) {
        case "right": go(Emacs.right(t, p)); break
        case "left": go(Emacs.left(t, p)); break
        case "wordRight": go(Emacs.wordRight(t, p)); break
        case "wordLeft": go(Emacs.wordLeft(t, p)); break
        case "bracketRight": go(Emacs.bracket(t, p, 1)); break
        case "bracketLeft": go(Emacs.bracket(t, p, -1)); break
        case "indentStart": go(Emacs.indentStart(t, p)); break
        case "lineStart": go(wraps ? Emacs.seenStart(f, t, p) : 0); break
        case "lineEnd": go(wraps ? Emacs.seenEnd(f, t, p) : t.length); break
        case "docStart": go(0); break
        case "docEnd": go(t.length); break
        case "down": case "up":
            if (!wraps) return false
            var r = f.positionToRectangle(p)
            if (prev !== "vertical") column = r.x
            q = f.positionAt(column, cmd === "down" ? r.y + r.height * 1.5 : r.y - r.height * 0.5)
            if (f.positionToRectangle(q).y === r.y) return false
            go(q)
            last = "vertical"
            break
        case "prefix": view.emacsPrefix = true; break
        case "mark": mark = p; f.deselect(); break
        case "markBlock": mark = t.length; go(0); break
        case "exchange": if (mark >= 0) { q = mark; mark = p; go(q) } break
        case "cancel":
            if (mark < 0 && a === b) return false
            mark = -1
            f.deselect()
            break
        case "copyRegion": if (a !== b) { view.kill(t.substring(a, b)); mark = -1; f.deselect() } break
        case "killRegion": kill(a, b); break
        case "killWord": kill(p, Emacs.wordRight(t, p)); break
        case "killWordBack": kill(Emacs.wordLeft(t, p), p, true); break
        case "killLine": kill(p, wraps ? Emacs.killLineEnd(f, t, p) : t.length); break
        case "delete": if (a !== b) edit({ pos: a, removed: b - a, inserted: "" }); else edit({ pos: p, removed: Emacs.right(t, p) - p, inserted: "" }); break
        case "yank":
            var s = view.fromClipboard()
            if (s !== "" && s !== view.kills[0]) view.kills.unshift(s)
            view.killAt = 0
            if (s !== "") put(a, b, s)
            break
        case "yankPop":
            if (prev !== "yank" || !view.yanked || view.yanked.obj !== f) break
            view.killAt = (view.killAt + 1) % view.kills.length
            put(view.yanked.pos, view.yanked.pos + view.yanked.len, view.kills[view.killAt])
            break
        case "undo": f.undo(); edited(); break
        case "redo": f.redo(); edited(); break
        case "transpose": edit(Emacs.transpose(t, p)); break
        case "upper": case "lower": case "capital": edit(Emacs.recase(t, p, cmd)); break
        default: view.emacsLast = ""; return false
        }
        view.emacsLast = last
        left = f.cursorPosition
        return true
    }
}
