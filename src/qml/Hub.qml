import QtQuick

// All that is asked of the hub, one after another.
QtObject {
    id: hub
    property var view
    property var queue: []
    property var inflight: null
    property double inflightAt: 0
    function direct(method, args, onOk, onErr) {
        if (!view.session.ready || !view.session.backend || typeof view.session.backend[method] !== "function")
            return
        logos.watch(view.session.backend[method](args),
                    function(r) { hub.answer(r, onOk, onErr) },
                    function(e) { hub.rejected(method, e, onErr) })
    }
    // A call the transport refused (bad params, no such method): the backend never ran
    // it, so no error event follows. Unhandled, it would vanish.
    function rejected(method, e, onErr) {
        if (onErr) { onErr(e); return }
        var why = e && (e.message || e.detail || e.code) || String(e)
        view.reportError(method.replace(/_/g, " ") + " was refused: " + why)
    }
    // The methods that change the space.
    readonly property var edits: /^(withdraw|commit|new|delete|rename|drop|canvas|title|apply|split|join_block|open_block|set_block|mark|unmark|upload|add|reply|resolve|insert|table|move|make|paste|undo|put_back)_?/
    // Those that change the open document.
    readonly property var pageEdits: /^(rename_page|open_block|delete_block|apply_|split_|join_block|set_block|mark_block|unmark|upload|add_|insert|table|move_block|drop_block|drop_to|make|paste|undo)/
    function call(method, args, onOk, onErr) {
        if (!view.session.ready || !view.session.backend || typeof view.session.backend[method] !== "function")
            return
        // Refused here: the hub would only say so after the change had shown.
        if ((view.readOnly && edits.test(method)) || ((view.shownVersion !== "" || view.trashed.on) && pageEdits.test(method) && !(args && args.canvas) && method !== "undo_group")) {
            view.sayReadOnly()
            if (onErr) onErr({ kind: "domain", code: "read-only", message: "", detail: "" })
            return
        }
        // Someone who opens or makes a page is not taken to another.
        if (/^(open|new|canvas)_/.test(method)) view.restorePage = false
        queue.push({ method: method, args: args, onOk: onOk, onErr: onErr })
        pump()
    }
    function pump() {
        if (inflight || queue.length === 0 || !view.session.ready)
            return
        var job = queue.shift()
        inflight = job
        inflightAt = Date.now()
        logos.watch(view.session.backend[job.method](job.args),
                    function(r) { hub.settle(job); hub.answer(r, job.onOk, job.onErr) },
                    function(e) { hub.settle(job); hub.rejected(job.method, e, job.onErr) })
    }
    // A `{ failure }` arm is an error, as logos-core-nim's bridge reports it; Basecamp
    // 0.4.x hands it over as the answer.
    function answer(r, onOk, onErr) {
        if (r && r.failure) {
            if (onErr)
                onErr({ kind: "domain", code: r.failure.code || "failed",
                        message: r.failure.detail || "", detail: r.failure.detail || "" })
        } else if (onOk) {
            onOk(r)
        }
    }
    function settle(job) {
        if (inflight !== job)
            return  // already abandoned by the watchdog
        inflight = null
        // It has the edit: the page can be set with it, before the push that says so.
        if (edits.test(job.method)) view.typst.ask()
        Qt.callLater(pump)
    }
    // Drops the queue (backend gone, or restarted).
    function reset() {
        queue = []
        inflight = null
        // A new backend has seen none of our edits, and will report none.
        view.maps.lastEditSeq = {}
        view.pageState.takeBack()
    }
    // `args` with the version of the block's text its positions count in:
    // the one the editor last took from the hub (view.took).
    function based(args) {
        var rev = view.maps.tookRev[args.object]
        if (rev !== undefined)
            args.base = rev
        return args
    }
    // What `f` does is one step to undo (with `really` false, no more than itself).
    property bool grouped: false
    // `mend`: they are part of the step that wrote what they are put beside.
    function together(f, really, mend) {
        if (grouped || really === false) { f(); return }
        grouped = true
        call("undo_group", mend ? { on: true, mend: true } : { on: true })
        f()
        call("undo_group", { on: false })
        grouped = false
    }
    // Takes out what is still to be done and `f` picks, and answers it.
    function takeBack(f) {
        var out = queue.filter(f)
        queue = queue.filter(function(j) { return !f(j) })
        return out
    }
    function setHandle(h) { direct("set_handle", { handle: h }) }
    // `object`: the block's, whose text the caret counts in; none in a title.
    function announcePresence(page, block, caret, object) {
        var args = { page: page, block: block, caret: caret }
        if (object) args.object = object
        direct("announce_presence", object ? based(args) : args)
    }
    // `by`: what a link had beside the name, { secret } or { origin, channel }. A name without is a new space's.
    function joinSpace(space, by, onErr) {
        view.titleField.commit()
        call("join_space", Object.assign({ space: space }, by), null, onErr)
    }
    function leaveSpace() { view.titleField.commit(); call("leave_space", {}) }
    function setOffline(off) { call("set_offline", { offline: off }) }
    // A title still being typed belongs to the page it was typed on.
    function openPage(page) { view.trail.leave(); view.titleField.commit(); call("open_page", { page: page }) }
    function newSubpage() { view.trail.leave(); view.titleField.commit(); call("new_subpage", {}) }
    // From the list of pages. After the open one, the backend opens the first there is: if that is
    // a board, it is shown as one.
    function deletePage(page) {
        var title = view.titleOf(page), over = function() {
            view.listChanged()
            view.toast.show("“" + title + "” is in the trash. " + view.canvasView.undoKey + " brings it back.", view.th.amber)
        }
        if (page !== view.currentPage) { call("canvas_delete", { node: page }, over); return }
        view.restorePage = true
        call("delete_page", {}, over)
    }
    function renameNode(node, title) { call("canvas_rename", { node: node, title: title }) }
    // By its title above the page: undone there.
    function renamePage(page, title) { view.listed = { at: -1, done: 0, undone: 0 }; call("canvas_rename", { node: page, title: title, in_page: true }) }
    function dropPage(src, target, zone) {
        call("drop_page", { src: src, target: target, zone: zone }, view.listChanged)
    }
    // A version of the open document, "" for the draft.
    function showVersion(v) { view.titleField.commit(); call("show_version", v ? { version: v } : {}) }
    // Each edit carries a sequence number; block_updated says which of
    // ours it includes (view.editCaughtUp).
    function applyBlockEdit(object, pos, removed, inserted) {
        if (view.pageReadOnly) { view.sayReadOnly(); return }
        view.strayOn(object, pos, removed, inserted)
        var seq = ++view.editSeq
        view.maps.lastEditSeq[object] = seq
        var last = queue.length > 0 ? queue[queue.length - 1] : null
        if (last && last.method === "apply_block_edit" && last.args.object === object) {
            var a = last.args
            if (removed === 0 && a.pos + a.inserted.length === pos) {
                a.inserted += inserted          // typing on
                a.seq = seq
                return
            }
            if (inserted === "" && a.inserted === "" && pos + removed === a.pos) {
                a.pos = pos                     // backspacing on
                a.removed += removed
                a.seq = seq
                return
            }
        }
        var args = based({ object: object, pos: pos, removed: removed, inserted: inserted, seq: seq })
        var again = view.retyping
        call("apply_block_edit", args, null, function() { view.refused(args, again) })
    }
    function markBlockRange(object, start, end, kind, value) {
        call("mark_block_range", based({ object: object, start: start, end: end, kind: kind, value: value }))
    }
    function unmarkBlockRange(object, start, end, kind) {
        call("unmark_block_range", based({ object: object, start: start, end: end, kind: kind }))
    }
    function makeHeading(object) { call("make_heading", { object: object }) }
    function makeBlockRegion(object, kind) { call("make_block_region", { object: object, kind: kind }) }
    // `act`: how it is shaped; a plain one opens here first (view.openBlock).
    function markRanges(ranges, kind, value) {
        call("mark_ranges", { kind: kind, value: value, ranges: ranges.map(function(r) {
            return based({ object: r.obj, start: r.start, end: r.end })
        }) })
    }
    function insertBlockAfter(object, act) { call("insert_block_after", { object: object, act: act }) }
    function addBlockAtEnd() { call("add_block_at_end", {}) }
    function moveBlock(object, delta) { call("move_block", { object: object, delta: delta }) }
    function dropBlock(src, target, dir) { call("drop_block", { src: src, target: target, dir: dir }) }
    function dropToEnd(src) { call("drop_to_end", { src: src }) }
    function pasteMarkdown(object, pos, md) { call("paste_markdown", based({ object: object, pos: pos, md: md })) }
    function insertTable(object, pos) { call("insert_table", based({ object: object, pos: pos }), function() { view.landAt(object, 0) }) }
    function tableAddRow(table) { call("table_add_row", { table: table }) }
    function tableAddCol(table) { call("table_add_col", { table: table }) }
    // `at`: { object, pos, base }, taken when the finder opened.
    function insertPageLink(at, page) {
        call("insert_page_link", { object: at.object, pos: at.pos, base: at.base, page: page },
             function() { view.landAt(at.object, at.pos + 1) })
    }
    function addComment(object, start, end) {
        call("add_comment", based({ object: object, start: start, end: end }))
    }
    function replyComment(tag, text) { call("reply_comment", { tag: tag, text: text }) }
    // One's own that begins with `lead` says this now, or is gone.
    function rewordComment(tag, lead, text) { call("reply_comment", { tag: tag, text: text, instead: lead }) }
    function resolveComment(tag) { view.resolved[tag] = true; call("resolve_comment", { tag: tag }) }
    function reopenComment(tag) { call("resolve_comment", { tag: tag, open: true }) }

    // An artifact's bytes as a displayable URL ("" until they arrive, or
    // when they are not PNG/JPEG: the sandbox decodes only those).
    function requestImage(artifact) {
        if (view.maps.imageCache[artifact] || view.maps.imagePending[artifact])
            return
        view.maps.imagePending[artifact] = true
        direct("request_image", { artifact: artifact }, function(r) {
            view.maps.imagePending[artifact] = undefined
            if (view.maps.originals[artifact] === "shown")
                return
            var url = view.pictures.take(r && r.data_url)
            if (url === "")
                return
            view.maps.imageCache[artifact] = url
            view.imageCacheRev++
        }, function() { view.maps.imagePending[artifact] = undefined })
    }

    // A big picture's artifact is a preview; its original is in storage.
    // Asked for by the page that shows it, not by cards: "asked" while it
    // is on its way, "shown" once it has taken the preview's place, "none"
    // for a picture that is all here. Unset again when nobody has it.
    function requestOriginal(artifact) {
        if (!view.session.bc04 || view.maps.originals[artifact])
            return
        view.maps.originals[artifact] = "asked"
        direct("request_original", { artifact: artifact }, function(r) {
            if (r && r.state === "ready")
                view.showOriginal(artifact, r.data_url)
            else if (r && r.state === "none")
                view.maps.originals[artifact] = "none"
        }, function() { view.maps.originals[artifact] = undefined })
    }

    // Image upload: the host's file picker hands back an opaque token
    // (no paths reach the sandbox), and the bridge streams the file to
    // upload_init / upload_chunk / upload_finalize.
    function insertImage(object) {
        if (!view.session.ready)
            return
        if (view.pageReadOnly) { view.sayReadOnly(); return }
        if (view.session.bc04) {
            view.imagePicker.pick(object)
            return
        }
        logos.request("pickFile", { title: "Insert image",
                                    filter: "Images (*.png *.jpg *.jpeg)" }, function(res) {
            var data = res && res.ok ? res.data : null
            var token = data ? (data.token || data.fileToken) : ""
            if (!token)
                return
            view.uploading = true
            logos.streamUpload(token, view.session.moduleName, { initParams: { object: object } },
                               function() { view.uploading = false },
                               function(err) {
                                   view.uploading = false
                                   view.errorBar.show("image upload failed (" + view.errText(err) + ")")
                               })
        })
    }
}
