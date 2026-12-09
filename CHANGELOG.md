# Changelog

All notable changes to this project are in this file. The format is
based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/).

## [Unreleased]

### Added

- `rary-export.el` (prototype): `(rary-export-frames DIR &optional SCALE)` writes the board and each frame (node of kind `frame`) to a PNG and an SVG file in DIR, and the board to `board.html`, one file with the inline SVG, pan and zoom by the wheel and a drag, and a list of the frames to jump to. `(rary-export-box FILE FORMAT BOX &optional SCALE)` writes one world box. The export leaves out the UI (background pattern, selection, minimap, toolbar, panel). It works in batch Emacs. Module: `(rary-core-export BOARD PATH FORMAT X Y W H SCALE)`; cairo-rs gets the `svg` feature.

## [0.3.1] - 2026-12-09

### Fixed

- `rary-search` reads the input of the minibuffer. Before, it read the text of the board buffer, so each node with a space in its title or text matched: "quote" gave `[1/6]` on a board of 6 cards.

## [0.3.0] - 2026-12-09

### Added

- `rary-search` (`C-s`, and `isearch-forward` remapped on a board): an incremental search of the title and the text of the nodes. At each change of the input, it selects the first node in reading order that contains the string (the rows from top to bottom, each row from left to right, with 40 world units of tolerance on the top of a row) and reveals it. The end of the minibuffer shows the match count and the label of the match, for example ` [2/5] Fix the parser`, or ` [no match]`. In the minibuffer, `C-s` and `C-r` go to the next and the previous match with a wrap, and with an empty input they use the last search string (`rary-search-history`). `RET` keeps the match selected; `C-g` puts back the selection and the view. The case follows `case-fold-search` and the upper-case rule of Isearch. `rary-search-backward` (`C-r`) starts at the last match. The background context menu has the item "Search the board...".
- `rary-echo-selection` (default t): when the selection changes to one node, the echo area shows its title, or the first non-empty line of its text; for two or more nodes, "N selected". A screen reader such as Emacspeak reads it. The text does not go to the `*Messages*` buffer, and the search and the drags show no echo.

### Fixed

- A board shows no line numbers, also with `global-display-line-numbers-mode` on. Before, the line numbers took a part of the window width, and the right part of the canvas went outside the window.

## [0.2.0] - 2026-12-07

### Added

- The drag of an end of an edge: a selected edge shows a grab handle at each end, and a drag of a handle moves that end to another card or to another port of the same card. It uses the look of a link drag (the edge as the line in creation from its other end, the ring or the dim, the ports of the target, the snap to a port or to the facing side), and the edge does not draw during the drag. A release on a card that takes the end changes the `from` or `to` of the edge and its `:from-side` or `:to-side` (kept on a port when `rary-edge-ports` is non-nil, removed elsewhere) with one `rary-update-edge`: one undo step, and `rary-change-functions` runs. A loop, a second edge between the same cards in the same direction, the background and Escape leave the edge as it was. `rary-hit` gives `(edge ID from)` and `(edge ID to)` on the handles. Module: the hit parts `"from"` and `"to"` of an edge, the handles in the draw, and an optional twelfth element REVERSE of `rary-core-set-link` (the arrow head at the start).
- `rary-update-edge` takes the keys `:from` and `:to`, a node ID that exists: the edge moves that end to the node. Undo puts it back.
- Linking: a release of a link drag near a port of the target card (12 logical pixels or less) ends the new edge on that port: the end of the line snaps to it during the drag, and the edge keeps its side as `:to-side` when it is not the side that faces the source. Elsewhere on the card, the edge ends on the facing side as before. The card that takes the edge shows its four ports during the drag. A drag from a port keeps `:from-side` as before, now also with the target side in view: the source side is kept only when it is not the side that faces the target anchor. Module: an optional eleventh element PORTS of `rary-core-set-link`.
- `rary-edge-ports` (default t): nil makes the link drags keep no side, neither `:from-side` nor `:to-side`, and the new edges use the facing sides; the preview starts on the facing side of the source. The edges that have the keys keep them.
- Edges: the data key `:to-side`, the side of TO where the edge ends (`"left"`, `"right"`, `"top"` or `"bottom"`), next to `:from-side`. With `:to-side` alone, the edge leaves FROM by its side that faces the anchor on TO; with both keys, it leaves and enters these sides. `rary-add-edge`, `rary-update-edge` and the read of a board file send it to the module, and the board file saves it. Module: `rary-core-set-edge-side` and `rary-core-edge-ends` take a vector `[FROM-SIDE TO-SIDE]` in place of the source side; a side name or nil works as before.
- `rary-text-edit-labels`: a buffer-local alist (TEXT . LABEL) for the header line of an editor. TEXT is an English text of the header (a button such as "Save", "Cancel", " Wrap", the prefix "Edit: ", or a tooltip), and LABEL replaces it. A client sets it in its editors, for example from `rary-text-edit-functions`, to show its own language. It stays after a change of the major mode.
- Panels: the button key `:stay`. A button of `:buttons` with `:stay t` keeps the panel open: its press (a click, its keys, `RET`, or `RET` in a field with `:submit` when it is the primary button) calls the callback with the panel still there, with no fade. The callback can change the panel with `rary-panel-update`, for example to empty a field for the next input, or close it with `rary-hide-panel`. A value other than t or nil is an error.
- Panels: the spec key `:banner`, nil or `(:svg TEXT :height H)`. The panel shows the SVG document TEXT (a string) in its own colors at its top, centered, H logical pixels high (16 to 400) and as wide as its proportions give (it gets smaller to fit the panel content). The title and the subtitle are centered below it, and `:icon` and `:image` do not show. `(rary-panel-set-banner SVG)` changes the SVG of the banner and keeps the rest of the panel (focus, scroll, a field in edit): it is fast enough for an animation of 30 images per second. `rary-hit` gives `(panel banner)` on the banner, and `rary-hover-functions` gets it when the pointer enters. An SVG that cannot be read does not draw, and the function returns nil. Module: an optional twelfth element BANNER `[SVG HEIGHT]` of the panel, `(rary-core-set-panel-banner BOARD SVG)` and the hit part `"banner"`. The rasters of a banner image that goes leave the image cache.
- `rary-text-edit-width`: a function of `rary-text-edit-functions` can set this buffer-local variable to the width in pixels that the text of the editor needs, for example for a wide table. The child frame and the side window at the right get at least that width when the frame has room for it; the side window takes at most three quarters of the frame. Nil (the default) keeps the sizes of before.
- `rary-guide.el`: a guide for demo films. A film calls its commands directly; the guide shows the gestures on the canvas. `(rary-guide-move TARGET &optional SECONDS THEN)` glides a mouse pointer to TARGET with an ease-in-out and fades in a frame on it; `(rary-guide-click TARGET &optional THEN)` also presses the pointer, starts a ripple from its tip and calls THEN (the real action); `(rary-guide-drag FROM TO SECONDS &optional STEP-FN THEN)` drags with the button down and gives STEP-FN the part done; `(rary-guide-keys KEYS &optional THEN)` shows and presses key caps; `(rary-guide-say TEXT)` shows a subtitle pill at the bottom center; `(rary-guide-hide)` removes all. TARGET is `(node ID)`, `(world X Y)`, `(screen X Y)`, `(box X0 Y0 X1 Y1)`, `(toolbar KEY)`, `(popover KEY)` or `(panel KEY [VALUE])`. One gesture runs at a time on the animation clock of the board, `(rary-guide-busy-p)` is non-nil while it runs, and a new gesture ends the running one first. Without a window on a graphic frame (for example in batch) or with `rary-animate` nil, each gesture ends at once and THEN runs before the call returns. `rary-guide-bottom-margin` moves the subtitle up. The module draws the guide above all (the panel and the toast too), in the colors of the theme, and the guide takes no clicks. Module: `(rary-core-set-guide BOARD GUIDE)` and `(rary-core-part-box BOARD PART KEY)`, the canvas box of a toolbar button, a popover button or a panel part of the last frame.
- `(rary-guide-progress STEP COUNT &optional PAUSED HINT)`: the progress of a demo film in the subtitle pill of the guide. A foot line below the subtitle shows a glyph (two bars when the film plays, a triangle when PAUSED is non-nil), "STEP / COUNT" and HINT (a short text of the client, for example its keys) in a muted ink. A thin bar along the bottom of the pill fills in the accent color on STEP / COUNT of its width, and in pause the border of the pill takes the accent color. Without a subtitle, the pill shows the foot and the bar only. STEP nil removes the progress; `rary-guide-say` keeps it and `rary-guide-hide` removes it. `(rary-guide-unframe)` removes the frame of the target only: the pointer stays at its place. Module: an eighth element PROGRESS `[STEP COUNT PAUSED HINT]` of the guide.
- Panels: the button key `:bind`, for the buttons of `:buttons` and of a buttons item. It is a key for `keymap-set` (for example `"M-<up>"`) that presses the button while the panel shows; a disabled item button does not act. `:hint` stays the text that shows. A key that `key-valid-p` refuses is an error.
- Toolbar: the button keys `:color` and `:spin`. `:color "#RRGGBB"` (default nil) gives the ring arc and the badge pill that color in place of the selection color; the badge text stays white or dark by contrast. `:spin t` (default nil) shows the track and a quarter ring that turns clockwise around the icon, one turn per second, in place of `:progress`; for example `(rary-update-toolbar-button 'tasks :spin t :color "#d97706" :badge "2")`. The spin turns on the animation clock of the board, as a flow edge: only while a window shows the board, `rary-animate` is non-nil and a frame of the board has the focus; else it stays still. A spin alone runs the clock at 20 frames per second, and each frame draws only the toolbar (a partial frame of about 1 ms on the demo board in place of about 6 ms for a full frame). Module: the optional elements COLOR and SPIN of a toolbar button.
- Panels: a calendar calls the callback with the action `month` when the month that it shows changes (its buttons, `<prior>`, `<next>`, an arrow or `<home>` out of the month, a click on a day out of the month), after `change` when the value changed too. VALUES has `(KEY-month . (YEAR MONTH))` after `(KEY . DATE)`, for example `(date-month 2026 12)`. The panel stays open, and a `rary-panel-update` in the callback keeps the month. A button key `month` and an item key equal to the month key of a calendar are errors.
- Panels: the item `(:type calendar :key K :value (YEAR MONTH DAY) :month (YEAR MONTH) :today DATE :first-day N :day-names NAMES :month-names NAMES :marks DATES)`, a month picker. A header with the month and the year between two buttons (previous and next month), the names of the days and a grid of 6 weeks. The days out of the month are pale, the selected day is a full disc in the selection color, today has a ring, a marked day has a small dot. A click selects a day (`change`), a double click also presses the primary button. On the focused calendar, the arrows move the value by a day or a week, `<prior>` and `<next>` by a month, `<home>` goes to `:today`; the month that shows follows the value. `rary-panel-update` keeps the month that shows when the spec has no `:month`. `rary-hit` gives `(panel calendar KEY DATE)` on a day and `(panel calendar KEY previous)` or `(panel calendar KEY next)` on the buttons. Module: the item `["calendar" TITLE NAMES DAYS]` and the hit parts `"day"` and `"nav"`.
- `(rary-run-transition KIND &rest PROPS)`: a screen transition. `iris` closes a veil with a round hole on a world point, calls `:midpoint` while the canvas is covered (the client changes the scene and the view there), then opens it on another world point; `fade` fades a uniform veil in and out. The veil draws above the board, the decor and the HUD, below the panel and the toast. It runs on the animation clock of the board, and the mouse buttons do nothing on the board during it. `(rary-transition-active-p)` and `(rary-stop-transition)`. Module: `(rary-core-set-veil BOARD VEIL)`.
- `rary-appearance-changed-hook`: a normal hook that runs in the board buffer after each change of the light or dark look (`rary-set-appearance`, the sun and moon button, `T`, and a change of the Emacs theme in the appearance `auto`).
- `rary-text-edit-place-functions`: functions that get the new place when the user moves an editor (`C-c C-d`, the Move button, `rary-text-edit-to-...`). A client saves the place there for the next session.
- HUD: an item `(TEXT FX PY ALIGN SIZE COLOR :image FILE :size PX)` of `rary-set-hud` is an image in its own colors (SVG, PNG, JPEG or GIF) in a square of PX logical pixels (default 20), at the place of a text: for example a weather icon under a date. It is sharp at all scales, it comes from the image cache of the module, and it does not draw again while it does not change. A file that cannot be read shows nothing. Module: an optional seventh element IMAGE of a HUD item.
- Panels and toasts: the key `:image`, an icon in the colors of its image in place of the monochrome `:icon`, at the same size; `:image` wins when both are set. A file that cannot be read shows no icon. Module: an optional eleventh element COLORS of a panel and a fifth element COLORS of a toast.
- Panels: the chips option key `:image` and the choice row key `:image`, an absolute SVG, PNG, JPEG or GIF file name. An option with `:image` is a tile that shows the image in its own colors, centered with its proportions, with its label under it; select, hover, focus and keys work as for a card tile. A row with `:image` shows a square thumbnail of 24 logical pixels in the colors of the image in the place of its icon. A file that cannot be read shows an empty box, with no error. The images come from the image cache of the module. Module: an optional sixth element IMAGE of a chip and a seventh element IMAGE of a choice row.

- Panels: the spec key `:columns`, a list of column widths, and the section key `:column`. The sections go in columns side by side, and the columns give the panel width: a wide editor fits the screen without a scroll. Module: an optional tenth element COLUMNS of the panel and a third element COLUMN of a section.
- Panels: the item `(:type preview :node NODE :height H)`, a card that the node code draws (with its style, the theme and the pattern of the board) at the zoom that fits it. NODE is a node plist (`:title`, `:text`, `:format`, `:color`, `:style`, `:footer`, `:data`, `:w`, `:h`).
- Panels: the chips option keys `:node` and `:icon`. With `:node`, the item is a grid of tiles: each tile is a small drawing of its card with its label under it, and the selected tile has a border in the selection color. `:icon` draws an icon before the label, or an icon segment with the label `""`. Module: the optional elements ICON and SAMPLE of a chip.
- Panels: the node plist of a tile or a preview takes the keys `:theme` (`light`, `dark` or a theme vector), `:background` (a color or nil) and `:pattern`: the sample shows in that look in place of the look of the board, for example a tile of each appearance, background color and pattern. Module: the optional elements THEME and PATTERN of a sample.
- Panels: a panel that is wider than the canvas with its margins shows smaller, at the scale that fits the canvas width (half of its size at least), in place of a panel cut at the edges. The hits follow it.
- `rary-text-edit-functions`: functions that get the editor buffer and the node ID when an editor turns on, and again after a major mode change in it. A client adds to the header line of an editor there, and its addition stays after `M-x org-mode`.
- Panels: the item `(:type buttons :buttons BUTTONS)`, small buttons in the body. A click calls the callback with the key of the button and the panel stays; a `:hint` of one character is also a key. `rary-hit` gives `(panel action KEY)` on them.
- Panels: the chips option key `:color`, a color name or nil. The option shows a dot of that color before its label, with the rim of a row dot; an option with the label `""` is a color swatch. Module: a third element COLOR of a chip.
- Panels: the field key `:list`, the key of a choice item. The field is the search field of that list: during its edit, `<up>`, `<down>`, `C-p` and `C-n` select the rows of the list, and `<escape>` and `C-g` close the panel (a cancel).
- `rary-text-face`: the face whose family and height the cards use for their title and text (default `default`). A client sets it in a board buffer, for example `(setq-local rary-text-face 'variable-pitch)`, and the board draws again at once with the new font. Code (inline code, code blocks, tables) and live nodes stay monospace. A face with no height, as `variable-pitch`, takes the height of `default`.
- Node key `:footer`: a one line text at the bottom of a `card` or a `text` node, under the body, in the shadow color of the theme at 85 % of the text size, under a thin separator line. A long footer ends with an ellipsis. `(rary-add-node ... :footer "opus · 38 s · $0.04")`, `(rary-update-node ID :footer nil)`, `(rary-node-footer NODE)`. `rary-node-fit-height` counts it, undo restores it, the board file saves it (`"footer":"..."`). Module: an optional tenth element FOOTER of the node vector.
- `(rary-reserve-ids N)`: the IDs that the board generates use numbers greater than N. A client that keeps nodes or edges out of the board calls it, so that a new ID does not take one of their IDs.
- Panels: the field key `:prompt`, the prompt of the minibuffer during an edit. A field without `:label` can have a clear prompt (else the prompt is the label, then the key).
- Panels: the choice row key `:color`, a color name or nil. The row shows a filled dot of that color in the place of the icon (`:icon` wins), with a thin rim that keeps a white or a black dot in view on a light and a dark panel. When a row of a list has an icon or a dot, the titles of all its rows start after that place. Module: a sixth element COLOR of a choice row.
- `(rary-dark-p)`: non-nil when the board has a dark look (it was the private `rary--dark-p`).
- `(rary-actions-edit ID)`: open the editor of a node, as the Edit button of the action bar (it was the private `rary-actions--edit`).
- `(rary-image-files NODE)`: the image file of an image node and the files of the local image links of an Org or Markdown text, in text order.
- `(rary-record-undo ENTRY)`: a client adds an entry `(FUNCTION . ARGS)` to the undo of the board. `(rary-last-undo-step)`: the last undo step, an object to compare with `eq`.
- Panels: the field key `:error`. A refused value shows its error in place of `:detail` in a danger color, and the box border has that color, also with the focus. The color is a red with a contrast of 4.5 or more with the panel fill.
- `(rary-panel-edit KEY)`: give the focus to the field KEY of the panel, scroll it into view and start its edit.
- `rary-view-changed-hook`: a normal hook that runs before a redraw when the view moved or zoomed.
- Images in the text of a card: Org image links (`[[file:x.png]]`, `[[./x.svg][caption]]`, with `#+CAPTION` and `#+ATTR_ORG: :width`) and Markdown images (`![alt](x.png "title")`) show the image in the text flow, scaled to the card width, centered, with the caption below; relative names follow the board file or the source file.
- A missing or unreadable image in a card shows a box with its file name; a remote image (`http`, `https`) is never fetched and shows a box with its host name.
- The node editor inserts images: the Image button of the header line and `C-c C-x i` copy an image file to the assets and insert a link; `C-y` with an image of another program on the clipboard saves it and inserts a link.
- Insert image into the card... in the node menu and in the action bar of a card with Org or Markdown text: a link at the end of the text, and the card grows to show the image.
- Module: the body markup takes `<img src alt width/>` and `<img remote/>` elements (docs/module-api.md, "Images in the body"); `rary-core-text-height` counts the images.
- `rary-node-actions-filter-functions`: a client drops, reorders or adds the buttons of the action bar, also the buttons of rary.
- `rary-image-assets-directory`: a client sets the assets directory of a board; rary never deletes it.
- `rary-fit-target`, the public view that shows all nodes with a margin and a maximum zoom, and the optional MAX-ZOOM of `rary-fit-view`.
- `rary-live-set-status`: a client shows a state such as `[running]` in the title of a buffer live node.
- `M-x rary-clean-assets`: list the asset files that no node uses and delete them after a confirmation (`rary-image-unused-assets` gives the list).
- JPEG and GIF files (the first frame), and the other formats of the gdk-pixbuf loaders of the system (WebP with its loader), draw in cards and in image nodes: the module reads them with gdk-pixbuf through `dlopen`.
- Partial redraw: a frame with the same view and canvas size as the last frame draws only the boxes of the canvas that changed (hover lift, selection glow, fade of a card, action bar, guides, a moved card), with the same pixels as a full draw. A view, theme, background or canvas change, and a change of more than 40 % of the canvas, draw the whole board. In the module, a hover lift on the 500-card demo costs about 1.1 ms in place of 4.1 to 4.7 ms; a drag of one card in Emacs draws in 3.1 ms in place of 5.7 to 6.9 ms.
- Module functions `rary-core-render-partial`, `rary-core-set-dirty-overlay` and `rary-core-dirty`.
- Options `rary-full-redraw` (each frame draws the whole board) and `rary-show-dirty` (each frame paints the parts that it drew).
- `cargo run --release --example bench -- partial` (also in `make bench-render`): module time of partial frames against full frames.
- Tips of the popover buttons: `rary-show-popover` takes buttons `(KEY ICON-FILE TIP)` besides `(KEY . ICON-FILE)`. The button under the pointer gets a stronger fill and shows its tip below the popover (above it when there is no room below), in the look of the toolbar tips. Module: `[KEY ICON-FILE TIP]` buttons and `rary-core-set-popover-hover`.
- Node styles: the node key `:style` of `rary-add-node` and `rary-update-node`, a plist with a silhouette (`note`, `bubble-left`, `bubble-right`, `letter`, `ticket`, `tab`), an outline (`rail`, `dashed`, `double`), a halo, a mark (`stamp`, `sticker`, `badge`, `watermark`) with one of 10 icons of `icons/marks/` or a label, a surface (`tint`, `lined`, `grid`, `hatched`, `striped`), a presence (`faded`, `struck`, `raised`, `flat`), a stack of sheets and a color. Board files save it, undo restores it, and an unknown key or value is an error. Under 40 % of zoom the halo, the textures and the watermark go away and the marks keep their size on the screen.
- `examples/styles.rary`: the 10 presets of the Toko tag styles and 3 combinations. `cargo run --release --example styles` writes the looks to `out/styles*.png`; `cargo run --release --example bench -- styles` measures the 500-card demo with a style on half of the cards.
- Module: `rary-core-set-node-style` (docs/module-api.md, "Card styles"). The partial redraw adds the reach of a style (halo, sheets, tab, tail, sticker, badge) to the box of the node.
- Panels: `rary-show-panel` shows a dialog on the canvas with a title, sections of items (a choice list with details, icons and badges, a segmented control, a switch, a paragraph, a code preview, key hints) and buttons, centered with a scrim or next to a node. The keys and the mouse of the board go to it (Tab, arrows, digits, SPC, RET, Esc, clicks, a double click, the wheel), with a hover look and a focus ring. CALLBACK gets the pressed button, `cancel` or `change` and the values. `rary-panel-update` changes it in place. It opens in 0.16 s and closes in 0.12 s.
- A panel taller than the canvas scrolls: it keeps 24 logical pixels free at the top and the bottom (16 for an anchored panel), the header and the buttons stay in place, and the sections scroll with the wheel (a glide of 0.15 s) and the touchpad (pixel deltas), with a thin scroll bar that fades out after 0.8 s, soft fades at the edges with more content, and a line below the header. The focus (Tab, arrows, digits, a click) scrolls the focused item into view in 0.18 s. The wheel goes to a choice list while it can scroll, then to the sections. `rary-panel-update` keeps the scroll. Module: `rary-core-set-panel-scroll` and `rary-core-panel-body`; a scroll draws the panel box only in a partial frame.
- Panels: a choice item with `:radio nil` is a menu: its rows have no radio mark and no fill for the selected row, only the hover fill and the focus ring. Module: an optional fifth element RADIO of a `["choice" ...]` item. `examples/panel-demo.el`: `m` shows a menu of actions next to a card.
- `examples/panel-demo.el`: the send dialog has 4 more switches (Options), so that it scrolls on a laptop screen.
- Panels: the item `field`, a one-line text box with a label, a placeholder, a detail, a history, completions and `:submit`. The minibuffer edits it and the panel shows the text and the caret at each command, so all the editing keys of Emacs work; the callback gets `change` at each change, `rary-panel-update` keeps the edit, `C-g` and `<escape>` cancel, `TAB` and `S-TAB` end the edit and move the focus. Module: a `["field" LABEL VALUE PLACEHOLDER DETAIL CARET ERROR]` item and the hit part `"field"`.
- Toasts: `rary-show-toast` shows a one-line message at the bottom center of the canvas, above the panels, with an optional text button (`:action`, `:hint`, `:callback`), a timeout that stops while the pointer is on it, and an icon; `rary-hide-toast` hides it. It fades in and rises in 0.18 s, fades out in 0.15 s, and a toast frame draws only its box. Module: `rary-core-set-toast`, `rary-core-set-toast-look`, and the hit `["toast" PART]`.
- `rary-set-board-title`: a title pill at the top left of the canvas with a dim subtitle; a click runs `rary-board-title-functions`.
- `rary-set-empty-hint`: a centered title, text and key hints while the board has no node, with a fade in and out.
- `examples/panel-demo.el` and `make panel-demo`: a send dialog, a help panel, the title pill and the empty hint.
- Module: `rary-core-set-panel`, `rary-core-set-panel-hover`, `rary-core-set-panel-fade`, `rary-core-set-board-title` and `rary-core-set-empty-hint`; `rary-core-hit` gives `["panel" PART N I]` and `["title"]` (docs/module-api.md, "Panel", "Board title and empty hint"). A panel that does not change draws nothing in a partial frame; the scrim fade draws the whole board.
- Text with a constant size on the screen: `:screen` of `rary-set-image-label-style`, and the new `rary-set-caption-style` with `:screen`. The zoom does not change the size, and the text never shows as bars. Module: a fifth element SCREEN in the style of `rary-core-set-image-label-style`, and `rary-core-set-caption-style`.
- Animated image nodes: the node keys `:frames` (a list of image files), `:fps` and `:phase`. The module picks the frame from the board clock (`rary-core-set-node-frames`). Board files, undo, copy and `rary-add-nodes` keep the keys.
- A slow clock for the animated images: the option `rary-ambient-fps` (default 12) when no other animation runs, and `rary-core-animated-visible-p` for the animated nodes in the view of the last draw.

### Changed

- The header line of an editor has flat text buttons in place of boxed buttons: the face `rary-text-button` gives them the `variable-pitch` family and a padding of the header color, and the face `header-line-highlight` shows under the mouse. The Wrap check box is a button of the same look, and the node title is dim. The labels have no spaces around them any more: the padding does it.
- The floating editor (`child-frame`) opens next to its node, 16 pixels from it, so that the node stays in view: at the right when there is room in the board window, else at the left, else below, else above. When it fits on no side, it opens narrower at the right or the left (the side with more room, at least 360 pixels), else lower below or above (at least 200 pixels): a new card at the center of the view keeps its editor next to it. Else it opens over the node, as before.
- Toasts: in a dark theme, the toast has a raised dark surface (the panel fill, a bit lighter) with a thin border and light text. In a light theme it keeps its inverse dark surface. Before, a dark theme gave a light pill.
- Panels: in a menu (a choice item with `:radio nil`), the selected row has the light fill of a hovered row. The arrows of a search field show the row that `RET` runs.
- Crisp text when the view moves: each text (card, caption, edge label, image label, HUD, popover, toolbar tip and badge) starts on a whole pixel, so a pan by a part of a pixel gives the same glyph pixels (before: up to 113 of 255 of difference on a channel at a half pixel). The text uses slight hinting, hinted metrics and gray antialiasing: at zoom 1 and at a screen size, 14 to 25 % fewer gray pixels on the edges of the glyphs. The hinted metrics change the text sizes a little: a row with glyphs of other fonts (CJK, emoji) can have the height of the other rows.
- A toolbar tip below its bar goes above the bar when there is no room below and room above.
- A Markdown image `![alt](file)` shows the image, not a link to the file.
- The action bar has 6 buttons at most (was 5).
- The first save of a board with no file also changes the image links of the texts to the new assets directory; a paste of cards to a board in another directory changes their relative image names.
- The image cache of the module drops its files at 128 files or 32 M PNG pixels, and keeps scaled copies of PNG images as it does for SVG images.
- The decor draws each run of items with the same layer and parallax once into an image, and each frame copies it with a whole pixel translation. The image has a margin of a quarter of the canvas on each side, and a slide of the view out of it draws only the new strip. Items with the saturation operator draw at each frame. A new decor, zoom, canvas size or pixel scale draws the items for one frame, so a decor or a zoom that changes at each frame makes no image. Tadidy at 1933 x 1042: the module draw goes from 11.4 to 13.5 ms to 7.0 to 7.3 ms (median, on a loaded machine). The images use at most 6 canvases of memory.
- Each layer of the decor draws at its view rounded to a whole pixel, with and without its image: a decor item stays on the same pixel as a node box.
- `rary-update-node` with only `:x`, `:y`, `:w`, `:h`, `:image`, `:tint`, `:flip` or `:data` on a node in format `plain`, `org` or `markdown` sends the box with the new `rary-core-set-node-box`: no new markup. With `rary-inhibit-undo` it makes no undo entry. The slot names and slot indices of the keys are cached.
- A change in an animation of the clock (`rary--tick`) makes no redraw timer: the tick draws after its animations.
- `rary-text` arms its watch of source buffers only for the add of a node with a reference, or for a delete when a buffer is watched.
- `C-x C-w` of a board to another file copies the asset files that the board uses to the new `NAME.rary.assets/` and changes the image nodes and the image links of the texts.
- `rary-layout` moves a group and its members as one block; the members keep their places in the group.
- Org image links with `[` or `]` in the file name show, with the escapes of Org; the links that rary writes have these escapes.
- The film benchmark counts the partial draws too.
- The toast goes up above the minimap when they would meet on a narrow canvas (before: the toast covered the minimap). On a wide canvas it stays 24 pixels above the bottom.
- The flow edges and the animated images stop when no frame of the board has the focus, and start again with the focus.
- The raster cache of the SVG images keeps up to 1024 rasters (was 256).

### Fixed

- The editor of an Org heading (`rary-text-edit-entry`) and the editor of a node that references a heading stop before the newline that comes before the next heading, as `org-narrow-to-subtree`. Text typed on the last line of the editor stayed on the line of the next heading: the next heading became text of the subtree. A revert keeps this end.
- A late mouse release on a board (`drag-mouse-1`, `drag-mouse-2`, `mouse-2`) no longer runs the global region commands, which said "Mark set" or yanked the primary selection.
- A click on a button of the action bar, the toolbar or a popover, or on the board title, whose callback selects a window of another buffer (for example a button that opens a buffer in another window) no longer signals "Not a rary board": the rest of the mouse handler runs in the board buffer.
- The title and the body of a card move together when the view moves by a part of a pixel: the body origin is a whole number of pixels below the title origin. Before, with some fonts (DejaVu Sans), the body jumped one pixel apart from the title.
- A press on the label of an image node takes the node: the label below the node is part of its hit area.
- With the minimap on, the hover timer no longer signals `(rust-module-wrong-type integerp nil)` when the pointer leaves the canvas: `rary--minimap-map` gives nil for no pointer position.
- The animation clock waits at least 2 ms before its next frame. A frame longer than 1/60 s made a timer that was due at once: Emacs did not paint or read keys until the animation ended (a frozen screen of about 1 s at the start of a long animation).
- `rary-fx` makes no ghost for a node that `rary-fade-node` faded to 0 or for its edges (the node came back at full opacity, then faded out), and no ghost under `rary-inhibit-change-hooks`.
- A decor rectangle with round corners that the view cuts keeps its corner radius near the canvas edges.
- A board that changed while no window showed it (for example at a theme change) draws when a window shows it again.
- A `revert-buffer` of the source file keeps an open heading editor on its heading.

## [0.1.0] - 2026-11-29

### Added

- Boards in `rary-mode`, drawn by the Rust module `rary-core` with Cairo and Pango into the Emacs 32 canvas image.
- Nodes and edges with string IDs, a selection and a view, with a public Lisp API.
- Hooks for model changes, selection changes, node activation and node clicks.
- Custom node formats in `rary-format-functions`.
- Mouse: select, frame selection, move, resize, link from the port, pan, zoom at the pointer.
- Keyboard: navigation, nudge, new node, link, edge labels, delete, zoom and pan.
- Undo and redo for each board, with grouped steps.
- Theme colors and font from the Emacs faces.
- Org and Markdown nodes (`rary-text`): rendered text, clickable links, an editor over the node.
- Nodes that show an Org heading or a file, with live sync, refresh, visit source and detach.
- Board files (`rary-file`): `.rary` JSON files with one node or edge on each line.
- `find-file`, `save-buffer`, `write-file` and `revert-buffer` work on board files; saves are atomic.
- `rary-build-module` builds and loads the module; rary loads without the module.
- Context menu on the right click, the menu key and `S-<f10>`, for nodes, edges and the background; client packages add items with `rary-context-menu-functions`.
- Copy, cut, paste and duplicate of nodes with their edges, also between two boards; the copy puts the text in the kill ring; paste of the last kill as an Org node.
- Node colors from the option `rary-colors` (`c`), rename (`r`), bring to front.
- A double click or `RET` on a node loads `rary-text` when no function opens an editor, so `make demo` can edit the nodes.
- The node editor in a side window (`o`, or `rary-text-edit-display` set to `side-window`).
- Demos (`rary-demo`, `rary-text-demo`) and benchmarks.
- Edge kind `flow`: dashes that move from the source to the target, in the context menu and in board files.
- An animation clock for each board that runs only while the board is shown and has something to animate; the option `rary-animate` turns all animations off.
- `rary-animate-view`: view moves with an ease-in-out motion, or the EASE function that it gets; `f`, `+`, `-` and the keyboard navigation use it.
- `rary-fade-node`; new, pasted and duplicated nodes fade in.
- Minimap (`m`, `rary-toggle-minimap`, option `rary-minimap`): a press centers the view, a drag moves it.
- Auto layout (`L`, `rary-layout`): a force-directed layout without overlaps, animated, one undo step, stopped by any input.
- `rary-showcase` and `make showcase`: a film in which rary draws the call graph of its own source code.
- Image nodes (kind `"image"`, `rary-core-set-node-image`): an SVG or PNG file with a tint and a mirror, on the bottom of the node box, with a label below; a dashed box with a "?" when the file cannot be read.
- Backdrop (`rary-core-set-backdrop`): world rectangles with vertical gradients below the scene, in place of the dots.
- HUD (`rary-core-set-hud`): texts at fixed places on the canvas, with an outline in the background color.
- Example `sprites` (`out/sprites.png`) and a sprite case in the renderer benchmark.
- Node slots `image`, `tint` and `flip` for image nodes, with undo, copy and paste, and in board files.
- `rary-text-edit-entry`: the node editor on an Org heading from a marker, for client packages; the hook `rary-text-edit-closed-functions` runs when an editor closes.
- `rary-set-backdrop` and `rary-set-hud`: the backdrop and the HUD texts from Lisp; `rary-clear` keeps them.
- `rary-hover-functions` and `rary-hovered`: the element under the pointer, with one call for each change; a mouse movement does not stop the animations.
- `rary-drop-functions`: the moved node IDs at the end of a node drag, in the undo step of the drag.
- `rary-run-animation` and `rary-stop-animation`: animations of client packages on the clock of the board.
- Decor (`rary-core-set-decor`, `rary-set-decor`): rectangles, ellipses, polygons and lines in world units, below the edges or above the nodes, with plain, linear or radial fills, a parallax in x, and a saturation operator to show a part of the scene in gray.
- Popover (`rary-core-set-popover`, `rary-show-popover`, `rary-hide-popover`, `rary-popover`): a card above a node with a title, a subtitle and icon buttons; `rary-hit` and the hover give `(popover ID KEY)`, and a click on a button runs `rary-popover-functions`.
- Example `scene` (`out/scene.png`, `out/scene-dark.png`) and a decor case in the renderer benchmark.
- Toolbar (`rary-core-set-toolbar`, `rary-core-set-toolbar-hover`, `rary-set-toolbar`, `rary-update-toolbar-button`, `rary-toolbar`): a pill of icon buttons at a fixed place on the canvas, above all, with the states `normal`, `on` and `off`, badges, progress rings, separators and a tip for the hovered button. `rary-hit` and the hover give `(toolbar KEY)`, and a click on a button runs `rary-toolbar-functions`. The example `scene` shows it, and `out/scene-tip.png` shows a tip.
- `rary-add-nodes` and `rary-delete-nodes`: add or delete many nodes with one call to the module and one undo step; `rary-change-functions` runs once with the OP `add-many` or `delete-many` and the list of IDs. Module functions `rary-core-put-nodes` and `rary-core-remove-nodes`. 300 image nodes go in and out in about 7 ms.
- `rary-inhibit-change-hooks`: when non-nil, model changes do not run `rary-change-functions` (for a node that a game moves at each frame).
- Labels of image nodes as text (`rary-core-set-image-label-style`, `rary-set-image-label-style`): semibold text with no pill, a color, an outline and a size; a selected node keeps the color of its label.
- `rary-core-set-hud-style` and `rary-set-hud-style`: the color and the width of the outline of the HUD texts, or no outline.
- `rary-core-set-text-min-px` and `rary-set-text-min-px`: the screen size under which text shows as bars.
- Node kind `caption`: the text only, centered in its box; the pointer, the selection, the keyboard navigation, the layout and the minimap skip it.
- `rary-refresh-theme`: send the theme of `rary-theme-function` again and redraw.
- `scripts/install.sh`: installs rary in one command on Debian and Ubuntu (`scripts/install.sh --deps`). It installs the system packages, builds the pinned Emacs with canvas in a private prefix, builds the module and runs a self test.
- `scripts/install-emacs-canvas.sh`: builds the pinned Emacs commit (`0f36c10`) with pgtk, Cairo and dynamic modules into `~/.local/opt/emacs-canvas`. It fetches only that commit, and a second run does nothing.
- `M-x rary-install-module`: downloads the prebuilt module of the release `v` + the package version, checks its SHA-256 sum and loads it.
- `make install` and `make check` (byte-compilation with warnings as errors, em dash check, all tests).
- CI on GitHub Actions: module build, Rust and ERT tests, byte-compilation, em dash check, the module as a workflow artifact. A tag `v*` builds the module on Ubuntu 20.04 (glibc floor 2.30) and attaches it with its `.sha256` file to the GitHub release.
- The constant `rary-version`, from the Version header of rary.el.
- Dark themes: a card with a color shows a dark tone of the same hue in a dark theme, with readable text. The option `rary-exact-colors` shows the colors as they are. Module function `rary-core-set-exact-colors`.
- `make bench-film` and `examples/film-bench.el`: frame rate of the film cases (camera zoom, dark theme, layout of 150 nodes), with the cost of each part of a frame. `cargo run --release --example bench -- film` gives the module time by part of the scene.
- Live nodes (`rary-live.el`): a node of format `live` shows a snapshot of an Emacs buffer (shell, command, compilation, log file, Org Babel result, any buffer) with its colors, in a monospace font. The board refreshes it at most 15 times per second, only when it is in the visible view.
- Commands `rary-live-add-buffer`, `rary-live-add-shell`, `rary-live-add-command`, `rary-live-add-file`, `rary-live-add-babel`, `rary-live-restart`, `rary-live-restart-all`, `rary-live-run-again`, `rary-live-detach`, `rary-live-toggle-tail`, `rary-live-open-side`, `rary-live-open-bottom`, and a Live submenu in the background context menu.
- Focus mode: `RET` or a double click on a live node shows the real buffer in a child frame over the node; a press on the board or `C-c C-]` ends it.
- A command node shows its state in the title: `[running]`, `[exit 0]`, `[failed, exit N]`.
- Board files keep live nodes with their kind, but opening a board runs nothing: shells, commands and Babel nodes come back "not started", and a restart lists what will run and asks first.
- `M-x rary-live-demo` and `make live-demo`.
- `rary-org`: `M-x rary-org-graph` shows the Org notes of a directory (files, and headings with an ID) and the id: and file: links between them as a graph board. The scan reads the files as text, never runs their local variables, needs no org-roam and keeps its result per file until the file changes. The graph grows from the center up to 500 notes (`rary-org-animate-limit`); a larger graph goes on a grid spiral. Keys: `/` find, `v` neighbors only, `o` open, `N` new linked note, `g` read again with the positions kept. The board saves as a `.rary` file.
- `rary-org`: `M-x rary-org-agenda` shows the TODO headings of the agenda files as a kanban board, one column for each TODO keyword. A drag to another column calls `org-todo` and saves the file; `t` state, `,` priority, `RET` editor, `o` visit, `T` and `C` filters. It asks once before it adds IDs, else it makes a read-only board.
- `M-x rary-org-demo` and `make org-demo`: example notes and tasks in a temporary directory.
- `rary-text-view-functions`: a client can show a referenced source in its own way (title and text), with the live sync.
- Three examples of rary as a framework in `examples/`: `rary-mindmap` (the outline of an Org buffer as a mind map), `rary-deps` (the `require` graph of the Elisp files of a directory, read with `read`) and `rary-flow` (a small flow editor that runs Emacs Lisp expressions after a confirmation), with `make example-mindmap`, `make example-deps`, `make example-flow` and ERT tests.
- A project page in `site/index.html` and a GitHub Pages workflow that publishes it.
- Keys held down, for games: `rary-key-tracking-start`, `rary-key-tracking-stop`, `rary-keys-down`, `rary-key-down-p` and `rary-key-tracking-p`, with a count of clients. Module functions `rary-core-key-tracking-start`, `rary-core-key-tracking-stop` and `rary-core-keys-down`: GLib emission hooks on the GTK key events of a pgtk Emacs, with no change to the keys that Emacs gets.

- Visual feedback (`rary-fx.el`, loaded by `rary-mode`): card lift and port hint on hover, connections in focus after 0.25 s on a card (its edges stronger, its neighbors ringed, the rest faded), wider edge and link tint under the pointer, pop in of new nodes with a stagger for a paste, fade out of deleted nodes and their edges (undo during the fade is correct), an edge from the port that draws itself, a selection that grows in, and a crossfade on a theme change. Options `rary-fx`, `rary-hover-focus`, `rary-fx-focus-delay`, `rary-fx-durations`.
- Module effects: `rary-core-set-node-fx` (scale, alpha, lift, ring, port, grow, select, ghost), `rary-core-set-edge-fx` (width, mix, length, alpha), `rary-core-set-focus`, `rary-core-set-node-highlight`, `rary-core-crossfade-start` and `rary-core-set-crossfade`. A board without effects draws the same pixels as before.
- Hooks `rary-node-enter-functions`, `rary-delete-functions` and `rary-pointer-move-functions`; the tween engine `rary-fx-tween` and `rary-fx-value`.
- A fast pan glides on after the release and slows down with an exponential decay; any press, key or wheel stops it.
- The wheel zoom glides in 0.15 seconds with the point under the pointer fixed, and fast notches add up into one moving target.
- `C-` wheel zooms, `S-` wheel and a horizontal wheel pan, a touchpad two-finger scroll pans and a pinch zooms.
- `z` and the node menu item "Zoom to node" move the view to the selected nodes; `Z` shows all nodes.
- Smart guides and snapping during a node drag: edges and centers of the visible nodes, and equal gaps in a row or a column, with fading guides and gap markers. A resize snaps its right and bottom edges.
- Options `rary-snap` and `rary-snap-grid`, face `rary-guide` for the guide color; Alt (Meta) at the press turns the snap off for one drag.
- A dragged node moves into its snap in a few frames and settles into it after the release.
- Magnetic linking: the end of a link drag snaps to the anchor of the final edge near a card that can take it (24 pixels, 80 ms), with a ring and a growing anchor dot; a card that cannot take it (the source, a duplicate) shows a dim; a release elsewhere sends the line back to its port in 150 ms.
- Ports in the middle of the four sides of a selected or hovered card; the port of a card that is not selected can start an edge when its hint shows. A drag from a side that is not the facing side keeps it as `:from-side` in the edge data, saved in board files.
- Ctrl at the release of a link drag on the background adds a node there and an edge to it (one undo step), and the node menu item "Link to a new node".
- Edge kind `step`: a rounded orthogonal path that leaves and enters the cards at a right angle, in the Kind menu and in board files.
- `rary-default-edge-kind` for the edges that the user adds.
- `rary-flow-style` `pulse`: a short segment in the selection color goes along the `flow` edges; it costs the same as a plain arrow.
- A double click on an edge or its label edits the label.
- Module linking: `rary-core-set-edge-side`, `rary-core-edge-ends`, `rary-core-set-link`, `rary-core-set-flow-style`; the hit test finds an edge label box.
- Module layout: `rary-core-layout-start`, `rary-core-layout-step` and `rary-core-layout-stop` (docs/module-api.md, "Layout"): the force layout of `rary-layout` in Rust, with a Barnes-Hut quadtree for the repulsion of far nodes.
- Wrap check box in the header line of the node editor, key `C-c C-x w`, option `rary-text-edit-wrap` (default `t`): soft wrap of long lines with `visual-line-mode`, the text does not change.
- Board appearance: `auto` follows the Emacs theme, `light` and `dark` use two built-in palettes (text contrast 4.5 or more). A round button at the top right (sun or moon, with a tip), `T` (`rary-toggle-appearance`) and the background menu switch it, with a crossfade. `rary-set-appearance`, `rary-appearance`, `rary-appearance-button`.
- Edge colors: the edge menu has Color (the colors of `rary-colors`, Default, Custom...), for all selected edges as one undo step (`rary-set-edge-color`, the key `:color` of `rary-add-edge` and `rary-update-edge`). The line, the head, the label border and the flow dashes or pulses take the color, in a tone with enough contrast on the board unless `rary-exact-colors`.
- Background color and pattern: the background menu has Background, with Color (calm tints with a light and a dark color, `rary-background-colors`, Default, Custom...) and Pattern (Dots, Grid, Cross, Lines, None). The patterns follow the zoom like the dots and cost at most about 0.4 ms for a full HD frame. `rary-set-background`, `rary-background`, `rary-board-changed-hook`.
- Board files keep the appearance, the background and the edge colors (the optional object `board` and the edge key `color`).
- Module: `rary-core-set-pattern` and `rary-core-set-edge-color`.
- Action bar: after 0.25 s on a card, a small bar of icon buttons fades in above its top right corner (in the card when there is no room above), with tips: Edit, Copy, Duplicate, Color, Delete for a card; Edit, Visit source, Copy, Color, Delete for a node with a source; View, Copy, Replace image, Delete for an image; Focus, Restart, Delete for a live node. It follows the card when the view moves, keeps its screen size, stays while the pointer goes from the card to the bar, and hides on a press elsewhere and during a drag. `rary-node-actions-functions` adds buttons, `rary-action-bar` turns it off for a board.
- Images: Insert image... in the background menu and `rary-insert-image` add an image node with the proportions of the image (96 to 480 world units on its long side). `C-y` and Paste here paste an image of the clipboard of another program (PNG data, a copied image file, an image file name). A drop of an image file adds an image node at the pointer. JPEG, GIF, WebP, BMP and TIFF files become PNG files with `image-convert`.
- Image assets: pasted, inserted and dropped images go in `NAME.rary.assets/` next to the board file; a board with no file keeps them in a temporary directory until its first save. View image and Replace image... in the node menu of an image.
- Groups: `G` and Group in the node menu put the selected nodes in a new group frame; New group in the background menu adds an empty one; Ungroup and Select members in the menu of a group. A group moves its members, takes a dropped node (with a drop highlight during the drag) and lets a dragged member out; copy, cut and duplicate take the members; a delete asks whether the members go too; nested groups work; each command is one undo step. Board files save `:group` and `:parent` in the data.
- Hooks: `rary-members-functions`, `rary-drag-functions`, `rary-paste-functions`, `rary-delete-selection-functions`, `rary-action-bar-functions`, `rary-file-before-write-functions`.
- Module: `rary-core-set-action-bar`, `rary-core-set-action-bar-state`, `rary-core-image-size`, the hit type `"actions"` and the node effect `"drop"`. Ten line icons in `icons/`.

### Changed

- Delete (key and menu) asks for a confirmation, and Cancel in the editor asks before it drops changed text. A call from Lisp does not ask.
- Cancel in the editor of a referenced node keeps the source buffer marked as modified: its unsaved changes stay visible.
- The Move button of the editor names its next place with an icon: To right, To bottom, To float.
- The editor child frame is at least 520 x 320 pixels (`rary-text-edit-min-size`) and stays in the board frame; drag its header line to move it and its border to resize it. The header line has the buttons Save, Cancel and Move (keys in their tooltips), for all editor places. A press on the board outside a child frame editor saves and closes it. `C-c C-d` (`rary-text-edit-cycle-display`) moves the same editor buffer to the right side window, to a bottom side window and back to the child frame, and the next editors of the session open there; `rary-text-edit-to-side`, `rary-text-edit-to-bottom`, `rary-text-edit-to-frame`; the new place `bottom-window` of `rary-text-edit-display`; "Edit at the bottom" in the node menu.
- A selected image node has a halo on the ground in the selection color, and no border, glow, port or resize handle.
- The mouse pointer shows what a press does: a hand over nodes, edges and the minimap, a left-right arrow over the resize handle, an arrow over the background, a hand during a pan.
- New nodes (`n`, double click, Paste text as node, `rary-demo`) have the format of the new option `rary-default-format`, `org` by default, so their editor is in Org mode; `rary-add-node` still defaults to `plain`. A board loads `rary-text` when it first shows an `org` or `markdown` node.
- `C-c C-c` in an Org editor runs the Org action on a check box, a table, a heading with tags, or a `#+BEGIN_SRC`, `#+CALL` or `#+TBLFM` line, and saves and closes everywhere else.
- A long edge label wraps at word boundaries on at most 4 lines of at most 260 world units, centered, in a box with rounded corners; only a longer label ends with an ellipsis. An empty or blank answer to `rary-edit-edge-label` removes the label.
- The Makefile finds Emacs with canvas in `~/.local/opt/emacs-canvas` when it is not in the author's place, else uses `emacs`.
- The error of a board without the module names `M-x rary-build-module` and `M-x rary-install-module`.
- Solid edges draw through a coverage mask in the module, not the Cairo stroke: the module draw of a film frame is 2 to 3 times faster, and the draw of a layout frame with 259 edges 3 to 4 times faster.
- The background dots are a small lightness step from the background color, the same subtle look in light and dark themes, and they fade at a small zoom.
- The overlap pass at the end of `rary-layout` uses a grid of cells: 500 crowded nodes lay out in about 2.5 s, not 8.5 to 16.7 s.
- The steps of `rary-layout` compute in integers of 1/256 world unit, and the animation moves the nodes without an undo entry. A step of 150 nodes allocates 9 KB, not 228 KB, and a layout has 0 or 1 garbage collection, not 12. The 150-node layout runs at 54 to 59 frames per second with the animation clock, not about 50. The end positions are the same as before (no overlap, same spread).
- `rary-text`: a press on the board outside a child frame calls the buffer-local `rary-text--edit-close-function` (default `rary-text-edit-finish`), so other child frames over a node can use the same rule.
- The README: a short GIF and an MP4 at the top, the features with screenshots, the one command install, a quick start, all reference sections in one order with a table of contents, a walkthrough of the API, and the merged known limits.
- The last card of `make showcase` names `make live-demo`, `make org-demo` and `M-x rary-org-graph`.
- `make check` also byte-compiles the examples.
- `rary-layout` steps in the module when the module has the layout functions. Same spacing, same API, same undo step, same stop on input. A step takes 0.1 ms for 150 nodes, 0.5 ms for 500, 3.9 ms for 2000 and 13.6 ms for 5000. 500 nodes animate at the clock rate, 2000 nodes at about 35 frames per second. A step of 150 nodes makes 2.6 KB of garbage (11.4 KB before).
- The edge mask walks its segments in bands of rows on up to 4 threads when a frame has long edges (the first frames of a layout). The pixels are the same.
- CI: the GitHub actions are on their current major versions, which run on Node.js 24.
- `0` zooms to 1 around the center of the view (it showed the world origin; `M-x rary-reset-view` still does).
- The line of a link drag has the look of the final edge (a curve or a step path), not a curve that always leaves to the right.
- `rary-link` (`l`) uses `rary-default-edge-kind`.
- New, pasted and duplicated nodes, Paste text as node and the undo of a delete pop in with the enter effect (or fade in when `rary-fx` is nil).
- `rary-core-set-nodes` keeps the effects of an ID that stays.
- The README and the project page show the visual feedback, the guides and the magnetic linking in a new GIF, a new video and two images; the film of `make showcase` shows the pop in of the cards, the card lift and the focus on the connections during the walk, and a magnetic link with a step edge.
- A board shows the appearance button by default. With a toolbar of `rary-set-toolbar`, the button is at the end of that toolbar, after a separator; a click on it does not run `rary-toolbar-functions`.
- In a dark theme, a colored card shows a calmer tone (0.42 of the saturation of its color, not 0.55).
- A card body whose softened title color has too little contrast on its fill draws in the title color.
- Board files save the name of an image file in the directory of the board file, or below it, relative to the board file.
- A dragged node comes to the front with the nodes that go with it (the members of a group), above it in their order.
- `rary-layout` does not move the members of a group.
- The card stays lifted while the pointer is on its action bar.
- The toolbar draws with shared bar code (same pixels).
- The README documents the action bar, the images, the groups, the appearance and the background, with two new images (`docs/action-bar.png`, `docs/dark-grid.png`).

### Fixed

- An animation that starts inside an animation frame no longer starts a second clock, so a frame is drawn once.
- The Org conversion no longer removes the last done keyword from `org-todo-keywords-1` of an Org buffer (a `delete-dups` on a shared list): `org-todo` refused "DONE" after a node showed a heading of that buffer.
- A long drag (longer than `echo-keystrokes`) no longer shows its mouse events ("down-mouse-1 drag-mouse-1") in the echo area: `rary-mouse-down` binds `echo-keystrokes` to 0.
- A live node no longer cuts the end of its snapshot when a row has a glyph of a taller font (an emoji, a CJK character): the node drops the rows that the module cannot show.
- On an agenda board, when Org takes a note of a state change (`org-log-done` set to `note`, or a state with `@`), the board saves the Org file after the note or its cancel, not before.
- A change of the major mode in a node editor (`M-x org-mode`, `M-x markdown-mode`, `normal-mode`, a revert) no longer removes the header line buttons, the editor keys and the link to the node; a reference editor stays narrowed and keeps its live sync.
- A board canvas reaches the right side of its window. Emacs kept one column free for the truncation glyph at the right side of the line, so the last 9 pixels of the canvas (and of a toolbar at the top right, with its tip) did not show. The truncation glyph of a board is now 1 pixel wide, the canvas stops 2 pixels before the side, and the default face of the board buffer fills these pixels in the board background.
- `make showcase` removes its two `.elc` files also when it is interrupted, so no stale `.elc` file hides newer sources.
