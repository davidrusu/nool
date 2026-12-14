#!/usr/bin/env bash
# Headless view tests: the real HashwebView.qml against mock backends.
#   tst_flows  keyboard flows against a mock hub that really edits
#   tst_view   peer edits during drags/typing, re-render cost, surrogates
set -euo pipefail
cd "$(dirname "$0")"
qt=$(nix build --no-link --print-out-paths nixpkgs#qt6.qtdeclarative)
export QML_IMPORT_PATH=$qt/lib/qt-6/qml QT_QPA_PLATFORM=offscreen
status=0
for t in tst_*.qml; do
  "$qt/bin/qmltestrunner" -input "$t" "$@" 2>&1 | grep -vE "qt.qpa|propagateSizeHints|does not support customization" || status=1
done
exit $status
