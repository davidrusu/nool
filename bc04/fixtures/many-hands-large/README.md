# many-hands-large fixture

The many-hands space after the third test round (2026-12-15): the original report plus
two large pages, for testing large documents and initial sync.

- "A field guide to sequence CRDTs": 110 blocks (10 algorithm sections, a comparison
  table, display math, a Python block, a glossary, references).
- "Appendix: reading the source": hashseq's `run.rs` and `hashkv.rs` as two Rust code
  blocks (325 + 763 lines, ~40 K characters).
- `author/`, `reviewer/`: each instance's `many-hands.bin` (222 KB). The reviewer's copy
  was rebuilt from nothing by initial sync. Same nodes on both sides and no orphans; the
  author's copy has one extra empty object.
- `content/`: the markdown that was pasted. Each file's first line becomes the title
  when pasted into a page title.
- `seed.sh <user-dir> [author|reviewer]`: as with the other fixtures.

Reference numbers (NOOL_TIMING=1, before → after this round's fixes):
- keystroke in the 763-line block: 260–430 ms view update → about 40 ms
- typing sync lag to the peer: about 4 s after a burst → about 0.6 s
- initial sync of this space from nothing: about 45 s → about 20 s
