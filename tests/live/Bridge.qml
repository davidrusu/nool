import QtQuick

// Basecamp's `logos` for a view that has no Basecamp: the backend is asked over HTTP
// (bc04/host/examples/serve.rs), and is what nool.rep says it is.
QtObject {
    id: bridge
    property string at
    property QtObject backend: null
    signal viewModuleReadyChanged(string mod, bool isReady)
    signal viewModuleCrashed(string mod)
    function module(n) { return backend }
    function model(n, m, p) { return null }
    function isViewModuleReady(n) { return backend !== null }
    function watch(p, ok, err) { p.then(ok, err) }
    function request(i, params, cb) { cb({ ok: false }) }

    function ask(method, args) {
        return new Promise(function(ok, no) {
            var x = new XMLHttpRequest()
            x.onreadystatechange = function() {
                if (x.readyState !== XMLHttpRequest.DONE) return
                if (x.status === 200) ok(JSON.parse(x.responseText)); else no("no answer to " + method)
            }
            x.open("POST", at + method)
            x.send(JSON.stringify(args || {}))
        })
    }
    function camel(s) { return s.replace(/_(.)/g, function(m, c) { return c.toUpperCase() }) }
    function take(state) { for (var k in state) backend[camel(k)] = state[k] }
    function readPages() { ask("pages_snapshot").then(function(r) { backend.pageRows = r.rows }) }
    function heard(ev) {
        var n = ev.name.replace(/^nool_view\.|_event$/g, "")
        if (ev.side === 1) {
            if (n === "pages_delta") ask("ask_beside", { method: "pages_snapshot", args: {} }).then(function(r) { backend.besideSaid({ name: "pages", payload: { rows: r.rows } }) })
            else backend.besideSaid({ name: n, payload: ev.data })
            return
        }
        if (n === "view_state_changed") take(ev.data)
        else if (n === "pages_delta") readPages()
        else backend[camel(n)](ev.data)
    }
    function listen() { ask("events").then(function(l) { l.forEach(heard); listen() }) }

    // `rep`: the text of nool.rep.
    function start(rep) {
        var o = "import QtQuick\nQtObject {\n    property bool hostReady: false\n    property var pageRows: []\n", m, each
        for (each = /PROP\(QVariant (\w+)/g; (m = each.exec(rep));) o += "    property var " + m[1] + "\n"
        for (each = /SIGNAL\((\w+)/g; (m = each.exec(rep));) o += "    signal " + m[1] + "(var ev)\n"
        for (each = /SLOT\(QVariant (\w+)/g; (m = each.exec(rep));) o += "    property var " + m[1] + "\n"
        var made = Qt.createQmlObject(o + "}", bridge)
        for (each = /SLOT\(QVariant (\w+)/g; (m = each.exec(rep));) (function(n) { made[n] = function(a) { return ask(n, a) } })(m[1])
        backend = made
        ask("get_view_state").then(function(s) { take(s); readPages(); made.hostReady = true })
        listen()
    }
}
