// Lookup tables Side.qml fills key by key. They live here, in a library module, not in
// `property var`s: Qt 6.9's incremental garbage collector can free an object held only by a
// QML var property while keys are still being added to it, and the next write crashes
// (QV4::Object::insertMember on a freed object, seen as a SIGSEGV when many pages change at
// once). A library module's variables are always reachable. And never `delete` a key: a
// removed key reshapes the object, and adding a key after that is what crashed. Write
// `undefined` instead (readers treat it as absent), or use a Map (pageRowRegistry).
.pragma library

// By seat (Side.qml): each side of the window fills its own.
var all = []
function fresh(seat) { return all[seat] = make() }

function make() { return {
    lastEditSeq: {},
    tookRev: {},
    rowed: {},          // the tables that got a row here
    imagePending: {},
    imageCache: {},
    originals: {},
    mathCache: {},
    blockAuthority: {},
    said: {},           // the hub's last word on each block
    pageRowRegistry: new Map(),
    spaceGraphs: new Map(),
    spaceOutlines: new Map(),
    knownPages: {},
    replyDrafts: {},
    carets: {},         // by page, { obj, pos }
    leafRegistry: {},
    leafPool: {},
    mathPending: {}
} }
