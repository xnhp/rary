# Module API (`rary-core`)

This file is the contract between the Elisp side (`rary.el`) and the Rust
module (`rary-core`). The Elisp side owns the model. The module keeps a copy
of the scene, draws it, and answers geometry questions. The ELK layouts are
in a second module, `rary-elk-core` (last section).

Rules:

- All coordinates are world coordinates (floats or integers), unless the text
  says "pixel".
- An identifier (ID) is a non-empty string. It is unique in its board for
  nodes, and unique in its board for edges.
- A color is an integer `#xRRGGBB`, or nil for the default of the theme.
- A function signals a Lisp error when an argument is bad (unknown board,
  unknown ID, bad vector length). It never panics.
- The signatures below are frozen. A new need gets a new function.

## Boards

| Function | Result |
|---|---|
| `(rary-core-board-create)` | A new board handle (integer). |
| `(rary-core-board-free BOARD)` | Free the scene of BOARD. Nil. |

## Scene

Node vector: `[ID X Y W H TITLE MARKUP KIND COLOR]`,
`[ID X Y W H TITLE MARKUP KIND COLOR FOOTER]` or
`[ID X Y W H TITLE MARKUP KIND COLOR FOOTER TITLE-PREFIX]`

- `TITLE`: plain string. An empty string means no title.
- `MARKUP`: Pango markup string (the body). If the markup is not valid, the
  module shows it as plain text. One element is added to Pango markup: an
  image in the text flow (see "Images in the body").
- `KIND`: string. `"card"` (default look), `"text"` (text only, no fill, no
  border), `"frame"` (a titled region for other nodes), `"image"` (the image
  of `rary-core-set-node-image` and a label below it), `"caption"` (the
  MARKUP only, centered in the box, not hit). An unknown kind is drawn as
  `"card"`.
- `FOOTER`: plain string, optional. A non-empty string is one line at the
  bottom of a `"card"` or a `"text"` node, under the body, in the theme
  font at 85 % of its size, under a thin separator line, with an ellipsis
  when it is too long. The body gets the room above it, and
  `rary-core-text-height` counts it. A frame, an image and a caption show
  no footer. An empty string or no element means no footer.
- `TITLE-PREFIX`: plain string, optional. A non-empty string shows before
  the title of a `"card"`, a `"text"` node or a `"frame"`, in the bold
  look of a title, then a space and the title in the regular weight, a
  smaller size and a color between the body text color and the fill (the
  background for a frame). The two wrap to a second line, which ends
  with an ellipsis when it is too long. An image and a
  caption show no prefix. An empty string or no element means no prefix.

Edge vector: `[ID FROM-ID TO-ID LABEL KIND]`

- `LABEL`: plain string. An empty string means no label.
- `KIND`: string. `"arrow"` (default), `"line"`, `"dashed"`, `"flow"`,
  `"step"`. An unknown kind is drawn as `"arrow"`. `"flow"` is an arrow on a
  faint track with dashes that move from the source to the target at 40
  logical pixels per second of the board clock (`rary-core-set-time`), or
  with a pulse (see `rary-core-set-flow-style`). `"step"` is an arrow on a
  rounded orthogonal path (see "Drawing").
- An edge with an unknown node ID is kept but not drawn.
- The color of an edge is not in the vector: see `rary-core-set-edge-color`.

| Function | Effect |
|---|---|
| `(rary-core-set-nodes BOARD NODES)` | Replace all nodes. NODES is a vector of node vectors in z-order (the last node is on top). Return the count. |
| `(rary-core-set-edges BOARD EDGES)` | Replace all edges. EDGES is a vector of edge vectors. Return the count. |
| `(rary-core-put-node BOARD NODE)` | Add the node on top, or replace the node with the same ID and keep its z-order. |
| `(rary-core-remove-node BOARD ID)` | Remove the node. Edges are not removed (the Elisp side removes them). |
| `(rary-core-put-nodes BOARD NODES)` | `put-node` for each node vector of the vector NODES, in order. Return the count. A bad node vector is an error, and no node changes then. |
| `(rary-core-remove-nodes BOARD IDS)` | Remove the nodes of the vector of IDs IDS in one pass (the cost does not grow with each ID). Edges are not removed. An unknown ID is an error, and no node is removed then. Return the count. |
| `(rary-core-move-node BOARD ID X Y)` | Set the position of a node. This is the fast path for a drag. |
| `(rary-core-set-node-box BOARD ID X Y W H)` | Set the position and the size of a node, and keep its other fields: `put-node` without a new title, markup, kind or color. A new size lays out the text again. |
| `(rary-core-raise-node BOARD ID)` | Move the node to the top of the z-order. |
| `(rary-core-put-edge BOARD EDGE)` | Add the edge, or replace the edge with the same ID. |
| `(rary-core-remove-edge BOARD ID)` | Remove the edge. |
| `(rary-core-set-selection BOARD NODE-IDS EDGE-IDS)` | Replace the selection. Each argument is a vector of ID strings. Unknown IDs are ignored. |
| `(rary-core-set-overlay BOARD RECT LINE)` | Temporary drawing above the scene. RECT is `[X Y W H]` or nil (selection frame). LINE is `[X0 Y0 X1 Y1]` or nil (edge in creation). |
| `(rary-core-set-theme BOARD THEME)` | Set the colors and the font. See below. |
| `(rary-core-set-pixel-scale BOARD SCALE)` | Set the screen pixels per logical pixel (the scale factor of the frame, 0.5 to 8, default 1). The pixel sizes of the look (lines, port, resize handle, arrow heads, text thresholds) are logical pixels. |
| `(rary-core-set-node-opacity BOARD ID ALPHA)` | Set the opacity of node ID, a number from 0.0 to 1.0 (default 1.0). The node and its text draw with this opacity. An edge draws with the smaller opacity of its two nodes. A node at 0.0 does not draw, but the hit test still finds it. `put-node` keeps the opacity, `set-nodes` sets it back to 1.0. For fade-in animations. |
| `(rary-core-set-time BOARD SECONDS)` | Set the board clock (a float). It sets the phase of the dashes of `"flow"` edges, the frames of the animated nodes (see "Images") and the angle of a spinning toolbar button (see "Toolbar"). A render without a clock change draws the same frame. |
| `(rary-core-set-minimap BOARD FLAG)` | When FLAG is non-nil, each render draws a minimap in the bottom right corner. Nil removes it. |
| `(rary-core-set-node-image BOARD ID FILE TINT FLIP)` | Set the image of node ID. See "Images" below. Return t when the file is read, else nil. |
| `(rary-core-set-node-frames BOARD ID FILES FPS PHASE)` | Set the frames of the animated node ID. See "Images" below. Return t when all files are read, else nil. |
| `(rary-core-animated-visible-p BOARD)` | t when the last render drew a node of kind `"image"` with two or more frames (a node in the view, not culled, with an opacity over 0), else nil. See "Images" below. |
| `(rary-core-set-backdrop BOARD RECTS)` | Replace the backdrop. See "Backdrop" below. Return the count. |
| `(rary-core-set-hud BOARD ITEMS)` | Replace the HUD texts. See "HUD" below. Return the count. |
| `(rary-core-set-decor BOARD ITEMS)` | Replace the decor shapes. See "Decor" below. Return the count. |
| `(rary-core-set-popover BOARD POPOVER)` | Set or remove the popover. See "Popover" below. Return nil when an icon file cannot be read, else t. |
| `(rary-core-set-popover-hover BOARD KEY)` | Set the key of the popover button under the pointer (a string), or nil for none. See "Popover" below. |
| `(rary-core-set-toolbar BOARD TOOLBAR)` | Set or remove the toolbar. See "Toolbar" below. Return nil when an icon file cannot be read, else t. |
| `(rary-core-set-toolbar-hover BOARD KEY)` | Set the key of the toolbar button under the pointer (a string), or nil for none. See "Toolbar" below. |
| `(rary-core-set-panel BOARD PANEL)` | Set or remove the panel. See "Panel" below. Return nil when an icon or image file cannot be read, else t. |
| `(rary-core-set-panel-banner BOARD SVG)` | Set the SVG document SVG (a string) as the image of the panel banner. Only the banner changes. An error when the panel has no banner. Return nil when SVG cannot be read, else t. See "Panel" below. |
| `(rary-core-set-panel-hover BOARD HOVER)` | Set the part of the panel under the pointer, `[PART N I]` as `rary-core-hit` gives it, or nil. See "Panel" below. |
| `(rary-core-set-panel-scroll BOARD SCROLL BAR)` | Set the scroll of the panel body in logical pixels and the opacity BAR (0.0 to 1.0) of its scroll bar. See "Panel" below. |
| `(rary-core-panel-body BOARD)` | Return `[VIEW CONTENT FOCUS-TOP FOCUS-BOTTOM]` of the panel body, or nil. See "Panel" below. |
| `(rary-core-set-panel-fade BOARD ALPHA RISE)` | Set the opacity ALPHA (0.0 to 1.0) of the panel and its scrim, and its RISE in logical pixels (-100 to 100). See "Panel" below. |
| `(rary-core-set-toast BOARD TOAST)` | Set or remove the toast. See "Toast" below. Return nil when the icon file cannot be read, else t. |
| `(rary-core-set-toast-look BOARD HOVER ALPHA RISE)` | Set the hover look of the toast action, the opacity of the toast and its rise. See "Toast" below. |
| `(rary-core-set-board-title BOARD TITLE)` | Set or remove the board title pill. See "Board title and empty hint" below. Return nil when the icon file cannot be read, else t. |
| `(rary-core-set-empty-hint BOARD HINT)` | Set or remove the empty hint. See "Board title and empty hint" below. |
| `(rary-core-set-veil BOARD VEIL)` | Set or remove the veil of a screen transition. See "Transition veil" below. |
| `(rary-core-set-guide BOARD GUIDE)` | Set or remove the guide of a film: a pointer, a target frame, a click ripple, key caps and a subtitle. See "Guide" below. |
| `(rary-core-set-action-bar BOARD BAR)` | Set or remove the action bar of a node. See "Action bar" below. Return nil when an icon file cannot be read, else t. |
| `(rary-core-set-action-bar-state BOARD KEY ALPHA)` | Set the button under the pointer of the action bar (a key string, or nil) and its opacity ALPHA (0.0 to 1.0). See "Action bar" below. |
| `(rary-core-image-size FILE)` | The size `[W H]` (floats) of the image file FILE in image units (SVG user units, raster pixels), or nil when FILE cannot be read as an image (see `set-node-image` for the formats). It uses the image cache of `set-node-image`. |
| `(rary-core-set-image-label-style BOARD STYLE)` | Set the look of the labels of `"image"` nodes. See "Image labels" below. |
| `(rary-core-set-caption-style BOARD STYLE)` | Set the look of the `"caption"` nodes. See "Captions" below. |
| `(rary-core-set-hud-style BOARD OUTLINE WIDTH)` | Set the outline of the HUD texts. See "HUD" below. |
| `(rary-core-set-text-min-px BOARD PX)` | Text smaller than PX logical pixels on the screen shows as placeholder bars. PX is a number from 0 to 100, default 7. |
| `(rary-core-set-edge-side BOARD ID SIDES)` | Set the sides of edge ID. SIDES is the source side, `"left"`, `"right"`, `"top"` or `"bottom"`, or nil for the facing sides: the target gets its side that faces the anchor of the source (see "Drawing"). Or SIDES is a vector `[FROM-SIDE TO-SIDE]` of side names or nils: the source side and the target side, and a nil side faces the anchor of the other side. `put-edge` keeps the sides, `set-edges` sets all edges back to nil. An unknown ID or side, or a vector that does not have 2 elements, is an error. |
| `(rary-core-set-link BOARD LINK)` | Set the edge in creation and its target, or remove it with nil. See "Link preview" below. |
| `(rary-core-set-flow-style BOARD STYLE)` | `"dashes"` (default): the `"flow"` edges have moving dashes. `"pulse"`: a solid track at 0.3 opacity and short pulses (22 logical pixels, 3 wide, round ends, every 260 logical pixels) in the selection color that go from the source to the target at 130 logical pixels per second of the board clock. Another STYLE is an error. |
| `(rary-core-set-exact-colors BOARD FLAG)` | When FLAG is nil (default), a `"card"` with a COLOR shows a dark tone of its color in a dark theme (see "Look"). Non-nil shows the colors as they are. |
| `(rary-core-set-node-fx BOARD ID PROP VALUE)` | Set the visual effect PROP of node ID to the number VALUE. See "Effects" below. |
| `(rary-core-set-edge-fx BOARD ID PROP VALUE)` | Set the visual effect PROP of edge ID to the number VALUE. See "Effects" below. |
| `(rary-core-set-focus BOARD DIM NODE-IDS EDGE-IDS)` | Fade the nodes and edges that are not in the vectors NODE-IDS and EDGE-IDS toward the background by DIM (0.0 to 1.0). 0.0 turns the focus off. See "Effects" below. |
| `(rary-core-set-node-style BOARD ID STYLE)` | Set the card style of node ID, or remove it with nil. See "Card styles" below. Return nil when the icon file cannot be read, else t. |
| `(rary-core-set-node-highlight BOARD ID START END)` | Highlight the body characters START to END (0-based, END not included, the index space of `rary-core-text-index-at`) of node ID: their background gets 14 % of their text color (the selection color when the markup gives no color). For a link under the pointer. START nil removes the highlight. The node text is laid out again. |
| `(rary-core-set-pattern BOARD PATTERN)` | Set the background pattern: `"dots"` (default), `"grid"` (thin lines on the two axes), `"cross"` (small plus marks), `"lines"` (horizontal lines) or `"none"`. Another PATTERN is an error. See "Look". |
| `(rary-core-set-edge-color BOARD ID COLOR)` | Set the color of edge ID, or nil for the theme edge color. `put-edge` keeps it, `remove-edge` removes it, `set-edges` sets all edges back to nil. An unknown ID is an error. See "Look". |
| `(rary-core-crossfade-start BOARD CANVAS)` | Keep a copy of the pixels of the canvas image CANVAS: the last frame. The next renders paint the copy over the new frame with the opacity of `rary-core-set-crossfade`, 1.0 at the start. A copy of another size than the canvas does not draw. |
| `(rary-core-set-crossfade BOARD ALPHA)` | Set the opacity of the crossfade copy, 0.0 to 1.0. 0.0 drops the copy. |

Theme vector: `[BACKGROUND NODE-FILL NODE-BORDER TITLE TEXT EDGE SELECTION FONT]`

- The first seven elements are colors (integers, not nil).
- `FONT` is a Pango font description string, for example `"Sans 10"`. The
  title uses the semibold variant of this font (bold when the font has no
  semibold face).

## Images in the body

The body MARKUP of a `"card"`, `"text"` or `"caption"` node can have empty
elements `<img src="FILE" width="W" alt="TEXT"/>`, or `remote="HOST"` in place
of `src`. The attribute values are escaped as in the markup (`&amp;`, `&lt;`,
`&gt;`, `&quot;`). The module removes each element before Pango reads the
markup.

- An element is one character (U+FFFC) of the body text, in the index space of
  `rary-core-text-index-at` and `rary-core-set-node-highlight`. A U+FFFC of
  the text becomes U+FFFD.
- The image has a line of its own, with the full width of the text and a
  margin of 6 world units above and below it. The text after it goes below
  it. Its width is W, or the image width (SVG user units, PNG pixels), and
  never more than the text width. It keeps its proportions. It is centered,
  with corners of radius 4.
- `alt` shows as a caption below the image, centered, in a smaller font.
- FILE is an absolute file name of an image file, in a format of
  `set-node-image`. A file that cannot be
  read, and a `remote` element, show a placeholder box (64 world units high)
  with the file name or HOST and "Image not found", "Cannot read the image" or
  "Remote image". The module never reads a remote image.
- `rary-core-text-height` counts the images. A body with images that does not
  fit is cut at the node box, with no ellipsis.
- The images draw at the text zoom steps, on whole pixels, from rasters of
  the image cache. When the text shows as placeholder bars, an image is a
  plain box.
- A body without an `<img` element draws exactly as before.

## Effects

Small visual states for hover, enter and leave animations. The Elisp side
changes them at each frame of a transition (see `rary-fx.el`). A node, an
edge and a board with the default values draw exactly as without effects:
no group and no extra surface.

`(rary-core-set-node-fx BOARD ID PROP VALUE)`, PROP a string:

| PROP | Default | Range | Effect |
|---|---|---|---|
| `"scale"` | 1.0 | 0.0 to 4.0 | Scale of the node around its center. A node with a scale other than 1.0 draws in a group, as a faded node. The hit test does not change. |
| `"alpha"` | 1.0 | 0.0 to 1.0 | Opacity factor. It multiplies the opacity of `rary-core-set-node-opacity`. |
| `"lift"` | 0.0 | 0.0 to 1.0 | Hover lift: the node draws 2 logical pixels higher at 1.0, with its edges. A `"card"` gets a second, larger and softer shadow with this opacity, and its border mixes 15 % toward the title color. The hit test does not change. |
| `"ring"` | 0.0 | 0.0 to 1.0 | A thin ring (1.5 logical pixels, 3 logical pixels out of the box) in the selection color, with an opacity of 0.35 at 1.0. |
| `"port"` | 0.0 | 0.0 to 1.0 | Opacity of the port of a `"card"` or `"text"` node that is not selected. From 0.5, the hit test finds the port (`"port"` part), as on a selected node. |
| `"grow"` | 0.0 | 0.0 to 1.0 | Growth of the port: the radius is 1.4 times larger at 1.0, in the draw and in the hit test. |
| `"select"` | 1.0 | 0.0 to 1.0 | The selection look of a selected node: the opacity of the glow, of the port and of the resize handle, the border color from the normal border to the selection color, and a border width of 1 + VALUE logical pixels. |
| `"drop"` | 0.0 | 0.0 to 1.0 | Drop target: a border of 2 logical pixels in the selection color on the box, with this opacity, and a fill of the selection color with an opacity of 0.07 at 1.0. |
| `"ghost"` | 0 | any number | Non-zero: the node draws, but the hit test skips it and `rary-core-bounds` does not count it. For a node that leaves the model and fades out. |

`(rary-core-set-edge-fx BOARD ID PROP VALUE)`, PROP a string:

| PROP | Default | Range | Effect |
|---|---|---|---|
| `"width"` | 1.0 | 0.5 to 4.0 | Width factor of the stroke. The arrow head grows with its square root. Over 1.0, the label box has a border that is wider by the same factor and mixes toward the edge color (fully at 1.5). |
| `"mix"` | 0.0 | 0.0 to 1.0 | Mix of the stroke, the head, the label border and the label text toward the emphasis color: the selection color, or the title color when the selection color has less contrast with the background than the edge color. |
| `"length"` | 1.0 | 0.0 to 1.0 | The drawn part of the curve from the source (a Bezier parameter). The arrow head is at the tip of the drawn part and fades in from 0.7 to 1.0. The label has this opacity factor. 0.0 draws nothing. |
| `"alpha"` | 1.0 | 0.0 to 1.0 | Opacity factor. It multiplies the opacity of the edge (the smaller opacity of its two nodes). |

- An error for an unknown ID, an unknown PROP or a VALUE out of its range.
  The effects do not change then.
- `put-node` and `set-nodes` keep the effects and the highlight of an ID that
  stays. `remove-node` removes them. `put-edge` keeps the effects of an
  edge, `remove-edge` removes them, `set-edges` keeps the effects of an ID
  that stays.
- An edge with an effect other than the default draws alone, not in a
  group of edges.

`(rary-core-set-focus BOARD DIM NODE-IDS EDGE-IDS)`

- The nodes that are not in NODE-IDS and the edges that are not in EDGE-IDS
  draw with each color mixed with the background color by DIM: fill, border,
  text, shadow and glow opacity, edge stroke and label. On a plain
  background this is the look of an opacity of 1 - DIM, without a group for
  each node. An `"image"` node out of focus draws with the opacity factor
  1 - DIM.
- The z-order does not change.
- DIM 0.0 turns the focus off. The sets replace the sets of the last call.

`(rary-core-crossfade-start BOARD CANVAS)` and
`(rary-core-set-crossfade BOARD ALPHA)`

- Call `crossfade-start` before the board changes its look (for example a
  theme change), while the canvas still shows the last frame. The module
  keeps a copy of the canvas pixels.
- Each render paints the copy over the new frame, above all (also the HUD
  and the minimap), with the opacity ALPHA. The Elisp clock moves ALPHA from
  1.0 to 0.0. 0.0 frees the copy.
- The copy is a still picture: a pan during the crossfade moves only the
  new frame.

## Card styles

`(rary-core-set-node-style BOARD ID STYLE)`

STYLE is nil (no style) or a vector
`[SILHOUETTE OUTLINE HALO MARK ICON LABEL SURFACE PRESENCE STACK COLOR]`.
Each element is nil for "none". Only a node of kind `"card"` draws its
style. A node without a style draws exactly as before. Sizes are world
units (they grow with the zoom), lines are logical pixels (as the card
border).

- `SILHOUETTE`: `"note"` (corners of radius 2, the bottom right corner cut
  and folded: a triangle of 18 in the color mixed 22 % into the fill, no
  shadow), `"bubble-left"` and `"bubble-right"` (corners of radius 14, a
  corner of radius 4 and a tail of 16 x 12 below the card, 6 from the
  side), `"letter"` (corners of radius 4, a V flap line from the top
  corners to 8 below the middle of the top side, a fill of 7 % of the
  color above it), `"ticket"` (corners of radius 6, two half-circle
  notches of radius 9 in the middle of the left and right sides, the board
  shows in them), `"tab"` (a folder tab of 18 above the top left corner,
  with corners of radius 6, a band of 2 logical pixels in the color at its
  top and LABEL in it; 40 wide without a label; the top left corner of the
  card is square).
- `OUTLINE`: `"rail"` (a bar of 3 logical pixels in the color on the left
  side), `"dashed"` (dashes of 4 and gaps of 3 logical pixels, the border
  color mixed 65 % toward the color), `"double"` (two lines of the border
  width with the fill between them, the border color mixed 60 % toward the
  color).
- `HALO`: non-nil: a soft static glow in the color around the card (a ring
  of 1 logical pixel and a Gaussian glow out to 22 logical pixels).
- `MARK`: `"stamp"` (a round rubber stamp of 44: two rings and the icon,
  tilted by 8 degrees, at the top right over the text, the color mixed 22 %
  toward the title color, the rings with an uneven opacity of about 0.6),
  `"sticker"` (a disc of 24 over the top right corner, a ring in the
  background color, the color 12 % darker, a white icon), `"badge"` (a pill
  of 18 high on the top side at the left, with LABEL, or the icon without a
  label), `"watermark"` (the icon at 9 % opacity, 12 % in a dark theme, in
  the bottom right part of the card, under the text, as high as 0.75 of the
  card).
- `ICON`: the absolute file name of the icon of the mark, an image file
  read as in `set-node-image` (same cache). The module paints its alpha in
  the color of the mark, with thicker lines for the small marks.
- `LABEL`: a string or nil, the text of a badge and of a tab, in the theme
  font at 0.8 of its size.
- `SURFACE`: `"tint"` (the fill mixed 8 % toward the color, 10 % in a dark
  theme), `"lined"` (a line of 1 logical pixel at 30 % of the color above
  each line of the body, and one under the title), `"grid"` (lines every
  12 at 13 % of the color, 9 % in a dark theme), `"hatched"` (lines at 45
  degrees, 1.5 wide every 8, at 24 % of the color, 13 % in a dark theme),
  `"striped"` (the fill 2.5 % toward the title color, lines at -45
  degrees, 1 wide every 6, at 7 % of the title color). The line textures
  come from a tile of whole pixels: their period is rounded to a pixel.
- `PRESENCE`: `"faded"` (the colors of the card mix 45 % toward the
  background, as the focus fade: the look of an opacity of 0.55 on a
  plain background, without a group; no halo; the mark keeps its
  colors), `"struck"` (a line of 1.5 logical pixels through the title, the
  title color mixed 45 % toward the fill), `"raised"` (the shadow of a
  lifted card at full opacity, see the `"lift"` effect), `"flat"` (no
  shadow).
- `STACK`: an integer: 2 or more draws two sheets behind the card, moved by
  4 and 8 down and to the right, with the fill, the border and the shadow
  of the card. A smaller number draws no sheet. A negative number is an
  error.
- `COLOR`: the color of the style. Nil: a tone of the node color (the tone
  of an edge color, see "Look"), or the selection color without a node
  color. The focus fades it as the other colors.

Zoom: under a user zoom of 0.4 (ZOOM over the pixel scale), the halo, the
lined, grid, hatched and striped textures and the watermark do not draw.
The silhouette, the outline, the tint and the marks stay. A stamp keeps
at least 24 logical pixels on the screen, a sticker 22 and the height of
a badge 16: under these sizes the mark grows on the card. The stamp moves
up to the middle of the card height on a small card.

Rules:

- An unknown name, a vector of another length or an unknown ID is an
  error. The style does not change then.
- `put-node`, `move-node`, `raise-node`, `set-node-box` and `set-nodes`
  keep the style of an ID that stays. `remove-node` removes it.
- The hit test, `rary-core-bounds` and the minimap do not use the style.
- The partial redraw adds the reach of the style out of the node box (the
  halo, the sheets, the tab, the tail, the sticker and the badge) to the
  box of the node.

## Images

`(rary-core-set-node-image BOARD ID FILE TINT FLIP)`

- `FILE`: the absolute path of an image file, or nil to remove the image. A
  `.svg` file is read as SVG and a `.png` file as PNG. A file with another
  extension (JPEG, GIF, WebP) is read with gdk-pixbuf, which the module
  opens with `dlopen` (a GTK Emacs has it loaded): its loaders give the
  formats, and a GIF gives its first frame. Without gdk-pixbuf, such a file
  cannot be read. The SVG
  text, fonts and raster images in an SVG are not drawn.
- `TINT`: a color or nil. With a color, the alpha of the image is filled with
  this color. With nil, the image keeps its colors.
- `FLIP`: non-nil draws a horizontal mirror of the image.
- Return t when the file is read and parsed, nil when it is not (or when FILE
  is nil). An unknown ID is an error.
- The image is a part of the node. `put-node`, `move-node` and `raise-node`
  keep it. `set-nodes` keeps the image of an ID that stays. `remove-node`
  removes it.
- Only a node of kind `"image"` draws its image. A node of another kind keeps
  the image and does not draw it.
- The module keeps the parsed files of the process by path, so two nodes with
  the same file share it. A call reads the file again when its modification
  time changed. The drawn nodes keep the image of their last call. The cache
  drops all its files at 128 files or 32 M PNG pixels: the nodes keep the
  images that they show, and the next call reads the file again.

`(rary-core-set-node-frames BOARD ID FILES FPS PHASE)`

- `FILES`: a vector of absolute paths of `.svg` or `.png` files, read as
  in `set-node-image` (same cache). A file that cannot be read is not in
  the animation. An empty vector removes the animation: the node draws
  the image of `set-node-image` again.
- `FPS`: images per second, a number more than 0 and at most 30.
- `PHASE`: a clock offset in seconds, a finite number. Two nodes with the
  same files and other phases do not show the same frame.
- The node draws the frame floor((T + PHASE) x FPS) mod N, with T the
  board clock of `rary-core-set-time` and N the count of the files that
  were read. The TINT and the FLIP of `set-node-image` apply to the
  frames (no tint and no flip without a call). The opacity, the effects,
  the focus, the label and the halo are those of a still image.
- Return t when all files are read, else nil. An unknown ID, a bad FPS or
  a bad PHASE is an error.
- `put-node`, `move-node`, `raise-node` and `set-nodes` keep the frames,
  as the image. `remove-node` removes them.
- Each render sets the answer of `rary-core-animated-visible-p`. The
  Elisp clock uses it to draw only when an animated node can show.
- The rasters of the SVG frames use the raster cache of the images. The
  cache keeps at most 1024 rasters and 16 M pixels; the frames of all
  the animated nodes in the view must stay under these limits, else each
  frame makes the rasters again.

## Image labels

`(rary-core-set-image-label-style BOARD STYLE)`

- STYLE: a vector `[MODE COLOR OUTLINE SIZE]` or `[MODE COLOR OUTLINE SIZE
  SCREEN]`.
- `MODE`: `"pill"` (default) or `"text"`. `"pill"` is the look of an edge
  label (see "Look"). `"text"` is the TITLE in the semibold variant of the
  theme font, with no pill.
- `COLOR`: the text color, or nil for the theme title color.
- `OUTLINE`: the color of an outline of 2 logical pixels around the
  glyphs (the zoom does not change it), or nil for no outline.
- `SIZE`: the font size in points (more than 0, at most 1000), or nil for
  the size of the theme font. The label follows the zoom, as in the
  `"pill"` mode, and shows as a bar under the size of
  `rary-core-set-text-min-px`.
- `SCREEN`: nil (default) or another value for a label with a constant
  size on the screen. SIZE (or the size of the theme font) is then in
  points on the screen (logical points times the pixel scale): the zoom
  does not change it, and the label always shows as text (the threshold of
  `rary-core-set-text-min-px` does not apply). The label is centered below
  the node, 4 + 2 logical pixels under its bottom, and it ends with an
  ellipsis after max(W, 160) logical pixels. The pill of the `"pill"` mode
  has the same constant size. SCREEN applies to the two modes.
- COLOR, OUTLINE and SIZE apply only to the `"text"` mode.
- In the `"text"` mode, the label of a selected node keeps COLOR: the halo
  on the ground shows the selection.
- An error for an unknown MODE, a bad vector length or a bad SIZE. The
  style does not change then.

## Captions

`(rary-core-set-caption-style BOARD STYLE)`

- STYLE: a vector `[SCREEN]`.
- `SCREEN`: nil (default): the text of a caption follows the zoom. Another
  value: the text sizes of the MARKUP of all `"caption"` nodes are in
  points on the screen (logical points times the pixel scale), the zoom
  does not change them, and the text always shows (the threshold of
  `rary-core-set-text-min-px` does not apply). The MARKUP wraps at W
  logical pixels. The text block stays centered on the middle of the box
  of the node.
- An error for a bad vector length. The style does not change then.

## Backdrop

`(rary-core-set-backdrop BOARD RECTS)`

- RECTS: a vector of `[X0 Y0 X1 Y1 TOP BOTTOM]`. Each rectangle is in world
  coordinates, filled with a vertical gradient from the color TOP (at Y0) to
  the color BOTTOM (at Y1). The same color gives a plain fill. The
  coordinates can be very large (for example +-1e6) for "infinite" bands.
- The rectangles draw in order, on the background color, below the edges and
  the nodes. The sides of a rectangle are on whole pixels, so two rectangles
  with a common side have no seam.
- When RECTS is not empty, the background dots are not drawn. An empty
  vector removes the backdrop, and the dots come back.
- The minimap and `rary-core-bounds` do not use the backdrop.

## HUD

`(rary-core-set-hud BOARD ITEMS)`

- ITEMS: a vector of `[TEXT FX PY ALIGN SIZE COLOR]` or
  `[TEXT FX PY ALIGN SIZE COLOR IMAGE]`. Each item is a text at a fixed place
  on the canvas. The view and the zoom do not move it.
- `IMAGE`: a file name or nil. With a file name, the item is that image in
  its own colors in place of TEXT: it fits in a square of SIZE logical pixels
  with its proportions, on whole pixels (a raster of the image cache, sharp
  at all scales), with no outline. FX, PY and ALIGN place its box as the box
  of a text. A file that cannot be read shows nothing. An image item that
  does not change does not draw again (it is equal while the file load is
  the same).
- `FX`: the anchor x, a fraction from 0.0 to 1.0 of the canvas width.
- `PY`: logical pixels from the top of the canvas to the top of the text.
  A negative PY is from the bottom of the canvas to the bottom of the text.
- `ALIGN`: `"left"`, `"center"` or `"right"`: the left side, the middle or
  the right side of the text is on the anchor.
- `SIZE`: the font size in logical points (a number, 0 to 1000). The font is
  the semibold variant of the theme font family.
- `COLOR`: a color, or nil for the theme title color.
- The text has an outline of 3 logical pixels in the background color, so it
  stays readable on the scene. The HUD draws above all, but below the
  minimap and the toolbar.

`(rary-core-set-hud-style BOARD OUTLINE WIDTH)`

- `OUTLINE`: the outline color of all HUD texts, or nil for no outline.
- `WIDTH`: the outline width in logical pixels, from 0 to 100, or nil
  for 3. 0 draws no outline.
- There is no call to go back to the background color of the theme: give
  that color.

## Decor

`(rary-core-set-decor BOARD ITEMS)`

- ITEMS: a vector of `[LAYER KIND COORDS FILL PARALLAX OP]`. The items draw
  in order. They have no hit test and no selection. An empty vector removes
  the decor.
- `LAYER`: `"back"` draws after the backdrop, below the edges and the nodes.
  `"front"` draws above the nodes, below the overlay, the popover, the HUD
  and the minimap.
- `KIND` and `COORDS` (a vector of numbers, world units):

  | KIND | COORDS |
  |---|---|
  | `"rect"` | `[X0 Y0 X1 Y1 R]`, R is the corner radius (0 for square corners). |
  | `"ellipse"` | `[CX CY RX RY]` |
  | `"path"` | `[X0 Y0 X1 Y1 X2 Y2 ...]`, a closed polygon of 3 points or more. |
  | `"line"` | `[X0 Y0 X1 Y1 WIDTH]`, WIDTH in logical pixels (the zoom does not change it). |

- `FILL`, a vector:

  | FILL | Meaning |
  |---|---|
  | `[COLOR ALPHA]` | A plain fill. |
  | `["linear" X0 Y0 X1 Y1 COLOR0 ALPHA0 COLOR1 ALPHA1]` | A gradient from COLOR0 at the world point X0, Y0 to COLOR1 at X1, Y1. |
  | `["radial" CX CY R COLOR0 ALPHA0 COLOR1 ALPHA1]` | A gradient from COLOR0 at the center CX, CY to COLOR1 at the radius R (world units, more than 0). |

  COLOR is `#xRRGGBB`, ALPHA a number from 0.0 to 1.0. Outside the two
  points of a gradient, the fill has the color of the nearer end.
- `PARALLAX`: a number from 0.0 to 1.0. The item moves VIEW-X * (1 -
  PARALLAX) world units more in x, and the gradient moves with it. 1.0
  follows the world. 0.5 moves at half the speed of the world when the view
  moves in x (a far hill). 0.0 stays at the same x on the canvas. The zoom
  and y do not change.
- `OP`: `"over"` (a normal fill) or `"saturation"` (the Cairo operator HSL
  saturation: the pixels below get the saturation of the item). A gray item
  with `"saturation"` in the `"front"` layer makes a part of the scene gray
  (for example the past on a time line). A gray `"rect"` with R 0 and a
  plain fill uses a fast path (about 1.3 ms for 1 M pixels). Other items
  with `"saturation"` use the float path of pixman, about 40 ms for a full
  HD canvas: keep them small.
- An error for: an unknown LAYER, KIND, OP or gradient type, a bad length of
  COORDS or FILL, a coordinate that is not finite, a negative radius or
  width, an ALPHA or a PARALLAX out of 0.0 to 1.0. No item changes then.
- A rectangle and a line are cut to the view, so they can have very large
  coordinates (for example +-1e6). Keep the points of an ellipse and a path
  in +-1e5 world units: Cairo has a coordinate limit of about 8 M pixels.
- An item outside the view (its bounding box after the parallax) does not
  draw.
- The items of one LAYER with the same PARALLAX that follow each other
  (without a `"saturation"` item between them) are a run. Each run draws at
  its view rounded to a whole pixel: PARALLAX * VIEW-X and VIEW-Y. From the
  second frame with the same decor, zoom, canvas size and pixel scale, a run
  draws once into an image with a margin of a quarter of the canvas on each
  side, and each frame copies the image. When the view leaves the margin,
  the image moves and only the new strip draws. A `"saturation"` item draws
  at each frame, after the runs before it. The images of all runs use at
  most 6 canvases of pixels; a run that does not fit draws at each frame.
  The pixels are the same as without the image, with a difference of 2 or
  less on each channel (and up to 8 on some edge pixels, as for a change of
  the canvas size).

## Popover

`(rary-core-set-popover BOARD POPOVER)`

- POPOVER: nil (remove the popover) or `[NODE-ID TITLE SUBTITLE ACCENT BUTTONS]`.
- `TITLE`, `SUBTITLE`: strings. An empty string shows no line.
- `ACCENT`: a color (not nil), for the bar at the left.
- `BUTTONS`: a vector of `[KEY ICON-FILE]` or `[KEY ICON-FILE TIP]`. KEY
  is a non-empty string. ICON-FILE is the absolute name of an SVG or PNG
  file. It draws in the text color of the theme (the cache of node images
  keeps it). A file that cannot be read gives a button without an icon,
  and the function returns nil. TIP is the text of the tip of the button,
  `""` (and a button of 2 elements) shows no tip. Another length is an
  error.
- The popover has a constant size on the canvas (logical pixels times the
  pixel scale). It is a rounded card (radius 10) in the node fill color of
  the theme, with a soft shadow, a thin border, and a tip that points to the
  middle of the node. Its bottom is 10 logical pixels above the top of the
  node. When there is no room above the node in the canvas, the popover is
  below the node and the tip points up. It stays in the canvas in x.
- Content: an accent bar of 4 logical pixels at the left, TITLE on one line
  in the semibold font of the theme, SUBTITLE below it in the text color
  (each line ends with an ellipsis after 320 logical pixels), then the
  buttons at the right: rounded squares of 28 logical pixels with an icon of
  16 logical pixels.
- The popover draws above the nodes, the front decor and the overlay, below
  the HUD and the minimap. No popover draws when NODE-ID is not a node, or
  when the node is not in the view.

`(rary-core-set-popover-hover BOARD KEY)`

- The button KEY gets a stronger fill (the node fill mixed 16 % toward the
  title color, 7 % without the hover) and its TIP, in the tip look of the
  toolbar (see `rary-core-set-toolbar-hover`). The tip is 8 logical pixels
  below the popover and its point, centered on the button, or above the
  popover when there is no room below it in the canvas. It stays in the
  canvas. The tip is not a part of the popover for the hit test.
- A KEY that is not a button, or nil, shows no hover look. The key stays
  when `set-popover` changes the popover.

## Toolbar

`(rary-core-set-toolbar BOARD TOOLBAR)`

- TOOLBAR: nil (remove the toolbar) or `[PLACE BUTTONS]`.
- `PLACE`: `"top-left"`, `"top-right"`, `"bottom-left"`, `"bottom-right"`,
  `"top"` or `"bottom"` (centered in x) for a row of buttons, `"left"` or
  `"right"` (centered in y) for a column. Another PLACE is an error.
- `BUTTONS`: a vector of `[KEY ICON-FILE TIP STATE BADGE PROGRESS]` or
  `[KEY ICON-FILE TIP STATE BADGE PROGRESS COLOR SPIN]`, in order along
  the bar. COLOR and SPIN are optional.

  | Element | Value |
  |---|---|
  | `KEY` | A string. `""` is a separator: a thin line, and the other elements are not used. |
  | `ICON-FILE` | The absolute name of an SVG or PNG file, or nil for no icon. It draws in the text color of the theme (the cache of node images keeps it). A file that cannot be read gives a button without an icon, and the function returns nil. |
  | `TIP` | The text of the tip, for example `"Calendar (j)"`. `""` shows no tip. |
  | `STATE` | `"normal"`, `"on"` (a pressed button: a light fill of the selection color) or `"off"` (the icon in a gray, no hover look, not a button for the hit test). Another STATE is an error. |
  | `BADGE` | A short string in a pill of the selection color (or COLOR) at the top right of the button, or `""` for no badge. The text is white when it has a contrast of 3 with the pill, else dark. |
  | `PROGRESS` | nil, or a number from 0 to 1: a ring around the icon. The track is a light gray, the part from the top, clockwise, is in the selection color (or COLOR). Another number is an error. |
  | `COLOR` | Optional. nil, or an integer #xRRGGBB: the color of the ring arc and of the badge pill in place of the selection color. The track does not change. |
  | `SPIN` | Optional. nil, or non-nil: the track and an arc of a quarter turn that turns clockwise around the icon, one turn per second of the board clock (`rary-core-set-time`): the start of the arc is at the fraction of the clock in seconds. PROGRESS is not used. The icon has the ring size. The client changes the clock to turn the arc. A partial render draws the toolbar again at each frame, so a spin alone redraws only the toolbar. |

- An error (bad length, bad PLACE, STATE or PROGRESS) does not change the
  toolbar.
- The toolbar has a constant size on the canvas (logical pixels times the
  pixel scale). It is a pill in the node fill color of the theme, with a
  soft shadow and a thin border (the look of the popover), 8 logical pixels
  from the sides of the canvas. A button is a disc of 36 logical pixels with
  an icon of 20 (16 in a progress ring or a spin), with 4 logical pixels between the
  buttons and the side of the bar and 2 between two buttons. A separator
  takes 9 logical pixels.
- The toolbar draws above all (the popover, the HUD and the minimap
  included), below the crossfade copy.

`(rary-core-set-toolbar-hover BOARD KEY)`

- The button KEY that is not `"off"` gets a fill (the node fill mixed 10 %
  toward the title color, 26 % toward the selection color for a button
  `"on"`) and its TIP. The tip is a rounded card in the look of the popover,
  with the TIP on one line in the theme font (an ellipsis after 320 logical
  pixels). It is 8 logical pixels below a bar at the top (above it when
  there is no room below and room above), above a bar at the bottom, and
  at the side of a bar at the left or the right, centered on the button,
  and it stays in the canvas.
- A KEY that is not a button, or nil, shows no hover look. The key stays
  when `set-toolbar` changes the buttons.

## Action bar

`(rary-core-set-action-bar BOARD BAR)`

- BAR: nil (remove the bar) or `[NODE-ID BUTTONS]`. BUTTONS is a vector of
  `[KEY ICON-FILE TIP STATE BADGE PROGRESS]` (or with COLOR and SPIN), as
  for `set-toolbar`.
- The bar has the look of the toolbar, smaller: a pill with buttons of 30
  logical pixels, icons of 18, 3 logical pixels between the buttons and the
  side of the bar and 2 between two buttons. It has a constant size on the
  canvas.
- Its right side is on the right side of the node, 10 logical pixels above
  the node. When there is no room above the node (4 logical pixels from the
  top of the canvas), the bar goes in the node, 6 logical pixels from its
  top and right sides. It stays in the canvas, and it draws only when the
  node is in the view.
- A new bar has the opacity 0.0: it does not draw and it is not hit.
- The bar draws above the popover, below the HUD, the minimap and the
  toolbar.

`(rary-core-set-action-bar-state BOARD KEY ALPHA)`

- The button KEY gets the hover look and the tip of a toolbar button. The
  tip is above a bar above the node, below a bar in the node.
- ALPHA from 0.0 to 1.0 is the opacity of the bar. Below 1.0 the bar also
  draws `(1 - ALPHA) * 4` logical pixels lower: it rises as it fades in.
- Without an action bar, the call does nothing.

## Panel

`(rary-core-set-panel BOARD PANEL)`

- PANEL: nil (remove the panel) or
  `[TITLE SUBTITLE ICON WIDTH ANCHOR SECTIONS BUTTONS FOOTER FOCUS COLUMNS COLORS BANNER]`
  (COLUMNS, COLORS and BANNER are optional; COLORS needs COLUMNS and BANNER
  needs COLORS, which can be nil).

  | Element | Value |
  |---|---|
  | `TITLE` | A string, in the semibold font, 1.15 times the theme font size. |
  | `SUBTITLE`, `FOOTER` | A string or nil: the dim text below the title, the dim text at the bottom left. |
  | `ICON` | The absolute name of an SVG or PNG file, or nil. It draws in the title color, 20 logical pixels. A file that cannot be read gives no icon, and the function returns nil. |
  | `COLORS` | Non-nil: ICON draws in the colors of its image (SVG, PNG, JPEG or GIF), centered in its square of 20 logical pixels with its proportions, not in the title color. |
  | `WIDTH` | Logical pixels, 120 to 2000. |
  | `ANCHOR` | nil: centered on the canvas, with a scrim on the board. A node ID: 10 logical pixels above the node, else below it, else at its right or its left side; no scrim, and no panel when the node is unknown or out of the view. |
  | `SECTIONS` | A vector of `[LABEL ITEMS]` or `[LABEL ITEMS COLUMN]`. LABEL is a string or nil, ITEMS a vector of items (below), COLUMN the index of its column, from 0 (default 0; an index past the last column is the last column). |
  | `BUTTONS` | A vector of `[LABEL HINT PRIMARY]`: a string, a string or nil (a dim text after the label), and non-nil for the button in the selection color. |
  | `FOCUS` | The index of the focused item (all items of all sections, in order), or nil. |
  | `COLUMNS` | nil, or a vector of column widths in logical pixels (60 to 2000), left to right. The sections go in their column, the columns are 28 logical pixels apart, and they give the panel width in place of WIDTH. The body ends at the bottom of the tallest column. |
  | `BANNER` | nil, or `[SVG HEIGHT]`: a large image at the top of the panel. SVG is the text of an SVG document (a string, not a file name), drawn in its own colors. HEIGHT is its height in logical pixels, 16 to 400. Its width follows the proportions of the SVG; when that width is more than the panel width less 2 x 20, the image gets smaller to fit. The banner is centered on the panel, 18 logical pixels from its top, and the header starts 12 logical pixels below it. With a banner, the title and the subtitle are centered, and ICON does not draw. An SVG that cannot be read does not draw (its HEIGHT stays empty), and the function returns nil. |

  | Item | Elements |
  |---|---|
  | `["choice" ROWS SELECTED SCROLL RADIO]` | ROWS: a vector of `[TITLE DETAIL ICON BADGE DISABLED COLOR]` or `[TITLE DETAIL ICON BADGE DISABLED COLOR IMAGE]` (DETAIL and BADGE strings, `""` for none; COLOR an integer #xRRGGBB or nil: a filled dot of that color in the place of ICON when ICON is nil, with a rim mixed toward the title color until it has a contrast of 3 with the panel fill; IMAGE a file name or nil: a square thumbnail of 24 logical pixels in the colors of the image, centered with its proportions, in the place of ICON and COLOR; a file that cannot be read shows an empty box with a thin border). When a row has an ICON, a COLOR or an IMAGE, the titles of all rows of the item start after its place. SELECTED: a row index or nil. SCROLL: the first row that shows; 12 rows show at most. RADIO (optional, default t): nil for the rows of a menu, with no radio mark and no fill for the selected row; the focus ring stays. |
  | `["chips" OPTIONS SELECTED]` | OPTIONS: a vector of `[LABEL DISABLED COLOR]`, `[LABEL DISABLED COLOR ICON SAMPLE]` or `[LABEL DISABLED COLOR ICON SAMPLE IMAGE]`; COLOR, an integer #xRRGGBB or nil, draws a dot before LABEL, or a swatch when LABEL is empty. ICON, a file name or nil, draws a 16 pixel icon in the ink of the label before it, or an icon segment when LABEL is empty. SAMPLE (below) or nil: when an option has a SAMPLE, the item is a grid of tiles of the same width (72 logical pixels at least, the widest label plus 12 at most the column width), 48 high, with the label under each tile; a tile draws its card with the text as bars, and the selected tile has a border of 2 pixels in the selection color. IMAGE, a file name or nil, also makes the item a grid of tiles: the tile draws the image in its own colors, centered with its proportions in the tile less a margin of 6, in place of the card of SAMPLE; a file that cannot be read shows an empty box with a thin border. A disabled tile or thumbnail has an opacity of 0.45. SELECTED: an index or nil. |
  | `["preview" SAMPLE HEIGHT]` | The card of SAMPLE on the background of the board (with its pattern), HEIGHT logical pixels high (20 to 2000) and as wide as the column, at the zoom that fits the card and its style with a margin of 14 (1 at most), with a thin border. |
  | `["buttons" BUTTONS]` | BUTTONS: a vector of `[LABEL HINT ICON DISABLED]`, small buttons 30 logical pixels high on as many rows as they need. HINT, a string (`""` for none), shows dim after LABEL. A disabled button has no hit. |
  | `["toggle" LABEL DETAIL ON]` | A switch: ON non-nil is on. |
  | `["field" LABEL VALUE PLACEHOLDER DETAIL CARET ERROR]` | A one-line text box, 34 logical pixels high, with LABEL above it and DETAIL (small, dim) below it; `""` for none. ERROR (`""` for none) shows in place of DETAIL, in the danger color: the red `#dc2626` mixed toward the title color until its contrast with the panel fill is 4.5 or more. The box border, and the focus ring of the box, then have the danger color. VALUE shows in the box, with an ellipsis when it is too long; PLACEHOLDER shows dim while VALUE is `""`. CARET: nil, or the character index (0 or more, clamped to the end) of a thin caret in the title color: during an edit. The text then has no ellipsis and moves left so that the caret shows; the box clips it. The focus ring is on the box edge. |
  | `["text" TEXT FACE]` | FACE `"dim"`, `"normal"` or `"code"` (mono font, a fill, 6 lines at most). |
  | `["keys" ROWS]` | ROWS: a vector of `[KEY DESCRIPTION]`. |
  | `["calendar" TITLE NAMES DAYS]` | A month. A header of 32 logical pixels: TITLE (the month and the year) in the semibold font, centered, between two buttons of 28 logical pixels with `‹` and `›` at the sides (a light fill under the pointer). Then NAMES, a vector of 7 strings (small, dim), centered in 7 columns of the column width, and a grid of 6 rows of 36 logical pixels. DAYS: a vector of 42 `[LABEL OUT SELECTED TODAY MARK]`, row by row: the LABEL (a string, small, centered in a disc of 28 logical pixels at most), OUT non-nil for a pale day (the dim ink), SELECTED non-nil for a full disc in the selection color with the label in a readable ink on it, TODAY non-nil for a ring of 1.5 logical pixels in the selection color (inside the disc in the label ink on a selected day) and a semibold label, MARK non-nil for a dot of 3.5 logical pixels under the label. A hovered day has a border of 1 logical pixel, the border color mixed half toward the text color (the hover look of a tile). The focus ring is around the selected day, else around the grid. Elisp computes the dates: a new month (the `month` action of `rary-show-panel`) is a new panel vector. |

- SAMPLE: `[NODE STYLE]` or `[NODE STYLE THEME PATTERN]`, a node vector
  as in `rary-core-put-node` (its W and H give the size of the card, more
  than 0) and a style vector as in `rary-core-set-node-style` or nil.
  THEME, a theme vector as in `rary-core-set-theme`, and PATTERN, a
  pattern name as in `rary-core-set-pattern`, give the sample a look of
  its own; nil is the theme or the pattern of the board. A scene of one
  node draws it, with that theme and pattern and the pixel scale of the
  board: the same code as the nodes. The images stay in a cache of 256
  images at most, keyed by the sample, the size, the theme, the pattern
  and the scale.
- `rary-core-hit` gives `["panel" "action" N I]` on the button I of the
  buttons item N, `["panel" "chip" N I]` on a tile, `["panel" "day" N I]`
  on the day I (0 to 41) of the calendar item N, and `["panel" "nav" N I]`
  on its button I (0 the previous month, 1 the next month), and
  `["panel" "banner" 0 0]` on the banner. A hover of the banner does not
  change its look.
- An error (a bad length, kind, face, index or width) does not change the
  panel.
- The panel has a constant size on the canvas (logical pixels times the pixel
  scale), except a panel that is wider than the canvas with its margins (24
  logical pixels, 16 when anchored): it draws at the scale that fits the
  canvas width, half of the pixel scale at least, and its hits follow. The text uses the font family "Sans" at the size of the theme font,
  and "Monospace" for the code and the key caps. It draws above all, the
  toolbar included. While a panel shows, the client does not send a toolbar
  hover, so no toolbar tip shows over it.
- A partial frame draws the panel only when it, its hover, its fade, its
  scroll or its place changed, or when a change of the board under it is in
  the frame. A change of the scrim opacity draws the whole board.
- Height: a centered panel is never taller than the canvas less 24 logical
  pixels at the top and the bottom, an anchored panel less 16. The header
  (banner, icon, title, subtitle) and the footer (footer text, buttons) keep their
  place; the body (the sections) shows in the room between them (80 logical
  pixels at least) and scrolls. Each frame computes the room again, so a
  canvas resize changes it.

`(rary-core-set-panel-banner BOARD SVG)`

- Replace the image of the banner with the SVG document SVG (a string): for
  the images of an animation. The banner keeps its HEIGHT, and the rest of the
  panel (focus, scroll, hover) does not change. Each call parses SVG into a
  new image; the rasters of the image that goes leave the image cache, so the
  cache does not grow with the images of an animation. A partial frame then
  draws the panel again.
- An error when the board has no panel or the panel has no banner. Return
  nil when SVG cannot be read (the banner does not draw), else t.

`(rary-core-set-panel-scroll BOARD SCROLL BAR)`

- SCROLL: the body scroll in logical pixels, 0 or more. The draw clamps it
  to the content and rounds it to whole pixels. BAR: the opacity of the
  scroll bar, 0.0 to 1.0. A new panel keeps both; a new board has 0.0 and
  0.0.
- While the body has more content than room: a line below the header and a
  soft fade of 12 logical pixels at an edge with more content past it (both
  grow with the first 12 pixels of scroll), and a thumb of 4 logical pixels
  at the right side of the body at opacity BAR. The parts of the body out of
  view get no hit, and a part at an edge gets a hit only on its visible part.

`(rary-core-panel-body BOARD)`

- Return `[VIEW CONTENT FOCUS-TOP FOCUS-BOTTOM]` in logical pixels: the body
  height in view on the canvas of the last frame, the content height (the
  largest scroll is CONTENT - VIEW), and the span of the focused item from
  the content top (with its section label when it is the first item of the
  section; for a choice list, the focused row). FOCUS-TOP and FOCUS-BOTTOM
  are nil without a focus. Return nil without a panel or before the first
  frame of the board.

`(rary-core-set-panel-hover BOARD HOVER)`

- HOVER `[PART N I]` with PART `"row"`, `"chip"`, `"toggle"`, `"field"`
  (a darker border), `"button"`, `"action"`, `"day"` or `"nav"` gives that
  part a hover look. nil: none.

`(rary-core-set-panel-fade BOARD ALPHA RISE)`

- The panel draws with the opacity ALPHA, RISE logical pixels below its
  place, and the scrim with ALPHA times its opacity (0.24 in a light theme,
  0.45 in a dark theme). At 0.0 there is no panel and no hit. A new board
  has 1.0 and 0.0.

## Toast

`(rary-core-set-toast BOARD TOAST)`

- TOAST: nil (remove the toast), `[TEXT ICON ACTION HINT]` or
  `[TEXT ICON ACTION HINT COLORS]`: a string, an icon file or nil (16 logical
  pixels, in the ink color), and two strings or nil (`""` is none): the label
  of a text button at the right and a dim text after it. COLORS non-nil draws
  ICON in the colors of its image, centered in its square with its
  proportions.
- A one-line box of 40 logical pixels, 480 wide at most (the text gets an
  ellipsis), centered in x, 24 logical pixels above the bottom of the canvas,
  or 12 above the minimap when the minimap shows and the toast would meet it.
  It draws above all, the panel included. The surface is the title color of
  the theme and the ink the fill color (an inverse surface), with the panel
  shadow and a radius of 10. The action is semibold in the selection color,
  mixed toward the ink until its contrast with the surface is 4.5 or more.
- A partial frame draws the toast only when it, its hover, its opacity or
  its rise changed, or when a change of the board under it is in the frame:
  a toast frame does not draw the panel or the board again.

`(rary-core-set-toast-look BOARD HOVER ALPHA RISE)`

- HOVER non-nil: the action gets a fill. ALPHA: the opacity of the toast,
  0.0 to 1.0 (at 0.0 no draw and no hit). RISE: the toast draws RISE logical
  pixels lower (-100 to 100). A new board has nil, 1.0 and 0.0.

## Board title and empty hint

`(rary-core-set-board-title BOARD TITLE)`

- TITLE: nil or `[TITLE SUBTITLE ICON HOVER]`: two strings (SUBTITLE nil or
  `""` for none), an icon file or nil, and HOVER non-nil for the hover look.
- A pill of 44 logical pixels in the look of the toolbar, 8 logical pixels
  from the top left corner, at the right of a toolbar at the top left. The
  title has an ellipsis after 360 logical pixels, and the pill ends before a
  toolbar in the same row. It draws above the HUD, below the minimap and the
  toolbar.

`(rary-core-set-empty-hint BOARD HINT)`

- HINT: nil or `[TITLE TEXT KEYS ALPHA]`: TITLE in the semibold font at 20
  points, TEXT dim, wrapped at 420 logical pixels and centered, KEYS a
  vector of `[KEY LABEL]` in one row of key caps, ALPHA the opacity (0.0 to
  1.0). The block is centered in x, its middle at 46 % of the canvas height.
  The module draws it whatever the node count: the client sends it only for
  an empty board.

## Transition veil

`(rary-core-set-veil BOARD VEIL)`

- VEIL: nil (no veil) or `[COLOR ALPHA RADIUS CX CY]`. COLOR is an integer
  #xRRGGBB, ALPHA the opacity of the veil (0.0 to 1.0). RADIUS nil: a
  uniform veil. RADIUS 0.0 to 1.0: the veil has a round hole, and 1.0 is the
  distance from the center of the hole to the farthest corner of the canvas
  (the hole then shows all the canvas). CX and CY: the center of the hole in
  canvas pixels, or nil for the canvas center.
- The veil draws above the scene, the front decor, the popover, the action
  bar, the HUD, the board title, the minimap and the toolbar, and below the
  panel (with its scrim) and the toast.
- A change of the veil draws a full frame (see "Partial redraw"). Without a
  veil, the frame draws nothing more.
- A bad length, opacity or radius is an error and does not change the veil.
  `rary-run-transition` in Elisp animates it.

## Guide

`(rary-core-set-guide BOARD GUIDE)`

The guide shows the gestures of a demo film. `rary-guide.el` animates it.

- GUIDE: nil (no guide) or `[POINTER RIPPLE FRAME TEXT KEYS PRESS BOTTOM PROGRESS]`.
  All points and boxes are canvas pixels, as `rary-core-render` draws them
  (not world units).
  - POINTER: nil or `[X Y PRESS]`. A mouse pointer (a white arrow with a
    dark border and a soft shadow) with its tip at X, Y. PRESS, 0.0 (up) to
    1.0 (down), makes the arrow up to 15 % smaller around its tip and shows a
    small disc of the selection color under the tip.
  - RIPPLE: nil or `[X Y PHASE]`. A ring of the selection color on X, Y. Its
    radius goes from 6 to 30 logical pixels and it fades out as PHASE goes
    from 0.0 to 1.0. PHASE 1.0 draws nothing.
  - FRAME: nil or `[X0 Y0 X1 Y1 ALPHA]`. A rounded box 6 logical pixels out
    of the box X0 Y0 X1 Y1, a line of 2 logical pixels in the selection
    color with a soft halo, at the opacity ALPHA (0.0 to 1.0).
  - TEXT: nil or a string, the subtitle.
  - KEYS: a vector of strings, one key cap for each (for example
    `["C-x" "s"]`), at the left of the subtitle.
  - PRESS: 0.0 (up) to 1.0 (down), the press of the key caps.
  - BOTTOM: logical pixels from the canvas bottom to the bottom of the
    subtitle.
  - PROGRESS: nil or `[STEP COUNT PAUSED HINT]`, the progress of the film.
    STEP and COUNT are integers with 1 <= STEP <= COUNT. PAUSED is nil (the
    film plays) or non-nil (the film is in pause). HINT is nil or a string,
    for example the keys of the film.
- The subtitle is a pill at the bottom center of the canvas: the key caps,
  then TEXT, in the background color of the theme at 92 % opacity, with a
  border and a shadow. The text is the "Sans" family at 1.5 times the size
  of the theme font. The pill is at most 70 % of the canvas wide; a long
  text wraps. Without TEXT, KEYS and PROGRESS, no pill shows.
- With PROGRESS, the pill has a foot line below the text, at 0.8 times the
  size of the text: a glyph that the module draws (two bars when the film
  plays, a triangle in pause), then "STEP / COUNT" in the title color, then
  HINT in the text color of the theme (an ellipsis cuts a long HINT). A bar
  of 3 logical pixels with round ends goes along the bottom of the pill, 8
  logical pixels above its edge: a rail in the title color at 10 %, filled
  in the selection color on STEP / COUNT of its width. In pause, the border
  of the pill is the selection color, 1.5 logical pixels wide. Without TEXT
  and KEYS, the pill shows the foot and the bar only. The pill is as wide as
  its widest line, at most 70 % of the canvas.
- The colors come from the theme (light and dark), the sizes are logical
  pixels times the pixel scale.
- The module draws the guide last: above the panel and the toast. The guide
  takes no clicks: `rary-core-hit` does not see it.
- The guide is dirty at each frame (its ink box, as the toolbar; see
  "Partial redraw"). Without a guide, the frame draws nothing more.
- A bad length, a press, phase or opacity out of 0.0 to 1.0, a number that
  is not finite, or a STEP out of 1 to COUNT is an error and does not
  change the guide.

## Drawing

`(rary-core-render BOARD CANVAS WIDTH HEIGHT VIEW-X VIEW-Y ZOOM)`

- Draw the full frame into the pixel buffer of the canvas image CANVAS.
- WIDTH and HEIGHT are the canvas size in pixels. They must be equal to the
  size of the canvas data.
- VIEW-X, VIEW-Y: the world point at the top left pixel.
- ZOOM: pixels per world unit. The Elisp side multiplies the zoom of the user
  by the scale factor of the screen.
- Return the draw time in milliseconds (float).

Look (all colors come from the theme, so light and dark themes both work):

- Background: the background color with dots every 24 world units. The dot
  color is the background color moved toward the title color by a small
  lightness step (CIE L* 20 in a light theme, 12 in a dark theme). When the
  dots are closer than 12 logical pixels, the spacing doubles; between two
  spacings, the dots of the finer spacing fade. Under a zoom of 0.6 the dots
  fade, down to half their opacity at a zoom of 0.25 and less.
- Background pattern (`rary-core-set-pattern`): the other patterns use the
  same points, spacing and fades as the dots. `"cross"`: a plus mark at each
  point, with arms of 3 logical pixels and a line of 1 logical pixel (whole
  screen pixels), at 0.7 of the dot opacity. `"grid"`: a vertical and a
  horizontal line of 1 logical pixel through the points; `"lines"`: the
  horizontal lines only. A line is opaque, the background mixed toward the
  dot color by half the dot opacity, so a crossing has the color of one
  line. `"none"`: the plain background. A backdrop hides all patterns. The
  pattern costs at most about 0.4 ms for a full HD frame (one strip of rows
  for each row of marks or each band of vertical lines, then copies of it).
- Dark theme: a theme is dark when the relative luminance of its background
  is under 0.2. In a dark theme, a `"card"` with a COLOR lighter than the
  node fill shows the same hue with 0.42 times its HSL saturation and an HSL
  lightness 0.13 above the lightness of the node fill (at most 0.45). The
  minimap uses the same tone. `rary-core-set-exact-colors` turns it off.
- Edge colors (`rary-core-set-edge-color`): an edge with a color draws its
  stroke, its arrow head, the dashes of a `"flow"` edge and its pulse in a
  tone of that color: the color itself when its contrast (WCAG ratio) with
  the background is 3 or more (and 6.5 or less in a dark theme) and it is on
  the side of the background away from it (darker on a light board, lighter
  on a dark board), else the same hue with at most 0.7 of HSL saturation at
  the lightness that gives a contrast of 3 (or 6.5). So a light fill color
  shows as a darker line on a light board. `rary-core-set-exact-colors`
  turns the tone off. The label box of a colored edge has a border in the
  tone mixed 35 % with the background. A selected edge (or an edge of a
  selected node) draws in the selection color, and the effects (`"mix"`,
  the focus fade) apply to the tone.
- `"card"`: rounded fill, 1 pixel border, semibold title, body below, and a
  soft shadow (no shadow when the corner radius is under 4 logical pixels on
  screen). A COLOR is the fill, and the border is the fill mixed with the
  title color. When the theme title color has a poor contrast on the fill
  (WCAG ratio under 4.5), the text is dark or light, chosen by the luminance
  of the fill. When only the body color has a poor contrast, the body is the
  title color mixed 20 % with the fill, or the title color when that mix
  also has a poor contrast.
- `"frame"`: thin rounded border, very light fill of COLOR or of the theme
  border color, title above the top left corner in the text color.
- `"image"`: no fill, no border, no shadow. The image fits in the box W x H
  and keeps its proportions. It is centered on x and on the bottom of the box
  (sprites stand on a ground). An SVG draws at its size on the screen (zoom
  and pixel scale), a PNG is scaled. The node opacity applies. The TITLE
  (when not empty) is one line centered below the box, 4 logical pixels
  under its bottom, in the look of an edge label, or as text (see "Image
  labels"). It ends with an ellipsis
  after max(W, 160) world units. MARKUP and COLOR are not drawn. A node
  without an image (never set, nil, or a file that cannot be read) draws a
  dashed rounded box in the edge color with a "?" in the middle.
- A selected node of kind `"card"`, `"text"` or `"frame"` has a 2 pixel
  border in the selection color, a soft glow in the selection color around
  it, four ports (discs at the middle of the sides) and a resize handle
  (square centered on the bottom right corner). They have a constant size in
  pixels.
- `"caption"`: no fill, no border, no shadow, no margin. The MARKUP wraps at
  word boundaries in the width W, and each line is centered. The text block
  is centered on the middle of the box on the two axes. It is not cut to
  the box. COLOR is the text color (nil: the theme text color). TITLE is
  not drawn. A selected caption looks the same. The minimap does not show
  it. `rary-core-bounds` counts it.
- A selected node of kind `"image"` has no border, no glow, no port and no
  resize handle. It has a halo on the ground: an ellipse below the image,
  centered on the middle of the bottom side, 1.3 x W wide and 0.25 x W high,
  with a radial gradient in the selection color from an alpha of 0.55 at the
  center to 0 at the edge. Its label is in the selection color in the
  `"pill"` mode, and keeps its color in the `"text"` mode.
- An edge goes between the facing sides of its nodes, on the axis with the
  larger gap (right to left, bottom to top, and the reverse), as a Bezier
  curve. With a source side (`rary-core-set-edge-side`), the edge leaves
  that side, and the target side is the opposite side when it is ahead of
  the source anchor, else the side across that faces it. With a target
  side only, the edge goes into that side, and the source side faces the
  target anchor in the same way. With both sides, the edge leaves and
  enters these sides. A `"step"` edge
  goes on a path of horizontal and vertical parts: it leaves its source
  side and goes into its target side at a right angle, with straight parts
  of 20 world units out of the sides, a turn in the middle between facing
  sides, and corners with a radius of 10 world units (less when a part is
  shorter). `"arrow"`, `"dashed"`, `"flow"` and `"step"` have an arrow
  head at the target. A selected edge has a grab handle at each end of its
  path, above the nodes: a disc in the background color of radius 7
  logical pixels, a ring in the selection color of radius 5.5 and width
  2, and the background color inside. An edge with an alpha effect of 0
  (see "Effects"), or between nodes that do not draw, has no handle.
  A selected edge, and an edge of a selected node, draws
  in the selection color. The label is at the middle of the curve (t = 0.5) or of the length of a step path, in a
  rounded box on the background color. The label text is centered and wraps
  at word boundaries in at most 260 world units, on at most 4 lines. A longer
  label ends with an ellipsis. The box of a one-line label is a pill, the box
  of a label with more lines has corners with a radius of 8 world units.
- Minimap (when it is on): a rounded panel of 200 x 140 logical pixels,
  12 logical pixels from the bottom right corner, on the node fill color
  with a slight transparency, a border and a shadow. It shows the box of all
  nodes and of the visible view: each node is a rectangle in its color (a
  node without a color in the border color, a frame light), and the visible
  view is a rectangle in the selection color.
- The body wraps at word boundaries in the width of the node. Pango breaks a
  line that is wider than the node at a character, also in a `<tt>` table
  line or an `allow_breaks="false"` span (tested with Pango 1.56): make the
  node wide enough for a table.
- Text smaller than 7 logical pixels (`rary-core-set-text-min-px`) shows
  as placeholder bars. An edge label does not show, an image label shows
  as one bar. The size of the theme font sets this for all text, except
  an image label with its own SIZE, and the text with a screen size (see
  "Image labels" and "Captions"). The text draws at
  a zoom of sqrt(1.1)^k, the largest step that is not larger than ZOOM (at
  most 4.9 % smaller). The zoom steps of x 1.1 are exact.
- Each text (node text, caption, edge label, image label, HUD, popover,
  toolbar tip and badge, image caption) starts on a whole pixel: its
  origin on the canvas is rounded, so it moves by 0.5 pixel or less. When
  the view moves by a part of a pixel, the glyphs keep the same pixels and
  do not shimmer. The pill and the box around a text keep their place.
- The text uses slight hinting, hinted metrics and gray antialiasing. The
  layout of a text does not depend on the zoom: the draw scales it.

### Export

`(rary-core-export BOARD PATH FORMAT X Y W H SCALE)`

- Writes the world box X, Y, W, H of BOARD to the file PATH, FORMAT
  `"png"` or `"svg"`, and returns the image size `(WIDTH . HEIGHT)`.
- A PNG has SCALE pixels per world unit, and the pixel sizes (lines, heads)
  scale with it, as on a screen with that scale factor. An SVG has one unit
  per world unit; SCALE does not change it. Its text is glyph paths, its
  edges are strokes, and the card shadows are embedded images.
- The export draws the theme, the backdrop, the decor, the edges and the
  nodes, but no background pattern, selection, focus, overlay, link
  preview, popover, action bar, HUD, board title, minimap, toolbar, veil,
  panel, toast or guide. Flow edges show their dashes. The next
  `rary-core-render` is a full draw.

### Partial redraw

`(rary-core-render-partial BOARD CANVAS WIDTH HEIGHT VIEW-X VIEW-Y ZOOM)`

- The arguments and the result of `rary-core-render`. The pixels are the
  same as the pixels of `rary-core-render`, but the module draws only the
  parts of the canvas that changed since the last draw into CANVAS, and the
  other pixels stay.
- The module finds the changes itself. Each draw keeps a copy of what each
  node, edge, decor item, HUD text and overlay looked like and of the canvas
  box that it covered (a node with its shadow, glow, ring, ports, handle,
  label and card style, an edge as a chain of boxes of at most 96 pixels along its curve
  with its head and label pill). The old and the new boxes of each changed
  element are dirty, with 2 pixels of margin. The toolbar, the action bar,
  the popover, the link preview, the selection frame and the guide are dirty at each
  frame (their ink boxes, from a Cairo recording). The minimap panel is
  dirty when a node or an edge changed.
- A full draw happens when the view, the canvas size or the pixel buffer,
  the theme, the pattern, the backdrop, the pixel scale, the HUD style, the
  image label look, the caption style, the text threshold, the dark tones, the flow style,
  the minimap switch, the scrim or the transition veil changed, during a theme crossfade, when two nodes or
  two edges changed their order, when more than 32 edges of the draw groups
  changed, when more than 96 nodes and edges changed, and when the dirty
  region covers more than 40 % of the canvas (for example the focus fade
  of all other elements). The first draw after a change of the view or
  the look is full too: the draw of a new view keeps only the view, so
  that the frames of a pan or a zoom do not pay for the copy, and the next
  draw makes the copy. The boxes of the copy are made only when a partial
  frame needs them.
- How: the frame draws into a copy of the canvas (one more buffer of the
  canvas size) without a clip, the nodes and edges out of the region
  skipped, then copies the region to the canvas. The background, the
  pattern and the cached decor layers paint only in the region (fills of
  whole pixels). A Cairo clip would change the antialiasing of a path near
  the sides of the clip; and the scan converter of Cairo works on whole rows
  of pixels, so the edges of one draw group (one fill for their heads, one
  stroke for dashed edges) change each other's antialiasing on the same
  rows. So an edge of a group draws when its rows meet the rows of the
  region, and a changed edge of a group makes dirty the other edges of its
  group on its rows.
- Elisp draws with this function when the view and the canvas size are the
  same as at the last draw (`rary-full-redraw` turns it off).

| Function | Effect |
|---|---|
| `(rary-core-set-dirty-overlay BOARD FLAG)` | A debug look when FLAG is non-nil: a partial frame paints its region in a translucent pink, a full frame paints a pink border of 4 pixels around the canvas. The next frame draws these pixels again. |
| `(rary-core-dirty BOARD)` | The dirty region of the last draw as a list of `[X Y W H]` in pixels, or nil for a full draw (and for a partial draw that changed nothing). |

## Geometry questions

| Function | Result |
|---|---|
| `(rary-core-hit BOARD X Y TOLERANCE)` | The top element at the world point X, Y, or nil. See below. |
| `(rary-core-text-height BOARD ID)` | The height in world units that node ID needs to show all its title and body at its current width. With this height, the draw shows all the body at every zoom. For a node of kind `"image"`, H. For a node of kind `"caption"`, the height of its text. |
| `(rary-core-text-index-at BOARD ID X Y)` | The character index (0-based, in the body text without the markup tags) under the world point X, Y, or nil when the point is not on body text. Always nil for a `"frame"`, an `"image"` and a `"caption"`. |
| `(rary-core-bounds BOARD)` | The bounding box `[X Y W H]` of all nodes (floats), or nil for a board without nodes. |
| `(rary-core-edge-ends BOARD FROM TO SIDES)` | `[X0 Y0 SIDE0 X1 Y1 SIDE1]`: the anchors and the side names of an edge from node FROM to node TO, with SIDES as in `set-edge-side` (a source side name, nil for the facing sides, or `[FROM-SIDE TO-SIDE]`). The draw uses the same anchors. |
| `(rary-core-part-box BOARD PART KEY)` | The canvas box `[X0 Y0 X1 Y1]` (floats, canvas pixels) of a part of the last render, or nil when the last render did not draw it (and before the first render). PART `"toolbar"` with KEY a button key string, `"popover"` with KEY a button key string, or `"panel"` with KEY `[PART N I]` as `rary-core-hit` gives it. The guide of a film uses it to find the target of the pointer. Another PART is an error. |
| `(rary-core-minimap-hit BOARD PX PY)` | For the pixel PX, PY of the last render, the world point `[X Y]` (floats) that the minimap shows there, or nil when the pixel is outside the minimap panel, the minimap is off, or the board has no nodes. A pixel in the panel but outside the box of the nodes and the view gives a world point outside that box, so a drag can go on to the edge of the panel. |

Result of `rary-core-hit`: a vector `[TYPE ID PART]` of three strings, or
`["toolbar" KEY]` on the toolbar, `["title"]` on the board title,
`["panel" PART N I]` while the last render drew a panel, and `["toast" PART]`
on the toast of the last render.

| TYPE | PART | Meaning |
|---|---|---|
| `"node"` | `"body"` | The point is on the node. |
| `"node"` | `"port"` | The point is on a link port (the middle of a side) of a selected node, or of a node whose port hint shows. A drag from the port makes an edge. |
| `"node"` | `"resize"` | The point is on the resize handle of a selected node (bottom right corner). |
| `"edge"` | `""` | The point is at TOLERANCE world units or less from the edge, or in the box of its label when the labels show. |
| `"edge"` | `"from"` or `"to"` | The point is on the grab handle of the start or of the end of a selected edge. |
| `"popover"` | KEY or `""` | The point is on the popover of the last render: on the button KEY, or on the rest of the card. The space between the card and the node is a part of the card. ID is the node ID of the popover. |
| `"actions"` | KEY or `""` | The point is on the action bar of the last render: on the button KEY, or on the rest of the bar. The 4 logical pixels below a bar above its node are a part of the bar (the 6 next pixels are for the top port of the node). ID is the node ID of the bar. |
| `"toast"` | (none) | `["toast" PART]`: PART `"action"` on the text button, `""` on the rest of the toast. |
| `"panel"` | (none) | `["panel" PART N I]`: PART `"row"` (row I of the choice item N), `"chip"` (option I of the chips item N), `"toggle"` (item N), `"field"` (the box of the field item N), `"button"` (button N), `"action"` (button I of the buttons item N), `""` (the rest of the panel) or `"outside"` (out of the panel: the elements below it are not hit). A disabled row or option is `""`. |
| `"title"` | (none) | `["title"]`: the point is on the board title pill of the last render. |
| `"toolbar"` | (none) | `["toolbar" KEY]`: the point is on the toolbar of the last render, on the button KEY, or KEY is `""` on the rest of the bar (a separator and a button `"off"` included). The tip is not a part of the toolbar. |

The toast wins over all other elements, then the panel, the toolbar, the board title, the action bar and the popover, then the grab handles of the edges (above the nodes). A port and a resize handle exist
only on a selected node that is not of kind `"image"`. A port also exists on
a `"card"` or `"text"` node with a `"port"` effect of 0.5 or more (see
"Effects"), and a node with the `"ghost"` effect is never hit. Their size is in
pixels at the zoom and pixel scale of the last `rary-core-render` (zoom 1
before the first one), plus TOLERANCE. A node wins over an edge. The edge
test uses the curve that the draw uses. A node of kind `"frame"` is hit only on its border and its title, so
that a click in a frame reaches the nodes and the background in it. A node
of kind `"caption"` is never hit: the point reaches the elements below it.

## Link preview

`(rary-core-set-link BOARD LINK)`

- LINK: nil (remove it) or `[X0 Y0 SIDE0 X1 Y1 SIDE1 KIND TARGET VALID AMOUNT]`,
  with the optional elements PORTS and REVERSE at the end.
- X0, Y0: the start, a port. SIDE0: its side name (not nil).
- X1, Y1: the end. SIDE1: the side of the target that the end goes into, or
  nil for a free end. A free end of a curve points at X1, Y1. A free end of
  a `"step"` path goes into the side of a point box at X1, Y1 that faces
  the start.
- KIND: an edge kind. The path is the path of an edge of that kind. All
  kinds but `"line"` have an arrow head. The head gets shorter on a short
  line, and a line shorter than half a logical pixel does not draw.
- TARGET: a node ID or nil. VALID: non-nil when TARGET takes the edge.
  AMOUNT: a number from 0 to 1 (clamped).
- A valid target has a soft glow and a ring of 1.5 logical pixels, 3 logical
  pixels outside its box, in the selection color with the opacity AMOUNT, and
  a dot at the anchor of SIDE1 with a radius from 0.4 to 1 times the port
  radius as AMOUNT grows. With PORTS non-nil, a valid target of kind
  `"card"`, `"text"` or `"frame"` also shows its four ports (as on a
  selected node) with the opacity 0.5 x AMOUNT, below the dot. A target that is not valid has a dim: a fill in the
  background color with the opacity 0.45 x AMOUNT, and the line is the
  selection color mixed with the edge color by AMOUNT.
- REVERSE non-nil: the arrow head is at the start X0, Y0 in place of the
  end (the same path from its end to its start), for the drag of the
  source end of an edge.
- The line is in the selection color with round ends. It draws above the
  nodes and the front decor, with the overlay.
- An error for a bad vector length, a number that is not finite or a bad
  side name.

## Layout

The force layout of `rary-layout` runs in the module: the Elisp side
gives the nodes and the links once, and the clock asks for one step in
each frame. A board has at most one layout.

| Function | Effect |
|---|---|
| `(rary-core-layout-start BOARD NODES LINKS PARAMS)` | Start a layout and stop the layout that BOARD has. NODES is a vector of `[ID X Y W H FREE]`: the box of each node, and FREE non-nil for a node that moves. LINKS is a flat vector of node index pairs `[I0 J0 I1 J1 ...]` (indices in NODES, I different from J). PARAMS is `[GAP STEPS]`: the gap between two cards in world units (0 to 10000) and the step count (1 to 100000). Return the node count. |
| `(rary-core-layout-step BOARD N)` | Run up to N more steps and move the free nodes in the scene. Return the top left corners `[X0 Y0 X1 Y1 ...]` of all nodes in the order of NODES, rounded to integers (the scene has the exact positions; an integer is not a new Lisp object, so a step makes little garbage), or nil when all steps already ran. An error when BOARD has no layout. |
| `(rary-core-layout-stop BOARD END)` | Stop the layout. With END non-nil, run the remaining steps, then push apart the boxes that overlap (no two boxes of the result overlap with half the gap on each side; a fixed node does not move). Move the free nodes in the scene and return the corners `[X0 Y0 X1 Y1 ...]` as floats, or nil when BOARD has no layout. |

- The math is the math of the Elisp steps (in `rary.el`): positions and
  velocities in 1/256 world unit, repulsion with a collision push, springs
  on the links, gravity to the center of the free nodes, friction and a
  speed limit of 80 world units for each step. The strength falls from 1 to
  0.001 over the steps.
- The repulsion of far nodes comes from a quadtree (Barnes-Hut, a cell acts
  as one node when its size is less than 0.7 times its distance), so a step
  costs about n log n. The near pairs use the exact push of the Elisp step.
  The mean distances of the result are within 1 % of the exact push of all
  pairs.
- Step time on the test machine (`cargo run --release --example bench --
  layout`, a grid start with a chain and a link from I to I + 40): 0.1 ms
  for 150 nodes, 0.5 ms for 500, 3.9 ms for 2000, 13.6 ms for 5000.

## Keys

Emacs gives no key release to Lisp, and the key repeat of the system
repeats only the last key. These functions give the keys that are held down
now, for games. They do not change the keys that Emacs gets.

| Function | Result |
|---|---|
| `(rary-core-key-tracking-start)` | Start to follow the keys. Return t when the tracking is on, nil when it is not possible. A second call does nothing and returns t. |
| `(rary-core-key-tracking-stop)` | Stop to follow the keys and empty the set. Nil. |
| `(rary-core-keys-down)` | The names of the keys held down now, a list of strings with each name one time, in no defined order. Nil when the tracking is off. |

- The module adds GLib emission hooks on the GtkWidget signals
  `"key-press-event"`, `"key-release-event"` and `"focus-out-event"` of the
  Emacs process. It gets the GDK 3 functions with `dlsym`: the module does
  not link GTK.
- A name is the GDK key name of the key value, in lower case for a letter:
  `"Right"`, `"Left"`, `"Up"`, `"Down"`, `"space"`, `"f"`, `"Control_L"`.
  The name comes from the press, with the modifiers of that moment:
  Shift+1 gives `"exclam"`. The release removes the key by its hardware key
  code, so a release after a change of the modifiers removes the key.
- A focus loss of a widget (for example, the frame loses the focus) empties
  the set. A key pressed while Emacs has no focus is not in the set.
- The start returns nil when GTK 3 is not in the process (terminal Emacs,
  macOS, `cargo test`), or when GTK has no widget yet (batch). In an Emacs
  built for X with GTK, the start returns t but no key arrives: that Emacs
  reads the X key events itself. `rary-key-tracking-start` starts only on a
  pgtk frame.

## ELK layouts (module `rary-elk-core`)

The layouts of `rary-elk.el` run in a second module, `rary-elk-core`
(crate `elk/` of the cargo workspace), by the crate `elk-layout`, the Rust
port of the Eclipse Layout Kernel. A module of its own, so `rary-core`
builds and links without `elk-layout`. `rary-elk.el` loads it on the first
layout; `make build`, `rary-build-module` and `rary-install-module` put
`rary-elk-core.so` next to `rary-core.so`. The module keeps no state, so
`rary-reload-module` reloads it by loading a copy. The graph is the ELK
JSON graph of elkjs, in and out. The functions need no board.

| Function | Effect |
|---|---|
| `(rary-elk-core-layout GRAPH)` | Lay out GRAPH, an ELK JSON graph as a string, and return the laid-out graph as a JSON string. The algorithm and its options are the `layoutOptions` of GRAPH, such as `"elk.algorithm": "org.eclipse.elk.sporeOverlap"`. A graph that is not valid JSON, an unknown algorithm or a failed layout is an error with the message of ELK. The call returns when the layout is done. |
| `(rary-elk-core-algorithms)` | The IDs of the ELK algorithms, a list of strings such as `"org.eclipse.elk.layered"`. |

- The children of GRAPH have `x`, `y`, `width` and `height`, the edges
  `sources` and `targets`. SPOrE and the interactive strategies take
  the given `x` and `y` as the start. The result is shifted to the
  origin plus `elk.padding`.
- A failed layout also prints the panic of ELK on the standard error
  of Emacs.
