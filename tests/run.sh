#!/usr/bin/env bash
# Headless view tests: the real NoolView.qml against mock backends.
#   tst_flows  keyboard flows against a mock hub that really edits
#   tst_blocks random keys, late answers and a peer: each key as if there were no hub
#   tst_view   peer edits during drags/typing, re-render cost, surrogates
#   tst_spacedag  the space's DAG: layout, detail by size, what is read when
#   tst_markup  Typst written as if it were text
#   tst_peer   editing text a peer is changing, against a mock hub with versions
set -euo pipefail
cd "$(dirname "$0")"
# Qt 6.9: what Basecamp 0.4.x ships. Newer ones deliver some presses differently.
qt=$(nix build --no-link --print-out-paths github:NixOS/nixpkgs/nixos-25.05#qt6.qtdeclarative)
export QML_IMPORT_PATH=$qt/lib/qt-6/qml QT_QPA_PLATFORM=offscreen
# At once: each is its own process and window.
logs=$(mktemp -d)
trap 'rm -r "$logs"' EXIT
pids=()
for t in tst_*.qml; do
  "$qt/bin/qmltestrunner" -input "$t" "$@" >"$logs/$t" 2>&1 &
  pids+=($!)
done
status=0
i=0
for t in tst_*.qml; do
  wait "${pids[$i]}" || status=1
  i=$((i + 1))
  grep -vE "qt.qpa|propagateSizeHints|does not support customization" "$logs/$t" || true
done
exit $status
