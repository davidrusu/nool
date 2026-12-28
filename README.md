# Nool

Nool, a collaborative notes app for Logos Basecamp (logos-core-nim). It edits
HashWeb spaces: pages, split layouts, lists, code and equation blocks,
images, tables, page links and comments, with live peers.

## Shape

- **`nool_module`** (the hub, in [nool-module](https://github.com/davidrusu/nool-module)) owns the documents,
  sync, and every editing gesture (`kb_*` calls).
- **`nool_backend`** (`src/backend/`) is a Qt-free C++20
  logos-sdk-cpp module in sandbox placement, and this view's session:
  - the open space and page, and the view state;
  - the page list as an lcn_ui_model;
  - re-reads on hub frames;
  - presence;
  - image uploads.

  Contract: `contracts/nool_backend.cddl`.
- **The view** (`src/qml/NoolView.qml`) reaches the backend through
  `logos.module("nool_backend")`. Blocks edit as rich text built by
  `src/qml/KbText.js`. `MathRender.js` draws formulas on a Canvas, which
  reach the sandboxed engine through `SandboxImages`, as artifact images
  do. `NoolView.qml` is the window: the theme, the settings, the pictures, and one side or two.
  A side (`Side.qml`, in a `Seat.qml`) is a whole Nool, with its own page, canvas and way back. The
  second one has a session of its own in the backend, reached through `Beside.qml`; to others the two
  are one person. `Side.qml` holds the page and what is done to it; a block is `TextBlock.qml`, the queue
  of calls `Hub.qml`, and the bar, the panels and the menus have a file each. All of them have
  the side as `view`, and the window as `view.whole`.

Positions are UTF-16 code units end to end, the unit QML editors count in.

## Who may edit

Anyone can edit a new space. "people", in the ⋯ menu, gives it a list of who may; everyone else
reads. Sharing the list puts it on Logos Blockchain, through the node in Basecamp's Blockchain app
and for a small fee from its wallet, and gives an invite to send. Spaces are public either way.

## Keys on a Mac

Emacs keys work in the page (`src/qml/Emacs.js`); Nool's own shortcuts are on Cmd.

| | |
|---|---|
| Move | C-f C-b C-n C-p, C-a C-e, M-f M-b, M-m, M-{ M-}, M-< M->, C-v M-v, C-l, C-M-f C-M-b (brackets) |
| Search the page | C-s C-r (Cmd+F), Return stays there, C-g goes back |
| Region | C-Space, C-x C-x, C-x h, C-g |
| Kill and yank | C-k, C-w, M-w, M-d, M-Backspace, C-y, M-y; the newest kill is the clipboard |
| Edit | C-d, C-t, C-o, C-j, M-u M-l M-c, C-/ and C-x u undo, C-? redo |
| Two sides | C-x 3 or C-x 2 shows two, C-x o goes across, C-x 0 closes this one, C-x 1 the other |
| Code | Return and } indent, Tab and Shift-Tab, M-; comments |

A region, like any selection, goes on over blocks (Shift+arrows, or the mouse), as text and as a
list. It is copied as markdown.

Cmd+Z undoes what you did last on the page, or on the canvas, whichever is shown, and Shift+Cmd+Z
does it again. What others have done since stays.

On the canvas C-f C-b C-n C-p (or the arrows) ring a card or board, C-a C-e and M-< M-> go to
the ends, Return or C-m goes in and C-g out, C-v M-v scroll, C-l fits the board, C-s finds a page.

## Build

```sh
nix build .#default      # signed LGX (dev key) + lcn-conform report
nix build .#hubClient    # the generated nool_module client the backend links
```

The hub's contract is vendored at `contracts/external/nool_module.cddl`.
It must stay byte-identical to the module's: the route opens by contract
root.

## Tests

```sh
tests/run.sh
```

Runs the real `NoolView.qml` headless against mock backends:

- **`tst_flows`** drives the keyboard against a mock hub that applies edits, splits and joins with simulated latency. It covers typing, Enter and Backspace in quick succession, held Backspace, input rules, and edit merging under a slow hub.
- **`tst_blocks`** presses keys at random while the hub answers late and a peer writes in the same blocks: each key must do what it would with no hub to wait for.
- **`tst_view`** covers peer edits that land mid-drag or mid-keystroke, re-render cost on a 300-block page, and surrogate pairs.
