# many-hands fixture

The second test report ("Many hands, one text": OT vs CRDTs, with a sub-page on
interleaving and Fugue), written in two Basecamp 0.4.2 instances on 2026-12-15.

- `author/`, `reviewer/`: each instance's `many-hands.bin`. Same content (equal
  clocks, no delta either way, no orphans), but not byte-identical: a map's nodes
  are stored in apply order, and the sub-page holds an offline/online concurrent
  edit that the two replicas applied in different orders.
- `images/`: the two figures (`timeline.py` renders `collab-timeline.png`;
  `diamond.svg` → `tp1-diamond.png` via resvg).
- `seed.sh <user-dir> [author|reviewer]`: copies one replica into a user dir's
  hub, for initial-sync tests (as with hormuz-report).

Contents: headings, bullets, a numbered list, inline + display math, a Python
code block, a pasted markdown table, two images, a resolved comment thread, an
open comment on the sub-page, and the concurrent "Bob … offline. / Alice … online."
merge.
