#!/usr/bin/env bash
# Seed the many-hands space into a Basecamp user dir, for initial-sync tests:
# seed one instance, leave the other fresh, join many-hands on both and watch
# the fresh one catch up.
#
#   seed.sh /tmp/bc042/user            # author's replica (default)
#   seed.sh /tmp/bc042/user reviewer
#
# The user dir must have run Nool once, so the per-instance hub dir exists.
# Basecamp must not be running on that user dir.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
user=${1:?usage: seed.sh <basecamp user dir> [author|reviewer]}
who=${2:-author}
hub=$(find "$user/module_data/hashweb_ui_backend" -maxdepth 2 -type d -name hub 2>/dev/null | head -1)
[ -n "$hub" ] || { echo "no Nool hub dir under $user; launch Nool there once first" >&2; exit 1; }
mkdir -p "$hub/spaces"
cp "$here/$who/many-hands.bin" "$hub/spaces/many-hands.bin"
echo "seeded $hub/spaces/many-hands.bin ($who)"
