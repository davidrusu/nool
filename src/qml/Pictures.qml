import QtQuick

// The pictures there are, as URLs that an Image loads. Basecamp keeps them for an app: so many and
// no more, and what is over that is not shown at all. The same picture is there once, whoever
// shows it, so it is let go of only when the last of them has dropped it.
QtObject {
    property var store: typeof SandboxImages === "undefined" ? null : SandboxImages
    // A little below what Basecamp allows (its SandboxImages.h).
    property int most: 4000
    property real room: 60 * 1024 * 1024  // bytes
    // Lets go of something that is not looked at, or answers false.
    property var makeRoom: function() { return false }
    readonly property var kept: new Map()  // by URL: { uses, size }
    readonly property var all: ({ size: 0 })  // no property: whoever takes one does not depend on it

    // The URL for a data:image/png|jpeg one. Each is to be dropped once.
    function take(dataUrl) {
        if (!dataUrl) return ""
        if (!store) return dataUrl  // outside Basecamp
        var more = dataUrl.length * 3 / 4
        while ((kept.size >= most || all.size + more > room) && makeRoom()) {}
        var url = store.sourceFor(dataUrl), it = kept.get(url)
        if (it) it.uses++
        else if (url) {
            kept.set(url, { uses: 1, size: more })
            all.size += more
        }
        return url
    }
    function drop(url) {
        var it = kept.get(url)
        if (!it || --it.uses > 0) return
        kept.delete(url)
        all.size -= it.size
        store.release(url)
    }
}
