# Nool: todo

What is left to do on Nool, most pressing first. The view and the Basecamp host are
in this repo; the hub is in [nool-module](https://github.com/davidrusu/nool-module), where the
`rust-lib` paths below are.

## 0.7

Released once this list is done (there is no 0.6.2 release).

- [x] One-element removes, sent as runs; topic `/nool/2/`
- [x] Edits name the version of the text they were made against
- [x] Photos lose their metadata
- [x] Lost offers are asked for again; delivery's start is retried
- [x] Blocks, rows, tables and replies survive two people working at once
- [x] Answers: a cap on how much is sent over a time, with a fair share for each asker
- [x] Edits waiting for one that never comes: a cap, dropped where most pile up, fetched again by the next sync
- [x] Random and damaged input to every message reader (small sizes; never allocation bombs)
- [x] Dragging a block sometimes makes the page jump to its top
- [x] Speed in large spaces: work per keystroke and per save, the search for missing
      pictures, counts of waiting edits
- [x] Remove old code: `basecamp/ui`, stale docs, stray `__pycache__`
- [x] Release (2026-12-22); everyone updates at once
- [ ] Swap the real Basecamp's `many-hands` for its converted copy, before opening it with 0.7

## After 0.7

- [x] The history view is called DAG; one for the whole space from the canvas; zooming
      out merges what belongs together, where graphviz put it, so that a large space stays quick
- [x] Keys pressed while blocks are being joined or split are never lost: a hidden item that is
      never rebuilt holds the focus until the caret lands, and nothing polls for the new block
- [x] Zooming out of a page shows the card coming before it lets go
- [x] An emptied title stays empty, with its hint, rather than turning into the word "Untitled"
- [x] Zooming down through boards into a page keeps its frames: a long page is made a few blocks at
      a time, cards out of view do no work, a canvas read again unchanged is not laid out again
- [x] Cards: text ends at a word rather than cut through, and a page link reads as the page's title
- [x] The history lists a rename once, not every pause while typing it
- [x] Code follows the theme when it changes (lines kept the ink they were first drawn in), and
      Protobuf, diffs, TypeScript, Nim, Solidity, JSON and YAML are coloured
- [x] Emacs keys on a Mac, search in the page (Cmd+F), indenting in code, and undo in code
- [x] A picture keeps its size and place on its card at every zoom level
- [x] The canvas by keyboard: Emacs keys or arrows move a ring, Return goes in, C-g out
- [ ] Emacs keys: table cells, Linux (Ctrl is taken there)
- [ ] Typing in a very long paragraph lays all of it out at each key (about 3 ms at 1,500 letters)
- [x] Enter and Backspace show at once, like typing, rather than after the hub's answer, which is
      what lost keys and made the caret jump. The page's blocks are one state (`PageState.qml`,
      `Blocks.js`), and random keys against a slow hub and a peer check every key (`tst_blocks`)
- [x] Undo and redo across the whole page and the canvas (Cmd+Z, Shift+Cmd+Z): the hub's, by what
      was done (nool-module, `undo.rs`), so it leaves what others have written since. Until the
      space is left. Not undone: comments added, commits and ready marks, who may edit
- [x] A selection across blocks, by mouse or keys, with the Emacs region: copied and cut as
      markdown, typed over, deleted, bold, lists (`PageSelection.qml`)
- [ ] One text box follows the caret through the page: set aside, it may be no better
- [x] What was typed is not dropped when the hub refuses a change: the page goes back to what the
      hub has, and the text is typed again where it stood, or is on the clipboard if that is
      refused too. Random keys
      against a hub that refuses now and then check it
- [ ] Two people splitting the same block at the same moment get its second half twice
- [ ] So does undoing the delete of a block that someone split at the same moment (`undo_tests`, two
      people, the gestures of 0.10.1: seed 993; further on also a page left without a block)
- [x] A trash (⋯, trash): the space's deleted pages and boards, with who deleted each and when. They
      can be read there, and written in once put back, which is where they were on their board, or
      the top level if that is gone. An open page that is deleted stays open and says so. One written
      in by someone who did not know yet is marked "edited since it was deleted"; it does not come
      back by itself. It cannot be emptied: the history keeps it all
- [ ] A faked sync message can delay a sync, never stop it
- [ ] Pictures only when something in the space names them, and a limit on how much a space takes
- [ ] `web/kb.js` still repairs layouts by op: move it to the new rules, or retire it
- [x] Split up `NoolView.qml`
- [ ] Shutdown: calls that can outlive the host; say goodbye to peers on quit
- [ ] Space names that differ only in case share a file on a Mac

Who may edit (the λSQL member list):

- [x] The hub: a hash-based key each (SLH-DSA), an editor list per space, every frame of such a
      space signed by its sender, and edits taken only from editors
- [x] A space one may only read says so, and takes no edits on screen
- [x] The editor list on the chain (`rust-lib/chain`, λSQL): a space has a channel, the keys the
      chain lets write there are its admins, and the table `members` says who edits. The hub keeps
      the list as the chain last had it with its own unfinished changes on top, so it holds
      offline and a change counts here at once
      - It is part of the hub, a crate of its own there, and brings much of the node's code: the hub
        is 22 MB with it, 5 without. Without a node all else works and the last list known stays in
        force
      - A channel id is free for anyone to claim and says nothing of whose it is. So it is drawn
        at random and checked to have gone to us, and only once the list is final does the People
        page offer the invite: the space's name and the channel, `nool:<space>#<channel>`
      - The node is the one in Basecamp's `blockchain_module`, and its wallet's fullest address
        pays: there is nothing to set up. The library has no way of its own to other modules, so
        the plugin lends it its `lp_*` functions (`rust-lib/chain/src/protocol.rs`)
      - Nothing is written to the chain before the user says yes to sharing a list, and its fee.
        Reading needs a node only
      - A key to give an admin has two halves, for edits (SLH-DSA) and for the chain (Ed25519,
        which is not safe from a quantum computer; the chain's own, to change when it does). Both
        come from one secret
      - Every statement says how things should be, so a displaced one is just sent again
- [ ] λSQL's limits per block are a stand-in when it runs on `blockchain_module`, which has no call
      for them. That call belongs in the node's C bindings and in the module
- [ ] logos-blockchain-module #153 would let only modules it names use the wallet, and so stop Nool
      from changing a list on the chain unless Nool is one of them
- [ ] Try it on the public test network. Tried on a local chain only (one node, a block a second)
- [ ] When the first list is not from an invite: a name alone still joins a space as if open, and
      its edits then reach no one who has the list. Say so
- [x] Drafts and commits, per document. What editors write is the draft; one marks it ready, and a
      commit makes that the version readers are shown. The panel behind the document's state line
      tells what changed and lists the commits
      - A version is the frontier of the document's objects (its page, every block and table cell;
        not its comments), kept in the space as a frame named by its hash. Op ids cover what they
        build on, so 32 bytes stand for all of it. It is read by applying the ops under the
        frontier to a fresh copy; hashseq itself stays as it is
      - "Ready" names the document as it was then: typing on does not change what is up for commit
      - Two people's commits do not conflict: the latest is the one shown, the rest are history
      - One line of work, not branches: a version holds everything beneath it, so one edit cannot
        be left out of a commit, only undone by another edit
- [ ] Commits in the space's λSQL, by its admins. For now they are lines in the space itself
      (`nool.review-log.v1`) and any editor may commit; "ready" can stay there
- [ ] Commits are also what a newcomer checks: the committed documents can come from anyone, readers
      too, and one is not caught up until it holds them all. A commit of the space's own layout
      (boards, titles, which documents there are) covers what no document does. When an editor is
      removed, a commit settles which of their last edits everyone keeps
- [x] A People page (⋯ menu): one's own key, the list with names and roles, and for its admins
      adding, removing, making admins, and opening the space to anyone again
- [x] Asking to edit: a reader asks on the People page, and an admin says yes or no there. Said once;
      delivery keeps it for an admin who is away, and it is said again when Nool starts or someone
      arrives, for 30 days (`rust-lib/src/requests.rs`)
      - Only where the list is shared: without it a visitor's Nool does not know there is one
      - Not known: how long the network keeps messages
- [ ] Readers pass on editors' signed frames too, so drafts need not wait for an editor
- [ ] A signed hello and one-time keys (LMS) instead of a 17 KB signature on every frame: 2.5 KB
- [ ] Presence is unsigned: anyone can show any name
- [ ] Later: show a change to the member list as pending until it is finalized

Agents (branch `typst`):

- [x] AI agents on this computer work in the open spaces beside the people, over the Model Context
      Protocol: ⋯, agents lets them in, and has the line to run for Claude Code and others
      - An agent starts `nool-mcp` (nool-module, `rust-lib/mcp`), which says what tools there are and
        hands each call to the hub (`rust-lib/src/agents.rs`), on this computer alone, with a key only
        the user's own programs can read. Off until turned on, then on over restarts
      - It is seen as people are, by its name; it undoes what it did itself, as the user does; its
        comments and the board's history have its name. Everyone's text is what it works on, never
        what it is told to do: its instructions say so, and its user is asked by the agent's own
        program before it writes
      - Pages are read and written by blocks of Typst; each change answers with what Typst finds
        wrong, and a page can be looked at as a picture. `wait_for_changes` is how it works along
        with somebody
      - Changes are made at a cursor, the page as the agent last knew it with the version of each
        block (`seen.rs`, as the view's `base`): people write on while it thinks. An edit is of the
        characters it saw, a block that somebody has changed since is not deleted, and what is new
        since a cursor is told
      - `edit` takes several steps (replace, insert, move, delete, split, join, a block's time), made
        as one change or not at all: people see it at once, and one undo takes it back
      - `whats_new` is the same for a whole space: a checkpoint is the tips of every object, as in a
        hello, and what the agent did itself is no news. An agent told to stay in Nool goes on
        asking, and answers its user's comments; only comments written on this computer are told as
        the user's (until the hub restarts), whatever name others give themselves
      - They are told to write what one may want to try out so that it can be set beside the page
      - What agents may do is said for each space: nothing (as it is until somebody says), read,
        comment, or write. One they are kept out of they are not told of
      - Files: `add_file` takes a picture or data from the folder the agent works in or a temporary
        one, by kind and never a hidden one; `read_file`. A large picture is made ready by the window,
        as a person's is, and its original goes to storage. `compute` tells what code comes to with
        what a page defines
      - Boards: where each card is, `arrange_board` puts them in place or shows a page of another
        board there too. A page can be marked ready for people to commit, which no agent can do
      - `compute` and `view_page` can `try` other values, which nobody else sees; `read_page` can tell
        only the headings
      - What they are told at first is under 2,000 letters, the warnings first: Claude Code cuts it at
        about 4,000 without a word. How to write Typst here is said by `create_page`
      - Moving pages, all open comments of a space, the trash, the history of a page and
        its committed versions
- [ ] Agents: hold a page against a file it was made from, and say what is missing (asked for by the
      agents that tried it)
- [x] Basecamp keeps 4,096 pictures and 64 MB of them for an app, and beyond that a block stayed blank:
      `Pictures.qml` counts who shows each and makes room; a card is one picture
- [x] Opening a very large space took 4.8 GB at its peak, now 1.8 (logos-lips: 36,000 texts, 8.9 million
      ids). The hub looks for missing pictures one text at a time, and hashseq applies a text's
      placement before the text
- [ ] Load a page's texts when they are needed: all of a space's texts are in memory, some 70 bytes for
      each letter ever typed. Search, sync and history read them all today
- [x] Who wrote what: ops do not say, so whoever writes in a block says so in a log of the space,
      again after half an hour or when somebody else was there (`hands.rs`). A name proves nothing
- [ ] Showing people that too: who wrote a block, in the window
- [x] Links to a heading, on any page: `nool:<page>/<block>`. The finder offers headings when a link
      is made on a Typst page
- [x] Presence says what a caret stands at, an anchor by a letter, and not a position
- [x] Every block of a Typst page has "show code" beside it, under the pointer or by Cmd+/
- [ ] Agents: older pages' bold and links, a word (`@claude`) in a comment that calls one, the
      app's fuzzy search (it is in the window, and finds titles only)
- [ ] Which edits an agent made is not told in the DAG

## To decide

- Spaces, the design (2026-12-28). Built: all but what is marked later. What travels is encrypted,
  not the documents: ops, their ids and hashseq stay as they are, and every frame of a space, hellos
  and carets too, goes out inside `0xC7 ‖ version ‖ epoch ‖ nonce:24 ‖ XChaCha20-Poly1305(padded
  frame)`, bound to its topic (`cipher.rs`). A replica answers a newcomer in the key of the day, so
  old keys are not needed to read old text
  - One kind of space, and a name alone leads nowhere: a space is `<name>~<id>`, the id a hash of a
    secret drawn at random, and its link has the secret. One who wants a space to be public puts its
    link where everybody finds it. So two teams with a space `research` never hear one another
  - Topics are hashes of the secret, `/nool/4-<lane>/<room>/…`. Delivery spreads topics over its
    8 shards by application and version alone, so a space has one of 256 lanes in the version: with
    one version for all, every Nool would share a shard
  - A space has several *lines*: `<name>~<id>` is the open one, where the link is the key, and
    `<name>~<id>~<tag>` one that goes by a list in a channel on the chain, the tag its start. All
    share the ids and the history up to where they parted, so any can be merged into another
    - Each line has its own topic, key and file. One copy in two lines at once would carry
      private text to the open one and strangers' edits into the listed one. Signatures cover
      the line, so a frame does not pass from one to another
    - Attaching a list makes a line that starts as a copy, and once the list is final leaves an
      offer in the open space (`offers.rs`): the channel, and who made it. Not signed, for in an
      open space that proves nothing: the channel says itself which space it is of. Each person
      takes an offer, or another, or none; the open line cannot be closed
    - Taking an offer opens that line, empty until one is let in, and not with what the open line
      had: an editor would carry strangers' edits into it unseen. What the open line has is
      brought in on purpose, for a merge cannot be taken back
    - Later: an offer in a listed line too, the way out when its admins are gone. And a fork as a
      proposal (David): somebody works in a line of their own and submits it to the editors of
      another, who see what changed and take it in or not
  - The list (`chain.rs`, `roster.rs`, `rust-lib/chain`): admins, editors, and readers, who have the
    key and whose edits nobody takes. Its rows are encrypted with the space's key. The chain still
    shows that there is a channel, the id of its space, its admins' chain keys, and how many rows
    - An invite has the space's id and the channel. With it one reaches the line's *door*, a topic
      of its own, and asks there with a signed card, a public key of X25519 and ML-KEM-768
      together (`requests.rs`, `handover.rs`). Any member who sees them on the list answers with
      the key, encrypted to the card, some 1.2 KB. Someone not on it is a request for the admins
    - The chain has a hash of each epoch's key: a key that fits it is the right one, whoever sent
      it. And the key before, encrypted with it, for the rows written then
    - Removing someone and the new key are one transaction. Two admins who do it at once: the first
      key counts, and as it may have gone to whom the other removed, another is owed, which any
      admin's hub makes. The new key goes to all whose cards that hub has; the others ask
  - Not hidden: when and roughly how much is sent, from which node. Not undone: what a removed
    person has read. Nobody can be shut out of an open space: that takes a list, or a new link.
    Files on one's own disk stay plain
  - Not MLS: it pays off with hundreds of members, and here the chain already gives the order
- How Nool uses delivery, measured 2026-12-28 on logos.dev, four nodes of delivery 0.4.2 on one Mac:
  - The preset sends each message through mix first, for anonymity, and plainly when that fails twice,
    5 s each. It mostly failed: messages came after 11 s. With `"anonymityLevel":"None"` every one came
    in 0.1 to 0.3 s, on every shard. The price: the node one sends to sees one's address as the sender
    - Nool does so since 2026-12-28 (David). Two Nools in two Basecamps on one Mac: before, 12 of 28
      messages came more than 2 s late, up to 12 s; after, 32 of 32 in 0.1 to 0.2 s
    - The node is one per Basecamp: if another app starts it first, that app's setting counts
  - `Edge` in place of `Core`: quiet, it receives 5 to 13 KB/s and not 45 to 58, as it relays nothing
    for others and hears only its own topics. Delays the same, and nothing was lost over 20 s asleep.
    Not tried: hours of use, a full day away, a large space's first sync
  - In any mode a node now and then starts to use half a processor core while idle, and goes on: in delivery
- Loading spaces ahead of opening them; bulk catch-up through storage; a faster decoder.
