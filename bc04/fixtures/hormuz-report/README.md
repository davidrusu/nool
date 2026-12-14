# hormuz-report fixture

State from the two-instance Basecamp 0.4.2 session on 2026-12-14: a collaborative report on
the Strait of Hormuz, two pages, written by "historian" and "cartographer".

- `historian/`, `cartographer/`: each replica's `hormuz-report.bin` at shutdown. They are
  byte-identical (fully converged). About 2,700 edits, with headings, lists, bold and italic,
  three images, a table, an equation, a page link and a resolved comment thread.
- `images/`: the map and charts as uploaded, plus the scripts that drew them
  (`map.py` writes the SVG, rendered with resvg; `charts.py` uses matplotlib). Figures are approximate.
- `seed.sh`: copies a replica into a Basecamp user dir (`seed.sh <user-dir> [historian|cartographer]`).

Initial-sync test: seed one user dir, leave the other without the space, start both and join
`hormuz-report` on both. The fresh side should end up with both pages, all three images
and the resolved comment.
