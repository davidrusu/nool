// Rendered by bc04/tools/gen_rep.py from contracts/nool_backend.cddl. Do not edit.
import QtQuick

// The session of the other half of a window in two, as if it were a backend: `first` is the real one,
// which passes on what is asked and said here.
QtObject {
    id: beside
    property var first
    property bool hostReady: false
    property var pageRows: []
    property var hubStatus
    property var statusMessage
    property var spaceId
    property var offline
    property var currentPage
    property var pageTitle
    property var pageKind
    property var titleConflict
    property var layout
    property var comments
    property var recentSpaces
    property var presence
    property var catchingUp
    property var readOnly
    property var locked
    property var asking
    property var review
    property var shownVersion
    property var trashed
    property var formatting
    signal error(var payload)
    signal blockUpdated(var payload)
    signal canvasChanged(var payload)
    signal focusBlock(var payload)
    signal focusTitle(var payload)
    signal uploadFinished(var payload)
    signal originalReady(var payload)
    signal originalMissing(var payload)

    function camel(s) { return s.replace(/_(.)/g, function(m, c) { return c.toUpperCase() }) }
    function take(state) { for (var k in state) beside[camel(k)] = state[k] }
    function ask(method, args) { return first.ask_beside({ method: method, args: args || {} }) }
    Component.onCompleted: logos.watch(ask("open"), function(r) {
        if (!r || !r.state) return
        take(r.state)
        pageRows = r.rows
        hostReady = true
    }, function() {})
    property Connections hears: Connections {
        target: beside.first
        function onBesideSaid(ev) {
            if (ev.name === "view_state_changed") beside.take(ev.payload)
            else if (ev.name === "pages") beside.pageRows = ev.payload.rows
            else beside[beside.camel(ev.name)](ev.payload)
        }
    }

    function get_view_state(args) { return ask("get_view_state", args) }
    function start(args) { return ask("start", args) }
    function join_space(args) { return ask("join_space", args) }
    function leave_space(args) { return ask("leave_space", args) }
    function set_offline(args) { return ask("set_offline", args) }
    function open_page(args) { return ask("open_page", args) }
    function new_page(args) { return ask("new_page", args) }
    function new_subpage(args) { return ask("new_subpage", args) }
    function delete_page(args) { return ask("delete_page", args) }
    function rename_page(args) { return ask("rename_page", args) }
    function drop_page(args) { return ask("drop_page", args) }
    function read_canvas(args) { return ask("read_canvas", args) }
    function canvas_create_board(args) { return ask("canvas_create_board", args) }
    function canvas_create_doc(args) { return ask("canvas_create_doc", args) }
    function canvas_set_pos(args) { return ask("canvas_set_pos", args) }
    function canvas_reparent(args) { return ask("canvas_reparent", args) }
    function canvas_add_ref(args) { return ask("canvas_add_ref", args) }
    function canvas_remove_ref(args) { return ask("canvas_remove_ref", args) }
    function canvas_rename(args) { return ask("canvas_rename", args) }
    function canvas_keep(args) { return ask("canvas_keep", args) }
    function canvas_tidy(args) { return ask("canvas_tidy", args) }
    function canvas_delete(args) { return ask("canvas_delete", args) }
    function trash(args) { return ask("trash", args) }
    function headings(args) { return ask("headings", args) }
    function agents(args) { return ask("agents", args) }
    function agents_let(args) { return ask("agents_let", args) }
    function agents_set(args) { return ask("agents_set", args) }
    function agents_picture(args) { return ask("agents_picture", args) }
    function put_back(args) { return ask("put_back", args) }
    function board_log(args) { return ask("board_log", args) }
    function people(args) { return ask("people", args) }
    function connect_chain(args) { return ask("connect_chain", args) }
    function attach_list(args) { return ask("attach_list", args) }
    function merge_space(args) { return ask("merge_space", args) }
    function set_member(args) { return ask("set_member", args) }
    function remove_member(args) { return ask("remove_member", args) }
    function ask_to_edit(args) { return ask("ask_to_edit", args) }
    function dismiss_asker(args) { return ask("dismiss_asker", args) }
    function show_version(args) { return ask("show_version", args) }
    function mark_ready(args) { return ask("mark_ready", args) }
    function withdraw_ready(args) { return ask("withdraw_ready", args) }
    function commit_page(args) { return ask("commit_page", args) }
    function page_commits(args) { return ask("page_commits", args) }
    function page_changes(args) { return ask("page_changes", args) }
    function apply_block_edit(args) { return ask("apply_block_edit", args) }
    function open_block(args) { return ask("open_block", args) }
    function open_blocks(args) { return ask("open_blocks", args) }
    function split_block(args) { return ask("split_block", args) }
    function join_block(args) { return ask("join_block", args) }
    function follow_caret(args) { return ask("follow_caret", args) }
    function delete_block(args) { return ask("delete_block", args) }
    function delete_blocks(args) { return ask("delete_blocks", args) }
    function set_block_kinds(args) { return ask("set_block_kinds", args) }
    function mark_ranges(args) { return ask("mark_ranges", args) }
    function set_block_kind(args) { return ask("set_block_kind", args) }
    function mark_block_range(args) { return ask("mark_block_range", args) }
    function unmark_block_range(args) { return ask("unmark_block_range", args) }
    function upload_init(args) { return ask("upload_init", args) }
    function upload_chunk(args) { return ask("upload_chunk", args) }
    function upload_finalize(args) { return ask("upload_finalize", args) }
    function upload_cancel(args) { return ask("upload_cancel", args) }
    function request_image(args) { return ask("request_image", args) }
    function typeset(args) { return ask("typeset", args) }
    function page_dag(args) { return ask("page_dag", args) }
    function space_dag(args) { return ask("space_dag", args) }
    function add_comment(args) { return ask("add_comment", args) }
    function reply_comment(args) { return ask("reply_comment", args) }
    function resolve_comment(args) { return ask("resolve_comment", args) }
    function insert_table(args) { return ask("insert_table", args) }
    function table_add_row(args) { return ask("table_add_row", args) }
    function table_add_col(args) { return ask("table_add_col", args) }
    function insert_page_link(args) { return ask("insert_page_link", args) }
    function move_block(args) { return ask("move_block", args) }
    function drop_block(args) { return ask("drop_block", args) }
    function drop_to_end(args) { return ask("drop_to_end", args) }
    function undo(args) { return ask("undo", args) }
    function undo_group(args) { return ask("undo_group", args) }
    function add_block_at_end(args) { return ask("add_block_at_end", args) }
    function make_heading(args) { return ask("make_heading", args) }
    function make_block_region(args) { return ask("make_block_region", args) }
    function insert_block_after(args) { return ask("insert_block_after", args) }
    function paste_markdown(args) { return ask("paste_markdown", args) }
    function as_typst(args) { return ask("as_typst", args) }
    function misspelt(args) { return ask("misspelt", args) }
    function spelling(args) { return ask("spelling", args) }
    function look(args) { return ask("look", args) }
    function announce_presence(args) { return ask("announce_presence", args) }
    function set_handle(args) { return ask("set_handle", args) }
    function upload_image(args) { return ask("upload_image", args) }
    function request_original(args) { return ask("request_original", args) }
}
