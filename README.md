<p align="center">
  <img src="docs/logo.svg" alt="The rary mark: a round woven mat (tsihy)" width="128">
</p>

# rary

A node canvas for Emacs: boards of cards and edges that you move, link
and zoom, with Org and Markdown text, live Emacs buffers in the nodes,
and a Lisp API to build your own tools on it.

![rary: a card lifts and its connections come into focus, a dragged card snaps to guides, a link snaps to its target, pasted cards pop in](docs/rary.gif)

[Watch the 22 second video (MP4)](docs/rary.mp4): the same moves, then a call graph that grows, live nodes and a kanban board.

[![CI](https://github.com/donovan-ratefison/rary/actions/workflows/ci.yml/badge.svg)](https://github.com/donovan-ratefison/rary/actions/workflows/ci.yml)
[![License: GPL-3.0-or-later](https://img.shields.io/badge/license-GPL--3.0--or--later-blue.svg)](LICENSE)

The scene, the interactions and the undo are in Emacs Lisp. A Rust
module draws the board with Cairo and Pango into the canvas image of
Emacs 32. Status: experimental. rary needs a development build of
Emacs 32 with the canvas image type; the install script builds one.

**Install.** In an Emacs 32 with canvas, run
`(package-vc-install "https://github.com/donovan-ratefison/rary")`,
then `M-x rary-install-module`: it downloads the module of the
[v0.3.1 release](https://github.com/donovan-ratefison/rary/releases/tag/v0.3.1)
and checks its SHA-256 sum. No Emacs with canvas yet: see
[Install](#install).

## Contents

- [What you can do with it](#what-you-can-do-with-it)
- [Install](#install)
- [Quick start](#quick-start)
- [Keys and mouse](#keys-and-mouse)
- [Search and screen readers](#search-and-screen-readers)
- [Moving around](#moving-around)
- [Guides and snapping](#guides-and-snapping)
- [Context menu and clipboard](#context-menu-and-clipboard)
- [Action bar](#action-bar)
- [Panels](#panels)
- [Text fields](#text-fields)
- [Toasts](#toasts)
- [Board title](#board-title)
- [Empty hint](#empty-hint)
- [Images](#images)
- [Images in cards](#images-in-cards)
- [Node styles](#node-styles)
- [Groups](#groups)
- [Linking](#linking)
- [Edge styles](#edge-styles)
- [Org and Markdown](#org-and-markdown)
- [Board files](#board-files)
- [Live nodes](#live-nodes)
- [Org boards](#org-boards)
- [Animation](#animation)
- [Visual feedback](#visual-feedback)
- [Minimap](#minimap)
- [Dark themes](#dark-themes)
- [Appearance and background](#appearance-and-background)
- [Auto layout](#auto-layout)
- [ELK layouts](#elk-layouts)
- [Showcase](#showcase)
- [Build your own tool](#build-your-own-tool)
- [Development](#development)
- [Known limits](#known-limits)
- [Credits](#credits)
- [License](#license)

## What you can do with it

- **The board.** Cards with Org or Markdown text, links that you
  click, edges with labels, a minimap, undo, copy and paste, board
  files that diff well.
- **Hands on the cards.** A small action bar shows on a hovered card.
  Paste, drop or insert images as nodes or in the text of a card, and
  put cards in groups that move with their members.
- **Light or dark.** A sun and moon button switches a board between a
  light and a dark look, whatever the Emacs theme. Choose a background
  pattern and color, and color the arrows.
- **Visual feedback.** A card lifts under the pointer and its
  connections come into focus. Dragged cards snap to the others with
  alignment and spacing guides. A link snaps to its target, new cards
  pop in, and a fast pan glides on.
- **Live nodes.** A node shows a shell, a command, a log file, an Org
  Babel result or any buffer, with its colors. Double click it and
  type in place.
- **Org note graph.** `M-x rary-org-graph` shows your Org notes and
  the links between them. The graph grows from the center.
- **Agenda kanban.** `M-x rary-org-agenda` shows your TODO headings in
  columns. Drag a card to another column to change its state in the
  Org file.
- **A film about itself.** `make showcase` reads the rary source code
  and draws its call graph, then the camera walks along a call chain.
  The board follows the light and dark Emacs themes.
- **Your own tool.** A public Lisp API: nodes, edges, hooks, menus,
  animations, custom node formats. The three examples make a mind
  map, a require graph and a small flow editor.

| The board | Live nodes |
|---|---|
| ![Org and Markdown nodes with links](docs/board.png) | ![A shell, a command, a log file and an Org Babel result as live nodes](docs/live.png) |
| **Org note graph** | **Agenda kanban** |
| ![Org notes and their links, colored by tag](docs/org-graph.png) | ![TODO headings in TODO, NEXT and DONE columns](docs/agenda.png) |
| **Visual feedback: hover and focus** | **Guides and snapping** |
| ![A hovered card is lifted, its edges and neighbors are in focus, the other cards fade](docs/hover-focus.png) | ![A dragged card aligns with its row and the equal gaps show their length](docs/guides.png) |
| **The action bar of a hovered card** | **The dark appearance with a grid** |
| ![A hovered card with its action bar: Edit, Copy, Duplicate, Color and Delete, and the tip of the Copy button](docs/action-bar.png) | ![A board in the dark appearance on a grid, with colored cards and colored arrows](docs/dark-grid.png) |
| **The film, in a dark theme** | **Your own tool: an Org mind map** |
| ![The call graph of rary in modus-vivendi](docs/film.png) | ![The outline of an Org file as a mind map](docs/mindmap.png) |

## Install

rary needs a development build of Emacs 32 with the canvas image type
and a Rust module. One script installs both on Debian and Ubuntu.

### Requirements

- Debian 12 or later, or Ubuntu 22.04 or later, on x86_64. Other
  GNU/Linux systems work if you install the packages yourself (the
  script names them).
- `git` and `sudo` (or a root shell).
- Rust 1.92 or later with cargo. Install it with rustup:

  ```sh
  curl --proto '=https' --tlsv1.2 -sSf https://sh.rustup.rs | sh -s -- -y
  . "$HOME/.cargo/env"
  ```

- Disk space after the install: 155 MB for Emacs, 260 MB for the
  checkout with the cargo build files, 680 MB for rustup and cargo,
  plus the system packages.

### The one command

```sh
git clone https://github.com/donovan-ratefison/rary && cd rary && scripts/install.sh --deps
```

The script does these steps:

1. It installs the missing system packages with `apt-get` (`--deps`).
   It uses `sudo` when you are not root. Without `--deps`, it prints
   the `apt-get` command and stops.
2. It checks cargo and the Rust version. It stops before the long
   build when they are missing.
3. It builds the pinned Emacs commit with pgtk, Cairo and dynamic
   modules into `~/.local/opt/emacs-canvas`
   (`scripts/install-emacs-canvas.sh`). It fetches only that commit,
   not the full Emacs history. It does not touch the Emacs of your
   system.
4. It builds the modules `rary-core.so` and `rary-elk-core.so` (the
   ELK layouts) with cargo.
5. It runs a self test: it makes the demo board of 500 cards in batch.

At the end it prints the command that starts the demo:

```sh
~/.local/opt/emacs-canvas/bin/emacs -Q -L ~/rary -l rary -l rary-text -l rary-file -f rary-demo
```

Times measured in clean containers on one machine (8 cores, 23 GB
RAM, home network), from zero, one run at a time:

| Step | Debian 13 | Ubuntu 24.04 |
|---|---|---|
| `apt-get install git curl ca-certificates sudo` | 37 s | 88 s |
| rustup | 213 s | 109 s |
| `scripts/install.sh --deps` | 592 s | 753 s |
| `scripts/install.sh` again (nothing to do) | 1 s | 1 s |
| `make test` | 7 s | 7 s |

Inside `scripts/install.sh --deps` on Ubuntu 24.04: the system
packages 370 s (most of it is the download), the Emacs fetch 111 s,
configure 31 s, the Emacs build 203 s, the module 37 s, the self test
1 s. The download speed and the number of cores change these times
most.

Options:

| Option | Effect |
|---|---|
| `--deps` | Install the missing Debian or Ubuntu packages. |
| `--emacs PATH` | Use this Emacs with canvas. Do not build one. |
| `--prefix DIR` | Build Emacs into DIR (default `~/.local/opt/emacs-canvas`). |
| `--jobs N` | Use N parallel jobs for the Emacs build (default: all cores). |

`make install` runs `scripts/install.sh`.

### The pinned Emacs commit

rary uses the canvas image type of Emacs master. Emacs master after
commit `c9f0656d47` (2026-11-21) shows a black canvas on Cairo builds.
A bug report is on bug-gnu-emacs. Commit `0f36c10` draws correctly,
so the script builds that commit. The variable `EMACS_COMMIT` at the
top of `scripts/install-emacs-canvas.sh` holds it, and
`--commit HASH` builds another one. The script fetches the commit from
the GitHub mirror of Emacs, because Savannah refuses a fetch of one
commit by its hash.

The build has no native compilation: it needs a `libgccjit` that
matches the C compiler, and it doubles the build time. The hot code of
rary is in the Rust module.

### With package-vc

In the Emacs with canvas:

```elisp
(package-vc-install "https://github.com/donovan-ratefison/rary")
```

This installs the Lisp files and the autoloads of `rary-demo`,
`rary-text-demo`, `rary-showcase`, `rary-build-module`,
`rary-install-module` and the `.rary` file mode. The package does not
have the module yet. A board then signals an error that names the two
ways to get it:

- `M-x rary-build-module` runs `cargo build --release --workspace` in
  the package directory (`~/.emacs.d/elpa/rary/`), shows the output in
  a compilation buffer, then installs `rary-core.so` and
  `rary-elk-core.so` and loads `rary-core.so`. It needs
  Rust and the Cairo and Pango development packages (Debian and
  Ubuntu: `build-essential pkg-config libcairo2-dev libpango1.0-dev`).
  The first build took 35 s to 56 s in the tests.
- `M-x rary-install-module` downloads the prebuilt module of the
  GitHub release `v` + the package version (for example
  `rary-core-x86_64-linux-gnu.so`, `rary-elk-core-x86_64-linux-gnu.so`
  and their `.sha256` files from release `v0.3.1`). It checks the
  SHA-256 sums before it installs the files.
  The prebuilt module needs glibc 2.30 or later (Debian 11, Ubuntu
  20.04 and later). Only GNU/Linux on x86_64 has a prebuilt module.

When a module is already loaded, the two commands replace the files
and reload it (see `rary-reload-module` under Development).

rary has two modules. `rary-core` draws the boards. `rary-elk-core`
holds the [ELK layouts](#elk-layouts), and `rary-elk.el` loads it on
the first layout: `rary-core` builds and loads without the large ELK
crate.

### Use rary from your Emacs

After `scripts/install.sh`, add the checkout (here `~/rary`) to the
`load-path` of the Emacs with canvas:

```elisp
(add-to-list 'load-path "~/rary")
(require 'rary-text)   ; Org and Markdown nodes
(require 'rary-file)   ; .rary board files
(require 'rary-live)   ; live nodes
(require 'rary-org)    ; Org note graph and agenda board
```

On macOS, `rary-build-module` copies the `.dylib` library to the name
that `module-file-suffix` gives. macOS was not tested.

### Update

```sh
cd rary && git pull && scripts/install.sh
```

The script rebuilds Emacs only when the pinned commit changed. After
an update with package-vc (`M-x package-vc-upgrade`), run
`M-x rary-build-module` or `M-x rary-install-module` again, then
restart Emacs. Both commands reload the new module into the running
Emacs (see `rary-reload-module` under Development), but the Elisp
files of the update are only loaded at the restart.

### Remove everything

```sh
rm -rf ~/.local/opt/emacs-canvas   # Emacs with canvas
rm -rf ~/.cache/rary               # sources of a stopped Emacs build
rm -rf ~/rary                      # the checkout and its module
```

With package-vc: `M-x package-delete RET rary`. Rust:
`rustup self uninstall`. The script does not remove the system packages
that it installed. `apt-get` printed their names at the start.

### Troubleshooting

These errors came up in tests on clean Debian 13 and Ubuntu 24.04
containers.

- `install: no cargo.` Install Rust with rustup (see Requirements),
  then run `. "$HOME/.cargo/env"` or open a new shell.
- `rustc 1.85.0 is too old, rary needs 1.92 or later.` The gtk-rs
  crates need Rust 1.92. A Rust from the distribution packages can be
  older. Install Rust with rustup, or run `rustup update stable`.
- `warn: no default linker (cc) was found` at the end of rustup. This
  is normal on a clean system: `scripts/install.sh --deps` installs
  `build-essential` next.
- `git fetch` of Emacs from Savannah fails with HTTP 500. Savannah
  does not serve one commit by its hash. The script uses the GitHub
  mirror for this reason. Keep `EMACS_REPO` on the mirror.
- `apt-get` times out on `archive.ubuntu.com`. Some networks reach the
  Ubuntu CDN badly. Set a near mirror in
  `/etc/apt/sources.list.d/ubuntu.sources`, then run the script again.
- `Unknown package to fetch: file:///...` from `package-vc-install`.
  Emacs guesses the version control system only for known hosts. For a
  local or other URL, give it: `(package-vc-install URL nil 'Git)`.
- `Empty checkout for rary` from `package-vc-install`. git refused the
  clone. For example, git refuses a local repository of another user
  ("dubious ownership"). Run the same `git clone` in a shell to see the
  reason.
- `rustup could not choose a version of cargo to run` in the
  compilation buffer of `rary-build-module`. Emacs runs with another
  `HOME` than the one where rustup was installed. Set `CARGO_HOME` and
  `RUSTUP_HOME`, or start Emacs with your normal `HOME`.
- `Cannot load the rary-core module: it is not built.` The package has
  no module yet. Run `M-x rary-build-module` or
  `M-x rary-install-module`.
- `HTTP status 404. The release v0.3.1 has no module ... yet.` No
  release has a prebuilt module for this version. Run
  `M-x rary-build-module`.
- A black board. The Emacs is a master build after `c9f0656d47`. Use
  the pinned commit (`scripts/install-emacs-canvas.sh`).
- Under a bare X server (Xvfb), a pgtk Emacs needs `GDK_BACKEND=x11`.

## Quick start

From the checkout:

| Command | What you see |
|---|---|
| `make demo` | A board with 500 cards and their edges. |
| `make showcase` | A film of about 50 seconds: rary draws the call graph of its own source code. Any key stops it. |
| `make live-demo` | A shell, a command, a log file and an Org Babel block as live nodes. |
| `make panel-demo` | A board with a title pill and a send dialog on the canvas. `s` shows the dialog, `a` shows it next to the selected card, `?` shows a help panel, `E` empties the board to show the empty hint. See [Panels](#panels). |
| `make org-demo` | Example notes as a growing graph, then example tasks as a kanban board. The files go to a new temporary directory. |
| `make example-mindmap`, `make example-deps`, `make example-flow` | The three examples of [Build your own tool](#build-your-own-tool). |

The same with `M-x` (for example after `package-vc-install`):
`rary-demo`, `rary-text-demo` (Org and Markdown nodes),
`rary-showcase`, `rary-live-demo`, `rary-org-demo`. With your own
files: `M-x rary-org-graph` (notes of `org-directory`),
`M-x rary-org-agenda` (TODO headings of `org-agenda-files`), and
`C-x C-f notes.rary` (a board file: `n` adds a node, `C-x C-s` saves).

## Keys and mouse

On a board:

| Key or mouse | Action |
|---|---|
| Click | Select the node or edge under the pointer. On the background, clear the selection. |
| Shift+click | Add the node or edge to the selection, or remove it. |
| Click a selected node | Run `rary-node-click-functions` (follow a link in an Org or Markdown node). |
| Drag a node | Move the selected nodes. They snap to the other nodes and guides show it: see [Guides and snapping](#guides-and-snapping). Alt held at the press turns the snap off. |
| Drag a port (middle of a side of a selected or hovered card) to a node | Add an edge. Near a card, the end snaps to it. See [Linking](#linking). |
| Ctrl at the release of a port drag on the background | Add a node there and an edge to it. |
| Drag the handle of an end of a selected edge to a node | Move that end to the node, or to one of its ports. Escape or a release elsewhere leaves the edge as it was. See [Linking](#linking). |
| Drag the handle (bottom right corner of a selected node) | Resize the node. The right and the bottom edges snap to the other nodes. |
| Drag the background, or drag with the middle button | Pan. A fast drag glides on after the release. |
| Shift+drag the background | Select the nodes in a frame. |
| Double click | On a node, activate it. On an edge or its label, edit the label. On the background, add a node. |
| Right click | Open the context menu of the node, edge or background under the pointer. |
| Wheel, `C-` wheel | Zoom at the pointer with a short glide. |
| `S-` wheel, horizontal wheel | Pan left or right. |
| Two-finger scroll on a touchpad | Pan. |
| Pinch on a touchpad | Zoom at the fingers. |
| Click or drag in the minimap | Center the view on that point, move the view. |
| Rest the pointer on a card | Show its action bar. See [Action bar](#action-bar). |
| Drop an image file on the board | Add an image node at the pointer. See [Images](#images). |
| Click the round button at the top right | Switch the board between the light and the dark appearance. See [Appearance and background](#appearance-and-background). |
| `RET` | Activate the selected node (open its editor), or edit the label of the selected edge. |
| `RET`, double click on a live node | Focus: show the real buffer of the node over it. A press on the board, or `C-c C-]`, ends it. See [Live nodes](#live-nodes). |
| `<menu>`, `S-<f10>` | Open the context menu of the selection. |
| `M-w`, `C-w`, `C-y` | Copy, cut, paste the selected nodes (also between two boards). |
| `C-y` with an image on the clipboard of another program | Add an image node. See [Images](#images). |
| `d` | Duplicate the selected nodes. |
| `G` | Put the selected nodes in a new group. See [Groups](#groups). |
| `c` | Set the color of the selected nodes. |
| `r` | Rename the selected node. |
| `o` | Open the editor of the selected node in a side window. |
| `n` | Add a node at the center of the view. |
| `l` | Add an edge from the first to the second selected node. |
| `e` | Edit the label of the selected edge. |
| `DEL`, `<delete>` | Delete the selected nodes and edges, after a confirmation. |
| `TAB`, `S-TAB` | Select the next or the previous node. |
| `M-<arrow>` | Select the nearest node in that direction. |
| `C-s`, `C-r` | Search the title and the text of the nodes, from the first or from the last match. See [Search and screen readers](#search-and-screen-readers). |
| `S-<arrow>` | Move the selected nodes by 10 units. |
| `<arrow>` | Pan. |
| `+`, `=`, `-` | Zoom in, zoom out. |
| `f`, `Z` | Show all nodes. |
| `z` | Show the selected nodes (all nodes when none is selected). |
| `0` | Zoom 1 around the center of the view. |
| `m` | Show or hide the minimap. |
| `T` | Switch the board between the light and the dark appearance. |
| `L` | Lay out the nodes (the selected nodes when two or more are selected). |
| `O` | Push overlapping cards apart, keep their arrangement (the selected nodes when two or more are selected). See [ELK layouts](#elk-layouts). |
| `H` | Place the nodes in layers from left to right along their edges (the same nodes). |
| `P` | Pack the nodes into rows (the same nodes). |
| `A` | Lay out the nodes with any ELK algorithm, asked for in the minibuffer (the same nodes). |
| `C-x h` | Select all nodes. |
| `C-g`, `<escape>` | Clear the selection. |
| `C-/`, `C-_`, `C-x u` | Undo. |
| `C-?`, `C-M-_` | Redo. |
| `C-c C-o` | Follow a link of the selected node. |
| `C-c C-f` | Fit the height of the selected nodes to their text. |
| `C-c C-j` | Show the source of the selected node. |
| `g` | Read all the sources of the board again. |
| `q` | Bury the board buffer. |
| `C-x C-s`, `C-x C-w`, `M-x revert-buffer` | Save, save as, read again (board files). |

The keys `o`, `C-c C-o`, `C-c C-f`, `C-c C-j` and `g` come from `rary-text`. `G` comes from `rary-group`. `O`, `H`, `P` and `A` come from `rary-elk`. A note graph board and an agenda board add their own keys: see [Org boards](#org-boards).

The mouse pointer shows what a press does at its place:

| Under the pointer | Pointer |
|---|---|
| A node (body, port, link in the text, frame border), an edge, the minimap | Hand |
| The resize handle of a selected node | Left-right arrow |
| The background | Arrow |

During a pan the pointer is a hand, during a resize it stays a
left-right arrow. Emacs has only a small set of pointer shapes for
text and images (`arrow`, `hand`, `hdrag`, `nhdrag`, `text`,
`hourglass`), so there is no diagonal arrow and no crosshair. A board
changes the `pointer` property of its canvas character from a
`help-echo` function: a mouse movement runs no command and does not
clear the echo area. It draws the board only when the element under
the pointer changes and a hover effect runs (see
[Visual feedback](#visual-feedback)).

In the editor of a node:

| Key | Action |
|---|---|
| `C-c C-c` | Save the text and close the editor. In an Org editor, on a check box, in a table, on a heading with tags, or on a `#+BEGIN_SRC`, `#+CALL` or `#+TBLFM` line, run the Org action of `C-c C-c` instead. On other `#+` lines, Org only restarts its mode, so `C-c C-c` saves there. |
| `C-c C-k` | Close the editor without a save. |
| `C-x C-s` | Save the text. The editor stays open. |
| `C-c C-d` | Move the editor to its next place: child frame, side window at the right, side window at the bottom, child frame again. The text, the undo history and point stay. The next editors of the session open at that place. |
| `C-c C-x w` | Turn the wrap of long lines on or off (`visual-line-mode`). The wrap changes the display, never the text. Org and Markdown use `C-c C-x` for their toggles, and `w` is free in both. |
| `C-c C-x i` | Insert an image file at point, in an Org or Markdown text. See [Images in cards](#images-in-cards). `i` is free after `C-c C-x` in Org and in Markdown mode. |
| `C-y` | With an image of another program on the clipboard, save it in the assets and insert a link to it. Else the yank of the mode. |

`M-x rary-text-edit-to-side`, `rary-text-edit-to-bottom` and
`rary-text-edit-to-frame` move the editor to one place.

The editor child frame has the size of the node on the screen, at
least 520 x 320 pixels (option `rary-text-edit-min-size`), and it
stays in the frame of the board. It opens next to the node, 16 pixels
from it, so that the node stays in view: at the right when there is
room in the board window, else at the left, else below, else above.
When it fits on no side, it opens narrower at the right or the left
(the side with more room, at least 360 pixels), else lower below or
above (at least 200 pixels). Else it opens over the node. A client can
ask for a wider editor: see `rary-text-edit-width` below. Its header
line has the buttons Save (save and close, also on an Org check box),
Cancel (it asks before it drops changed text), Image (with an image
icon, in an Org or Markdown text) and Move, then the Wrap check box,
then the node title. The buttons are flat text in the face
`rary-text-button` (the `variable-pitch` family with a padding); under
the mouse, a button gets the face `header-line-highlight`. The Move button names its next place with an icon: To right, To
bottom, To float. A click on the Wrap check box turns the wrap of long
lines on or off, and the box shows the state at once. A new editor
wraps when the option `rary-text-edit-wrap` is non-nil (the default),
for Org, Markdown and plain nodes. The tooltip of each button shows its
key. In a narrow child frame, the end of the title is cut first. Drag
the title part of the header line to move the child frame, drag its
border to resize it. A press on the board outside a child frame editor
saves and closes the editor, as in other canvas applications. A side
window editor stays open: drag its divider to make it larger.

You can change the major mode of an editor, for example with
`M-x org-mode`, `M-x markdown-mode`, `M-x text-mode` or
`M-x normal-mode`. The editor stays on: its header line, its keys, its
node and its wrap state stay. An editor of a referenced heading stays
narrowed to the heading and keeps the live sync. `M-x revert-buffer` in
such an editor reverts the source file, and the editor stays on.

## Search and screen readers

You can find and follow the text of a board without the image.

`C-s` (`rary-search`) reads a string in the minibuffer. At each change
of the input, it selects the first node whose title or text contains
the string, and it moves the view to show that node. The order is the
reading order: the rows from top to bottom, and each row from left to
right. Nodes whose tops are 40 world units or less apart are in the
same row. The search reads the title and the source text of the node
(Org or Markdown markup included). It skips the nodes of kind
`caption`. The case follows `case-fold-search`, and an upper-case
letter in the string makes the search case sensitive, as in Isearch.

The end of the minibuffer shows the match count and the label of the
match, for example ` [2/5] Fix the parser`, or ` [no match]`.

| Key in the minibuffer | Action |
|---|---|
| `C-s` | Go to the next match. After the last match, go to the first. With an empty input, use the last search string. |
| `C-r` | Go to the previous match. Before the first match, go to the last. With an empty input, use the last search string. |
| `RET` | End the search. The match stays selected. |
| `C-g` | End the search. The selection and the view of before the search come back. |

`C-r` on the board (`rary-search-backward`) starts the search at the
last match. The search history is in `rary-search-history`. The
background context menu has the item "Search the board...".

When the selection changes to one node, the echo area shows its title,
or the first line of its text when it has no title. When two or more
nodes are selected, it shows "N selected", for example "3 selected".
A screen reader such as Emacspeak reads the echo area, so the user
hears the selected node after a click, `TAB`, `M-<arrow>` or a search.
The text is plain, and it does not go to the `*Messages*` buffer. A
cleared selection shows nothing. The search and the drags show no
echo. Set `rary-echo-selection` to nil to turn the echo off.

## Moving around

The view and the cards move like real objects.

- **Glide.** Drag the background fast and release: the view glides on
  and slows down (an exponential decay with a time constant of 0.35
  seconds). It stops under 20 pixels per second. The speed comes from
  the last 70 ms of the drag, so a drag that stops before the release
  does not glide. Any press, key or wheel stops the glide at once.
- **Smooth zoom.** Each wheel notch zooms by 1.1 with a glide of 0.15
  seconds (ease-out). The point under the pointer stays under the
  pointer during the whole glide. Fast notches add up into one moving
  target: six notches zoom by 1.1^6, in one motion.
- **Wheel and touchpad.** The wheel zooms, as in most design tools
  with a mouse. `C-` wheel zooms too. `S-` wheel and a horizontal
  wheel pan by 80 pixels with a short glide. On a touchpad (Emacs
  with XInput 2 or pgtk), a two-finger scroll pans by its pixel
  distance and a pinch zooms at the fingers. Emacs tells a touchpad
  from a mouse with `device-class`. When it cannot, the scroll zooms.
- **Camera keys.** `z` (and the node menu item Zoom to node) moves the
  view to the selected nodes, with a margin of 80 pixels and a zoom of
  2 at most. `0` goes to zoom 1 around the center of the view
  (`M-x rary-reset-view` still shows the world origin). These two
  moves take 0.35 seconds with an ease-in-out motion. `f` and `Z` show
  all nodes in 0.25 seconds. `RET` and a double click on a node still
  open its editor.
- **Settle.** A dragged card moves into its snap in a few frames
  (time constant 30 ms) instead of a jump. When the release comes
  before the card is in its snap, the card settles into it with an
  ease-out of 0.14 seconds.

With `rary-animate` set to nil, there is no glide, the zoom and the
snap jump to their end state, and the guides show and hide at once.

## Guides and snapping

While you drag one or more cards, rary looks for alignments with the
other visible cards:

- an edge or the center of the dragged group on an edge or the center
  of another card (left, center, right, top, middle, bottom);
- an equal gap: the group in the middle of its two neighbors in a row
  or a column, or after (before) two neighbors with the same gap as
  theirs.

Within 6 screen pixels, the group snaps to the alignment. A thin line
in an accent color crosses the group and the aligned cards. When the
top and the bottom both align, the middle line does not show. An equal
gap shows a small marker with its length in world units on each gap.
The guides fade in and out in 90 ms. A snap holds until the pointer is
9 pixels away, so two near candidates never flicker. A resize snaps
the right and the bottom edges in the same way.

![Guides during a drag: the card aligns with its row and the equal gaps show their length](docs/guides.png)

The search uses the boxes of the visible cards, sorted once at the
press: a drag event costs about 0.3 ms of Lisp on the 500-card demo.

| Option or key | Effect |
|---|---|
| `rary-snap` | `t` (default): snap and guides. `nil`: no snap. |
| Face `rary-guide` | Its foreground is the color of the guide lines, the end ticks and the gap labels: `#d6336c` on a light background, `#f06595` on a dark one (a contrast of 4.5 or more on white and on black). Change it with `M-x customize-face`. |
| `rary-snap-grid` | `nil` (default), or a number of world units: the top left of the node under the pointer (the right and bottom edges for a resize) snaps to multiples of it, in place of the snap to other cards. The background dots are 24 units apart. |
| Alt (Meta) held at the press | No snap and no guides for this drag. Emacs gives the modifiers of the press only, so press Alt before the button. A window manager can take Alt+drag for itself. |

The guides use the front decor layer and the HUD of the module. They
are not in the values of `rary-set-decor` and `rary-set-hud`: the decor
and the HUD of your application stay as they are.

## Context menu and clipboard

A right click opens a menu for the element under the pointer. A right
click on a node that is not selected selects only that node. A right
click on a node of a multi-selection keeps the selection: the items
act on all selected nodes. The menu key and `S-<f10>` open the same
menu for the selection, at the selected node.

- Node: Edit, Edit in side window, Edit at the bottom, Rename..., Link
  to a new node, Color, Copy, Cut, Duplicate, Group, Delete, Zoom to
  node, Bring to front, Fit height to text. With two or more
  selected nodes, the submenu Layout lays out the selection (as on the
  background). A node with a
  source adds Visit source and Detach from source. A click on a link
  adds Follow link. A group adds Ungroup and Select members. An image
  node adds View image and Replace image.... A card with its
  own Org or Markdown text adds Insert image into the card....
- Edge: Edit label..., Kind (Arrow, Line, Dashed, Flow, Step), Color,
  Delete.
- Background: New node here, Paste here (nodes, or an image of the
  clipboard), Paste text as node, Add Org heading here..., Add file
  here..., Insert image..., New group, Select all, Fit view, Layout
  (Force layout, Remove overlaps, Layers along edges, Pack in rows, ELK
  layout...), Minimap (a toggle), Appearance (Auto, Light, Dark), Background
  (Color, Pattern), Undo, Redo. With `rary-live` loaded, the
  submenu Live adds live nodes.

The colors come from the option `rary-colors`. `c` asks for a color
name, "Default" (the theme color) or "Custom..." (any Emacs color).
The Color item of the edge menu uses the same colors for the selected
edges (see [Appearance and background](#appearance-and-background)).

`M-w` copies the selected nodes and the edges between them. The copy
is for all boards. It also puts the titles and texts in the kill ring,
so `C-y` in another buffer pastes the text. `C-y` on a board pastes
the nodes with new IDs, 24 units further at each paste. Paste here
puts the group at the pointer. Paste text as node makes an Org node
from the last kill. A copy of a node with a source shows the same
source and follows its changes.

`r` renames a node. The title of a node with a source comes from the
source: rename the heading in the source, or detach the node first.

A client package adds menu items with the hook
`rary-context-menu-functions`. Each function gets the menu (a keymap),
the hit (`(node ID PART)`, `(edge ID)` or nil) and the world point, and
returns the menu:

```elisp
(defun my-board-menu (menu hit _x _y)
  "Add a Link item to the node MENU of HIT."
  (when (eq (car hit) 'node)
    (define-key-after menu [my-link] '(menu-item "Link the two nodes" rary-link)))
  menu)
(add-hook 'rary-context-menu-functions #'my-board-menu)
```

## Action bar

Rest the pointer on a card for a short time (`rary-fx-focus-delay`,
0.25 s): a small bar of icon buttons fades in above the top right
corner of the card (0.16 s, ease-out, with a rise of 4 pixels). When
there is no room above the card, the bar goes in the card, at its top
right. Each button shows a tip with its key.

| Node | Buttons |
|---|---|
| Card or text node | Edit (`RET`), Insert image into the card (Org and Markdown text), Copy (`M-w`), Duplicate (`d`), Color (`c`), Delete (`DEL`) |
| Node with a source (an Org heading, a file) | Edit, Visit source (`C-c C-j`), Copy, Color, Delete |
| Image node | View, Copy, Replace image..., Delete |
| Live node | Focus (`RET`), Restart, Delete |
| Frame, caption | No bar |

- The bar follows the card when the view pans or zooms. It has a
  constant size on the screen at all zooms.
- The pointer can go from the card to the bar: the bar stays while the
  pointer is on the card or on the bar, and 0.3 s after it leaves them.
  Then it fades out (0.12 s). The card stays lifted while the pointer is
  on its bar.
- When a bar shows, the next card that the pointer enters takes it at
  once.
- A press on the board outside the bar hides it at once. There is no bar
  during a drag.
- A click on a button selects the card and runs the action. Delete asks
  first, as `DEL` does. Color opens the Color menu at the pointer.
- View moves the view to show the image large (0.35 s, ease-in-out, a
  margin of 48 pixels, zoom 4 at most). `f` shows all nodes again. The
  board stays in place, so the image keeps its context: rary does not
  open a separate image buffer.

Turn the bar off for one board with `(setq-local rary-action-bar nil)`,
for example in a game. A client package adds buttons with the hook
`rary-node-actions-functions`. Each function gets the node and returns
a list of buttons. A button is a plist: `:key` (a symbol), `:icon` (an
absolute SVG or PNG file name, drawn in the text color), `:tip` and
`:run` (a function of the node ID). The buttons of the functions come
after the buttons of rary:

```elisp
(defun my-zoom-button (node)
  "Add a Zoom button to the action bar of an image NODE."
  (when (eq (rary-node-kind node) 'image)
    (list (list :key 'zoom :icon "/path/to/zoom.svg" :tip "Zoom"
                :run (lambda (_id) (rary-zoom-to-selection))))))
(add-hook 'rary-node-actions-functions #'my-zoom-button)
```

A bar has 6 buttons at most. To drop or reorder buttons, also the
buttons of rary, use `rary-node-actions-filter-functions`. Each function
gets the node and the list of buttons, and returns the new list. The
functions run one after the other, and the bar shows the first 6
buttons of the result. The keys of the buttons of rary are `edit`,
`image`, `copy`, `duplicate`, `color` and `delete` on a card, `edit`,
`source`, `copy`, `color` and `delete` on a node with a source, `view`,
`copy`, `replace` and `delete` on an image node, and `focus`, `restart`
and `delete` on a live node:

```elisp
(defun my-no-duplicate (_node buttons)
  "Drop the Duplicate button from all bars."
  (seq-remove (lambda (b) (eq (plist-get b :key) 'duplicate)) buttons))
(add-hook 'rary-node-actions-filter-functions #'my-no-duplicate)
```

The icons of rary are in the directory `icons/` (24 x 24, line icons
with strokes of 1.5).

## Panels

A panel is a dialog on the canvas: a title, sections of items and
buttons. It shows the choices of a client on the board, with all the
options in view, in place of a prompt in the minibuffer.

![A send dialog in the light and the dark appearance: an agent list with details and badges, segmented controls, a switch, a prompt preview and the buttons](docs/panel.png)

```elisp
(rary-show-panel
 '(:title "Send \"Refactor the parser\""
   :sections ((:label "Agent"
               :items ((:type choice :key agent :value claude
                        :rows ((:value claude :title "claude"
                                :detail "Continues conversation c3039ab9" :badge "idle")
                               (:value pi :title "pi" :detail "New conversation")
                               (:value custom :title "Custom...")))))
              (:label "Model"
               :items ((:type chips :key model :value default
                        :options ((:value default :label "Default") (:value opus :label "opus")
                                  (:value custom :label "Custom..."))))))
   :buttons ((:key cancel-button :label "Cancel")
             (:key send :label "Send" :hint "RET" :primary t))
   :footer "Esc to cancel")
 (lambda (action values)
   (when (eq action 'send)
     (message "Send to %s" (alist-get 'agent values)))))
```

`(rary-show-panel SPEC CALLBACK)` shows the panel on the current board.
`(rary-panel-update SPEC)` changes it in place, with no motion: the focus
stays on its item when the item still exists, an item with a `:value`
key takes that value, and an item without it keeps its value.
`(rary-hide-panel)` closes it. One panel shows at a time: a new panel
replaces the old one.

SPEC is a plist:

| Key | Value |
|---|---|
| `:title` | A string. |
| `:subtitle` | A string or nil, in the dim color below the title. |
| `:icon` | An absolute SVG or PNG file name or nil, drawn in the title color at the left of the title. |
| `:image` | An absolute SVG, PNG, JPEG or GIF file name or nil: the icon in the colors of the image (for example a colored weather icon), at the same size and place. It wins over `:icon`. A file that cannot be read shows no icon. |
| `:banner` | Nil, or a plist `(:svg TEXT :height H)`: a large image at the top of the panel, centered, for example the logo of an application in its help panel. TEXT is the text of an SVG document (not a file name), drawn in its own colors. H is its height in logical pixels, 16 to 400; its width follows the proportions of the SVG, and a banner wider than the panel content gets smaller to fit. With a banner, the title and the subtitle are centered below it, and `:icon` and `:image` do not show. `(rary-panel-set-banner SVG)` changes the SVG and nothing else: call it at each image of an animation. `rary-hit` gives `(panel banner)` on it, so a function of `rary-hover-functions` sees the pointer enter and leave it. An SVG that cannot be read does not draw, and the function returns nil. |
| `:width` | Logical pixels, 120 to 2000. Default 480. |
| `:columns` | Nil, or a list of column widths in logical pixels (60 to 2000), left to right. The sections then go in columns side by side, 28 logical pixels apart, and the columns give the panel width in place of `:width`. Use it for a wide panel that must not scroll, for example an editor with a preview at the left. |
| `:anchor` | Nil: the panel is centered on the canvas and a scrim dims the board. A node ID: the panel is next to the node (above it, below it, else at its side), with no scrim. |
| `:sections` | A list of plists `(:label STRING-OR-NIL :items ITEMS :column N)`. `:column`, 1 to the number of `:columns` (default 1), is the column of the section. |
| `:buttons` | A list of plists `(:key SYM :label STRING :primary BOOL :stay BOOL :hint STRING :bind KEY)` at the bottom right. One button at most is primary (filled in the accent color). A button with `:stay t` calls the callback and keeps the panel open, with no fade: the callback can empty a field with `rary-panel-update` for the next input. `:hint` shows dim after the label; a hint of one character is also a key that presses the button. `:bind`, a key for `keymap-set` such as `"C-c C-c"`, also presses it. The keys `cancel`, `change` and `month` are not allowed. |
| `:footer` | A short dim text at the bottom left, or nil. |
| `:focus` | The key of the item that has the focus first. Default: the first choice, chips, toggle, field or calendar item. |

The items:

| Item | Look |
|---|---|
| `(:type choice :key K :rows ROWS :value V :radio BOOL)` | Selectable rows with a radio mark. A row is a plist `(:value V :title S :detail S :icon FILE :color C :badge S :disabled BOOL :image FILE)`: `:detail` is a second line in the dim color, `:badge` a short pill at the right (for example `"running"` or `"2 queued"`). `:color`, a color name such as `"#2563eb"` or `"orange"`, shows a filled dot of that color in the place of the icon, for example the color of a tag; `:icon` wins when both are set. A thin rim keeps a white or a black dot in view on a light and a dark panel. `:image`, an absolute SVG, PNG, JPEG or GIF file name, shows a square thumbnail of 24 logical pixels in the colors of the image in the place of the icon (it wins over `:icon` and `:color`). When a row of the list has an icon, a dot or a thumbnail, the titles of all its rows start after that place. 12 rows show, then the list scrolls (wheel, keys). With `:radio nil` the rows are the rows of a menu (as in a command menu): no radio mark, and the selected row has the light hover fill in place of the fill of a radio list. |
| `(:type chips :key K :options OPTIONS :value V)` | A segmented control on one line, on more lines when it is too wide. An option is a plist `(:value V :label S :color C :icon FILE :node NODE :image FILE :disabled BOOL)`. `:color`, a color name or nil, shows a dot of that color before the label; an option with the label `""` is a color swatch. `:icon`, an absolute SVG or PNG file name, shows the icon in the ink of the label before it; with the label `""` the option is an icon segment. `:node`, a node plist (below), makes the item a grid of tiles: each tile shows a small drawing of its card (the real card drawing, with the text as bars) on the board background, and its label under it; the selected tile has a border in the selection color. `:image`, an absolute SVG, PNG, JPEG or GIF file name, also makes the item a grid of tiles: the tile shows the image in its own colors (not in the ink of the label), centered in the tile with its proportions, in place of a card. An option has `:node` or `:image`, not the two. Use tiles when an option is a look: the user sees what he picks. |
| `(:type preview :node NODE :height H)` | A card on a piece of the board background, `H` logical pixels high (20 to 2000, default 180) and as wide as its column. The node code draws it, with its style, at the zoom that fits it (1 at most): it is the same card as on the board. |
| `(:type buttons :buttons BUTTONS)` | A row of small buttons in the body. A button is a plist `(:key SYM :label S :icon FILE :hint S :disabled BOOL :bind KEY)`. A click calls CALLBACK with the key of the button and the values, and the panel stays (the client can update it). A `:hint` of one character is also a key, and `:bind` (a key for `keymap-set` such as `"M-<up>"`) presses the button while it is not disabled. The keys `cancel`, `change` and `month` are not allowed. |
| `(:type toggle :key K :label S :detail S :value BOOL)` | A switch with a label and a dim detail. |
| `(:type field :key K :label S :value STRING :placeholder S :detail S :error S :history SYMBOL :completions LIST :submit BOOL :list K)` | A one-line text box. See [Text fields](#text-fields). With `:list`, the key of a choice item, the field is the search field of that list: during its edit, `<up>`, `<down>`, `C-p` and `C-n` select its rows, and `<escape>` and `C-g` close the panel. |
| `(:type text :text S :face dim\|normal\|code)` | A paragraph that wraps. `code` is in the mono font with a light fill, 6 lines at most with an ellipsis. |
| `(:type keys :rows ((KEY . DESCRIPTION) ...))` | Key hints: the key in a key cap, the description at its right. |
| `(:type calendar :key K :value DATE :month (YEAR MONTH) :today DATE :first-day N :day-names NAMES :month-names NAMES :marks DATES)` | A month picker. See [Calendar](#calendar). |

A node plist of a tile or a preview has the keys `:title`, `:text`,
`:format`, `:color`, `:style`, `:footer` and `:data` of a node (see
`rary-add-node`), and `:w` and `:h`, the size of the card in world units
(default 200 and 120). The text has the format functions of the board.
A sample image is made again only when its card, its size or the theme
changes.

By default a sample shows the look of the board. Three keys give it a
look of its own, for example a tile of each appearance or background
in a settings panel:

| Key | Value |
|---|---|
| `:theme` | `light` or `dark` (the palettes of `rary-set-appearance`, with the font of the board), or a theme vector of `rary-theme`. Nil: the palette of the board. |
| `:background` | A color #xRRGGBB, or nil for the background of that palette. A tint of `rary-background-colors` shows its color for that palette. Without the key: the background color of the board. |
| `:pattern` | A pattern of `rary-set-background` (`dots`, `grid`, `cross`, `lines`, `none`). Nil: the pattern of the board. |

A small card (for example `:w 44 :h 28`) shows at zoom 1 in a tile,
with the background and its pattern at their real size around it.

```elisp
(:type chips :key appearance :value light
 :options ((:value light :label "Light" :node (:w 44 :h 28 :theme light))
           (:value dark :label "Dark" :node (:w 44 :h 28 :theme dark))
           (:value grid :label "Grid" :node (:w 44 :h 28 :pattern grid))))
```

```elisp
(rary-show-panel
 '(:title "Outline" :columns (220 300)
   :sections ((:label "Preview" :column 1
               :items ((:type preview :node (:title "Fix the parser" :text "Two lines."
                                             :style (:outline rail :color "#e11d48")))
                       (:type buttons :buttons ((:key up :label "Move up" :hint "u")))))
              (:label "Outline" :column 2
               :items ((:type chips :key outline :value none
                        :options ((:value none :label "None" :node (:w 120 :h 76))
                                  (:value rail :label "Rail" :node (:w 120 :h 76 :style (:outline rail)))
                                  (:value dashed :label "Dashed" :node (:w 120 :h 76 :style (:outline dashed)))))))))
 (lambda (action values) (message "%S %S" action values)))
```

An image tile and a row thumbnail show an image file in its own
colors, for example the drawing of an entry. A file that cannot be
read (no file, a bad file) shows an empty box with a thin border, as a
missing image in the text of a card, and the panel shows with no
error: `rary-show-panel` then returns nil. A bad `:image` value (not a
string, a relative file name, an other extension) is an error. The
images come from the image cache of the module: a file that changes
on disk shows again.

```elisp
(let ((dir "/home/me/sprites/"))
  (rary-show-panel
   `(:title "Drawing"
     :sections ((:label "Drawing"
                 :items ((:type chips :key drawing :value tree
                          :options ((:value tree :label "Tree" :image ,(concat dir "tree.svg"))
                                    (:value home :label "Home" :image ,(concat dir "home.png"))))))
                (:label "Library"
                 :items ((:type choice :key pick :radio nil
                          :rows ((:value tree :title "Tree" :detail "tree.svg" :image ,(concat dir "tree.svg"))
                                 (:value home :title "Home" :detail "home.png" :image ,(concat dir "home.png"))))))))
   (lambda (action values) (message "%S %S" action values))))
```

CALLBACK gets ACTION and VALUES. ACTION is the key of a pressed button,
`cancel` (`<escape>`, `C-g`, a click out of the panel), `change`
(after each change of a value: the client can update the panel, for
example a preview) or `month` (after each change of the month that a
calendar shows, see [Calendar](#calendar)). VALUES is the alist
`(KEY . VALUE)` of the choice, chips, toggle, field and calendar items;
a calendar also gives `(KEY-month . (YEAR MONTH))`. A button and a cancel close the panel before
the call; a button of a buttons item does not. `rary-hide-panel` calls nothing. A row or an option with a
value such as `custom` is a normal value: the client decides what to do
(rary does not prompt). A bad SPEC (a type, a key or a value) is an
error and changes nothing.

While a panel shows, the keys and the mouse of the board go to it. The
keys of Emacs that the board does not bind, such as `C-x b` or `M-x`,
still work.

| Key or mouse | Action |
|---|---|
| Click a row, a segment or a switch | Select it, or turn the switch. |
| Click a button | Press it. |
| Double click a row | Select it and press the primary button. |
| Click out of the panel | Cancel. |
| Wheel on a long choice list | Scroll it by one row, while it can scroll that way. |
| Wheel or touchpad on the rest of the panel | Scroll the sections of a tall panel. |
| `TAB`, `S-TAB` | Move the focus to the next or the previous item. |
| `<up>`, `<down>`, `C-p`, `C-n` | Select the previous or the next row of the focused choice list, or move the value of the focused calendar by a week (on another item: move the focus). |
| `<left>`, `<right>`, `C-b`, `C-f` | Select the previous or the next segment of the focused segmented control, or move the value of the focused calendar by a day. |
| `SPC` | Turn the focused switch. |
| `<prior>`, `<next>`, `<home>` | On the focused calendar: the previous month, the next month, today. See [Calendar](#calendar). |
| `1` to `9` | Select that row of the focused choice list. |
| `RET` | Press the primary button, from any item. |
| `<escape>`, `C-g` | Cancel. |

A row, a segment, a switch and a button under the pointer get a hover
look, at once. The focused item has a ring of 2 pixels in the accent
color. The panel opens in 0.16 s (it fades in and rises 8 pixels to its
place, ease-out, and the scrim fades in with it) and closes in 0.12 s
(a fade out). With `rary-animate` nil it shows and goes at once. It has
a constant size on the screen and draws above all.

A panel that is wider than the canvas with its margins shows smaller:
all of it (text, icons, tiles) at the scale that fits the width of the
canvas, half of its size at least. The hits follow the smaller panel.
For example the tag panel of toko.el, 1348 logical pixels wide, fits a
window of 1024 pixels.

A panel is never taller than the canvas: a centered panel keeps 24
logical pixels free at the top and the bottom, an anchored panel 16
(it goes to the side of its node). When the sections do not fit, the
header (icon, title, subtitle) and the footer (footer text and buttons)
stay in place and the sections scroll between them:

- A wheel notch scrolls 80 pixels with a glide of 0.15 s (ease-out), and
  fast notches add up. A touchpad scrolls by its pixel delta at once. On
  a choice list that can still scroll that way, the wheel scrolls the
  list; at its end, the sections.
- A thin scroll bar shows at the right of the sections while they scroll,
  and fades out 0.8 s after the last scroll. It also shows for a moment
  when the panel opens.
- An edge with more content past it has a soft fade, and a line separates
  the header from the sections while they are not at their top.
- When the focus moves (`TAB`, arrows, digits, a click), the sections
  scroll in 0.18 s (ease-out) so that the focused item shows in full; with
  `rary-animate` nil they jump.
- `rary-panel-update` keeps the scroll. A window resize changes the room
  at the next draw.

`rary-hit` gives `(panel nil)` on the panel, `(panel choice KEY VALUE)`
or `(panel chips KEY VALUE)` on a row or a segment, `(panel toggle KEY)`
on a switch, `(panel field KEY)` on a text field, `(panel button KEY)`
on a button, `(panel calendar KEY DATE)` on a day of a calendar,
`(panel calendar KEY previous)` and `(panel calendar KEY next)` on its
month buttons, and nil out of the panel. `(rary-panel)` returns the SPEC that shows and `(rary-panel-values)` its
values. `examples/panel-demo.el` (`make panel-demo`) has a send dialog,
a menu of actions (`:radio nil`), a calendar and a help panel.

### Calendar

A calendar item picks a day. It shows the month and the year between
two buttons (`‹` the previous month, `›` the next month), the names of
the days and a grid of 6 weeks.

```elisp
(rary-show-panel
 '(:title "Move the task"
   :sections ((:items ((:type calendar :key date :value (2026 12 2)
                        :today (2026 12 2) :marks ((2026 12 15) (2026 12 24))
                        :day-names ("L" "M" "M" "J" "V" "S" "D")
                        :month-names ("Janvier" "Février" "Mars" "Avril" "Mai" "Juin" "Juillet"
                                      "Août" "Septembre" "Octobre" "Novembre" "Décembre")))))
   :buttons ((:key move :label "Move" :primary t)))
 (lambda (action values)
   (when (eq action 'move)
     (message "Move to %S" (alist-get 'date values)))))
```

| Key | Value |
|---|---|
| `:key` | A symbol, the key of the value. |
| `:value` | The selected day, a date `(YEAR MONTH DAY)`, or nil. The value in VALUES is a date or nil. |
| `:month` | The month that shows, `(YEAR MONTH)`. Default: the month of `:value`, else of `:today`, else of today. |
| `:today` | A date or nil. This day has a ring. |
| `:first-day` | The first day of a week: 0 for Sunday to 6 for Saturday. Default 1 (Monday). |
| `:day-names` | 7 strings, from `:first-day`. Default: `"Mo"` to `"Su"` from the first day. |
| `:month-names` | 12 strings, January first. Default: the English names. |
| `:marks` | A list of dates. Each one has a small dot under its number. |

The days out of the month are pale. The selected day is a full disc in
the selection color, today has a ring in the selection color, and the
day under the pointer has the thin border of a hovered tile. The focus
ring is around the selected day.

| Key or mouse | Action |
|---|---|
| Click a day | Select it: CALLBACK gets `change`. A day out of the month also shows its month. |
| Double click a day | Select it and press the primary button. |
| Click `‹` or `›` | Show the previous or the next month: CALLBACK gets `month`. The value does not change. |
| `<left>`, `<right>` | Move the value by a day. |
| `<up>`, `<down>` | Move the value by a week. |
| `<prior>`, `<next>` | Move the value by a month (PageUp, PageDown). The day stays, at most the last day of the month. |
| `<home>` | Select `:today`, else today. |
| `RET` | Press the primary button. |
| `TAB`, `S-TAB` | Move the focus to the next or the previous item. |

The month that shows follows the value. `rary-panel-update` keeps the
month that shows when the spec has no `:month`.

VALUES has two entries for a calendar: `(KEY . DATE)`, the value, and
`(KEY-month . (YEAR MONTH))`, the month that shows. KEY-month is the
symbol KEY followed by `-month`: for the key `date`, the entry is
`(date-month 2026 12)`. No other item of the panel can have this key.
When the month that shows changes (the buttons `‹` and `›`, `<prior>`,
`<next>`, an arrow or `<home>` out of the month, a click on a day out
of the month), CALLBACK gets `month`, after `change` when the value
changed too. The panel stays open. A `rary-panel-update` in the
callback keeps the month that shows when the spec has no `:month`: the
client changes the marks of the new month there.

```elisp
(lambda (action values)
  (when (eq action 'month)
    (pcase-let ((`(,y ,m) (alist-get 'date-month values)))
      (rary-panel-update (my-spec :marks (my-due-days y m))))))
``` A bad key or value (a
date that does not exist, a `:first-day` out of 0 to 6, a list of names
of a bad length) is an error with the name of the key.

## Text fields

A field is a one-line text box in a panel, for free text such as a
model name or extra arguments. Emacs edits, the panel shows: the edit is
a real minibuffer, so all the editing keys work (`C-y`, `M-DEL`, the
history, input methods, evil), and the panel shows the text and the
caret at each command.

```elisp
(rary-show-panel
 '(:title "New agent"
   :sections ((:items ((:type field :key name :label "Name" :value ""
                        :placeholder "agent-1" :history my-agent-names)
                       (:type field :key model :label "Model" :value "opus"
                        :completions ("opus" "sonnet" "haiku") :submit t
                        :detail "Any model name of the agent"))))
   :buttons ((:key add :label "Add" :primary t)))
 (lambda (action values)
   (when (eq action 'add)
     (message "Add %s with %s" (alist-get 'name values) (alist-get 'model values)))))
```

| Key | Value |
|---|---|
| `:key` | A symbol, the key of the value. |
| `:value` | A string, or nil for `""`. The value in VALUES is a string. |
| `:label` | A string above the box, and the prompt of the minibuffer. |
| `:placeholder` | A dim text in the box while the value is empty. |
| `:detail` | A dim text below the box. |
| `:error` | A string or nil. A refused value: the text shows in place of `:detail` in a danger color, and the box border has that color. |
| `:history` | The history variable of the minibuffer. |
| `:completions` | A list of strings: the edit is a `completing-read` with no required match, so `TAB` completes. |
| `:submit` | `t`: the `RET` that ends an edit also presses the primary button. |

| Key or mouse | Action |
|---|---|
| Click the box, `RET` on the focused field | Start an edit. |
| A printing character on the focused field | Start an edit with the character after the value. |
| `TAB` onto a field | Move the focus only: `TAB` still moves between the items. |
| `RET` in the minibuffer | End the edit, and press the primary button with `:submit t`. |
| `TAB`, `S-TAB` in the minibuffer | End the edit and move the focus (not with `:completions`). |
| `C-g`, `<escape>` in the minibuffer | Cancel the edit: the value before it comes back. |
| A click on the panel or the board | End the edit, then act. |
| `(rary-panel-edit KEY)` | Give the focus to the field KEY, scroll it into view and start its edit. Return when the edit ends. An error when no panel shows or the panel has no field KEY. |

During an edit, the callback gets `change` at each change of the text,
so that a client can filter a list as the user types and call
`rary-panel-update`: the update keeps the edit and the text typed. A
cancel calls `change` again with the old value. A panel that closes
ends the edit. A text wider than the box moves left so that the caret
shows; out of an edit, it ends with an ellipsis.

## Toasts

A toast is a short message at the bottom center of the canvas, with
one optional text button, for example to undo an action:

```elisp
(rary-show-toast "3 cards archived" :action "Undo" :hint "C-/"
                 :callback #'my-undo-archive)
```

`(rary-show-toast TEXT &rest PROPS)` shows it and returns t;
`(rary-hide-toast)` hides it. PROPS:

| Key | Value |
|---|---|
| `:action` | The label of a text button at the right, in the accent color. A click on it hides the toast and calls `:callback` with no argument in the board buffer. |
| `:hint` | A dim text after the action label. It shows only: it is not a key. |
| `:callback` | A function or nil. |
| `:timeout` | The seconds before the toast hides, default 6. Nil: it stays until `rary-hide-toast` or a new toast. The pointer on the toast stops the timer; when it leaves, the toast stays 2 s more at least. |
| `:icon` | An absolute SVG or PNG file name before the text, in the text color. |
| `:image` | An absolute SVG, PNG, JPEG or GIF file name: the icon in the colors of the image, at the same size and place. It wins over `:icon`. A file that cannot be read shows no icon. |

The toast is one line, 480 logical pixels wide at most (the text ends
with an ellipsis), 24 pixels above the bottom of the canvas, on top of
the board and of the panels. On a narrow canvas where it would meet
the minimap, it is 12 pixels above the minimap. In a light appearance it has an inverse
dark surface; in a dark appearance it has a raised dark surface with a
thin border and light text. It has a soft shadow and rounded corners. It
fades in and rises 8 pixels in 0.18 s, and fades out in 0.15 s. A new
toast replaces the toast that shows, with no call of its callback. A
toast belongs to its board: a board that is killed stops its timer.
`rary-hit` gives `(toast action)` on the button and `(toast nil)` on the
rest. A toast frame draws only the box of the toast.

## Board title

`(rary-set-board-title TITLE &optional SUBTITLE ICON)` shows a pill at
the top left of the canvas, in the look of the toolbar: the TITLE in the
semibold font (an ellipsis after 360 logical pixels), the dim SUBTITLE
after it (for example `"12 cards"`), and an optional ICON file at the
left. A toolbar at the top left puts the pill at its right, and the pill
never covers a toolbar at the top right. Nil TITLE removes the pill.

A click on the pill runs `rary-board-title-functions` with the mouse
event, and the pointer on it gives it a hover look. `rary-hit` gives
`(title)` on it.

## Empty hint

`(rary-set-empty-hint TITLE TEXT KEYS)` shows a centered block while the
board has no node: TITLE in the semibold font at 20 points, TEXT in the
dim color (it wraps at 420 logical pixels), and a row of key hints KEYS,
a list of `(KEY . LABEL)`. It fades in when the last node goes (0.18 s)
and out when a node comes (0.14 s), with the rules of `rary-animate`.
Nil TITLE removes it.

```elisp
(rary-set-empty-hint "An empty board" "Add a card to start."
                     '(("n" . "New card") ("C-y" . "Paste")))
```

## Images

- **Insert.** Insert image... in the background menu (or `M-x
  rary-insert-image`) reads an image file and adds an image node at the
  point of the click. The node has the proportions of the image: its
  long side is the size of the image, from 96 to 480 world units.
- **Paste.** `C-y` and Paste here paste an image when another program
  put one on the clipboard: PNG data (a screenshot, an image copied in a
  browser), a copied image file of a file manager (a `file:` URI list),
  or the absolute name of an image file as text. Several files give
  several nodes, 24 units apart, in one undo step. In all other cases,
  `C-y` pastes the nodes of `M-w` as before. When Emacs owns the
  clipboard (after `M-w` in Emacs), `C-y` pastes the nodes.
- **Drop.** A drop of an image file from a file manager adds an image
  node at the pointer. A drop of another file opens it as before.
- **Formats.** The module draws PNG and SVG files, and the formats of
  gdk-pixbuf: JPEG and GIF (the first frame), and the other formats
  that the gdk-pixbuf loaders of the system read (WebP with the package
  `webp-pixbuf-loader`). The module opens gdk-pixbuf with `dlopen`, and
  a GTK Emacs has it loaded already. Insert, paste and drop still make
  a PNG file of a JPEG, GIF, WebP, BMP or TIFF file with
  `image-convert`, which needs ImageMagick, GraphicsMagick or ffmpeg:
  the board then draws on a machine without gdk-pixbuf too. Without a
  converter, rary says so.
- **Assets.** The images go in the directory `NAME.rary.assets/` next to
  the board file `NAME.rary`: a pasted image as
  `pasted-YYYYMMDD-HHMMSS.png`, an inserted or dropped file as a copy
  with its name. An image file that is in the directory of the board
  file, or below it, stays where it is. A board with no file keeps its
  images in a directory under `temporary-file-directory`. The first
  save with `rary-file-write` copies them to the assets directory of
  the new file, and the temporary directory goes when the board buffer
  is killed. A client with its own storage sets
  `rary-image-assets-directory` with `setq-local` in the board buffer:
  the images go there, a file in it is not copied again, and rary
  never deletes it.
- **Board files** save the name of an image file in the directory of
  the board file, or below it, relative to the board file, so a board
  and its assets move together. Other image names stay absolute.
- **Clean.** `M-x rary-clean-assets` lists the files of the assets
  directory that no node uses, in a window, and asks before it deletes
  them. An image node, an image link in an Org or Markdown text, a
  node of `M-w`, and the undo and redo steps (an undo can show the
  image again) keep a file. All open boards with the same assets
  directory count; a board that is not open does not. With
  `delete-by-moving-to-trash`, the files go to the trash. rary never
  deletes an asset file without this command.
- **Save as.** `C-x C-w` of a board to another file copies the files of
  the old assets directory that the board uses to the new
  `NAME.rary.assets/`. The image nodes and the image links of the texts
  then name the copies, and the other relative image names of the
  texts change to stay right next to the new file (relative when the
  image is in its directory or below it, else absolute). The old files
  stay with the old board file.
- The context menu of an image node has View image and Replace
  image.... A new image keeps the width and the center of the node and
  takes its own proportions.

rary only reads image files and copies them. Nothing from the clipboard
or from a drop runs.

## Images in cards

The Org and Markdown text of a card shows its image links as images,
in the text flow.

![Two cards: a PNG screenshot with a caption in the text of an Org card, and the SVG mark of the project in another card](docs/card-image.png)

- **Org.** A link to a file with the extension of an image:
  `[[file:assets/plan.png]]`, `[[./plan.png]]`, `[[/abs/plan.svg]]` or
  `[[~/plan.png]]`. A file name with `[` or `]` has the escapes of Org:
  `[[file:chart \[v2\].png]]` (the links that rary writes have them).
  A description is the caption:
  `[[file:plan.svg][The plan]]`. The keyword lines before the line of
  the link give a caption (`#+CAPTION: The plan`) and a width in world
  units (`#+ATTR_ORG: :width 300`). They do not show. `[[plan.png]]`
  without `./` is an Org internal link, not an image.
- **Markdown.** `![alt](assets/plan.png)` and
  `![alt](plan.png "title")`. The alt text is the caption; without alt
  text, the title is the caption. A `%20` in the name is a space.
- **Look.** The image has a line of its own. Its width is the image
  width (PNG pixels, SVG user units) or the `:width` of Org, never more
  than the inner width of the card. It keeps its proportions, is
  centered, has small round corners and a margin of 6 units above and
  below. The caption is under it, centered, in a smaller font. A resize
  of the card scales the image again.
- **Files.** A relative name is relative to the directory of the board
  file. For a node with a source (an Org heading, a file), it is
  relative to the source file. The module draws PNG, SVG, JPEG and GIF
  files (see [Images](#images)). A file that is missing or that the
  module cannot read shows a calm box with its name and "Image not
  found" or "Cannot read the image".
- **Remote images.** rary never fetches an image from the network. An
  `http:` or `https:` image shows a box with the host name and "Remote
  image".
- **Height.** `C-c C-f` (Fit height to text) counts the images. A card
  that is too short cuts its body at its border.
- **Zoom.** The images draw at the zoom steps of the text, on whole
  pixels, from a cache of scaled copies: they stay sharp at rest. When
  the text is too small to read, an image is a plain box, as the text
  lines are bars.
- **Insert in the editor.** The Image button in the header line of the
  editor, or `C-c C-x i`, reads an image file, copies it to the assets
  of the board as Insert image... does (see [Images](#images)), and
  inserts a link at point, on a line of its own: `[[file:NAME]]` in Org,
  `![BASE](NAME)` in Markdown. NAME is relative to the board file
  (to the source file for a node with a source). The next save of the
  editor makes the card higher when the image needs it.
- **Paste in the editor.** `C-y` in the editor with an image of another
  program on the clipboard (PNG data, a copied image file, the name of
  an image file) saves it in the assets and inserts a link. Text on the
  clipboard pastes as before.
- **Insert without the editor.** Insert image into the card... in the
  node menu, or the image button of the action bar, adds a link at the
  end of the text of a card that owns Org or Markdown text. The card
  grows to show the image. This is one undo step.
- **Edit.** The link is the image: a delete of the link removes the
  image from the card. The image file stays in the assets directory.
- **Board with no file.** Its images go to a temporary directory and
  the links have absolute names. The first save copies the images to
  `NAME.rary.assets/` and changes the links to names relative to the
  board file.
- **Copy to another board.** A paste on a board in another directory
  changes each relative image name: relative to the new board when the
  image is in its directory or below it, else absolute. The image
  files do not move. A paste on the same board, and Duplicate, keep the
  text as it is.

The source of an editor of a node with a source names its images
relative to the source file. Such an editor refuses an image while the
board has no file: the source file would name a temporary file.

## Node styles

A style changes how a card looks: its shape, its outline, a glow, a
mark, a texture, its presence and a stack. A client maps its own
meaning to a style, for example a tag of a note.

![The 10 presets of the Toko tag styles and 3 combinations on a light board: note, bubble, letter, ticket, tab, stamp, sticker, dashed, rail with a halo, watermark, and a stack of 7 cards](docs/node-styles.png)

Give the node key `:style`, a plist, to `rary-add-node` or
`rary-update-node`:

```elisp
(rary-add-node :title "Fix login loop on Safari" :text "Users on Safari 17 loop on /login."
               :style '(:outline rail :halo t :mark sticker :icon exclamation :color "#f43f5e"))
(rary-update-node "n3" :style '(:silhouette note :surface lined :color "#f59e0b"))
(rary-update-node "n3" :style nil)      ; no style
```

All keys are optional. A nil value is the same as no key.

| Key | Values | Look |
|---|---|---|
| `:silhouette` | `note` | Square corners, the bottom right corner folded, no shadow. |
| | `bubble-left`, `bubble-right` | Round corners and a speech bubble tail below the card, at the left or the right. |
| | `letter` | A thin V flap line at the top. |
| | `ticket` | Two half-circle notches on the left and right sides. |
| | `tab` | A folder tab above the top left corner, with `:label` in it. |
| `:outline` | `rail` | A 3 pixel bar in the color on the left side. |
| | `dashed`, `double` | A dashed or a double border, tinted by the color. |
| `:halo` | non-nil | A soft static glow in the color around the card. |
| `:mark` | `stamp` | A round rubber stamp with the icon, tilted, at the top right, over the text. |
| | `sticker` | A filled disc with a white icon over the top right corner. |
| | `badge` | A small pill on the top side at the left: `:label`, or the icon. |
| | `watermark` | A large pale icon in the bottom right part, under the text. |
| `:icon` | `check`, `lock`, `hourglass`, `exclamation`, `question`, `bot`, `lightbulb`, `star`, `flag`, `pin` | The icon of the mark (`icons/marks/`). |
| `:label` | a short string | The text of a badge (in place of the icon) and of a tab, for example `"7 cards"`. |
| `:surface` | `tint` | A light wash of the color. |
| | `lined`, `grid`, `hatched`, `striped` | Fine lines at a low opacity under the text. |
| `:presence` | `faded` | The card fades to about 55 %, with no halo; the mark stays sharp. |
| | `struck`, `raised`, `flat` | A line through the title, a stronger shadow, no shadow. |
| `:stack` | an integer, 2 or more | Two sheets behind the card, 4 and 8 to the bottom right. |
| `:color` | `#xRRGGBB` or `"#RRGGBB"` | The color of the style. Default: a tone of the node color, else the selection color of the theme. |

- An unknown key or value signals an error, and the node does not
  change.
- A style change is a change of the box: the text is not laid out
  again. Undo restores the old style. The board file saves the style
  as a JSON object (`"style":{"outline":"rail","halo":true}`).
- Only a `card` draws its style. The hit test, the bounds and the
  minimap do not use it.
- Under 40 % of zoom, the halo, the line textures and the watermark go
  away. The silhouette, the outline, the tint and the marks stay, and a
  mark keeps its size on the screen, so it grows on the small card.
- The colors work in light and dark themes: the outlines mix the style
  color with the border color of the theme, the marks and the tab text
  with its title color.
- `examples/styles.rary` shows the 10 presets of the Toko tag styles and
  3 combinations. `cargo run --release --example styles` writes the
  same looks to `out/styles*.png`, and `cargo run --release --example
  bench -- styles` measures a board where half of the 500 cards have a
  style.
- Module: `rary-core-set-node-style` (docs/module-api.md, "Card styles").

## Groups

A group is a frame that owns other nodes.

- **Make a group.** Select nodes and press `G` (or Group in the node
  menu): a frame wraps them with a margin of 24 units, below them, and
  rary asks for its title (default "Group"). New group in the
  background menu adds an empty group at the point of the click.
- **Move.** Drag the border or the title of the group: its members move
  with it, and the group comes to the front with them. `S-<arrow>`
  moves a selected group and its members. A resize of the group does not
  move or scale the members.
- **In and out.** Drop a node with its center in the box of a group: it
  joins the group. During the drag, the group that takes the node shows
  a border and a light tint in the selection color. Drop a member out of
  its group: it leaves the group. A move in the group keeps the member
  in it.
- **Copy.** A copy, a cut or a duplicate of a group takes its members,
  and the copies are in the new group. A node that you paste with its
  center in a group joins it.
- **Delete.** `DEL` on a group asks whether its members go too. Yes:
  they go with it. No: they stay, out of the group. A cut, and a call of
  `rary-delete-selection` from Lisp, delete the members.
- **Ungroup** (node menu of a group, `M-x rary-ungroup`) removes the
  frame and keeps the members. **Select members** selects them. Rename
  and Color work as for all nodes.
- **Nested groups** work: a group can be a member of another group. A
  new group goes in the group of its nodes when they all have the same
  one.
- **Layout.** `L` moves a group and its members as one block: the
  members keep their places in the group, and nested groups move with
  their group. The block has the box of the frame and its members.
  With selected nodes, a group moves when its frame is selected.
- Each group command, and each drag, is one undo step.

A group is a node of kind `frame` with `:group t` in its data. A member
has the ID of its group as `:parent` in its data (as `parentId` in React
Flow). Board files save both. A `:parent` that names no group is no
parent. A frame without `:group t` (for example a column of an agenda
board) is not a group.

## Linking

A selected card has a port in the middle of each side. A hovered card
shows the same four ports as a hint. Drag a port to another card to
add an edge.

- The line in creation follows the pointer with the look of the final
  edge: a curve, or a step path when `rary-default-edge-kind` is `step`.
- When the pointer comes within 24 logical pixels of a card that can
  take the edge, the end snaps to the anchor of the final edge in
  80 ms. The card shows a ring in the selection color, and a dot grows
  on its side that takes the edge.
- The card that takes the edge shows its four ports. Near one of them
  (12 logical pixels), the end snaps to that port, and a release there
  ends the edge on it. Elsewhere on the card, the end goes to the side
  that faces the source.
- A card that cannot take the edge (the source itself, or a card that
  has an edge from the source already) shows a dim. The end does not
  snap.
- Release on a card that takes the edge: the edge is added, with the
  kind `rary-default-edge-kind` and no label.
- Release elsewhere: the line goes back to its port in 150 ms, and no
  edge is added.
- Hold Ctrl at the release on the background: rary adds a node
  centered on the release point and an edge to it, as one undo step.
  The context menu of a node has the same action: Link to a new node
  (a node 80 units at the right of the selected node).
- An edge uses the facing sides of its nodes. When you drag from the
  port of another side, the edge keeps that side for its source: rary
  stores it as `:from-side` (`"left"`, `"right"`, `"top"` or
  `"bottom"`) in the edge data, and the board file saves it. A release
  on a port of the target that is not on the facing side keeps it as
  `:to-side` in the same way; with it alone, the source leaves by its
  side that faces the target. Remove the keys to go back to the facing
  sides.
- A selected edge has a grab handle at each end: a ring in the
  selection color. Drag a handle to move that end. The edge shows as
  the line in creation from its other end, and the cards take it as
  for a new edge: the same card or another one, a port of the card or
  its facing side. A release on a card that takes it moves the end
  there: rary changes the `from` or `to` of the edge and its
  `:from-side` or `:to-side` (kept for a port, removed elsewhere), in
  one undo step and through `rary-update-edge`, so
  `rary-change-functions` runs. A card that cannot take it (a loop on
  the other end, or a second edge between the same two cards in the
  same direction), the background and Escape leave the edge as it was:
  the end goes back to its place. `rary-hit` gives `(edge ID from)` or
  `(edge ID to)` on a handle; the context menu and a double click of
  a handle are those of its edge.
- `rary-edge-ports` (default `t`): set it to nil to keep no side. A
  drag from any port and a release on any port then make an edge
  between the facing sides, and the target shows no ports. The drag
  of a handle removes the side of the end that moves. The edges that
  have `:from-side` or `:to-side` keep them.

## Edge styles

| Kind | Look |
|---|---|
| `arrow` | A curve with an arrow head (default). |
| `line` | A curve with no head. |
| `dashed` | A dashed curve with an arrow head. |
| `flow` | A curve with an arrow head and a motion from the source to the target (see `rary-flow-style`). |
| `step` | A path of horizontal and vertical parts with rounded corners (radius 10). It leaves and enters the cards at a right angle. |

Set the kind in the context menu of an edge (Kind), or with
`(rary-update-edge ID :kind 'step)`. Board files save it.

| Option | Default | Effect |
|---|---|---|
| `rary-default-edge-kind` | `arrow` | Kind of the edges that you add with the mouse, `l` and Link to a new node. Use `setq-local` for one board. `rary-add-edge` keeps `arrow` as its default. |
| `rary-flow-style` | `dashes` | `dashes`: dashes move along the `flow` edges. `pulse`: a short segment in the selection color goes from the source to the target again and again. After a `setq`, run `M-x rary-refresh-theme` in the open boards (Customize does it for you). |

Edge labels: double click an edge or its label, or select the edge and
press `e` or `RET`, to edit the label in the minibuffer. An empty label
removes it. A new edge has no label.

The pulse costs the same as a plain arrow: on the 500-card demo with
its 658 edges all of kind `flow`, a frame draws in 10.1 ms with the
pulse, 10.1 ms with arrows and 12.8 ms with dashes (all edges in view,
zoom 0.3).

## Org and Markdown

Load `rary-text` to get the node formats `org` and `markdown`. A
board also loads it when it first shows a node in one of these
formats.

- New nodes have the format of the option `rary-default-format`:
  `org` by default. This is true for `n`, a double click on the
  background, Paste text as node and `rary-demo`. Their editor is in
  Org mode. A `plain` node opens in Text mode. `rary-add-node` from
  Lisp still makes a `plain` node when it gets no `:format`.

- A node can own its text. `RET` or a double click opens the text in
  an editor over the node, in Org mode, or in Markdown mode when it is
  installed. `o` opens the editor in a side window at the right of the
  frame. Set `rary-text-edit-display` to `side-window` to use it for
  all nodes, to `bottom-window` for a side window at the bottom, or to
  `window` for a normal window. `C-c C-d` in the editor changes the
  place for the session.
- A node can show an Org heading (`M-x rary-text-add-org-heading`, or
  `M-x rary-text-send-heading-to-board` in an Org buffer) or a whole
  file (`M-x rary-text-add-file`). The source stays the source of
  truth. The node text is a cache. The heading gets an ID when it has
  none.
- Live sync: 0.4 seconds after a change in a live source buffer, the
  node shows the new text. `g` reads all the sources again. A node
  whose source is missing keeps its text and shows "Source missing".
  `M-x rary-text-detach` makes the node own its text.
- The editor of a referenced node is the source buffer, narrowed to
  the heading. A save writes the source file. A `revert-buffer` of the
  source file (in the editor or in the source buffer, also from
  `auto-revert-mode`) keeps the editor on its heading: rary finds the
  heading again by its Org ID, else by its heading line, the nearest
  one to the old place.
- `rary-text-edit-entry` opens the same editor on any Org heading, from
  a marker, without an ID and without a node. Cancel keeps the changes
  in the Org buffer, unsaved.
- A client adds to an editor with the hook `rary-text-edit-functions`.
  Each function gets the editor buffer and the node ID (nil for an
  editor of `rary-text-edit-entry` without a node), in the editor. It
  runs when rary makes a new editor, and again after each major mode
  change in it (for example `M-x org-mode`), because a major mode change
  sets the header line of rary again. So a button that a function adds
  to `header-line-format` stays:

  ```elisp
  (add-hook 'rary-text-edit-functions
            (lambda (_editor id)
              (setq header-line-format (list (format " %s " id) header-line-format))))
  ```

  A function can also set `rary-text-edit-width` in the editor: the
  width in pixels that its text needs, for example for a wide table.
  The child frame and the side window at the right get at least that
  width when the frame has room for it (the side window takes at most
  three quarters of the frame).

  `rary-text-edit-closed-functions` runs when an editor closes.
  `rary-text-edit-place-functions` runs with the new place when the
  user moves an editor (`C-c C-d`, the Move button): a client can save
  it and set `rary-text--edit-place` in the next session.
- Links are clickable: web and mail links open in the browser, file
  links and paths open the file, Org `id:` links go to the heading,
  internal links search the source of the node. Other link types are
  refused, they never run.
- Shown: headings with TODO keywords and tags, bold, italic,
  underline, strike, code and verbatim, lists with check boxes, links,
  image links (see [Images in cards](#images-in-cards)), source and
  example blocks, fixed-width lines, quotes, tables, horizontal rules.
  Hidden: comments, keywords, drawers, planning lines.
- A TODO keyword of a heading has the color of its face in Org,
  `org-get-todo-face`, so `org-todo-keyword-faces` applies: a color
  string, a face or a face plist (`:foreground`, `:inherit`), and a
  bold weight when the face is bold. A face without a color gives the
  color of `org-todo`, or `org-done` for a done keyword.
  `(rary-text-todo-markup KEYWORD)` returns that markup, for example
  for an export snippet.
- An Org export snippet `@@pango:MARKUP@@` puts the Pango markup MARKUP
  into the node as it is, for example a colored word:

  ```org
  @@pango:<span foreground="#dc2626" weight="bold">TODO</span>@@ Plan the board
  ```

  The MARKUP must pass a conservative check, else the node drops the
  snippet: the tags `b`, `big`, `i`, `s`, `small`, `sub`, `sup`, `tt`,
  `u` and `span`, balanced, attributes only on `span` (the usual
  Pango ones, each once, colors as `#rgb`, `#rrggbb`, `#rrrrggggbbbb`
  or a color name), the entities of XML, no `<img/>`. As in the Org
  export, a snippet of another backend (`@@html:...@@`) shows nothing.
  The backend name is case sensitive. Markdown has no snippets.

Not supported: LaTeX, footnotes, Markdown reference links, setext
headings and raw HTML (shown as text), emphasis across two lines. The
line breaks of the source stay: a paragraph is not filled again.

## Board files

A board file has the extension `.rary`. It is JSON with one node or
one edge on each line, so that a diff shows the changed nodes:

```json
{"rary": 1,
 "view": {"x":0.0,"y":0.0,"zoom":1.0},
 "nodes": [
  {"id":"n1","x":300,"y":260,"w":220,"h":110,"title":"New node"},
  {"id":"api","x":40,"y":40,"w":240,"h":120,"title":"From the API","text":"Added with *rary-add-node*.","format":"org","color":14482663}],
 "edges": [
  {"id":"e2","from":"n1","to":"api"}]}
```

- `rary` is the format version. rary refuses a file with a higher
  version and does not change it.
- The optional object `board`, after `view`, keeps the board settings
  that are not the default: `appearance` (`"light"` or `"dark"`),
  `background` (a color) and `pattern` (`"grid"`, `"cross"`,
  `"lines"` or `"none"`), for example
  `"board": {"appearance":"dark","pattern":"grid"}`. An edge with a
  color has the key `color`.
- A group is a node of kind `frame` with `:group t` in its data, and
  a member has the ID of its group as `:parent` in its data (see
  [Groups](#groups)).
- The name of an image file in the directory of the board file, or
  below it, is relative to the board file. The images that rary adds
  go in the directory `NAME.rary.assets/` next to `NAME.rary` (see
  [Images](#images)).
- The nodes are in z-order: the top node is the last.
- A key with its default value is not written: `format` `plain`,
  `kind` `card` or `arrow`, no `color`, an empty `label`, empty `data`.
- The optional node keys `footer` and `title-prefix` are strings (see
  [API](#api)), for example
  `{"id":"n3","x":0,"y":0,"w":220,"h":110,"title":"Disposal saves","title-prefix":"silver-crow"}`.
- `data` is the plist of the node or edge as a JSON object. Its values
  can be strings, numbers, `t`, plists with keyword keys, and lists or
  vectors of these. A list whose first element is a keyword is a
  plist. A key with the value nil is not written. An array comes back
  as a list. Another value stops the save with an error that names the
  node and the key.
- `C-x C-s` writes a temporary file and renames it, so a file is never
  partly written. The first save makes a backup file as for a normal
  file. Auto-save is off for board buffers: the buffer text is only the
  canvas.
- When a file cannot be read as a board, `find-file` shows it as JSON
  text with the error message.

## Live nodes

Load `rary-live` to get live nodes:

```elisp
(require 'rary-live)
```

A live node shows the content of an Emacs buffer on the board: a
shell, a compilation, a command, a log file, the result of an Org
Babel block, a REPL, any buffer. The node body is a snapshot of the
buffer text with its colors, in a monospace font. It scales with the
zoom and costs nothing while the buffer does not change.

`M-x rary-live-demo` (or `make live-demo`) shows a board with a
shell, a command that prints a line each second, the log file that
the command writes, and an Org node with a Babel block and its result.

### Make a live node

| Command | Node |
|---|---|
| `M-x rary-live-add-buffer` | Any existing buffer, chosen with completion. |
| `M-x rary-live-add-shell` | A new shell in a directory. The option `rary-live-terminal` selects `shell` (built in, the default), `eat` or `vterm` (when the package is installed). |
| `M-x rary-live-add-command` | Runs a shell command in a directory, as `compile` does, in an interactive (comint) buffer. The title starts with the state: `[running]`, `[exit 0]` or `[failed, exit N]`. |
| `M-x rary-live-add-file` | Follows the end of a file with `auto-revert-tail-mode`. |
| `M-x rary-live-add-babel` | Runs an Org Babel source block and shows its result. See below. |

The same commands are in the context menu of the background, in the
submenu Live (Add buffer..., Add shell..., Add command..., Follow
file..., Restart all live nodes...). They put the node at the pointer.

A client that runs its own process in a buffer node shows its state
with `(rary-live-set-status ID STATUS)`: the title is then
`[STATUS] BUFFER-NAME`, for example `[running] claude` or
`[failed, exit 3] claude`. A nil STATUS shows the state of rary again.
The status is not saved.

### What the snapshot shows

- A buffer that follows its end (shell, comint, compilation, terminal,
  `*Messages*`, a file in `auto-revert-tail-mode`) shows its last
  lines. Another buffer shows the lines from the start of a window
  that shows it, or from the top. Follow end in the context menu
  changes this for one node (the node data key `:live-view`, `"tail"`
  or `"top"`).
- The node size gives the number of lines and columns. Long lines
  are cut, as in a terminal. A buffer with `visual-line-mode` wraps
  them at the node width.
- Colors, bold, italic and underline come from the `face` and
  `font-lock-face` properties and the overlays, so the ANSI colors of
  a shell show. ANSI codes that stay in the text (a log file) are
  shown as colors too.
- Invisible text is hidden (a folded Org heading shows `...`), and a
  `display` string replaces its text.
- Control characters and bytes that are not valid UTF-8 never break
  the node: control characters are dropped, bad bytes show as U+FFFD.
- The board refreshes a live node at most 15 times per second, and
  only when the node is in the visible part of a visible board. A
  node out of view refreshes when a pan or a zoom shows it.

### Focus: type in the buffer

`RET` or a double click on a live node starts the focus: a child frame
with the real buffer covers the node, so you type in the shell in
place. Its header line has the buttons Done, To right and To bottom.

| Key or mouse | Action |
|---|---|
| `RET`, double click a live node | Focus: show the real buffer over the node. |
| A press on the board outside the child frame | End the focus. The node shows the new snapshot. |
| `C-c C-]` in the buffer in focus | End the focus. |

### On a live node

The context menu of a live node has: Focus, Open in side window, Open
at the bottom, Follow end, Detach (keep the text), Restart, and Run
again for a command or a Babel node.

- Detach turns the node into a plain text node with the text of its
  snapshot. The buffer stays.
- Delete asks the usual question. When rary made the buffer (a shell,
  a command, a Babel result, a file that was not open), a second
  question asks whether to kill the buffer and its process too.
- When the buffer is killed, the node keeps its last snapshot and
  shows "Buffer closed". Restart makes it again when the node knows
  how (shell, command, file, Babel).

### Org Babel

`M-x rary-live-add-babel` runs a source block and shows its result in
a new live node:

- In an Org buffer, with point in a source block: the block of a node
  editor, of a file that a node shows, or of any Org file. When a node
  of a board shows that file, the result node gets an edge from it.
- On a board, with an Org node selected: its first source block. The
  node menu has Run source block.

The edge is a `flow` edge while the block runs. The normal Babel
question (`org-confirm-babel-evaluate`, the `:eval` header) asks
first. The result goes only to the live node (`:results silent`): the
Org text does not change. Run again runs the block again.

### Safety of board files

A board file saves a live node with its kind, its command and its
directory, but opening a board file never runs anything. A shell, a
command and a Babel node come back "not started". A file node opens
its file again, because reading a file runs nothing: rary opens it
with local variables off and skips a file larger than
`large-file-warning-threshold`. A node with a buffer name that exists
in the session shows that buffer.

Restart (one node) and Restart all live nodes (all nodes that are not
started) show the list of the commands and directories that will run
and ask with `yes-or-no-p`. A command that already ran in this session
runs again without the question.

### Agent sessions

A live node works with any comint or terminal buffer, so it works
with the buffers of agent packages. rary does not depend on such a
package. Example with a command line agent:

```elisp
;; A shell node in the project, then type the agent command in focus.
(rary-live-add-shell "~/src/my-project/")
;; Or start it directly as a command node (comint, interactive).
(rary-live-add-command "aider --no-pretty" "~/src/my-project/")
```

An agent with a full screen terminal interface needs a real terminal:
set `rary-live-terminal` to `eat` or `vterm` and use
`rary-live-add-shell`. This was not tested with a real agent command
line program, and `eat` and `vterm` were not tested.

## Org boards

Load `rary-org` to see your Org notes as a graph and your TODO
headings as a kanban board. You need no setup and no other package.
`M-x rary-org-demo` (or `make org-demo`) writes example notes and
tasks to a new temporary directory and opens both boards: you can try
them without your own files.

```elisp
(require 'rary-org)
```

### Note graph

`M-x rary-org-graph` shows the notes of a directory on a new board:
one node for each note, one edge for each link between two notes.
The directory is `org-roam-directory` when org-roam is loaded, else
`org-directory`. With a prefix argument (`C-u M-x rary-org-graph`),
the command asks for the directory.

- A note is an Org file, or an Org heading with an `:ID:` property
  (the model of org-roam). Sub-directories are included. Hidden
  directories and files that start with `.` or `#` are not.
- An edge is an `[[id:...]]` link to a note, or a `[[file:...]]` link
  to an Org file of the directory. A link belongs to the deepest
  heading note around it, else to its file note. Two links in
  opposite directions make one line without arrows. The echo area
  gives the number of links to notes that do not exist.
- The scan reads the files as text in a temporary buffer. It does not
  visit them, it does not run their local variables or hooks, and it
  does not need org-roam. It keeps the result of each file until the
  modification time of the file changes.
- A node shows the `#+title:` of the file (or the heading) and the
  first lines of the note. It is a reference node: a double click
  opens the note in the editor, and the node follows the changes of
  the note. A node with more links is a little larger.
- The color comes from the first `#+filetags:` tag of the note. When
  no note has a file tag, the color comes from the sub-directory. The
  legend at the top right gives each color and its count.
- Up to 500 notes (option `rary-org-animate-limit`), the graph grows
  from the center in about 4 seconds with a live layout, and the view
  follows it. A larger graph goes on a grid spiral at once, in
  breadth-first order from the note with the most links: no two nodes
  overlap, but the edges are long. The echo area says which layout
  was used.
- The notes without links go to a grid at the right of the graph.

Keys on a note graph board, in addition to the board keys:

| Key | Action |
|---|---|
| `/`, `s` | Find a note with completion, select it and center the view on it. |
| `v` | Show only the selected note and its neighbors: the other nodes fade. `v` again shows all notes. |
| `o` | Open the selected note: visit its file at its place. |
| `N` | New note linked to the selected note. See below. |
| `g` | Read the notes again. |

The context menu of a note has Show neighbors only, Open note and New
note linked to this one. The menu of the background has Find note
and Read the notes again.

`N` asks for a title and for a confirmation. Then it writes a new
file `YYYYMMDDHHMMSS-title.org` in the board directory, with an ID
property and a `#+title:` line, and it adds the link
`[[id:ID][Title]]` at the end of the selected note (its file, or the
end of its heading subtree). When a buffer visits the selected note,
the link goes into that buffer and the buffer is saved. The new note
appears next to the selected note.

`g` reads the notes again. The nodes keep their places: new notes go
next to a linked note, or to a new grid at the right; the nodes of
deleted notes go away; the edges and the colors follow the files.

A note graph board is a board file buffer: `C-x C-s` saves it as a
`.rary` file with the positions. Save it in the note directory: the
references are relative to the board directory. When you open the
file again with `rary-org` loaded, the board gets the note graph keys back, and `g` reads
the notes of the directory of the file.

### Agenda board

`M-x rary-org-agenda` shows the TODO headings of `org-agenda-files`
as cards in columns. With a prefix argument, it asks for an Org file
or a directory.

- One column for each TODO keyword of `org-todo-keywords` and of the
  `#+TODO:` lines of the files, in their order. A column is a frame
  node with the keyword as title.
- A card shows the heading title, the deadline, the scheduled date,
  the priority, the tags and the file (with the category when it is
  not the file name). An overdue card is red and its text starts with
  **Overdue**. The other cards have the color of their category when
  the board has two categories or more, else the color of their
  priority (A orange, B yellow, C blue).
- In a column, the cards are in the order: priority, then deadline,
  then scheduled date, then place in the file.
- Done headings closed more than 7 days ago are hidden (option
  `rary-org-hide-done-days`, nil shows all). A done heading without a
  `CLOSED` time stays.

What the board writes to your files, and when:

- A card shows a heading through its ID. When some shown headings
  have no ID, the command asks once: "Add IDs to N headings in M
  files?". Yes adds an `:ID:` property to each of these headings and
  saves the files. No makes a read-only board: the cards are plain
  nodes that keep a marker on their heading, the board shows
  "Read-only: no IDs, no changes", and a drag, `t` or `,` changes
  nothing. `g` on a board with IDs gives an ID to the new headings
  without a question.
- Drag a card to another column: the board calls `org-todo` with the
  keyword of the column at the heading, so your logging rules apply
  (when Org asks for a note, it asks). Then it saves the Org buffer,
  after the note when Org takes one (after C-c C-c or C-c C-k in the
  note buffer), and says, for example, "DONE: Write the report (saved in
  work.org)". Set `rary-org-save-after-change` to nil to leave the
  buffer modified. The cards glide to their new places. A drop
  outside any column puts the card back.
- The undo of a state change is in the Org buffer: `C-/` there undoes
  it, and the card goes back to its column with the live sync. The
  board itself records no undo steps.

Keys on an agenda board:

| Key | Action |
|---|---|
| Drag a card to a column | Set the TODO state of the heading to the keyword of the column. |
| `t` | Change the TODO state of the selected card: the Org fast selection when the keywords have keys, else the keyword with completion. |
| `,` | Change the priority of the selected card with `org-priority`. |
| `RET`, double click | Open the heading in the node editor (read-only board: visit the heading). |
| `o` | Visit the heading in its file. |
| `T` | Show only the cards with a tag (completion; empty shows all). |
| `C` | Show only the cards of a category (completion; empty shows all). |
| `g` | Read the files again and build the board again. |

### Options

| Option | Default | Meaning |
|---|---|---|
| `rary-org-save-after-change` | `t` | Save the Org buffer after a change of state, of priority, or new IDs. |
| `rary-org-hide-done-days` | `7` | Hide the done headings closed more than N days ago. Nil shows all. |
| `rary-org-animate-limit` | `500` | The note graph grows with an animation up to this number of notes. |

## Animation

The edge kind `flow` is an arrow on a faint track with dashes that
move from the source to the target. Use it to show a direction of
work, for example the steps of a process.

The view moves with an ease-in-out motion of 0.25 seconds for `f`,
`Z`, `+`, `-` and the keyboard navigation, and of 0.35 seconds for `z`
and `0`. The wheel zoom glides in 0.15 seconds and a fast pan glides
on after the release: see [Moving around](#moving-around). New nodes
pop in: see [Visual feedback](#visual-feedback).

With `rary-flow-style` set to `pulse`, a `flow` edge shows a short
segment that runs from the source to the target in place of the
dashes: see [Edge styles](#edge-styles).

Each board has one animation clock. It runs only while a window shows
the board and the board has a flow edge, a running animation, or an
animated image node in the view of the last draw. A buried board or a
board with nothing to animate has no timer. A flow edge and the
animated images stop when no frame of the board has the focus, and
start again with the focus. A running animation or a flow edge draws
at 60 frames per second. Animated images alone draw at the least
common multiple of their images per second, at most `rary-ambient-fps`
(default 12; 0 turns the animated images off). With `rary-animate` nil,
an animated node shows its first frame.

Any input stops a view animation or a layout where it is. Set the
option `rary-animate` to nil to turn all animations off: then each
animated change jumps to its end state at once (for accessibility or
slow machines).

Each animation frame draws once: an animation that starts in a frame
(for example a view motion that starts from another animation) joins
the clock of the board and does not start a second clock.

### Screen transition

`(rary-run-transition KIND &rest PROPS)` covers the canvas with a veil,
calls a function while it is covered, then shows the canvas again. Use
it for a change of scene, for example a game that goes to another room:

```elisp
(rary-run-transition 'iris :x 420 :y 180 :x2 60 :y2 300
                     :midpoint (lambda () (my-build-room 2) (rary-set-view 0 0 1.0))
                     :done (lambda () (message "In room 2")))
```

KIND is `iris` or `fade`:

- `iris`: a veil with a round hole. The hole closes on the world point
  `:x :y` (its radius goes from the distance to the farthest canvas
  corner to 0, with an ease-in-out), the veil stays, then the hole
  opens on the world point `:x2 :y2`. The open point is in the view
  after `:midpoint`: the view can change there.
- `fade`: a uniform veil that goes from 0 to 1 opacity, stays, then
  goes back to 0.

| Key | Value |
|---|---|
| `:x`, `:y` | A world point, the center of the iris that closes. Default: the center of the view. |
| `:x2`, `:y2` | A world point, the center of the iris that opens. Default: the screen point of `:x :y`. |
| `:color` | The color of the veil, a color name. Default `"#000000"`. |
| `:close`, `:hold`, `:open` | The seconds of the close, of the full veil and of the open. Default 0.35, 0.08 and 0.35. |
| `:midpoint` | A function with no argument. It runs once, in the board buffer, while the veil covers the canvas: the client changes the scene and the view there. |
| `:done` | A function with no argument. It runs at the end. |

The module draws the veil above the board, the decor and the HUD, and
below the panel and the toast. The transition runs on the animation
clock of the board (see `rary-run-animation`), with the key
`rary-transition`. While it runs, a mouse press on the board does
nothing; the keys work, the client decides what they do.
`(rary-transition-active-p)` is non-nil during a transition.
`(rary-stop-transition)` ends it at once: it calls `:midpoint` when it
did not run yet, then `:done`. A new transition ends the running one
first. With `rary-animate` nil, or with no window on the board, a
transition ends at once: `:midpoint`, then `:done`. Without a
transition, the module draws no veil and the frames cost nothing more.

### Partial redraw

A frame with the same view and the same canvas size as the last frame
draws only the parts of the board that changed. The module keeps a copy
of what each node, edge, decor item, HUD text and overlay looked like
in the last frame, and of the canvas box that it covered. It compares
the board with this copy, draws only in the boxes that changed (the old
and the new place of each changed element, with its shadow, glow, ring,
ports and label), and keeps the other pixels. A hover lift, the
selection glow, the fade of one card, the action bar, the guides of a
drag and a moved card cost about a quarter of a full draw in the module
(about 1.1 ms in place of 4.1 to 4.7 ms of CPU time on the 500-card demo
at 1913 x 988 pixels).

A pan, a zoom, a new canvas size, a new theme, background or
appearance, a crossfade, and a change that covers more than 40 % of the
canvas (for example the focus that fades all other cards) draw the
whole board. The first frame after a pan or a zoom also draws the whole
board: it makes the copy, so that the frames of a pan or a zoom do not
pay for it. A partial frame has the same pixels as a full frame: the
Rust tests compare them pixel by pixel.

`canvas-refresh` of Emacs always copies the whole canvas and shows the
whole image again (about 3 to 4 ms at this size): the gain is in the
module draw only.

Two options help to check it:

| Option | Default | Effect |
|---|---|---|
| `rary-full-redraw` | `nil` | Non-nil: each frame draws the whole board (the way before). |
| `rary-show-dirty` | `nil` | Non-nil: a partial frame paints the parts that it drew in a translucent pink; a full frame paints a pink border around the canvas. |

## Visual feedback

A board answers the pointer and the changes with short, quiet
animations. `rary-mode` loads `rary-fx`, so all boards have them.

![A hovered card is lifted, its edges and neighbors are in focus, the other cards fade](docs/hover-focus.png)

### Hover

- **Card lift.** A card under the pointer moves up by 2 logical
  pixels, gets a second, softer shadow and a stronger border (0.16 s
  in, 0.2 s out, ease-out). When the pointer goes out before the end,
  the lift goes back from where it is: no jump.
- **Port hint.** A card that is not selected shows its four link ports
  (see [Linking](#linking)). Drag one to another node to add an edge,
  as on a selected node. The port grows a little under the pointer.
- **Connections in focus.** After 0.25 s on a card with edges, its
  edges get thicker and take the selection color (the title color when
  the selection color of the theme is weaker than the edge color), its
  neighbors get a thin ring, and the other nodes and edges fade to
  about 55 % (0.22 s). The focus moves at once to the next card that
  the pointer enters. There is no focus on a board with less than 3
  nodes, during a drag, or with the pointer on the port.
- **Edges.** An edge under the pointer gets thicker, and its label box
  gets a stronger border.
- **Links.** A link in the text of an Org or Markdown node gets a light
  tint of its color under the pointer.

### Enter and leave

- **Pop in.** A new node (`n`, a double click on the background,
  paste, duplicate, paste text, the undo of a delete, a new live node,
  a new note of `rary-org`) grows from 0.92 to 1.0 with a light spring
  and fades in (0.26 s). The nodes of a paste start 25 ms one after the
  other, 0.3 s at most for all.
- **Leave.** A deleted node and its edges shrink a little and fade out
  (0.16 s). The model changes at once: the undo step exists at once,
  and an undo during the fade brings the node back.
- **New edge.** An edge from the port (or `l`) draws itself from the
  source to the target (0.22 s), and its arrow head fades in at the
  tip. A link that snapped to its target does not draw again: the
  preview is already on it.
- **Selection.** The selection border, the glow and the handles grow in
  (0.12 s).
- **Theme.** A change of the Emacs theme crossfades the board from the
  old look to the new one (0.3 s).

The effects run on the animation clock of the board, only during a
transition: a board under a still pointer has no clock. Up to 60 nodes
of one paste or one delete get the effect; the others appear or go at
once.

| Option | Default | Meaning |
|---|---|---|
| `rary-fx` | `t` | Nil turns off all the effects of this section. The other animations of `rary-animate` stay. |
| `rary-hover-focus` | `t` | Nil turns off the connections in focus. |
| `rary-fx-focus-delay` | `0.25` | Seconds on a card before its connections show. |
| `rary-fx-durations` | see the docstring | The duration of each effect in seconds (alist). |

With `rary-animate` nil, each effect jumps to its end state at once.

## Minimap

`m` shows or hides the minimap in the bottom right corner. It shows
all nodes in their colors and the visible part of the board. A press
in the minimap centers the view on that point, and a drag moves the
view. The minimap is not an undo step and is not saved in the board
file. Set the option `rary-minimap` to t to show it on new boards.

## Dark themes

The board takes its colors from the Emacs theme. In a dark theme (a
background with a relative luminance under 0.2), a card with a color
shows a dark tone of the same hue: lower saturation, a lightness a bit
above the node fill of the theme. The light colors of `rary-colors`
do not shine on a dark board, and the text keeps a contrast ratio of
4.5 or more. The stored color does not change: a board file is the
same in both themes, and the light theme shows the color as it is.

Set the option `rary-exact-colors` to t to show the colors as they
are in a dark theme too. Set it before the board shows, or load the
theme again.

The background dots are a small lightness step from the background
color (a smaller step in a dark theme), and they fade when the view
is zoomed out. To use a dark board in a light Emacs theme (or the
reverse), see [Appearance and background](#appearance-and-background).

## Appearance and background

A board has an appearance: `auto` (default) follows the Emacs theme,
`light` and `dark` use two built-in palettes, whatever the Emacs theme
is. The dark palette is a dark gray, not black, with light gray text,
like the dark mode of a design tool. The two palettes keep a contrast
of 4.5 or more for the text and 3 or more for the edges and the
selection. The node editor and the context menu keep the Emacs theme.

- The round button at the top right of the board (a moon on a light
  board, a sun on a dark board) switches between light and dark. Its
  tip names the appearance that a click gives.
- `T` (`rary-toggle-appearance`) does the same. From `auto`, it goes
  to the appearance that is not the look of the Emacs theme.
- The background menu has Appearance (Auto, Light, Dark) and
  Background: Color (the tints Paper, Slate, Sage, Lavender, Rose,
  Default and Custom...) and Pattern (Dots, Grid, Cross, Lines, None).

The board crossfades to the new look in 0.3 seconds (no crossfade
when `rary-fx` or `rary-animate` is nil). A tint has a light and a dark
color (`rary-background-colors`): the board shows the color of its
appearance, so a tint stays calm in both. A custom color stays as it
is. The patterns follow the zoom like the dots: the spacing doubles
when the marks are too dense, and they fade when the view is zoomed
out. A backdrop of `rary-set-backdrop` hides the pattern.

An edge can have a color: the edge menu has Color, with the colors of
`rary-colors`, Default and Custom.... It sets the color of all
selected edges as one undo step. The line, the arrow head, the border
of the label and the dashes or pulses of a `flow` edge take the color.
The selection and the hover focus show over it. The node colors are
light fills, so an edge color with too little contrast on the board
shows a tone of the same hue: a darker one on a light board, a less
bright one on a dark board (a contrast of 3 to 6.5).
`rary-exact-colors` turns the tone off.

`rary-appearance-changed-hook` runs in the board buffer after each
change of the light or dark look: `rary-set-appearance`, the button,
`T`, and a change of the Emacs theme in the appearance `auto`. A change
that keeps the look (for example from `auto` to `light` in a light Emacs
theme) does not run it. `(rary-dark-p)` gives the new look.

The board file keeps the appearance, the background and the edge
colors. The background change is an undo step, the appearance is not.
Set `rary-appearance-button` to nil to hide the button (with
`setq-local` in the body of a mode derived from `rary-mode`, or call
`rary-refresh-theme` after the change). When a client sets a toolbar
with `rary-set-toolbar`, the button is at the end of that toolbar,
after a separator, and a click on it does not run
`rary-toolbar-functions`.

## Auto layout

`L` (`M-x rary-layout`) places the nodes with a force-directed
layout: the nodes push each other away with their sizes, the edges
pull their nodes together, and a light gravity pulls the nodes to the
center of their start box. The nodes glide to their place in about
two seconds, then the layout stops. At the end, no two cards overlap.

- With two or more selected nodes, only the selected nodes move. The
  other nodes stay in place and push the moving nodes away.
- A group (a frame with members) and its members move as one block, as
  in a design tool. Other frames do not take part.
- The whole layout is one undo step. `C-/` puts all nodes back.
- Any input stops the layout and keeps the current positions.

The steps run in the module (`src/layout.rs`): the far nodes push as
groups, from the cells of a quadtree (Barnes-Hut), so a step costs
about n log n, not n squared. A step takes 0.1 ms for 150 nodes,
0.5 ms for 500, 3.9 ms for 2000 and 13.6 ms for 5000 on the test
machine. At 1915 x 988 pixels, 500 nodes animate at the clock rate
(median frame gap 16.8 ms) and 2000 nodes at about 35 frames per
second: the draw of the frame is then the limit, not the layout. The
math is the math of the Elisp steps (integers of 1/256 world unit),
and the mean distances of the result are within 1 % of the exact push
of all pairs. A step makes almost no garbage: the module gives the
positions as integers and keeps the exact ones for the draw. The last
pass, which removes the overlaps, is in the module too. With an older
module without the layout functions, the same steps run in Emacs Lisp
(good to about 150 nodes).

## ELK layouts

`rary-elk.el` lays out the selected nodes with an algorithm of the
[Eclipse Layout Kernel](https://eclipse.dev/elk/) (ELK). It runs in
the module, by [elk-layout](https://github.com/openedges/elk-rs), the
Rust port of ELK. No Node.js and no other process.

- `O` (`M-x rary-elk-remove-overlaps`) pushes overlapping cards
  apart, and keeps their arrangement (ELK SPOrE overlap removal).
  SPOrE may now and then leave two cards overlapping.
- `H` (`M-x rary-elk-layered`) places the cards in layers from left to
  right along their edges (ELK Layered).
- `P` (`M-x rary-elk-pack`) packs the cards into rows (ELK Rectangle
  Packing).
- `A` (`M-x rary-elk-layout`) asks for any algorithm of the module. From
  Lisp, `(rary-elk-layout ALGORITHM &optional NODE-IDS OPTIONS)` takes
  the ELK options as an alist, such as
  `'(("elk.direction" . "DOWN"))`.

With two or more selected nodes, only the selected nodes take part.
Else all nodes do. The other nodes do not move, and the layout does
not see them. A group moves as one block, as in `rary-layout`. The
selection keeps its center. The cards glide to their places, and the
layout is one undo step.

The context menu has the submenu Layout with these commands and
`rary-layout`: on the background, in the place of Lay out, and on a
node of a selection of two or more nodes. `rary-mode` loads
`rary-elk.el`.

The call waits for the layout. SPOrE takes about 0.3 s for 200
heavily overlapping cards on the test machine, Layered about 10 ms for
200 cards with 250 edges. A few cards take a few milliseconds. The
module of its own, `rary-elk-core.so`, gets the graph as the ELK JSON
of elkjs (`rary-elk-core-layout`, see
[docs/module-api.md](docs/module-api.md), "ELK layouts"). The first
layout loads that module; without it, a layout signals an error that
names `M-x rary-build-module`.

## Showcase

`M-x rary-showcase` (or `make showcase`) plays a film of about 50
seconds. You only look:

1. A title card fades in on an empty board.
2. rary reads its own source files with `read` (it never evaluates
   them). The graph grows from the center: one node for each
   function, colored by file, with the first line of its docstring,
   and one edge for each call. The cards pop in, and the layout runs
   while the graph grows.
3. The camera shows the whole graph and the minimap turns on.
4. The camera walks along a call chain: each edge of the chain becomes
   a flow edge, and the camera glides to the next function at a zoom
   where you can read the cards. Each card of the walk lifts as under
   the pointer, and its connections come into focus.
5. A link drag joins two cards with a free way between them: the step
   edge in creation snaps to its target, which shows a ring.
6. The board follows a dark theme (`modus-vivendi`) and comes back to
   the themes of the session.
7. The camera shows the whole graph again and a card with hints fades
   in. It also names `make live-demo`, `make org-demo` and
   `M-x rary-org-graph`. Then the board is a normal board.

Any key or mouse press stops the film at once and leaves a normal
board. The film is a list of timed steps: Emacs stays free during the
film. `make showcase` byte-compiles `rary.el` and `rary-showcase.el`
on each run, starts Emacs with the theme `modus-operandi`, and deletes
the `.elc` files when Emacs exits.

## Build your own tool

rary is a framework: the demos and the Org boards use only the API
below. A client package makes a board, fills it with nodes and edges,
and reacts to the user through hooks. It needs no Rust: the module
draws whatever the model holds.

### Walkthrough

1. Make a board with `(rary-board-create NAME)`. It returns a buffer
   in `rary-mode`. All other functions work on the board of the
   current buffer.
2. Add nodes with `(rary-add-node :title ... :text ... :x ... :y ...)`
   and edges with `(rary-add-edge FROM TO :kind 'flow)`. Keep your
   own data in the `:data` plist of a node or an edge: a board file
   saves it.
3. React to the user: `rary-node-activate-functions` (double click or
   `RET` on a node), `rary-change-functions` (each model change),
   `rary-drop-functions` (the end of a drag),
   `rary-context-menu-functions` (your menu items). Make the hooks
   buffer-local with `add-hook ... nil t` or `setq-local`.
4. Place and show: `rary-layout` (force layout), or your own
   positions with `rary-move-node`, then `rary-fit-view`.
5. Animate: a `flow` edge moves by itself, `rary-animate-view` moves
   the camera, `rary-fade-node` fades a node, and
   `rary-run-animation` runs your own animation on the clock of the
   board.

This small client makes a board with two nodes and an edge, reacts to
the changes and to the activation of a node, and registers a custom
format:

```elisp
;;; my-board.el --- A small rary client  -*- lexical-binding: t; -*-
(require 'rary)

(defun my-board-bold (node)
  "Return the text of NODE in bold, as Pango markup."
  (concat "<b>" (rary-format-plain node) "</b>"))

(add-to-list 'rary-format-functions '(bold . my-board-bold))

(defun my-board ()
  "Show a board with two nodes and one edge, and return its buffer."
  (interactive)
  (let ((buf (rary-board-create "*my board*")))
    (with-current-buffer buf
      (let ((a (rary-add-node :x 40 :y 40 :title "Plain" :text "A <plain> body."))
            (b (rary-add-node :x 360 :y 100 :title "Bold" :text "A bold body."
                              :format 'bold :color #xfef3c7)))
        (rary-add-edge a b :label "next"))
      (add-hook 'rary-change-functions
                (lambda (op type id) (message "%s %s %s" op type id))
                nil t)
      (add-hook 'rary-node-activate-functions
                (lambda (id) (message "Open %s" (rary-node-title (rary-node id))))
                nil t))
    (pop-to-buffer-same-window buf)
    buf))
```

### Three examples

The files in [examples/](examples/) are 95 to 150 lines each,
with comments. Run one with `make example-NAME`, or:

```sh
emacs -Q -L . -l examples/rary-flow.el -f rary-flow
```

- [examples/rary-mindmap.el](examples/rary-mindmap.el): the outline of
  the current Org buffer as a mind map. One card for each heading, a
  line to its parent, one color for each top-level branch, one column
  for each depth. `RET` or a double click visits the heading. From a
  buffer that is not in Org mode, it shows
  [examples/mindmap-sample.org](examples/mindmap-sample.org). See the
  image above.
- [examples/rary-deps.el](examples/rary-deps.el): the `require` graph
  of the Emacs Lisp files of a directory (default: the rary directory,
  `C-u` asks). The files are read with `read`, never loaded. Blue
  cards are the files of the directory with the summary line of
  their header, gray cards are other libraries. A solid arrow is a
  `require` at load time, a dashed arrow an optional or late
  `require`.

  ![The require graph of the rary files](docs/deps.png)

- [examples/rary-flow.el](examples/rary-flow.el): a small flow editor.
  Input nodes hold a Lisp value, Transform nodes an Emacs Lisp
  expression of `x`, Output nodes show their input. Connect nodes
  with the port of a selected node, edit a text with `RET`, add nodes
  from the context menu of the background. `C-c C-c` runs the flow
  from the inputs to the outputs: each node shows its result in its
  title, and the edges that carry a result become `flow` edges for a
  moment. A run evaluates the Transform expressions, so the command
  first shows them and asks. Nothing else evaluates them: a board
  file that you open runs nothing.

  ![A flow: two inputs, a sum, a square and an output, during a run](docs/flow.png)

`test/rary-examples-test.el` builds the graph of each example in batch.

### API

The functions work on the board in the current buffer. A node is a
`rary-node` struct with the slots `id x y w h title text format kind
color image tint flip data frames fps phase style footer title-prefix`, an edge is a `rary-edge` struct with the
slots `id from to label kind data color`. The node kinds are `card`, `text`,
`frame`, `image` and `caption`. A node of kind `image` draws the SVG or
PNG file of its `image` slot (an absolute file name), filled with the
color `tint` when it is not nil, mirrored when `flip` is non-nil, with
its title below. With a list of two or more files in `frames`, the
node is animated: it shows the frames in turn, `fps` images per second
(more than 0, at most 30, default 8), with the clock offset `phase` in
seconds (default 0), so that two fountains do not move together. The
module picks the frame from the board clock: Lisp does not change the
image at each frame. Without `image`, the first frame is the still
image; `tint` and `flip` apply to the frames. Board files save the
three keys. `rary-set-image-label-style` shows this title as a pill
(default) or as plain semibold text with a color, an outline and a size;
with `:screen t` the label keeps the same size on the screen at all
zooms. A node of kind `caption` shows only its text, centered in its box,
in its `color`: the pointer, the selection, the keyboard navigation,
the layout and the minimap skip it. `(rary-set-caption-style :screen t)`
keeps the text of the captions at the same size on the screen at all
zooms. Each text starts on a whole pixel, so it does not shimmer when
the view moves. The edge kinds are `arrow`, `line`,
`dashed`, `flow` and `step`. The edge data key `:from-side` sets the
side where the edge leaves its source (see [Linking](#linking)).
The `data` slot is a free plist for your application.

`rary-set-backdrop` draws world rectangles with vertical gradients
below the scene, `rary-set-decor` draws shapes (rectangles, ellipses,
polygons, lines) with plain, linear or radial fills below the nodes or
above them, with a parallax, and `rary-set-hud` draws texts at fixed
places on the canvas, with the outline of `rary-set-hud-style`. A HUD
item `(TEXT FX PY ALIGN SIZE COLOR :image FILE :size PX)` is an image
in its own colors (an absolute SVG, PNG, JPEG or GIF file name) in a
square of PX logical pixels (default 20), at the place of a text: for
example a weather icon under a date,
`(rary-set-hud '(("Wednesday 2" 0.5 12 center 14 nil) (nil 0.5 40 center nil nil :image "/path/to/sun.svg" :size 22)))`.
TEXT, SIZE and COLOR of an image item are not used and can be nil. The
image is sharp at all scales and has no outline. A file that cannot be
read shows nothing.
`rary-clear` keeps them. `rary-set-text-min-px` sets the screen size
under which text shows as bars (7 logical pixels by default).
`rary-refresh-theme` sends the theme of `rary-theme-function` again,
for example after a mode sets a buffer-local theme function. The
option `rary-text-face` (default `default`) is the face whose family
and height the cards use for their title and text. Most themes give a
monospace `default` face: `(setq-local rary-text-face 'variable-pitch)`
in a board buffer gives proportional text, and the board draws again at
once with the new font. The body of a node with a title is at 90 % of
that size, the size of the title after a title prefix, and its headings
are bold at the size of the text, so no content is larger than the
title. Code (inline code, code blocks and tables) and live nodes stay
monospace, so tables stay aligned. The options `rary-text-code-face`
(code blocks and tables) and `rary-text-inline-code-face` (inline code
and verbatim, nil for the first) give the family of the code, nil for
Pango's monospace; a relative height of the face, such as 0.9, scales
the code against the text around it. Setting one, also to the same
face after a change of its attributes, draws the boards again. The node
heights do not change: `rary-node-fit-height` gives the new height. The node key
`:footer` (a string or nil) shows one dim line at the bottom of a
`card` or a `text` node, under the text and a thin separator line, at
85 % of the text size, with an ellipsis when it is too long, for
example `(rary-update-node "n1" :footer "opus · 38 s · $0.04")`. The
node editor does not show it, `rary-node-fit-height` counts it, and
the board file saves it. The node key `:title-prefix` (a string or
nil, accessor `rary-node-title-prefix`) shows a short text before the
title of a `card`, a `text` node or a `frame`, for example the name
under which the node is known elsewhere:
`(rary-add-node :title "Disposal saves" :title-prefix "silver-crow")`.
The prefix takes the bold look of a title; the title after it, behind a
space, is in the regular weight, a smaller size and a color dimmer than
the body text (mixed from the text color and the fill). Prefix and
title wrap to a second line, which ends with an ellipsis when it is
too long. Image and caption nodes do not show it. `rary-search` finds
a node by its prefix, undo restores it, the board file saves it, and
the PNG and SVG exports and the frame list of the HTML viewer show it
dimmed. `rary-show-popover`
shows a card with a title, a subtitle and icon buttons above a node;
a button with a tip shows it under the pointer, and a click on a button
runs `rary-popover-functions`. `rary-set-toolbar`
shows a bar of icon buttons at a fixed place on the canvas, with tips,
badges and progress rings; `:color "#RRGGBB"` sets the color of the
ring and the badge, and `:spin t` turns a quarter ring around the icon
(once per second, on the animation clock, as a flow edge, so it stays
still without the focus); a click on a button runs
`rary-toolbar-functions`, and `rary-update-toolbar-button` changes one
button. `rary-add-nodes` and `rary-delete-nodes` add and delete many
nodes in one step, and `rary-inhibit-change-hooks` keeps the changes
out of `rary-change-functions`. A selected node of
kind `image` has a halo on the ground in place of the border and the
handles. `rary-hover-functions` gets the
element under the pointer each time it changes, and
`rary-drop-functions` gets the moved node IDs at the end of a drag.

`(rary-set-appearance APPEARANCE)` sets `auto`, `light` or `dark`, and
`(rary-appearance)` returns it. `(rary-set-background &key color
pattern)` sets the background color (nil for the theme color) and the
pattern (`dots`, `grid`, `cross`, `lines` or `none`); a key that is not
given does not change, and `(rary-background)` returns the plist
`(:color COLOR :pattern PATTERN)`. `(rary-set-edge-color COLOR)` sets
the color of the selected edges, and `rary-add-edge` and
`rary-update-edge` take the key `:color`. `rary-update-edge` also
takes `:from` and `:to`, a node ID: the edge moves its end to that
node. `rary-board-changed-hook`
runs after a change of the appearance or the background. The module
functions are `rary-core-set-pattern` and `rary-core-set-edge-color`.

`rary-members-functions` gets node IDs and returns the nodes that go
with them: a drag, a nudge and a copy take these nodes too, and the
layout does not move the nodes that go with a frame. `rary-drag-functions`
gets the moved node IDs at each move of a drag. `rary-paste-functions`
gets the alist (OLD-ID . NEW-ID) of a paste. `rary-delete-selection-functions`
runs in `rary-delete-selection` after its confirmation and can change
the selection. `rary-file-before-write-functions` gets the file name
before `rary-file-write`. `rary-hit` gives `(actions ID KEY)` on the
action bar. The node effect `drop` of `rary-fx-tween` shows a drop
target. The module functions are `rary-core-set-action-bar`,
`rary-core-set-action-bar-state` and `rary-core-image-size`
([docs/module-api.md](docs/module-api.md), "Action bar").

The body markup of a node can have `<img src="FILE" width="W"
alt="TEXT"/>` elements, the images in the text flow of
[Images in cards](#images-in-cards) ([docs/module-api.md](docs/module-api.md),
"Images in the body").

Emacs gives no key release to Lisp. For a game, `rary-key-tracking-start`
follows the keys held down, and `(rary-keys-down)` gives their GDK names,
for example `("Right" "space")`. `(rary-key-down-p "Left")` tests one key.
Each start adds a client, and the last `rary-key-tracking-stop` stops the
tracking. The keys still go to Emacs as before. A focus loss empties the
set. Only a pgtk frame can follow the keys: elsewhere the start returns nil.


| Group | Functions and variables |
|---|---|
| Board | `(rary-board-create &optional NAME)`, `(rary-clear)`, `(rary-redraw)`, `rary-mode` |
| Nodes | `(rary-add-node &rest PLIST)`, `(rary-update-node ID &rest PLIST)`, `(rary-move-node ID X Y)`, `(rary-raise-node ID)`, `(rary-delete-node ID)`, `(rary-node ID)`, `(rary-nodes)`, `(rary-node-edges NODE-ID)`, `(rary-node-fit-height ID)`, `(rary-new-node &optional X Y)`, `(rary-add-nodes PLISTS)`, `(rary-delete-nodes IDS)`, `(rary-reserve-ids N)` |
| Edges | `(rary-add-edge FROM TO &rest PLIST)`, `(rary-update-edge ID &rest PLIST)`, `(rary-delete-edge ID)`, `(rary-edge ID)`, `(rary-edges)` |
| Selection | `(rary-select NODE-IDS &optional EDGE-IDS)`, `(rary-selected-nodes)`, `(rary-selected-edges)` |
| Clipboard and menu | `(rary-copy)`, `(rary-cut)`, `(rary-paste &optional X Y)`, `(rary-duplicate)`, `(rary-paste-text &optional X Y)`, `(rary-set-color COLOR)`, `(rary-rename ID TITLE)`, `(rary-context-menu HIT X Y)`, `rary-context-menu-functions`, `rary-rename-functions`, `rary-colors` |
| View | `(rary-view)`, `(rary-set-view X Y ZOOM)`, `(rary-animate-view X Y ZOOM &optional SECONDS EASE)`, `(rary-fit-view &optional MAX-ZOOM)`, `(rary-fit-target &optional MARGIN MAX-ZOOM BOUNDS)`, `(rary-zoom-to-selection)`, `(rary-zoom-reset)`, `(rary-reveal-node ID)`, `(rary-toggle-minimap)`, `(rary-pixel-to-world PX PY)`, `(rary-hit PX PY)`, `rary-minimap`, `rary-snap`, `rary-snap-grid` |
| Edges and linking | `(rary-link)`, `(rary-link-new-node)`, `rary-default-edge-kind`, `rary-flow-style` |
| Backdrop, decor and HUD | `(rary-set-backdrop RECTS)`, `(rary-set-decor ITEMS)`, `(rary-set-hud ITEMS)`, `(rary-set-hud-style OUTLINE WIDTH)` |
| Text look | `(rary-set-image-label-style &rest PLIST)`, `(rary-set-caption-style &rest PLIST)`, `(rary-set-text-min-px PX)`, `(rary-refresh-theme)` |
| Appearance and background | `(rary-set-appearance APPEARANCE)`, `(rary-appearance)`, `(rary-dark-p &optional PALETTE)`, `(rary-toggle-appearance)`, `(rary-set-background &key COLOR PATTERN)`, `(rary-background)`, `(rary-set-edge-color COLOR)`, `rary-board-changed-hook`, `rary-appearance-changed-hook`, `rary-appearance-button`, `rary-background-colors` |
| Action bar | `(rary-actions-show ID)`, `(rary-actions-hide &optional NOW)`, `(rary-actions-edit ID)`, `rary-action-bar`, `rary-node-actions-functions`, `rary-node-actions-filter-functions`, `rary-action-bar-functions` |
| Images | `(rary-insert-image FILE &optional X Y)`, `(rary-image-add FILES &optional X Y)`, `(rary-image-paste &optional X Y)`, `(rary-image-yank &optional X Y)`, `(rary-image-replace ID FILE)`, `(rary-image-view ID)`, `(rary-image-import FILE)`, `(rary-image-directory &optional MAKE)`, `(rary-image-p FILE)`, `(rary-image-insert-into-card ID FILE)`, `(rary-image-edit-insert FILE)`, `(rary-image-edit-yank)`, `(rary-clean-assets &optional CONFIRM)`, `(rary-image-unused-assets)`, `(rary-image-files NODE)`, `rary-image-assets-directory` |
| Groups | `(rary-group &optional IDS TITLE)`, `(rary-new-group &optional X Y TITLE)`, `(rary-ungroup &optional IDS)`, `(rary-group-select-members &optional ID)`, `(rary-group-p NODE)`, `(rary-group-parent NODE)`, `(rary-group-members ID &optional DEEP)` |
| Hooks of the board | `rary-members-functions`, `rary-drag-functions`, `rary-paste-functions`, `rary-delete-selection-functions`, `rary-file-before-write-functions` |
| Popover | `(rary-show-popover ID TITLE SUBTITLE ACCENT BUTTONS)`, `(rary-hide-popover)`, `(rary-popover)`, `rary-popover-functions` |
| Panels | `(rary-show-panel SPEC CALLBACK)`, `(rary-panel-update SPEC)`, `(rary-hide-panel)`, `(rary-panel)`, `(rary-panel-values)`, `(rary-panel-edit KEY)`, `rary-panel-map` |
| Board title and empty hint | `(rary-set-board-title TITLE &optional SUBTITLE ICON)`, `rary-board-title-functions`, `(rary-set-empty-hint TITLE TEXT KEYS)` |
| Toolbar | `(rary-set-toolbar PLACE BUTTONS)`, `(rary-update-toolbar-button KEY &rest PLIST)`, `(rary-toolbar)`, `rary-toolbar-functions` |
| Pointer | `rary-hover-functions`, `(rary-hovered)`, `rary-drop-functions`, `rary-pointer-move-functions` |
| Visual feedback | `(rary-fx-tween KEY TO SECONDS &optional EASE FROM DELAY DONE)`, `(rary-fx-value KEY)`, `rary-node-enter-functions`, `rary-delete-functions`, `rary-fx`, `rary-hover-focus`, `rary-fx-focus-delay`, `rary-fx-durations` |
| Animation and layout | `(rary-fade-node ID FROM TO &optional SECONDS)`, `(rary-run-animation KEY FN)`, `(rary-stop-animation KEY &optional FINISH)`, `(rary-run-transition KIND &rest PROPS)`, `(rary-transition-active-p)`, `(rary-stop-transition)`, `(rary-layout &optional NODE-IDS)`, `(rary-elk-layout ALGORITHM &optional NODE-IDS OPTIONS)`, `(rary-elk-remove-overlaps &optional NODE-IDS)`, `(rary-elk-layered &optional NODE-IDS)`, `(rary-elk-pack &optional NODE-IDS)`, `rary-animate`, `rary-ambient-fps` |
| Film guide (`rary-guide`) | `(rary-guide-move TARGET &optional SECONDS THEN)`, `(rary-guide-click TARGET &optional THEN)`, `(rary-guide-drag FROM TO SECONDS &optional STEP-FN THEN)`, `(rary-guide-keys KEYS &optional THEN)`, `(rary-guide-say TEXT)`, `(rary-guide-progress STEP COUNT &optional PAUSED HINT)`, `(rary-guide-unframe)`, `(rary-guide-hide)`, `(rary-guide-busy-p)`, `rary-guide-bottom-margin`, `rary-guide-move-time` |
| Undo | `(rary-undo)`, `(rary-redo)`, `(rary-undo-group &rest BODY)`, `(rary-record-undo ENTRY)`, `(rary-last-undo-step)`, `rary-inhibit-undo`, `rary-undo-limit` |
| Hooks and options | `rary-change-functions`, `rary-inhibit-change-hooks`, `rary-selection-changed-hook`, `rary-node-activate-functions`, `rary-node-click-functions`, `rary-format-functions`, `(rary-format-plain NODE)`, `rary-new-node-function`, `rary-theme-function`, `(rary-theme)`, `(rary-theme-from-colors BG FG SHADOW SELECTION &optional FONT)`, `rary-text-face`, `rary-text-code-face`, `rary-text-inline-code-face`, `rary-exact-colors`, `rary-full-redraw`, `rary-show-dirty` |
| Keys held down | `(rary-key-tracking-start)`, `(rary-key-tracking-stop)`, `(rary-keys-down)`, `(rary-key-down-p NAME)`, `rary-key-tracking-p` |
| Files | `(rary-file-write FILE)`, `(rary-file-read FILE)`, `rary-file-after-load-hook`, `rary-file-mode` |
| Org and Markdown | `(rary-text-add-ref-node TYPE REF &rest PLIST)`, `(rary-text-org-to-markup STRING)`, `(rary-text-markdown-to-markup STRING)`, `(rary-text-links STRING FORMAT)`, `(rary-text-follow TARGET &optional NODE)`, `(rary-text-edit ID &optional DISPLAY)`, `(rary-text-edit-entry MARKER &optional DISPLAY TITLE NODE-ID)`, `rary-text-edit-functions`, `rary-text-edit-width`, `rary-text-button`, `rary-text-edit-closed-functions`, `rary-text-edit-place-functions`, `(rary-text-refresh)`, `rary-text-view-functions` |
| Live nodes | `(rary-live-add-buffer BUFFER &optional X Y)`, `(rary-live-add-shell DIR &optional X Y)`, `(rary-live-add-command COMMAND DIR &optional X Y)`, `(rary-live-add-file FILE &optional X Y)`, `(rary-live-add-babel)`, `(rary-live-set-status ID STATUS)`, `(rary-live-focus ID)`, `(rary-live-restart IDS &optional CONFIRM)`, `(rary-live-restart-all &optional CONFIRM)`, `(rary-live-run-again ID)`, `(rary-live-detach ID)`, `(rary-live-toggle-tail ID)`, `(rary-live-format NODE)`, `(rary-live-rows-markup ROWS)`, `rary-live-terminal`, `rary-live-demo` |
| Org boards | `(rary-org-graph DIR)`, `(rary-org-graph-refresh)`, `(rary-org-scan DIR)`, `(rary-org-scan-file FILE)`, `(rary-org-graph-model NOTES DIR)`, `(rary-org-find)`, `(rary-org-neighbors &optional ID)`, `(rary-org-new-linked-note TITLE &optional CONFIRM)`, `(rary-org-agenda &optional FILES MODE)`, `(rary-org-agenda-refresh)`, `(rary-org-agenda-set-state ID KEYWORD)`, `(rary-org-agenda-tidy &optional NOW)`, `(rary-org-demo)`, `rary-org-graph-mode`, `rary-org-agenda-mode` |

`rary-fit-target` returns the view `(X Y ZOOM)` that shows all nodes,
or the world box BOUNDS, with MARGIN canvas pixels (default 40) and a
zoom of MAX-ZOOM at most. It does not move the view:
`(apply #'rary-set-view (rary-fit-target nil 1.25))` shows all nodes at
once, at zoom 1.25 at most.

`rary-animate-view` takes an EASE function from 0..1 to 0..1; the
default is the ease-in-out cubic. `rary-fx-tween` changes a module
effect on the board clock. KEY is `(node ID . PROP)`,
`(edge ID . PROP)` or `(board . dim)`; the props are those of
`rary-core-set-node-fx` and `rary-core-set-edge-fx`
([docs/module-api.md](docs/module-api.md), "Effects"). A new target
reverses a running tween from its current value. EASE is `out`
(default), `in`, `in-out`, `spring` or `linear`. `rary-node-enter-functions`
gets the node IDs that a user action added: the first function that
returns non-nil shows them, else they pop in.
`rary-delete-functions` gets TYPE and ID before a node or an edge
leaves the board. `rary-pointer-move-functions` gets the canvas pixel
at each pointer move, while `rary-hover-functions` is not empty.

The module functions of the effects are `rary-core-set-node-fx`,
`rary-core-set-edge-fx`, `rary-core-set-focus`,
`rary-core-set-node-highlight`, `rary-core-crossfade-start` and
`rary-core-set-crossfade`. The functions of linking are
`rary-core-set-edge-side` (the source side of an edge),
`rary-core-edge-ends` (the anchors and sides of an edge between two
nodes), `rary-core-set-link` (the edge in creation, its target, the
ring, the dot and the dim) and `rary-core-set-flow-style`. The layout
steps are `rary-core-layout-start`, `rary-core-layout-step` and
`rary-core-layout-stop`.

The node format is `live`. The node data has `:live-buffer` (the
buffer name) and, when rary can make the buffer again, `:live-kind`
(`"file"`, `"shell"`, `"command"` or `"babel"`) with `:live-file`,
`:live-dir`, `:live-command`, or `:live-babel-node` and
`:live-babel-index`, or `:live-babel-file` and `:live-babel-pos`.

`rary-text-view-functions` is an alist (VIEW . FUNCTION). A
referenced node with the string VIEW as `:view` in its data shows its
source through FUNCTION: FUNCTION gets the read result (TITLE TEXT
FORMAT DATA) and returns a new one. rary-org uses the views `"note"`
and `"task"`. A view name in a board file only selects a registered
function: a board file cannot name a function to call.

## Development

- `make build`: build both modules and copy them to `rary-core.so` and
  `rary-elk-core.so`. The cargo workspace has `rary-core` at the root
  and the ELK module in `elk/`; the release profile strips the
  symbols.
- `make test`: build, then run the Rust tests of both crates and the
  ERT tests.
- `make demo`: build, then start Emacs with `rary-demo`.
- `make showcase`: build, then play the film of `rary-showcase`.
- `make bench`: build, then measure pan, zoom and drag in Emacs.
- `make bench-render`: measure the drawing without Emacs. It also
  prints the module time of partial frames against full frames on the
  500-card demo (`cargo run --release --example bench -- partial`).
- `make bench-film`: build, then measure the three film cases in
  Emacs (camera zoom over the film graph, the same in a dark theme,
  `rary-layout` on 150 nodes and 259 edges) and write
  `bench-film.txt`. `make bench-render` also prints the module time of
  these cases by part of the scene (`cargo run --release --example
  bench -- film`).
- `make live-demo`: build, then start Emacs with `rary-live-demo`.
- `make org-demo`: build, then start Emacs with `rary-org-demo`.
- `make example-mindmap`, `make example-deps`, `make example-flow`:
  build, then start Emacs with one example.
- `make install`: run `scripts/install.sh`.
- `make check`: the tests, a byte-compilation with warnings as errors
  (without the module, as after a package install) and a search for
  the em dash character. The CI runs it on each push.

### Reload the module

`M-x rary-reload-module` loads a rebuilt module into the running
Emacs, so a change of the Rust code needs no restart. It takes the
library that cargo built (`target/release/library_core.so`, or under
`CARGO_TARGET_DIR`), else `rary-core.so` in the package directory;
with `C-u` it asks for the file. When the file has the content of the
module that is loaded now (the same SHA-256 checksum), it does
nothing. `rary-build-module` and `rary-install-module` call it when a
module is loaded already.

Without `C-u`, it also reloads the ELK module `rary-elk-core` when
it is loaded and its library changed (`target/release/library_elk_core.so`,
else `rary-elk-core.so`). That module keeps no state: the loaded copy
rebinds the `rary-elk-core-*` functions and the next layout runs the
new code. `rary-build-module` and `rary-install-module` reload it from
the file they installed.

Emacs cannot unload a module, and it does not load the same file
twice (glibc gives back the loaded library for the same path or
inode). So rary loads a copy at a new file name, which binds each
`rary-core-*` function to the new code, and deletes the copy. Each
reload keeps the old library in memory, a few MB: reload as you work,
restart now and then.

The module numbers its boards from 1 again, so rary moves each open
board to a new module board:

1. In each board, it puts the running animations at their end state
   (a running `rary-layout` ends and moves the nodes) and stops the
   timers, and it stops the key tracking, all in the old module.
2. It loads the copy. When the load fails, the old module and the
   boards stay as they were, and the command signals the error.
3. In each board, it frees the old board, makes a new one and sends
   the board state again: the nodes, the edges, the selection, the
   view, the theme, the toolbar, the minimap, the settings of
   `rary-set-backdrop`, `rary-set-hud`, `rary-set-hud-style`,
   `rary-set-decor`, `rary-set-caption-style`,
   `rary-set-image-label-style` and `rary-set-text-min-px`, the
   opacity of faded nodes, the popover, and from the files of rary the
   panel, the toast, the board title, the empty hint, the guide and
   the hover effects. Then it runs `rary-module-reloaded-hook` in the
   board buffer.
4. It starts the key tracking again.

The action bar and the hover look of the buttons come back at the
next pointer motion. A mode or a client that sends state to the
module itself, outside the public functions of rary, sends it again
from `rary-module-reloaded-hook`, where `rary--board` is the new
board.

When the module API changed (the node vector, new or changed
`rary-core-*` functions), load the Elisp files of the same commit too,
else the old Elisp calls the new module in a way it does not know.
After such a change, a restart is the safe way.

The Makefile finds the Emacs with canvas: the author's build, then
`~/.local/opt/emacs-canvas`, then `emacs` in the path. Set `EMACS` to
use another binary. The
contract between Emacs Lisp and the module is in
[docs/module-api.md](docs/module-api.md).

## Known limits

### Boards

- A calendar always shows 6 weeks, and its buttons move one month: no
  year picker, no range of days that the user cannot pick. The dates are
  the dates of `encode-time` (the Gregorian calendar).
- During a transition, the mouse buttons 1 to 3 do nothing on the board,
  alone or with one modifier (Shift, Control, Meta, Alt). A press with
  two modifiers still goes to the board. Each frame of a transition
  draws the whole board (no partial redraw), and a slow `:midpoint`
  delays the frame that runs it.
- A choice list shows 12 rows, then it scrolls in place. A panel
  taller than the canvas keeps its header and its buttons, and its
  sections scroll.
- An image tile and a row thumbnail have a fixed size: the drawing
  zone of a tile is 36 logical pixels high (as wide as the tile less
  12), a thumbnail is 24 x 24. A GIF shows its first frame.
- The zoom range is 0.1 to 4.0 for all boards.
- A copied node keeps its source file name as it is. A relative name
  is relative to the board directory: a paste into a board in another
  directory shows "Source missing".
- No scroll in a node: the text that does not fit is cut. `C-c C-f`
  fits the height of a node to its text.
- An image in the text of a card has a line of its own: no image in
  the middle of a line of text, no text beside an image. A linked file
  in a format other than PNG and SVG draws only when a gdk-pixbuf
  loader reads it (JPEG and GIF usually; WebP only with its loader),
  else it shows "Cannot read the image". rary does not convert a linked
  file when it opens a board: that would run an external program on a
  file that the board names. Insert image converts it to PNG.
- A node style has one color for all its parts: a client that gives
  each part its own color (as Toko does for each tag) cannot show it.
  The halo is static, and its glow has a size in screen pixels. The
  silhouette does not move the text: the letter flap is only 8 high
  above the title, and a tab, a tail or a sticker can cover a node that
  is close. The hit test does not see these parts.
- `rary-clean-assets` counts only the boards that are open: a board
  file that is not open and names files of the same assets directory
  does not keep them.
- A file that appears after its card was drawn shows when the card
  text, its size or the theme changes.
- The selection is not saved in the board file. A relative source
  file name stays relative to the board directory: `C-x C-w` to another
  directory does not change it.
- The Org and Markdown conversion cache drops all its entries at 2000.
- The module finds an edge by a linear search when it adds or removes
  one. Boards with very many edges get slower edits.
- The keys held down (`rary-keys-down`) work only on a pgtk frame. The
  test used GTK on X (Xvfb). Under native Wayland, the tracking starts,
  but no test sent keys.
- Only GNU/Linux was tested. A prebuilt module exists only for
  GNU/Linux on x86_64.
- At 1915 x 988 pixels, a frame of the film graph (118 cards, 154
  edges) takes 3.5 to 5.5 ms to draw in the module, and Emacs takes
  3.5 to 5 ms more to show the canvas (`canvas-refresh`). The camera
  moves and the dark theme run at 60 frames per second on the test
  machine. A `rary-layout` of 150 or 500 nodes runs at the clock rate
  (median frame gap 16.8 ms); some of the first frames, with many long
  crossing edges, still come late on a loaded machine. 2000 nodes run
  at about 36 frames per second and 5000 nodes at about 21: the draw
  of all nodes and edges is the limit.
- The edge mask uses up to 4 threads for a frame with long edges.
- A frame draws only the parts of the board that changed (see
  [Partial redraw](#partial-redraw)), but `canvas-refresh` still copies
  and shows the whole canvas, about 3 to 4 ms for each frame at
  1913 x 988 pixels. On the 500-card demo (machine load about 1), the
  hover lift runs at 57 to 58 frames per second (median frame gap 17.0
  ms) and the drag of one card at 58 (module draw 3.1 ms in place of
  5.7 to 6.9 ms). The focus of a hovered card fades all other cards:
  these frames draw the whole board, as before (5 to 8 ms).
  A partial frame needs one more pixel buffer of the canvas size (7.6 MB
  at 1913 x 988).
- Images in cards: a board of 20 cards with images (10 PNG files of
  900 x 383 pixels, 10 SVG files) at 1913 x 990 pixels pans at 93 to
  147 frames per second and zooms at 75 to 93 without a clock limit
  (machine load 1.6 to 1.8). A zoom makes a new scaled copy of each
  image at each zoom step of the text (about 5 %).
- The crossfade copy is a still picture: a pan during the 0.3 s of a
  theme or appearance change moves only the new frame.
- A node that a client faded with `rary-fade-node` (for example the
  nodes out of a note graph neighborhood) leaves at full opacity.
- Alt turns the snap off only when it is held at the press: Emacs gives
  no modifier state for mouse movements.
- The touchpad pan and pinch were tested with synthetic events only
  (Xvfb has no touchpad).
- A resize has no settle after the release: its snap converges during
  the drag.
- `rary-flow-style` is a global option: a buffer-local value works
  after `rary-refresh-theme`. The pulse segment keeps the plain edge
  width: it does not grow with the hover.
- A board with a toolbar of `rary-set-toolbar` shows the appearance
  button at the end of that toolbar: a client that does not want it
  sets `rary-appearance-button` to nil.
- Emacs keeps the width of a truncation glyph free at the right side
  of a line with no fringe. A board makes that glyph 1 pixel wide, and
  its canvas stops 2 pixels before the right side of the window: these
  pixels have the board background, so cards stop 2 pixels early there.
- A buffer shown in two windows of other sizes has one canvas: the
  last window that changed size sets it.
- Drag and drop of an image file from a file manager was not tested in
  a GUI (Xvfb has no drag source).
- A `rary-file-write` from Lisp to another file (an export) does not
  copy the assets or change the texts: only `C-x C-w` does.

### Live nodes

- The snapshot is read-only: type in the focus child frame.
- A focus child frame has the size of the node on the screen, at least
  `rary-text-edit-min-size`. It does not follow a pan or a zoom: a
  press on the board ends the focus.
- A Babel block runs in Emacs, so Emacs waits until it ends. The flow
  edge does not move during the run.
- A Babel node of an Org file finds its block again by position: an
  edit above the block in the file can move it.
- The snapshot uses the board font: a face with a larger font (an
  Org heading) shows bold, not larger. A row with a glyph of a taller
  font (an emoji, a CJK character) is taller, so the node shows fewer
  rows; the end of the snapshot is never cut.
- In top mode, the lines that start in invisible text are skipped; in
  tail mode, a line is counted before its invisible parts are removed.
- A relative file name in the node data is relative to the board
  directory, as for Org and Markdown sources.

### Org boards

- The note scan uses regexps: an `:ID:` line belongs to the heading
  above it, in a property drawer or not. A duplicate ID keeps its
  first note only.
- A note node shows the first 12 lines of the note without its
  keyword and property lines, not exactly the lines that fit.
- org-roam aliases, `cite:` and `roam:` links are not edges.
- A graph above `rary-org-animate-limit` (500) notes gets the grid
  spiral, not a force layout. The growth of the graph reads each note
  file again for its node, so a large graph makes much garbage: 1000
  notes grow at about 22 frames per second.
- The agenda board reads the agenda files with `find-file-noselect`
  (only the safe local variables of the files run), as the Org
  agenda does. The note graph never visits the files.
- Board undo (`C-/` on the board) is off on an agenda board.

## Credits

- [excali-mode](https://github.com/yibie/excali-mode) by yibie: read
  as a reference for the canvas techniques. No code is used.
- The canvas image type of Emacs: the
  [canvas patch](https://github.com/minad/emacs-canvas-patch) by
  Daniel Mendler, and the people who brought it into Emacs master.
  [Pale](https://codeberg.org/MonadicSheep/pale) and
  [emacs-reader](https://codeberg.org/MonadicSheep/emacs-reader) by
  MonadicSheep show what the canvas can do.
- Cairo, Pango, resvg and the gtk-rs crates: they draw the board and
  its images.
- [elk-layout](https://github.com/openedges/elk-rs), the Rust port of
  the Eclipse Layout Kernel: the ELK layouts of `rary-elk.el`.

## License

GPL-3.0-or-later. See [LICENSE](LICENSE).
