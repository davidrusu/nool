#!/bin/sh
# Regenerates the brand SVGs, src/qml/Brand.js and the app icon (src/icons/nool.png).
set -e
cd "$(dirname "$0")"
nix shell nixpkgs#python3 nixpkgs#resvg --command sh -c '
  python3 gen.py
  resvg -w 256 -h 256 icon.svg ../../src/icons/nool.png
  mkdir -p png
  for f in mark-*.svg wordmark-*.svg lockup-*.svg; do resvg -h 256 "$f" "png/${f%.svg}.png"; done'
