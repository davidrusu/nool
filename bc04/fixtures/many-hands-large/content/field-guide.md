# How to read this guide

Every sequence CRDT answers the same two questions. First, how does a character name the place it goes, so that the name still means the same thing after other people's edits? Second, when two characters claim the same place, which one comes first? The algorithms below differ mostly in their answers, and the answers decide the rest: how much metadata each character carries, what happens to deleted text, and whether concurrent runs interleave.

Each entry gives the paper, the position scheme, the tie-break, and what it costs. The comparison table at the end puts them side by side.

# WOOT (2006)

WOOT ("WithOut Operational Transformation") came from Oster, Urso, Molli and Imine at INRIA. It is usually counted as the first sequence CRDT, although the term did not exist yet.

Each character records the two characters it was typed between: its *previous* and *next* neighbour at the moment of insertion. An insert is only applied once both neighbours exist locally, so the document is always a consistent order of "this goes between those two".

- **Position scheme:** a pair of neighbour ids, `(prev, next)`.
- **Tie-break:** when several characters claim the same gap, WOOT walks the characters between the two neighbours and orders the contenders by site id.
- **Deletion:** characters are never removed, only hidden. A deleted character can still be someone's neighbour.
- **Cost:** the integration walk is quadratic in the worst case, which made WOOT slow on long documents. Later variants (WOOTO, WOOTH) cut the constant but kept the shape.

WOOT's lasting idea is that a position should be described relative to *other characters*, not as a number. Every algorithm after it keeps that idea in some form.

# Treedoc (2009)

Treedoc, by Preguiça, Marquès, Shapiro and Letia, stores the document as a binary tree and reads it with an in-order walk. A character's position is its path from the root: left is 0, right is 1.

To insert between two characters, you allocate a fresh path that falls between theirs in in-order sequence. Concurrent inserts at the same path become *mini-nodes* ordered by site id.

- **Position scheme:** a bit path, with disambiguators for concurrent inserts.
- **Tie-break:** site id within a mini-node.
- **Deletion:** tombstones, with an optional "flatten" that rebuilds a balanced tree, but only when nobody is editing concurrently.
- **Cost:** paths grow with the depth of the tree, so unbalanced editing (always typing at the end) makes ids long.

Treedoc showed that the identifier itself can encode the order, so no walk over neighbours is needed. Its weakness is that identifiers grow, and keeping them short needs coordination.

# RGA (2011)

The Replicated Growable Array comes from Roh, Jeon, Kim and Lee's paper on replicated abstract data types. It is simple and it is fast, which is why so many systems use it, including Automerge.

Each character names *one* reference: the character it was typed after. Each insert also carries a Lamport timestamp. To integrate an insert, you find its reference, then skip past every character that sits after that reference with a *larger* timestamp, and place the new character there.

- **Position scheme:** one reference id, the left neighbour.
- **Tie-break:** larger timestamp first, then site id.
- **Deletion:** tombstones.
- **Cost:** integration is linear in the number of concurrent siblings at that spot, which in practice is tiny.

RGA is equivalent to a tree where each character is a child of its reference, with siblings in timestamp order, read depth-first. That tree view is what makes its interleaving behaviour easy to see: two people's runs both hang off the same reference, and nothing stops their children from alternating.

# Logoot (2009) and LSEQ (2013)

Logoot, by Weiss, Urso and Molli, gives each character a *dense* identifier: a list of (digit, site) pairs that sorts lexicographically. Between any two identifiers there is always room for another, so an insert just picks an identifier between its neighbours'.

- **Position scheme:** a dense, totally ordered identifier.
- **Tie-break:** built into the identifier, through the site component of each digit.
- **Deletion:** real deletion is possible. Nothing else refers to the deleted character, so no tombstone is needed.
- **Cost:** identifiers grow when people keep inserting into the same gap.

LSEQ, by Nédelec, Molli, Mostefaoui and Desmontils, keeps Logoot's shape but chooses identifiers more cleverly. It doubles the base at each level and alternates between allocating near the left and near the right neighbour, which keeps identifiers short for common editing patterns.

The family's appeal is the lack of tombstones. Its known problem is interleaving: two runs typed into the same gap draw their identifiers from the same interval, and the identifiers can alternate.

# YATA and Yjs (2016)

YATA ("Yet Another Transformation Approach") is from Nicolaescu, Jahns, Derntl and Klamma, and it is the algorithm behind Yjs, by Kevin Jahns.

Each character records *both* neighbours at insertion time, its left origin and its right origin. The integration rule uses both to decide where a concurrent insert goes, and it is careful to keep one person's run together when two people type into the same gap.

- **Position scheme:** left origin and right origin.
- **Tie-break:** by origins first, then client id.
- **Deletion:** tombstones, but Yjs merges consecutive items into one *struct*. A run of 10,000 characters typed in order costs one struct, not 10,000.
- **Cost:** very low in practice. Run merging is what made Yjs fast enough for real editors.

YATA's original paper claimed it avoided interleaving. The 2019 interleaving-anomalies study found cases where it still interleaves backward typing, which is part of what motivated Fugue.

# Automerge (2017)

Automerge, by Kleppmann and Beresford, is a JSON CRDT: maps, lists and text nested inside each other, all merged automatically. Its text and lists use RGA.

Its main contribution is not a new sequence algorithm but the rest of a document: how a list of objects, each with its own fields, merges when people edit different parts of it. Later versions moved to a columnar binary format that compresses the per-character metadata very well.

# Peritext (2022)

Peritext, by Litt, Lim, Kleppmann and van Hardenberg, is about *formatting*. Plain sequence CRDTs merge characters. Bold, italic and links are spans over those characters, and they need their own merge rules.

Peritext anchors each formatting span to characters, not positions, and decides for each mark whether it *expands* to cover text typed at its edge. Bold expands: if you type at the end of a bold word, you keep typing bold. A link does not: text typed after a link is not part of the link.

Nool's comments use the same idea. A comment is a mark whose kind names its thread, and resolving it removes the mark.

# Fugue (2023)

Fugue, by Weidner and Kleppmann, is the algorithm the previous page is about. Like YATA, each character has a left origin and a right origin. Unlike YATA, Fugue arranges them in a tree where each character is either a *left child* or a *right child* of its origin, and it proves that the result is **maximally non-interleaving**: forward runs never interleave, and backward runs interleave only when no algorithm could avoid it.

- **Position scheme:** left origin, plus a right origin used to decide which side to hang from.
- **Tie-break:** replica id among siblings on the same side.
- **Deletion:** tombstones.
- **Cost:** comparable to RGA. The paper includes an optimised version, FugueMax, and a list implementation competitive with Yjs.

# Eg-walker (2024)

Eg-walker, by Gentle and Kleppmann, changes the question. Instead of keeping CRDT metadata for every character forever, it stores the *event graph*: the edits as people made them, with their causal parents. To merge, it replays the parts of the graph that are concurrent through a temporary CRDT, then throws that CRDT away.

The result is an editor that, most of the time, looks like a plain string plus a log, and only pays for CRDT bookkeeping during merges. Loading a document is as fast as reading the text, and the in-memory state between merges is close to that of a plain text editor.

It is the clearest sign of where the field is heading: the CRDT becomes an algorithm you run when you need it, not a data structure you carry around.

# Where hashseq sits

hashseq names every operation by the hash of its content and its dependencies, so an id is something anyone can recompute, and a replica can check that it has an operation exactly. Its insert rule is Fugue's, so it inherits the non-interleaving guarantee.

Content addressing changes a few things that are usually design choices:

1. **Deduplication is free.** The same operation arriving twice has the same id.
2. **Sync is a set difference.** Two replicas compare the tips of their graphs and send what the other lacks.
3. **No site ids are needed for uniqueness.** Two operations with identical content and dependencies *are* the same operation.

The cost is the hash itself: 32 bytes per id. Stored naively, a long paste would cost 32 bytes per character, so the encoding has to exploit runs the way Yjs's structs do.

# Comparison

| Algorithm | Year | Position | Tie-break | Deletes | Interleaving |
| --- | --- | --- | --- | --- | --- |
| WOOT | 2006 | prev + next neighbour | site id | tombstones | can interleave |
| Treedoc | 2009 | tree path | site id | tombstones, flatten | can interleave |
| Logoot | 2009 | dense identifier | identifier | real deletes | interleaves |
| RGA | 2011 | left neighbour + timestamp | timestamp, site | tombstones | interleaves backward runs |
| LSEQ | 2013 | dense identifier | identifier | real deletes | interleaves |
| YATA | 2016 | left + right origin | origins, client | tombstones | some backward cases |
| Fugue | 2023 | left + right origin, tree | replica id | tombstones | maximally non-interleaving |
| Eg-walker | 2024 | event graph, replayed | as its inner CRDT | replay | as its inner CRDT |

# What a character costs

A rough way to compare metadata is the bytes each character carries beyond its own text. For an algorithm that stores an id and one reference per character, with ids of $b$ bytes, a document of $n$ characters of which $d$ were deleted costs about

$$
M = (n + d) \cdot 2b
$$

bytes of metadata before any compression. Run-length tricks replace $n$ with the number of runs $r$, and since people mostly type forward, $r$ is usually tiny next to $n$.

# A toy RGA

The whole of RGA's integration fits in a few lines. This version keeps the document as a flat list and ignores deletion.

```python
from dataclasses import dataclass

@dataclass(frozen=True)
class Char:
    id: tuple  # (lamport, site)
    ref: tuple | None  # the char it was typed after, None = start
    value: str

def integrate(doc: list[Char], c: Char) -> None:
    # Start just after the reference (or at the front).
    i = 0 if c.ref is None else next(k for k, x in enumerate(doc) if x.id == c.ref) + 1
    # Skip past siblings with larger ids: they were typed "later" at this spot.
    while i < len(doc) and doc[i].id > c.id:
        i += 1
    doc.insert(i, c)

def text(doc: list[Char]) -> str:
    return "".join(c.value for c in doc)
```

The `while` loop is the whole tie-break. It is also where interleaving comes from: it compares a new character only against the characters already sitting at its spot, and has no notion of which run they belong to.

# Glossary

- **Causal order:** an edit happens before another if the second was made by someone who had already seen the first.
- **Concurrent:** neither edit happened before the other.
- **Convergence:** replicas that have seen the same set of edits show the same document.
- **Intention preservation:** the merged result still reflects what each person meant. Hard to define, easy to recognise when it fails.
- **Tombstone:** a deleted element kept as an invisible placeholder, because other elements may refer to it.
- **Origin:** the neighbour (left or right) a character was typed next to.
- **Lamport timestamp:** a counter that goes up past any timestamp you have seen, giving a total order consistent with causality once ties break by site.
- **Site id / replica id / client id:** a name for a replica, used to break ties.
- **Dense identifier:** an identifier from a set with room between any two elements.
- **Run:** consecutive characters typed by one person in order. Most edits are runs.
- **Interleaving:** two concurrent runs ending up mixed character by character.
- **Event graph:** the edits as a DAG, each pointing to the edits it was made on top of.
- **Frontier:** the edits in a graph that nothing else depends on yet. Two replicas with the same frontier have the same history.
- **Delta sync:** sending only what the other replica lacks, computed from its frontier.
- **Mark:** formatting over a range of characters, anchored to the characters themselves.
- **Expanding mark:** a mark that grows to cover text typed at its edge, like bold.
- **Garbage collection:** removing tombstones that no future edit could refer to. Needs to know what every replica has seen.
- **Snapshot:** the whole state in one blob, used to bring a new replica up to date.
- **Content addressing:** naming data by the hash of its bytes, so the name verifies the content.

# Further reading

1. Oster, Urso, Molli, Imine. *Data consistency for P2P collaborative editing.* CSCW 2006.
2. Preguiça, Marquès, Shapiro, Letia. *A commutative replicated data type for cooperative editing.* ICDCS 2009.
3. Weiss, Urso, Molli. *Logoot: a scalable optimistic replication algorithm for collaborative editing on P2P networks.* ICDCS 2009.
4. Roh, Jeon, Kim, Lee. *Replicated abstract data types: building blocks for collaborative applications.* JPDC 2011.
5. Nédelec, Molli, Mostefaoui, Desmontils. *LSEQ: an adaptive structure for sequences in distributed collaborative editing.* DocEng 2013.
6. Nicolaescu, Jahns, Derntl, Klamma. *Near real-time peer-to-peer shared editing on extensible data types.* GROUP 2016.
7. Kleppmann, Beresford. *A conflict-free replicated JSON datatype.* IEEE TPDS 2017.
8. Kleppmann, Gomes, Mulligan, Beresford. *Interleaving anomalies in collaborative text editors.* PaPoC 2019.
9. Litt, Lim, Kleppmann, van Hardenberg. *Peritext: a CRDT for collaborative rich text editing.* CSCW 2022.
10. Weidner, Kleppmann. *The art of the Fugue: minimizing interleaving in collaborative text editing.* 2023.
11. Gentle, Kleppmann. *Collaborative text editing with Eg-walker: better, faster, smaller.* EuroSys 2025.
