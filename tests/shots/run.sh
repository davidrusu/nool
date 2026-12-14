#!/usr/bin/env bash
# Renders the real view against a mock backend, one PNG per scene, for design review.
#   tests/shots/run.sh [out-dir]   (default: tests/shots/out)
set -euo pipefail
cd "$(dirname "$0")"
mkdir -p out
qt=$(nix build --no-link --print-out-paths nixpkgs#qt6.qtdeclarative)
export QML_IMPORT_PATH=$qt/lib/qt-6/qml QT_QPA_PLATFORM=offscreen QML_XHR_ALLOW_FILE_READ=1
"$qt/bin/qmltestrunner" -input shots.qml 2>&1 | grep -vE "qt.qpa|propagateSizeHints|does not support customization"
if [ -n "${1:-}" ]; then mkdir -p "$1" && cp out/*.png "$1"/; fi
ls out
