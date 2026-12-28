#!/usr/bin/env python3
"""Renders Nool's Basecamp 0.4.x view contract from the backend's CDDL.

The view (src/qml) is written against logos-core-nim's projection of
contracts/nool_backend.cddl: each method `<m>_request` is a callable
`<m>(args)`, each field of `get_view_state_response` a property in camelCase
(kept current by `view_state_changed_event`), every other event `<e>_event` a
signal `<eCamel>(payload)`, and `pages_*` the `pages` model. This renders the
same surface as a QtRO .rep, plus the C++ glue the backend needs to forward
it all to nool-host:

  bc04/src/nool.rep          the view contract
  bc04/src/nool_glue.inc     slot declarations (inside the class)
  bc04/src/nool_glue.cpp.inc slot definitions, the view-state setter
                                   table and the event-signal table

Usage: gen_rep.py <contract.cddl> <out dir>   (or --check to compare)
"""
import re
import sys
from pathlib import Path

NS = "nool_view"


def camel(s):
    head, *rest = s.split("_")
    return head + "".join(w[:1].upper() + w[1:] for w in rest)


def block(text, name):
    m = re.search(rf"^{re.escape(NS)}\.{name}\s*=\s*\{{(.*?)^\}}", text, re.M | re.S)
    if not m:
        raise SystemExit(f"{name} not found")
    fields = []
    for line in m.group(1).splitlines():
        line = line.split(";")[0].strip()
        fm = re.match(r"\??\s*([a-z_][a-z0-9_]*)\s*:", line)
        if fm:
            fields.append(fm.group(1))
    return fields


def render(cddl):
    text = Path(cddl).read_text()
    methods = re.findall(rf"^{NS}\.([a-z0-9_]+)_request\s*=", text, re.M)
    events = [e for e in re.findall(rf"^{NS}\.([a-z0-9_]+)_event\s*=", text, re.M)
              if e not in ("view_state_changed", "agents_picture") and not e.endswith("_delta")]
    state = block(text, "get_view_state_response")
    rows = block(text, "page_row")
    # Served by the shim from the pages model, not forwarded.
    forwarded = [m for m in methods if m != "pages_snapshot"]

    rep = ["// Rendered by bc04/tools/gen_rep.py from contracts/nool_backend.cddl. Do not edit.",
           "#include <QVariant>", "#include <QVariantMap>", "",
           "class Nool", "{"]
    rep.append("    // The view state (get_view_state_response), kept current by view_state_changed_event.")
    for f in state:
        rep.append(f"    PROP(QVariant {camel(f)} READONLY)")
    rep.append("    // The hub link is up and the view may call (logos-core-nim's isViewModuleReady).")
    rep.append("    PROP(bool hostReady=false READONLY)")
    rep.append("    // The page list as rows: 0.4.x's model replica drops rows that land while it starts.")
    rep.append("    PROP(QVariantList pageRows READONLY)")
    rep.append("")
    for e in events:
        rep.append(f"    SIGNAL({camel(e)}(QVariantMap payload))")
    rep.append("    // A picked picture landed or not: { object, ?failure }.")
    rep.append("    SIGNAL(uploadFinished(QVariantMap payload))")
    rep.append("    // A full-size picture arrived ({ artifact, data_url }) or nobody has it now ({ artifact }).")
    rep.append("    SIGNAL(originalReady(QVariantMap payload))")
    rep.append("    SIGNAL(originalMissing(QVariantMap payload))")
    rep.append("")
    rep.append("    // One per contract method: the request as a map, the response (or { failure }) back.")
    for m in forwarded:
        rep.append(f"    SLOT(QVariant {m}(QVariantMap args))")
    rep.append("    // Basecamp 0.4 has no streamUpload: the view hands over the picked file's URL.")
    rep.append("    // uploadFinished tells how it went; a failure arm here means it never began.")
    rep.append("    SLOT(QVariant upload_image(QVariantMap args))")
    rep.append("    // The sharp version of a picture whose original is in storage: { state: none | fetching |")
    rep.append("    // ready, ?data_url }.")
    rep.append("    SLOT(QVariant request_original(QVariantMap args))")
    rep.append("}")

    decl = ["// Rendered by bc04/tools/gen_rep.py. Do not edit."]
    for m in forwarded:
        decl.append(f"    QVariant {m}(QVariantMap args) override;")
    decl.append("    QVariant upload_image(QVariantMap args) override;")
    decl.append("    QVariant request_original(QVariantMap args) override;")

    defs = ["// Rendered by bc04/tools/gen_rep.py. Do not edit.", ""]
    for m in forwarded:
        defs.append(f'QVariant NoolBackend::{m}(QVariantMap args) {{ return forward("{m}", args); }}')
    defs.append("")
    defs.append("// A view-state field (snake_case, as the contract names it) onto its PROP.")
    defs.append("void NoolBackend::setStateField(const QString& field, const QVariant& value)")
    defs.append("{")
    for f in state:
        c = camel(f)
        defs.append(f'    if (field == QLatin1String("{f}")) {{ set{c[:1].upper() + c[1:]}(value); return; }}')
    defs.append("}")
    defs.append("")
    defs.append("// A backend event (its qualified id) onto its signal; false for one the view does not take.")
    defs.append("bool NoolBackend::emitEvent(const QString& id, const QVariantMap& payload)")
    defs.append("{")
    for e in events:
        defs.append(f'    if (id == QLatin1String("{NS}.{e}_event")) {{ Q_EMIT {camel(e)}(payload); return true; }}')
    defs.append("    return false;")
    defs.append("}")
    defs.append("")
    defs.append("const QStringList& NoolBackend::pageRoles()")
    defs.append("{")
    defs.append("    static const QStringList roles{" + ", ".join(f'QStringLiteral("{r}")' for r in rows) + "};")
    defs.append("    return roles;")
    defs.append("}")

    return {
        "nool.rep": "\n".join(rep) + "\n",
        "nool_glue.inc": "\n".join(decl) + "\n",
        "nool_glue.cpp.inc": "\n".join(defs) + "\n",
    }


def main():
    args = [a for a in sys.argv[1:] if a != "--check"]
    check = "--check" in sys.argv
    out = Path(args[1])
    stale = []
    for name, body in render(args[0]).items():
        p = out / name
        if check:
            if not p.exists() or p.read_text() != body:
                stale.append(name)
        else:
            p.write_text(body)
    if stale:
        raise SystemExit("stale (run bc04/tools/gen_rep.py): " + ", ".join(stale))


if __name__ == "__main__":
    main()
