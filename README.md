# Nool

Nool, a collaborative notes app for Logos Basecamp (logos-core-nim). It edits
HashWeb spaces: pages, split layouts, lists, code and equation blocks,
images, tables, page links and comments, with live peers.

## Shape

- **`nool_module`** (the hub, a separate package) owns the documents,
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
  do.

Positions are UTF-16 code units end to end, the unit QML editors count in.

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
- **`tst_view`** covers peer edits that land mid-drag or mid-keystroke, re-render cost on a 300-block page, and surrogate pairs.
