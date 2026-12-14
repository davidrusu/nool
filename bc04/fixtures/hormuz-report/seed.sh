#!/usr/bin/env bash
# Seed the hormuz-report space into a Basecamp user dir, for initial-sync tests:
# seed one instance, leave the other fresh, join hormuz-report on both and watch
# the fresh one catch up.
#
#   seed.sh /tmp/bc042/user            # historian's replica (default)
#   seed.sh /tmp/bc042/user cartographer
#
# The user dir must have run Nool once, so the per-instance hub dir exists.
# Basecamp must not be running on that user dir.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
user=${1:?usage: seed.sh <basecamp user dir> [historian|cartographer]}
who=${2:-historian}
hub=$(find "$user/module_data/hashweb_ui_backend" -maxdepth 2 -type d -name hub 2>/dev/null | head -1)
[ -n "$hub" ] || { echo "no Nool hub dir under $user; launch Nool there once first" >&2; exit 1; }
mkdir -p "$hub/spaces"
cp "$here/$who/hormuz-report.bin" "$hub/spaces/hormuz-report.bin"
echo "seeded $hub/spaces/hormuz-report.bin ($who)"
