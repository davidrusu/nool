// Rendered by bc04/tools/gen_rep.py. Do not edit.

QVariant HashwebUiBackend::get_view_state(QVariantMap args) { return forward("get_view_state", args); }
QVariant HashwebUiBackend::start(QVariantMap args) { return forward("start", args); }
QVariant HashwebUiBackend::join_space(QVariantMap args) { return forward("join_space", args); }
QVariant HashwebUiBackend::leave_space(QVariantMap args) { return forward("leave_space", args); }
QVariant HashwebUiBackend::set_offline(QVariantMap args) { return forward("set_offline", args); }
QVariant HashwebUiBackend::open_page(QVariantMap args) { return forward("open_page", args); }
QVariant HashwebUiBackend::new_page(QVariantMap args) { return forward("new_page", args); }
QVariant HashwebUiBackend::new_subpage(QVariantMap args) { return forward("new_subpage", args); }
QVariant HashwebUiBackend::delete_page(QVariantMap args) { return forward("delete_page", args); }
QVariant HashwebUiBackend::rename_page(QVariantMap args) { return forward("rename_page", args); }
QVariant HashwebUiBackend::drop_page(QVariantMap args) { return forward("drop_page", args); }
QVariant HashwebUiBackend::title_enter(QVariantMap args) { return forward("title_enter", args); }
QVariant HashwebUiBackend::apply_block_edit(QVariantMap args) { return forward("apply_block_edit", args); }
QVariant HashwebUiBackend::split_block(QVariantMap args) { return forward("split_block", args); }
QVariant HashwebUiBackend::join_block(QVariantMap args) { return forward("join_block", args); }
QVariant HashwebUiBackend::set_block_kind(QVariantMap args) { return forward("set_block_kind", args); }
QVariant HashwebUiBackend::mark_block_range(QVariantMap args) { return forward("mark_block_range", args); }
QVariant HashwebUiBackend::unmark_block_range(QVariantMap args) { return forward("unmark_block_range", args); }
QVariant HashwebUiBackend::upload_init(QVariantMap args) { return forward("upload_init", args); }
QVariant HashwebUiBackend::upload_chunk(QVariantMap args) { return forward("upload_chunk", args); }
QVariant HashwebUiBackend::upload_finalize(QVariantMap args) { return forward("upload_finalize", args); }
QVariant HashwebUiBackend::request_image(QVariantMap args) { return forward("request_image", args); }
QVariant HashwebUiBackend::page_dag(QVariantMap args) { return forward("page_dag", args); }
QVariant HashwebUiBackend::add_comment(QVariantMap args) { return forward("add_comment", args); }
QVariant HashwebUiBackend::reply_comment(QVariantMap args) { return forward("reply_comment", args); }
QVariant HashwebUiBackend::resolve_comment(QVariantMap args) { return forward("resolve_comment", args); }
QVariant HashwebUiBackend::insert_table(QVariantMap args) { return forward("insert_table", args); }
QVariant HashwebUiBackend::table_add_row(QVariantMap args) { return forward("table_add_row", args); }
QVariant HashwebUiBackend::table_add_col(QVariantMap args) { return forward("table_add_col", args); }
QVariant HashwebUiBackend::insert_page_link(QVariantMap args) { return forward("insert_page_link", args); }
QVariant HashwebUiBackend::move_block(QVariantMap args) { return forward("move_block", args); }
QVariant HashwebUiBackend::drop_block(QVariantMap args) { return forward("drop_block", args); }
QVariant HashwebUiBackend::drop_to_end(QVariantMap args) { return forward("drop_to_end", args); }
QVariant HashwebUiBackend::add_block_at_end(QVariantMap args) { return forward("add_block_at_end", args); }
QVariant HashwebUiBackend::make_heading(QVariantMap args) { return forward("make_heading", args); }
QVariant HashwebUiBackend::make_block_region(QVariantMap args) { return forward("make_block_region", args); }
QVariant HashwebUiBackend::insert_block_after(QVariantMap args) { return forward("insert_block_after", args); }
QVariant HashwebUiBackend::paste_markdown(QVariantMap args) { return forward("paste_markdown", args); }
QVariant HashwebUiBackend::announce_presence(QVariantMap args) { return forward("announce_presence", args); }
QVariant HashwebUiBackend::set_handle(QVariantMap args) { return forward("set_handle", args); }

// A view-state field (snake_case, as the contract names it) onto its PROP.
void HashwebUiBackend::setStateField(const QString& field, const QVariant& value)
{
    if (field == QLatin1String("hub_status")) { setHubStatus(value); return; }
    if (field == QLatin1String("status_message")) { setStatusMessage(value); return; }
    if (field == QLatin1String("space_id")) { setSpaceId(value); return; }
    if (field == QLatin1String("offline")) { setOffline(value); return; }
    if (field == QLatin1String("current_page")) { setCurrentPage(value); return; }
    if (field == QLatin1String("page_title")) { setPageTitle(value); return; }
    if (field == QLatin1String("title_conflict")) { setTitleConflict(value); return; }
    if (field == QLatin1String("layout")) { setLayout(value); return; }
    if (field == QLatin1String("comments")) { setComments(value); return; }
    if (field == QLatin1String("recent_spaces")) { setRecentSpaces(value); return; }
    if (field == QLatin1String("presence")) { setPresence(value); return; }
}

// A backend event (its qualified id) onto its signal; false for one the view does not take.
bool HashwebUiBackend::emitEvent(const QString& id, const QVariantMap& payload)
{
    if (id == QLatin1String("hashweb_ui.error_event")) { Q_EMIT error(payload); return true; }
    if (id == QLatin1String("hashweb_ui.block_updated_event")) { Q_EMIT blockUpdated(payload); return true; }
    if (id == QLatin1String("hashweb_ui.focus_block_event")) { Q_EMIT focusBlock(payload); return true; }
    if (id == QLatin1String("hashweb_ui.focus_title_event")) { Q_EMIT focusTitle(payload); return true; }
    return false;
}

const QStringList& HashwebUiBackend::pageRoles()
{
    static const QStringList roles{QStringLiteral("obj"), QStringLiteral("origin"), QStringLiteral("title"), QStringLiteral("parent"), QStringLiteral("depth"), QStringLiteral("orphan"), QStringLiteral("conflicted")};
    return roles;
}
