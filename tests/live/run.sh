#!/bin/sh
# The view against the real hub, with no Basecamp and no screen.
# run.sh <folder with nool_lcn_hub.dylib, nool_lcn_ui.dylib and nool-typeset> <folder to work in>
set -eu
here=$(cd "$(dirname "$0")" && pwd)
qt=$(nix build --no-link --print-out-paths github:NixOS/nixpkgs/nixos-25.05#qt6.qtdeclarative)
mkdir -p "$2"
(cd "$here/../../bc04/host" && cargo build --offline --release --example serve --message-format=json) |
  sed -n 's/.*"executable":"\([^"]*serve\)".*/\1/p' > "$2/serve"
"$(cat "$2/serve")" "$1"/nool_lcn_hub.* "$1"/nool_lcn_ui.* "$2" 47110 > "$2/hub.log" 2>&1 &
hub=$!
trap 'kill $hub' EXIT
until grep -q ready "$2/hub.log"; do sleep 0.1; done
cd "$here"
QML_XHR_ALLOW_FILE_READ=1 QML_IMPORT_PATH=$qt/lib/qt-6/qml QT_QPA_PLATFORM=offscreen QT_QUICK_CONTROLS_STYLE=Basic \
  "$qt/bin/qmltestrunner" -input tst_live.qml ${CASES:-}
