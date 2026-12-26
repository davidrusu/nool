#!/bin/sh
# Regenerates the brand SVGs, src/qml/Brand.js and the app icon (src/icons/nool.png).
set -e
cd "$(dirname "$0")"
nix shell nixpkgs#nodejs nixpkgs#resvg --command sh -c '
  node gen.js
  resvg -w 256 -h 256 icon.svg ../../src/icons/nool.png'
