//! Renderer: keeps a scene, draws it into an ARGB32 pixel buffer with Cairo and Pango,
//! and answers geometry questions. This module does not use the `emacs` crate.

use std::cell::Cell;
use std::collections::{HashMap, HashSet};
use std::path::Path;
use std::rc::Rc;

use cairo::{Context, Format, ImageSurface, Matrix, SurfacePattern};
use pango::prelude::*;

use crate::image::{self, Frames, Image, NodeImage};
use crate::inline;
use crate::stroke::Mask;
use crate::tone;

#[path = "route.rs"]
pub mod route;
use route::Route;

#[path = "toolbar.rs"]
mod toolbar;
pub use toolbar::{ActionBar, ButtonState, ToolButton, Toolbar};

#[path = "dirty.rs"]
mod dirty;

#[path = "panel.rs"]
pub mod panel;

#[path = "guide.rs"]
mod guide;
pub use guide::{Guide, Target};

#[path = "style.rs"]
pub mod style;

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum NodeKind {
    Card,
    Text,
    Frame,
    /// The image of the node (`Scene::set_node_image`) and a label below it.
    Image,
    /// The body only, centered in the box, with no margin. The hit test and the minimap skip it.
    Caption,
}

impl NodeKind {
    /// An unknown kind is a card.
    pub fn parse(s: &str) -> Self {
        match s {
            "text" => NodeKind::Text,
            "frame" => NodeKind::Frame,
            "image" => NodeKind::Image,
            "caption" => NodeKind::Caption,
            _ => NodeKind::Card,
        }
    }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum EdgeKind {
    Arrow,
    Line,
    Dashed,
    /// An arrow with dashes that move from the source to the target with the board clock.
    Flow,
    /// An arrow on a rounded orthogonal path (see `route::step`).
    Step,
}

impl EdgeKind {
    /// An unknown kind is an arrow.
    pub fn parse(s: &str) -> Self {
        match s {
            "line" => EdgeKind::Line,
            "dashed" => EdgeKind::Dashed,
            "flow" => EdgeKind::Flow,
            "step" => EdgeKind::Step,
            _ => EdgeKind::Arrow,
        }
    }
}

/// The pattern of the background (`rary-core-set-pattern`).
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub enum Pattern {
    #[default]
    Dots,
    /// Thin lines on the two axes.
    Grid,
    /// Small plus marks.
    Cross,
    /// Horizontal lines.
    Lines,
    None,
}

impl Pattern {
    /// None for an unknown name.
    pub fn parse(s: &str) -> Option<Self> {
        Some(match s {
            "dots" => Pattern::Dots,
            "grid" => Pattern::Grid,
            "cross" => Pattern::Cross,
            "lines" => Pattern::Lines,
            "none" => Pattern::None,
            _ => return None,
        })
    }
}

#[derive(Clone, PartialEq, Debug)]
pub struct Node {
    pub id: String,
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
    /// Plain text. Empty means no title.
    pub title: String,
    /// Pango markup. Invalid markup shows as plain text.
    pub markup: String,
    pub kind: NodeKind,
    /// Fill color as 0xRRGGBB. None uses the theme.
    pub color: Option<u32>,
    /// Plain text of one line at the bottom of a card or a text node. Empty means no footer.
    pub footer: String,
    /// Plain text before the title of a card, a text node or a frame, a key such as a slug:
    /// the prefix takes the bold title look, and the title after it a dim color, the regular
    /// weight, a smaller size and up to two lines. Empty means no prefix.
    pub title_prefix: String,
}

impl Node {
    /// True when a change from `self` to `other` needs new layouts.
    fn same_text(&self, other: &Node) -> bool {
        self.title == other.title && self.markup == other.markup && self.kind == other.kind
            && self.w == other.w && self.h == other.h && self.footer == other.footer
            && self.title_prefix == other.title_prefix
    }
}

#[derive(Clone, PartialEq, Debug)]
pub struct Edge {
    pub id: String,
    pub from: String,
    pub to: String,
    /// Plain text. Empty means no label.
    pub label: String,
    pub kind: EdgeKind,
}

#[derive(Clone, PartialEq, Debug)]
pub struct Theme {
    pub background: u32,
    pub fill: u32,
    pub border: u32,
    pub title: u32,
    pub text: u32,
    pub edge: u32,
    pub selection: u32,
    /// Pango font description. The title uses its bold variant.
    pub font: String,
}

impl Default for Theme {
    /// The colors of the spike.
    fn default() -> Self {
        Theme {
            background: 0xf6f7f9,
            fill: 0xffffff,
            border: 0xc5cbd6,
            title: 0x1f2937,
            text: 0x4b5563,
            edge: 0x8a94a6,
            selection: 0x2563eb,
            font: "Sans 10".into(),
        }
    }
}

/// A rectangle [X0 Y0 X1 Y1] in world units below the scene, with a vertical gradient
/// from TOP (at Y0) to BOTTOM (at Y1).
#[derive(Clone, Debug, PartialEq)]
pub struct Backdrop {
    pub rect: [f64; 4],
    pub top: u32,
    pub bottom: u32,
}

/// A text or an image at a fixed place on the canvas.
#[derive(Clone, Debug, PartialEq)]
pub struct HudItem {
    pub text: String,
    /// Anchor x as a fraction of the canvas width.
    pub fx: f64,
    /// Logical pixels from the top of the canvas to the top of the text, or when
    /// negative, from the bottom of the canvas to the bottom of the text.
    pub py: f64,
    /// Part of the text width left of the anchor: 0 left, 0.5 center, 1 right.
    pub align: f64,
    /// Font size in logical points.
    pub size: f64,
    /// None is the title color of the theme.
    pub color: Option<u32>,
    /// An image in its own colors in place of the text, in a square of SIZE logical pixels.
    pub image: Option<style::Icon>,
}

/// The box [X Y W H] in pixels of the image IMG of the HUD item ITEM on a canvas of WIDTH x
/// HEIGHT at the scale S: the image fits in a square of SIZE logical pixels with its
/// proportions, on whole pixels, and has the place of a text.
fn hud_image_box(item: &HudItem, img: &Image, width: f64, height: f64, s: f64) -> [f64; 4] {
    let (iw, ih) = img.size();
    let k = item.size * s / iw.max(ih);
    let (w, h) = ((iw * k).round().max(1.0), (ih * k).round().max(1.0));
    let x = (item.fx * width - item.align * w).round();
    let y = (if item.py >= 0.0 { item.py * s } else { height + item.py * s - h }).round();
    [x, y, w, h]
}

/// The look of the labels of image nodes. COLOR, OUTLINE and SIZE apply only to the text look.
#[derive(Clone, Copy, PartialEq, Debug, Default)]
pub struct ImageLabel {
    /// True: semibold text with no pill. False: the look of an edge label.
    pub text: bool,
    /// Text color. None is the title color of the theme.
    pub color: Option<u32>,
    /// Color of an outline of IMAGE_LABEL_OUTLINE_PX logical pixels. None: no outline.
    pub outline: Option<u32>,
    /// Font size in points. None is the size of the theme font.
    pub size: Option<f64>,
    /// True: the size is in points on the screen, the zoom does not change it.
    pub screen: bool,
}

/// A color 0xRRGGBB and an opacity from 0 to 1.
pub type Ink = (u32, f64);

/// The shape of a decor item, in world units.
#[derive(Clone, Debug, PartialEq)]
pub enum Shape {
    /// [X0 Y0 X1 Y1 R]: a rectangle with corners of radius R.
    Rect([f64; 5]),
    /// [CX CY RX RY]
    Ellipse([f64; 4]),
    /// A closed polygon [X0 Y0 X1 Y1 ...] of 3 points or more.
    Path(Vec<f64>),
    /// [X0 Y0 X1 Y1 WIDTH]: a line. WIDTH is in logical pixels.
    Line([f64; 5]),
}

/// The fill of a decor item. The points are world points.
#[derive(Clone, Debug, PartialEq)]
pub enum Fill {
    Solid(Ink),
    /// From the first ink at (X0, Y0) to the second ink at (X1, Y1).
    Linear([f64; 4], Ink, Ink),
    /// From the first ink at the center (CX, CY) to the second ink at the radius R.
    Radial([f64; 3], Ink, Ink),
}

/// A shape that is not a node: no hit test, no selection.
#[derive(Clone, Debug, PartialEq)]
pub struct Decor {
    /// True: above the nodes. False: below the edges.
    pub front: bool,
    pub shape: Shape,
    pub fill: Fill,
    /// 1 follows the world. With P, the item moves VIEW-X * (1 - P) world units more in x.
    pub parallax: f64,
    /// True: the Cairo operator HSL saturation, else over.
    pub saturation: bool,
}

impl Decor {
    /// Bounding box [X0 Y0 X1 Y1] in world units, without the parallax.
    /// PX is world units per logical pixel (for the line width).
    fn bbox(&self, px: f64) -> [f64; 4] {
        let span = |a: f64, b: f64, c: f64, d: f64, m: f64| [a.min(c) - m, b.min(d) - m, a.max(c) + m, b.max(d) + m];
        match &self.shape {
            Shape::Rect([x0, y0, x1, y1, _]) => span(*x0, *y0, *x1, *y1, 0.0),
            Shape::Line([x0, y0, x1, y1, w]) => span(*x0, *y0, *x1, *y1, w * px / 2.0),
            Shape::Ellipse([cx, cy, rx, ry]) => [cx - rx, cy - ry, cx + rx, cy + ry],
            Shape::Path(p) => p.chunks_exact(2).fold([f64::INFINITY, f64::INFINITY, f64::NEG_INFINITY, f64::NEG_INFINITY], |b, q| {
                [b[0].min(q[0]), b[1].min(q[1]), b[2].max(q[0]), b[3].max(q[1])]
            }),
        }
    }
}

/// A run of decor items of one layer (back or front) with the same parallax, in draw
/// order, without an item with the saturation operator. The run draws once into an image,
/// and each frame copies the image with a translation of whole pixels.
struct DecorLayer {
    front: bool,
    parallax: f64,
    /// Indices in `DecorCache::decor`.
    items: Vec<usize>,
    /// False: the items draw at each frame (an item with the saturation operator, or no
    /// space left in `DECOR_CACHE_CANVASES`).
    cache: bool,
    /// Bounding box [X0 Y0 X1 Y1] of the items, in world units.
    bbox: [f64; 4],
    /// The box [X0 Y0 X1 Y1] of layer pixels that the image is good for, None before the
    /// first image. A layer pixel is a world unit times the zoom; the view of the layer is
    /// (PARALLAX * VIEW-X, VIEW-Y), rounded to a whole pixel.
    region: Option<[f64; 4]>,
    /// The image of the part of the region with items, and the layer pixel of its corner.
    image: Option<(ImageSurface, f64, f64)>,
}

/// The images of the decor layers for one decor, canvas size, zoom and pixel scale.
struct DecorCache {
    decor: Vec<Decor>,
    /// Canvas width, canvas height, zoom and pixel scale, as bits.
    key: [u64; 4],
    /// True from the second frame with the same decor and key. Before that, all the items
    /// draw at each frame: a decor or a zoom that changes at each frame never makes images.
    warm: bool,
    layers: Vec<DecorLayer>,
}

impl DecorCache {
    /// The layers of DECOR. PX is world units per logical pixel (for the line widths).
    fn new(decor: &[Decor], key: [u64; 4], px: f64) -> DecorCache {
        let mut layers: Vec<DecorLayer> = Vec::new();
        for front in [false, true] {
            for (i, d) in decor.iter().enumerate().filter(|(_, d)| d.front == front) {
                let b = d.bbox(px);
                match layers.last_mut() {
                    Some(l) if l.cache && !d.saturation && l.front == front && l.parallax == d.parallax => {
                        l.items.push(i);
                        l.bbox = [l.bbox[0].min(b[0]), l.bbox[1].min(b[1]), l.bbox[2].max(b[2]), l.bbox[3].max(b[3])];
                    }
                    _ => layers.push(DecorLayer {
                        front,
                        parallax: d.parallax,
                        items: vec![i],
                        cache: !d.saturation,
                        bbox: b,
                        region: None,
                        image: None,
                    }),
                }
            }
        }
        DecorCache { decor: decor.to_vec(), key, warm: false, layers }
    }
}

/// A bubble above a node with a title, a subtitle and icon buttons.
pub struct Popover {
    pub node: String,
    pub title: String,
    pub subtitle: String,
    /// Color of the bar at the left.
    pub accent: u32,
    /// Key, icon and tip of each button. The icon is None when its file cannot be read. An
    /// empty tip shows no tip.
    pub buttons: Vec<(String, Option<Rc<Image>>, String)>,
}

/// The popover of the last frame in world units: the card with the space to the node,
/// and the buttons. Each box is [X0 Y0 X1 Y1].
struct PopoverMap {
    node: String,
    card: [f64; 4],
    buttons: Vec<(String, [f64; 4])>,
}

/// The veil of a screen transition: a color over the canvas, with an opacity, and an
/// optional round hole (an iris).
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Veil {
    pub color: u32,
    pub alpha: f64,
    /// The radius of the hole, 0 to 1 of the distance from its center to the farthest canvas
    /// corner. None: no hole.
    pub radius: Option<f64>,
    /// The center of the hole in canvas pixels. None: the canvas center.
    pub center: Option<(f64, f64)>,
}

#[derive(Clone, Copy)]
pub struct View {
    pub x: f64,
    pub y: f64,
    pub zoom: f64,
}

/// The file format of `Scene::export`.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Export {
    Png,
    Svg,
}

/// The cached text of a node, laid out in world units.
struct Text {
    title: pango::Layout,
    body: pango::Layout,
    /// Height of the title, 0 without a title.
    title_h: f64,
    /// Top of the body below the top of the node.
    body_top: f64,
    /// True when title and body stay inside the node, so the draw needs no clip.
    fits: bool,
    /// Placeholder bars of the text lines [X Y W H], from the top left of the node.
    bars: Vec<[f64; 4]>,
    /// The images of the body (see `inline`).
    images: Vec<inline::Inline>,
    /// The footer line, and its height with the gap above it (0 without a footer).
    footer: Option<pango::Layout>,
    footer_h: f64,
    /// Bytes of the title text that are the title prefix and its space, 0 without a prefix.
    prefix: u32,
    /// The color of the title after the prefix that the title layout has now, None before
    /// the first draw.
    prefix_ink: Cell<Option<u32>>,
}

struct Slot {
    node: Node,
    /// Made lazily.
    text: Option<Text>,
    /// Opacity of the node and its text, 0 to 1.
    alpha: f64,
    /// Drawn by an `Image` node.
    image: Option<NodeImage>,
    /// Drawn by an `Image` node in place of the file of `image`, with its tint and flip.
    frames: Option<Frames>,
    /// Visual effects. The default draws the node as without effects.
    fx: Fx,
    /// Highlighted body text (a link under the pointer): the characters START..END, in the
    /// index space of `text_index_at`.
    highlight: Option<(usize, usize)>,
    /// The card style (`set_node_style`), None for none.
    style: Option<Rc<style::Style>>,
}

/// The visual effects of a node (see `Scene::set_node_fx`).
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct Fx {
    /// Scale around the center of the node.
    pub scale: f64,
    /// Opacity factor, 0 to 1. It multiplies the opacity of `set_node_opacity`.
    pub alpha: f64,
    /// Hover lift, 0 to 1: the card moves up by LIFT_PX and its shadow grows.
    pub lift: f64,
    /// Neighbor ring, 0 to 1.
    pub ring: f64,
    /// Opacity of the port hint of a node that is not selected, 0 to 1.
    pub port: f64,
    /// Growth of the port, 0 to 1.
    pub grow: f64,
    /// Selection look, 0 to 1: the glow, the border and the handles of a selected node.
    pub select: f64,
    /// A ghost draws but has no hit and is not in the bounds.
    pub ghost: bool,
    /// Drop target, 0 to 1: a border and a light fill in the selection color.
    pub drop: f64,
}

impl Default for Fx {
    fn default() -> Self {
        Fx { scale: 1.0, alpha: 1.0, lift: 0.0, ring: 0.0, port: 0.0, grow: 0.0, select: 1.0, ghost: false, drop: 0.0 }
    }
}

/// The visual effects of an edge (see `Scene::set_edge_fx`).
#[derive(Clone, Copy, PartialEq, Debug)]
pub struct EdgeFx {
    /// Width factor of the stroke and of the label border.
    pub width: f64,
    /// Mix toward the selection color, 0 to 1.
    pub mix: f64,
    /// Drawn part of the curve from the source, 0 to 1. The arrow head fades in at the end.
    pub length: f64,
    /// Opacity factor, 0 to 1. It multiplies the opacity that the edge gets from its nodes.
    pub alpha: f64,
}

impl Default for EdgeFx {
    fn default() -> Self {
        EdgeFx { width: 1.0, mix: 0.0, length: 1.0, alpha: 1.0 }
    }
}

/// Focus and context: the nodes and edges that are not in the sets fade toward the background.
struct Focus {
    /// 0 to 1: the part of the background color in the colors of the other elements.
    dim: f64,
    nodes: HashSet<String>,
    edges: HashSet<String>,
}

/// Mapping of the minimap of the last frame: a pixel is (OX + K * X, OY + K * Y) for the world point X, Y.
#[derive(Clone, Copy, Debug)]
struct MiniMap {
    /// Panel [X Y W H] in pixels.
    panel: [f64; 4],
    ox: f64,
    oy: f64,
    k: f64,
}

pub struct Scene {
    /// Nodes in z-order: the last node is on top.
    slots: Vec<Slot>,
    /// Node ID to index in `slots`.
    index: HashMap<String, usize>,
    // ponytail: linear search by edge ID in put/remove, add an index if boards get many edges.
    pub edges: Vec<Edge>,
    pub selected_nodes: HashSet<String>,
    pub selected_edges: HashSet<String>,
    /// Selection frame [X Y W H].
    pub overlay_rect: Option<[f64; 4]>,
    /// Edge in creation [X0 Y0 X1 Y1].
    pub overlay_line: Option<[f64; 4]>,
    /// Edge in creation with its target (`rary-core-set-link`).
    pub link: Option<route::Link>,
    /// The source and target sides that the user chose, by edge ID. `set_edges` empties it.
    pub edge_sides: HashMap<String, route::Pins>,
    /// True when the `flow` edges draw a pulse in place of the dashes.
    pub flow_pulse: bool,
    /// Rectangles below the edges and nodes, in order. When there are some, the dots are not drawn.
    pub backdrop: Vec<Backdrop>,
    /// Texts above the scene, below the minimap.
    pub hud: Vec<HudItem>,
    /// Outline of the HUD texts: a color or None (no outline), and a width in logical
    /// pixels. None: the background color of the theme and HUD_OUTLINE_PX.
    pub hud_style: Option<(Option<u32>, f64)>,
    /// Text smaller than this on screen, in logical pixels, shows as placeholder bars.
    pub text_min_px: f64,
    /// The look of the labels of image nodes. `set_image_label` sets it.
    image_label: ImageLabel,
    /// True: the text of a caption has its markup size on the screen, the zoom does not
    /// change it. Its layout units are logical pixels, centered on the box.
    pub caption_screen: bool,
    /// Shapes below the edges and above the nodes, in order.
    pub decor: Vec<Decor>,
    /// Bubble above a node, below the HUD.
    pub popover: Option<Popover>,
    /// Key of the popover button under the pointer: it gets a stronger fill and its tip.
    pub popover_hover: Option<String>,
    /// Popover of the last frame, None when it was not drawn.
    popover_map: Option<PopoverMap>,
    /// Bar of buttons above all, at a fixed place on the canvas.
    pub toolbar: Option<Toolbar>,
    /// Key of the toolbar button under the pointer: it gets a fill and its tip.
    pub toolbar_hover: Option<String>,
    /// Toolbar of the last frame, None when it was not drawn.
    toolbar_map: Option<toolbar::ToolbarMap>,
    /// Bar of buttons above the top right corner of a node, below the HUD.
    pub actions: Option<ActionBar>,
    /// Action bar of the last frame, None when it was not drawn.
    actions_map: Option<toolbar::ActionMap>,
    /// The panel (above all), the board title pill and the empty hint.
    pub chrome: panel::Chrome,
    theme: Theme,
    font: pango::FontDescription,
    bold: pango::FontDescription,
    // ponytail: put_edge and remove_edge leave unused labels here until the next
    // set_edges or font change; key by edge ID if boards change labels very often.
    /// Edge label layouts by label text.
    labels: HashMap<String, pango::Layout>,
    /// Zoom of the last frame. The hit test uses it for the pixel sizes of the handles.
    zoom: f64,
    /// Screen pixels per logical pixel. The pixel sizes (lines, handles, arrow heads,
    /// text thresholds) are logical pixels.
    pub pixel_scale: f64,
    /// Number of nodes drawn (not culled) in the last frame.
    pub drawn: usize,
    /// Board clock in seconds. It sets the phase of the `Flow` dashes and the images of
    /// the animated nodes.
    pub time: f64,
    /// True when the last frame drew an `Image` node with 2 or more frames.
    pub animated: bool,
    /// True when each frame draws the minimap.
    minimap: bool,
    /// Minimap of the last frame, None when it was not drawn.
    minimap_map: Option<MiniMap>,
    /// Cached halos (shadows and glows).
    halos: Vec<Halo>,
    /// True when a card shows its color as it is in a dark theme (see `tone::dark_card`).
    pub exact_colors: bool,
    /// Coverage mask of the solid edges, the size of the last canvas.
    mask: Option<Mask>,
    /// Frame counter. The halos drop the images that the last frame did not use.
    frame: u64,
    pango: pango::Context,
    /// Effects of the edges by edge ID. An edge without an entry has the default.
    edge_fx: HashMap<String, EdgeFx>,
    focus: Option<Focus>,
    /// A copy of a frame and its opacity over the next frames (`crossfade_start`).
    crossfade: Option<(ImageSurface, f64)>,
    /// The veil of a screen transition, above the board and the HUD, below the panel.
    pub veil: Option<Veil>,
    /// The guide of a film (a pointer, a target frame, key caps, a subtitle), above all.
    pub guide: Option<Guide>,
    /// The background pattern. The backdrop hides it.
    pub pattern: Pattern,
    /// The colors of the edges by edge ID. An edge without an entry has the theme edge color.
    pub edge_colors: HashMap<String, u32>,
    /// Images of the decor layers. Each frame compares the decor with its copy here.
    decor_cache: Option<DecorCache>,
    /// The copy of the last frame for a partial redraw (see `dirty`).
    last: Option<dirty::Last>,
    /// The nodes and edges that the current partial frame draws, None in a full frame.
    cull: Option<dirty::Cull>,
    /// True: each frame paints its dirty region in a translucent color (a debug look).
    pub show_dirty: bool,
    /// The dirty boxes [X Y W H] in pixels of the last frame, None after a full frame.
    pub dirty: Option<Vec<[i32; 4]>>,
    /// The pixels that a partial frame draws into, the size of the canvas.
    scratch: Option<ImageSurface>,
    /// True while `export` draws: no background pattern, no selection, no UI, edges as strokes.
    clean: bool,
}

const PAD: f64 = 10.0;
const RADIUS: f64 = 8.0;
/// Spacing of the background dots in world units. It doubles until it is GRID_MIN_PX or more.
const GRID: f64 = 24.0;
/// The share of the fill (of the background for a frame) in the color of the title after a
/// title prefix, mixed with the body text color.
const PREFIX_DIM: f64 = 0.4;
/// Size of the title after a title prefix, a part of the title size.
const PREFIXED_TITLE_SIZE: f64 = 0.9;
/// Size of the body of a node with a title, a part of the title size: the size of the title
/// after a title prefix, so no body text is larger than a part of its title.
const BODY_SIZE: f64 = PREFIXED_TITLE_SIZE;
/// Line count of a title with a title prefix. A longer one ends with an ellipsis.
const PREFIXED_TITLE_LINES: i32 = 2;
/// Space between the title and the body, in world units.
const TITLE_GAP: f64 = 4.0;
/// Space between a frame and its title, in world units.
const GAP: f64 = 4.0;
/// Space above the footer of a node, in world units. The separator line is in its middle.
const FOOTER_GAP: f64 = 9.0;
/// Size of the footer text, a part of the theme font size.
const FOOTER_SIZE: f64 = 0.85;
/// Fill opacity of a frame.
const FRAME_ALPHA: f64 = 0.07;
/// Maximum width of an edge label, in world units.
const LABEL_W: f64 = 260.0;
/// Part of the background color in the label pill border of a colored edge.
const LABEL_INK_SOFT: f64 = 0.35;
/// Maximum line count of an edge label. A longer label ends with an ellipsis.
const LABEL_LINES: i32 = 4;
/// Corner radius of the box of an edge label with two lines or more, in world units.
const LABEL_RADIUS: f64 = 8.0;
/// Smallest maximum width of the label of an image node, in world units.
const IMAGE_LABEL_W: f64 = 160.0;
// Pixel sizes: they stay the same on screen at all zooms.
/// Radius of the link port.
const PORT_PX: f64 = 5.0;
/// Side of the resize handle.
const HANDLE_PX: f64 = 9.0;
/// Opacity of the text color in the background of a highlighted link.
const HIGHLIGHT_ALPHA: f64 = 0.14;
/// Growth of the port radius at `Fx::grow` 1.
const PORT_GROW: f64 = 0.4;
/// Hover lift of a card at `Fx::lift` 1, in logical pixels.
const LIFT_PX: f64 = 2.0;
/// Shadow of a lifted card, drawn over the normal shadow with the opacity `Fx::lift`.
// The layers grow down more than up, so that the card seems to float above its place.
const LIFT_SHADOW: [(f64, f64, f64); 5] = [(2.0, 2.0, 0.06), (4.0, 4.0, 0.05), (6.0, 7.0, 0.035), (8.0, 10.0, 0.025), (10.0, 14.0, 0.016)];
/// Ring of a neighbor card in focus: gap and width in logical pixels, opacity at `Fx::ring` 1.
const RING: (f64, f64, f64) = (3.0, 1.5, 0.35);
/// Drop target: border width in logical pixels and fill opacity at `Fx::drop` 1.
const DROP_PX: f64 = 2.0;
const DROP_FILL: f64 = 0.07;
/// Border width of the resize handle.
const HANDLE_BORDER_PX: f64 = 2.0;
/// Length of an arrow head.
const HEAD_PX: f64 = 9.0;
/// Edge line width, and the width of a selected edge.
const EDGE_PX: f64 = 1.75;
const EDGE_SEL_PX: f64 = 2.5;
/// Space between an image node and its label.
const IMAGE_LABEL_GAP_PX: f64 = 4.0;
/// Default outline of a HUD text, in the background color.
pub const HUD_OUTLINE_PX: f64 = 3.0;
/// Outline of the label of an image node in the text look.
const IMAGE_LABEL_OUTLINE_PX: f64 = 2.0;
/// Dash and gap of a `Flow` edge, and the speed of its dashes in logical pixels per second.
const FLOW_DASH_PX: f64 = 6.0;
const FLOW_SPEED_PX: f64 = 40.0;
/// Margin of the image of a decor layer on each side, as a part of the canvas size.
const DECOR_MARGIN: f64 = 0.25;
/// Largest pixel count of all the images of the decor layers, in canvases. A layer
/// that does not fit draws at each frame.
const DECOR_CACHE_CANVASES: f64 = 6.0;
/// Background dots: smallest spacing on screen, and the dot radius.
const GRID_MIN_PX: f64 = 12.0;
const DOT_PX: f64 = 1.0;
/// Arm length of a plus mark of the cross pattern.
const CROSS_PX: f64 = 3.0;
/// Opacity factor of a plus mark: it has more pixels than a dot.
const CROSS_SOFT: f64 = 0.7;
/// The lines of the grid and lines patterns: the part of the dot color step. Lines cover
/// more pixels than dots, so they need less contrast.
const LINE_SOFT: f64 = 0.5;
/// Rows of the strip of the vertical grid lines.
const LINE_STRIP: i32 = 64;
/// Opacity of the dots at a zoom of DOT_FADE_ZOOM[0] and less. It grows to 1 at DOT_FADE_ZOOM[1].
const DOT_FADE_MIN: f64 = 0.5;
const DOT_FADE_ZOOM: [f64; 2] = [0.25, 0.6];
/// Card shadow layers: (y offset, spread, opacity). The layers add up to a soft shadow.
const SHADOW: [(f64, f64, f64); 3] = [(1.0, 1.0, 0.06), (2.0, 2.0, 0.04), (4.0, 4.0, 0.025)];
/// Glow layers around a selected node: (width, opacity).
const GLOW: [(f64, f64); 2] = [(2.0, 0.16), (5.0, 0.08)];
/// Widest glow layer.
const GLOW_PX: f64 = 5.0;
/// Largest cached halo image, in pixels.
const HALO_MAX_PX: f64 = 1_048_576.0;
/// Minimap panel size, margin to the canvas corner, and padding.
const MINIMAP_W: f64 = 200.0;
const MINIMAP_H: f64 = 140.0;
const MINIMAP_MARGIN: f64 = 12.0;
const MINIMAP_PAD: f64 = 8.0;
/// Popover, in logical pixels: corner radius, padding, space to the node, tip half width
/// and height, accent bar width, largest text width, button side, gap and icon side.
const POP_RADIUS: f64 = 10.0;
const POP_PAD_X: f64 = 12.0;
const POP_PAD_Y: f64 = 10.0;
const POP_GAP: f64 = 10.0;
const POP_TIP: f64 = 7.0;
const POP_BAR: f64 = 4.0;
const POP_TEXT_W: f64 = 320.0;
const POP_BUTTON: f64 = 28.0;
const POP_BUTTON_GAP: f64 = 6.0;
const POP_ICON: f64 = 16.0;
/// Halo below a selected image node: width and height as parts of the node width, and
/// the opacity at its center.
const GROUND_HALO_W: f64 = 1.3;
const GROUND_HALO_H: f64 = 0.25;
const GROUND_HALO_ALPHA: f64 = 0.55;
/// Pixels per point at the Pango resolution (96 dpi).
const PX_PER_PT: f64 = 96.0 / 72.0;
/// Text zoom step. The text draws at a zoom of TEXT_STEP^k, the largest one that is not
/// larger than the view zoom. Cairo keeps the glyphs of each scale, so a continuous zoom
/// makes new glyphs only at each step. The zoom steps of rary.el (x 1.1) are on this grid.
const TEXT_STEP: f64 = 1.048_808_848_170_151_6; // sqrt(1.1)
/// Default of `Scene::text_min_px`: smaller text is not readable, it shows as placeholder bars.
const MIN_TEXT_PX: f64 = 7.0;
/// Text smaller than this on screen does not show at all.
const MIN_BAR_PX: f64 = 2.0;

fn rgb(cr: &Context, c: u32) {
    let f = |s: u32| ((c >> s) & 0xff) as f64 / 255.0;
    cr.set_source_rgb(f(16), f(8), f(0));
}

fn rgba(cr: &Context, c: u32, a: f64) {
    let f = |s: u32| ((c >> s) & 0xff) as f64 / 255.0;
    cr.set_source_rgba(f(16), f(8), f(0), a);
}

/// Relative luminance of a color (WCAG 2).
pub(crate) fn luminance(c: u32) -> f64 {
    let f = |s: u32| {
        let v = ((c >> s) & 0xff) as f64 / 255.0;
        if v <= 0.03928 { v / 12.92 } else { ((v + 0.055) / 1.055).powf(2.4) }
    };
    0.2126 * f(16) + 0.7152 * f(8) + 0.0722 * f(0)
}

/// Contrast ratio of two colors (WCAG 2): 1 to 21.
pub(crate) fn contrast(a: u32, b: u32) -> f64 {
    let (la, lb) = (luminance(a), luminance(b));
    (la.max(lb) + 0.05) / (la.min(lb) + 0.05)
}

/// Title and body colors on FILL. The theme colors when they are readable on FILL,
/// else dark or light text, chosen by the luminance of FILL.
pub(crate) fn text_colors(t: &Theme, fill: u32) -> (u32, u32) {
    if contrast(t.title, fill) >= 4.5 {
        // The body is a bit lighter than the title, but stays readable.
        let soft = mix(t.title, fill, 0.2);
        (t.title, if contrast(t.text, fill) >= 4.5 { t.text } else if contrast(soft, fill) >= 4.5 { soft } else { t.title })
    } else if contrast(0x000000, fill) >= contrast(0xffffff, fill) {
        (0x18181b, 0x3f3f46)
    } else {
        (0xfafafa, 0xd4d4d8)
    }
}

/// Zoom at which the text draws for the view zoom Z and the pixel scale SCALE.
/// The text is at most 4.9 % smaller than at Z, and never larger, so it stays in its node.
fn text_zoom(z: f64, scale: f64) -> f64 {
    // The small term keeps a grid zoom made by repeated products on its own step.
    scale * TEXT_STEP.powf(((z / scale).ln() / TEXT_STEP.ln() + 1e-6).floor())
}

fn units(v: i32) -> f64 {
    v as f64 / pango::SCALE as f64
}

/// Set the matrix of CR for a layout with K pixels per layout unit, with its origin at the
/// pixel point X, Y rounded to a whole pixel, and move to the origin. With a whole pixel
/// origin, the glyphs of a text get the same pixels when the view moves by a part of a
/// pixel: the text does not shimmer.
pub(crate) fn text_origin(cr: &Context, k: f64, x: f64, y: f64) {
    cr.set_matrix(Matrix::new(k, 0.0, 0.0, k, x.round(), y.round()));
    cr.move_to(0.0, 0.0);
}

/// Show valid markup with its tags, and other text as plain text. Return the images of
/// the `<img/>` elements of the markup.
fn set_body(layout: &pango::Layout, markup: &str) -> Vec<inline::Inline> {
    if let Some(images) = inline::set_markup(layout, markup) {
        return images;
    }
    if pango::parse_markup(markup, '\0').is_ok() {
        layout.set_markup(markup);
    } else {
        layout.set_text(markup);
    }
    Vec::new()
}

fn new_layout(pango: &pango::Context, font: &pango::FontDescription, width: f64) -> pango::Layout {
    let l = pango::Layout::new(pango);
    l.set_font_description(Some(font));
    l.set_width((width.max(1.0) * pango::SCALE as f64) as i32);
    l
}

/// Set the title text of node N in the title layout L: the title, or the title prefix, a
/// space and the title, which wraps to `PREFIXED_TITLE_LINES` lines, with the title after
/// the prefix in the regular weight and at `PREFIXED_TITLE_SIZE`. Return the bytes of the
/// prefix and its space, 0 without a prefix. The color of the title after the prefix comes
/// with the draw (see `prefix_ink`).
fn set_title(l: &pango::Layout, n: &Node) -> u32 {
    if n.title_prefix.is_empty() {
        l.set_text(&n.title);
        return 0;
    }
    let text = format!("{} {}", n.title_prefix, n.title);
    l.set_text(&text);
    l.set_wrap(pango::WrapMode::WordChar);
    l.set_height(-PREFIXED_TITLE_LINES);
    let start = (n.title_prefix.len() + 1) as u32;
    l.set_attributes(Some(&prefix_attrs(start, None)));
    start
}

/// The attributes of a title with a prefix of START bytes, for the title after the prefix:
/// the regular weight, `PREFIXED_TITLE_SIZE`, and the color INK when there is one.
fn prefix_attrs(start: u32, ink: Option<u32>) -> pango::AttrList {
    let attrs = pango::AttrList::new();
    let mut weight = pango::AttrInt::new_weight(pango::Weight::Normal);
    weight.set_start_index(start);
    attrs.insert(weight);
    let mut size = pango::AttrFloat::new_scale(PREFIXED_TITLE_SIZE);
    size.set_start_index(start);
    attrs.insert(size);
    if let Some(c) = ink {
        let ch = |s: u32| (((c >> s) & 0xff) * 257) as u16;
        let mut fg = pango::AttrColor::new_foreground(ch(16), ch(8), ch(0));
        fg.set_start_index(start);
        attrs.insert(fg);
    }
    attrs
}

/// Give the title after the title prefix of TEXT the color INK. A change of the color only:
/// the layout keeps its size. Nothing to do without a prefix or when it has INK already.
fn prefix_ink(text: &Text, ink: u32) {
    if text.prefix > 0 && text.prefix_ink.get() != Some(ink) {
        text.title.set_attributes(Some(&prefix_attrs(text.prefix, Some(ink))));
        text.prefix_ink.set(Some(ink));
    }
}

/// Body layout of node N at its full height (no ellipsis), and its images. The body of a
/// node with a title is at `BODY_SIZE` of FONT.
fn body_layout(pango: &pango::Context, font: &pango::FontDescription, n: &Node) -> (pango::Layout, Vec<inline::Inline>) {
    let body = if n.title.is_empty() && n.title_prefix.is_empty() {
        new_layout(pango, font, inner_width(n))
    } else {
        new_layout(pango, &panel::scaled(font, BODY_SIZE), inner_width(n))
    };
    // Wrap at word boundaries first. Pango breaks a word, a `<tt>` line or an
    // `allow_breaks="false"` span when it is wider than the node: it always keeps the width.
    body.set_wrap(pango::WrapMode::WordChar);
    let images = set_body(&body, &n.markup);
    (body, images)
}

/// Placeholder bars [X Y W H] of the lines of LAYOUT drawn at X, TOP.
fn line_bars(layout: &pango::Layout, x: f64, top: f64) -> Vec<[f64; 4]> {
    let mut bars = Vec::new();
    let mut it = layout.iter();
    loop {
        let (_, r) = it.line_extents();
        if r.width() > 0 {
            let (y, h) = (units(r.y()), units(r.height()));
            bars.push([x + units(r.x()), top + y + h * 0.3, units(r.width()), h * 0.4]);
        }
        if !it.next_line() {
            return bars;
        }
    }
}

/// Width available for the text of a node.
/// Tints the background of the characters A..B of the text of LAYOUT (a link under the
/// pointer) with HIGHLIGHT_ALPHA of their text color, or of FALLBACK without a text color.
fn highlight(layout: &pango::Layout, a: usize, b: usize, fallback: u32) {
    let text = layout.text();
    let byte = |c: usize| text.char_indices().nth(c).map_or(text.len(), |(i, _)| i) as u32;
    let (start, end) = (byte(a), byte(b));
    let attrs = layout.attributes().and_then(|l| l.copy()).unwrap_or_default();
    let ink = attrs
        .attributes()
        .iter()
        .filter(|at| at.type_() == pango::AttrType::Foreground && at.start_index() <= start && start < at.end_index())
        .filter_map(|at| at.downcast_ref::<pango::AttrColor>().map(|c| c.color()))
        .last()
        .map(|c| (c.red(), c.green(), c.blue()))
        .unwrap_or_else(|| {
            let ch = |s: u32| (((fallback >> s) & 0xff) * 257) as u16;
            (ch(16), ch(8), ch(0))
        });
    let mut bg = pango::AttrColor::new_background(ink.0, ink.1, ink.2);
    let mut alpha = pango::AttrInt::new_background_alpha((HIGHLIGHT_ALPHA * 65535.0) as u16);
    bg.set_start_index(start);
    bg.set_end_index(end);
    alpha.set_start_index(start);
    alpha.set_end_index(end);
    attrs.insert(bg);
    attrs.insert(alpha);
    layout.set_attributes(Some(&attrs));
}

fn inner_width(n: &Node) -> f64 {
    if n.kind == NodeKind::Frame { n.w } else { n.w - 2.0 * PAD }
}

#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Side {
    Left,
    Right,
    Top,
    Bottom,
}

/// Anchor sides of an edge from A to B: the facing sides on the axis with the larger gap.
fn sides(a: &Node, b: &Node) -> (Side, Side) {
    let gap_x = (b.x - a.x - a.w).max(a.x - b.x - b.w);
    let gap_y = (b.y - a.y - a.h).max(a.y - b.y - b.h);
    if gap_x >= gap_y {
        if b.x + b.w / 2.0 >= a.x + a.w / 2.0 { (Side::Right, Side::Left) } else { (Side::Left, Side::Right) }
    } else if b.y + b.h / 2.0 >= a.y + a.h / 2.0 {
        (Side::Bottom, Side::Top)
    } else {
        (Side::Top, Side::Bottom)
    }
}

/// Middle of side S of node N, and the outward unit normal of S.
fn anchor(n: &Node, s: Side) -> ((f64, f64), (f64, f64)) {
    match s {
        Side::Left => ((n.x, n.y + n.h / 2.0), (-1.0, 0.0)),
        Side::Right => ((n.x + n.w, n.y + n.h / 2.0), (1.0, 0.0)),
        Side::Top => ((n.x + n.w / 2.0, n.y), (0.0, -1.0)),
        Side::Bottom => ((n.x + n.w / 2.0, n.y + n.h), (0.0, 1.0)),
    }
}

/// Bezier control points of the edge from A to B. The drawing and the hit test use it.
fn curve(a: &Node, b: &Node) -> [(f64, f64); 4] {
    let (sa, sb) = sides(a, b);
    let (p0, n0) = anchor(a, sa);
    let (p3, n3) = anchor(b, sb);
    // Distance along the axis of the sides.
    let along = ((p3.0 - p0.0) * n0.0 + (p3.1 - p0.1) * n0.1).abs();
    let d = (along / 2.0).max(24.0);
    [p0, (p0.0 + n0.0 * d, p0.1 + n0.1 * d), (p3.0 + n3.0 * d, p3.1 + n3.1 * d), p3]
}

/// Curve of the edge in creation: it leaves the port to the right and points at X1, Y1.
fn overlay_curve([x0, y0, x1, y1]: [f64; 4]) -> [(f64, f64); 4] {
    let d = ((x1 - x0).abs() / 2.0).max(24.0);
    [(x0, y0), (x0 + d, y0), (x1, y1), (x1, y1)]
}

fn bezier(p: &[(f64, f64); 4], t: f64) -> (f64, f64) {
    let u = 1.0 - t;
    let (a, b, c, d) = (u * u * u, 3.0 * u * u * t, 3.0 * u * t * t, t * t * t);
    (a * p[0].0 + b * p[1].0 + c * p[2].0 + d * p[3].0, a * p[0].1 + b * p[1].1 + c * p[2].1 + d * p[3].1)
}

/// Unit direction of the curve at its end.
fn end_direction(p: &[(f64, f64); 4]) -> (f64, f64) {
    for q in [p[2], p[1], p[0]] {
        let (dx, dy) = (p[3].0 - q.0, p[3].1 - q.1);
        let len = (dx * dx + dy * dy).sqrt();
        if len > 1e-9 {
            return (dx / len, dy / len);
        }
    }
    (1.0, 0.0)
}

/// Arrow head of length LEN at the end of the curve: tip, then the two base corners.
fn arrow_head(p: &[(f64, f64); 4], len: f64) -> [(f64, f64); 3] {
    let (ux, uy) = end_direction(p);
    let (bx, by) = (p[3].0 - ux * len, p[3].1 - uy * len);
    let half = len * 0.5;
    [p[3], (bx - uy * half, by + ux * half), (bx + uy * half, by - ux * half)]
}

/// The part of curve P that ends at distance CUT from the end of P (de Casteljau split).
/// It is the same curve, so the hit test stays true to the drawing.
fn cut_end(p: &[(f64, f64); 4], cut: f64) -> [(f64, f64); 4] {
    let dist = |t| {
        let q = bezier(p, t);
        ((q.0 - p[3].0).powi(2) + (q.1 - p[3].1).powi(2)).sqrt()
    };
    let (mut t, mut hi) = (0.0, 1.0);
    for _ in 0..16 {
        let m = (t + hi) / 2.0;
        if dist(m) > cut { t = m } else { hi = m }
    }
    let lerp = |a: (f64, f64), b: (f64, f64)| (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t);
    let (a, b, c) = (lerp(p[0], p[1]), lerp(p[1], p[2]), lerp(p[2], p[3]));
    let (d, e) = (lerp(a, b), lerp(b, c));
    [p[0], a, d, lerp(d, e)]
}

/// Adds the curve to the path. With a head of length LEN, the curve stops under the
/// head, so that the line does not show past the tip.
fn add_curve(cr: &Context, p: &[(f64, f64); 4], head: Option<f64>) {
    let q = head.map_or(*p, |len| cut_end(p, len * 0.7));
    cr.move_to(q[0].0, q[0].1);
    cr.curve_to(q[1].0, q[1].1, q[2].0, q[2].1, q[3].0, q[3].1);
}

fn add_head(cr: &Context, p: &[(f64, f64); 4], len: f64) {
    let [a, b, c] = arrow_head(p, len);
    cr.move_to(a.0, a.1);
    cr.line_to(b.0, b.1);
    cr.line_to(c.0, c.1);
    cr.close_path();
}

/// Distance from point P to the segment A B.
fn segment_distance(p: (f64, f64), a: (f64, f64), b: (f64, f64)) -> f64 {
    let (dx, dy) = (b.0 - a.0, b.1 - a.1);
    let len2 = dx * dx + dy * dy;
    let t = if len2 > 0.0 { (((p.0 - a.0) * dx + (p.1 - a.1) * dy) / len2).clamp(0.0, 1.0) } else { 0.0 };
    ((p.0 - a.0 - t * dx).powi(2) + (p.1 - a.1 - t * dy).powi(2)).sqrt()
}

/// Distance from point P to the curve, on 32 segments.
fn curve_distance(p: (f64, f64), c: &[(f64, f64); 4]) -> f64 {
    let mut prev = c[0];
    let mut best = f64::INFINITY;
    for k in 1..=32 {
        let q = bezier(c, k as f64 / 32.0);
        best = best.min(segment_distance(p, prev, q));
        prev = q;
    }
    best
}

fn inside(px: f64, py: f64, x: f64, y: f64, w: f64, h: f64) -> bool {
    x <= px && px <= x + w && y <= py && py <= y + h
}

/// Fills a card and its border in few Cairo calls. The sides are boxes on pixel edges,
/// which Cairo fills fast; only the corners are curves. X0 Y0 X1 Y1 are on pixel edges,
/// the corner radius R and the border width B are whole pixels, and R is 0 or at least B.
fn card(cr: &Context, [x0, y0, x1, y1]: [f64; 4], r: f64, b: f64, fill: u32, border: u32) -> Result<(), cairo::Error> {
    let (w, h) = (x1 - x0, y1 - y0);
    rgb(cr, border);
    if r == 0.0 {
        cr.rectangle(x0, y0, w, h);
        cr.fill()?;
        if w > 2.0 * b && h > 2.0 * b {
            rgb(cr, fill);
            cr.rectangle(x0 + b, y0 + b, w - 2.0 * b, h - 2.0 * b);
            cr.fill()?;
        }
        return Ok(());
    }
    let q = std::f64::consts::FRAC_PI_2;
    let corners = [(x1 - r, y0 + r, -q), (x1 - r, y1 - r, 0.0), (x0 + r, y1 - r, q), (x0 + r, y0 + r, 2.0 * q)];
    let pies = |radius: f64| {
        for (cx, cy, a) in corners {
            cr.move_to(cx, cy);
            cr.arc(cx, cy, radius, a, a + q);
            cr.close_path();
        }
        cr.fill()
    };
    cr.rectangle(x0 + r, y0, w - 2.0 * r, b);
    cr.rectangle(x0 + r, y1 - b, w - 2.0 * r, b);
    cr.rectangle(x0, y0 + r, b, h - 2.0 * r);
    cr.rectangle(x1 - b, y0 + r, b, h - 2.0 * r);
    cr.fill()?;
    pies(r)?;
    rgb(cr, fill);
    cr.rectangle(x0 + r, y0 + b, w - 2.0 * r, h - 2.0 * b);
    cr.rectangle(x0 + b, y0 + r, r - b, h - 2.0 * r);
    cr.rectangle(x1 - r, y0 + r, r - b, h - 2.0 * r);
    cr.fill()?;
    pies(r - b)
}

fn rounded(cr: &Context, x: f64, y: f64, w: f64, h: f64, r: f64) {
    let r = r.min(w / 2.0).min(h / 2.0);
    let q = std::f64::consts::FRAC_PI_2;
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -q, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, q);
    cr.arc(x + r, y + h - r, r, q, 2.0 * q);
    cr.arc(x + r, y + r, r, 2.0 * q, 3.0 * q);
    cr.close_path();
}

/// Adds an ellipse to the path, as 4 Bezier curves.
fn ellipse(cr: &Context, cx: f64, cy: f64, rx: f64, ry: f64) {
    const K: f64 = 0.552_284_749_830_793_4;
    let (kx, ky) = (rx * K, ry * K);
    cr.move_to(cx + rx, cy);
    cr.curve_to(cx + rx, cy + ky, cx + kx, cy + ry, cx, cy + ry);
    cr.curve_to(cx - kx, cy + ry, cx - rx, cy + ky, cx - rx, cy);
    cr.curve_to(cx - rx, cy - ky, cx - kx, cy - ry, cx, cy - ry);
    cr.curve_to(cx + kx, cy - ry, cx + rx, cy - ky, cx + rx, cy);
    cr.close_path();
}

/// Moves the pixels of the box [X0 Y0 X1 Y1] (in pixels) to their gray by the part A: each
/// channel goes to the luminance 0.3 R + 0.59 G + 0.11 B. This is the result of the Cairo
/// operator HSL saturation with a gray source of opacity A, without the float path of pixman
/// (about 40 ms for a full HD canvas).
fn desaturate(cr: &Context, [x0, y0, x1, y1]: [i32; 4], a: f64) -> Result<(), cairo::Error> {
    let target = cr.target();
    target.flush();
    let s = ImageSurface::try_from(target).map_err(|_| cairo::Error::SurfaceTypeMismatch)?;
    let (w, h, stride) = (s.width(), s.height(), s.stride() as usize);
    let (x0, y0, x1, y1) = (x0.max(0), y0.max(0), x1.min(w), y1.min(h));
    if x0 >= x1 || y0 >= y1 {
        return Ok(());
    }
    let data = unsafe { cairo::ffi::cairo_image_surface_get_data(s.to_raw_none()) };
    if data.is_null() {
        return Err(cairo::Error::NullPointer);
    }
    // ponytail: one thread, about 1.3 ms for 1 M pixels; split the rows on threads if it is too slow.
    let k = (a * 256.0).round() as u32;
    let j = 256 - k;
    for y in y0..y1 {
        // SAFETY: the data has H rows of STRIDE bytes, of W ARGB32 pixels. The surface was
        // flushed, and Cairo does not use it in this loop.
        let row = unsafe { std::slice::from_raw_parts_mut(data.add(y as usize * stride).cast::<u32>(), w as usize) };
        for p in &mut row[x0 as usize..x1 as usize] {
            let v = *p;
            let (r, g, b) = ((v >> 16) & 0xff, (v >> 8) & 0xff, v & 0xff);
            let lk = ((77 * r + 151 * g + 28 * b) >> 8) * k;
            *p = (v & 0xff00_0000) | ((r * j + lk) >> 8) << 16 | ((g * j + lk) >> 8) << 8 | (b * j + lk) >> 8;
        }
    }
    s.mark_dirty_rectangle(x0, y0, x1 - x0, y1 - y0);
    Ok(())
}

/// Draws the decor ITEMS with the matrix M from item units to pixels: no rotation, the same
/// zoom on the two axes, and no parallax shift (the caller puts it in M). VIS is the box of
/// the target [X0 Y0 X1 Y1] in item units. PX is world units per logical pixel. Rectangles
/// and lines are cut to VIS, so that very large ones stay in the coordinate range of Cairo.
fn draw_items<'a>(cr: &Context, items: impl Iterator<Item = &'a Decor>, m: Matrix, vis: [f64; 4], px: f64) -> Result<(), cairo::Error> {
    let z = m.xx();
    for d in items {
        let [x0, y0, x1, y1] = d.bbox(px);
        if x1 < vis[0] || x0 > vis[2] || y1 < vis[1] || y0 > vis[3] {
            continue;
        }
        // The visible box with a margin E.
        let cut = |e: f64| [vis[0] - e, vis[1] - e, vis[2] + e, vis[3] + e];
        // Fast path: a gray rectangle with the saturation operator.
        if let (true, Shape::Rect([x0, y0, x1, y1, 0.0]), &Fill::Solid((c, a))) = (d.saturation, &d.shape, &d.fill) {
            if c >> 16 == (c >> 8) & 0xff && c >> 16 == c & 0xff {
                let to_px = |v: f64, lo: f64, hi: f64, o: f64| (v.clamp(lo, hi) * z + o).round() as i32;
                let (px0, px1) = (to_px(x0.min(*x1), vis[0], vis[2], m.x0()), to_px(x0.max(*x1), vis[0], vis[2], m.x0()));
                let (py0, py1) = (to_px(y0.min(*y1), vis[1], vis[3], m.y0()), to_px(y0.max(*y1), vis[1], vis[3], m.y0()));
                desaturate(cr, [px0, py0, px1, py1], a)?;
                continue;
            }
        }
        cr.set_matrix(m);
        match &d.shape {
            Shape::Rect([x0, y0, x1, y1, r]) => {
                // The radius of the whole rectangle, and a cut 2 R away: the cut part stays
                // 2 R high and wide, so that `rounded` keeps the radius.
                let r = r.min((x1 - x0).abs() / 2.0).min((y1 - y0).abs() / 2.0);
                let [l, t, rr, b] = cut(2.0 * r + px);
                let (x0, x1) = (x0.min(*x1).max(l), x0.max(*x1).min(rr));
                let (y0, y1) = (y0.min(*y1).max(t), y0.max(*y1).min(b));
                if r > 0.0 {
                    rounded(cr, x0, y0, x1 - x0, y1 - y0, r);
                } else {
                    cr.rectangle(x0, y0, x1 - x0, y1 - y0);
                }
            }
            Shape::Ellipse([cx, cy, rx, ry]) => ellipse(cr, *cx, *cy, *rx, *ry),
            Shape::Path(p) => {
                cr.move_to(p[0], p[1]);
                for q in p[2..].chunks_exact(2) {
                    cr.line_to(q[0], q[1]);
                }
                cr.close_path();
            }
            Shape::Line([ax, ay, bx, by, w]) => {
                let Some([ax, ay, bx, by]) = clip_segment([*ax, *ay, *bx, *by], cut(w * px)) else { continue };
                cr.move_to(ax, ay);
                cr.line_to(bx, by);
                cr.set_line_width(w * px);
            }
        }
        match d.fill {
            Fill::Solid((c, a)) => rgba(cr, c, a),
            Fill::Linear([x0, y0, x1, y1], i0, i1) => {
                let g = cairo::LinearGradient::new(x0, y0, x1, y1);
                stops(&g, i0, i1);
                cr.set_source(&g)?;
            }
            Fill::Radial([cx, cy, r], i0, i1) => {
                let g = cairo::RadialGradient::new(cx, cy, 0.0, cx, cy, r);
                stops(&g, i0, i1);
                cr.set_source(&g)?;
            }
        }
        if d.saturation {
            cr.set_operator(cairo::Operator::HslSaturation);
        }
        if matches!(d.shape, Shape::Line(_)) {
            cr.stroke()?;
        } else {
            cr.fill()?;
        }
        cr.set_operator(cairo::Operator::Over);
    }
    Ok(())
}

/// The parts of the box B [X0 Y0 X1 Y1] out of the box O, as boxes.
fn outside(b: [f64; 4], o: [f64; 4]) -> Vec<[f64; 4]> {
    let (y0, y1) = (b[1].max(o[1]), b[3].min(o[3]));
    let parts = [
        [b[0], b[1], b[2], b[3].min(o[1])],
        [b[0], b[1].max(o[3]), b[2], b[3]],
        [b[0], y0, b[2].min(o[0]), y1],
        [b[0].max(o[2]), y0, b[2], y1],
    ];
    parts.into_iter().filter(|p| p[2] > p[0] && p[3] > p[1]).collect()
}

/// Adds the two color stops INK0 (at 0) and INK1 (at 1) to the gradient G.
fn stops(g: &cairo::Gradient, ink0: Ink, ink1: Ink) {
    let f = |c: u32, s: u32| ((c >> s) & 0xff) as f64 / 255.0;
    for (o, (c, a)) in [(0.0, ink0), (1.0, ink1)] {
        g.add_color_stop_rgba(o, f(c, 16), f(c, 8), f(c, 0), a);
    }
}

/// The part of the segment [X0 Y0 X1 Y1] in the box [L T R B] (Liang-Barsky), or None.
fn clip_segment([ax, ay, bx, by]: [f64; 4], [l, t, r, b]: [f64; 4]) -> Option<[f64; 4]> {
    let (dx, dy) = (bx - ax, by - ay);
    let (mut t0, mut t1) = (0.0f64, 1.0f64);
    for (p, q) in [(-dx, ax - l), (dx, r - ax), (-dy, ay - t), (dy, b - ay)] {
        if p == 0.0 {
            if q < 0.0 {
                return None;
            }
        } else if p < 0.0 {
            t0 = t0.max(q / p);
        } else {
            t1 = t1.min(q / p);
        }
    }
    (t0 <= t1).then_some([ax + t0 * dx, ay + t0 * dy, ax + t1 * dx, ay + t1 * dy])
}

/// Adds a rounded box [X Y W H] with corner radius R and a tip of half width T at x TX
/// to the path. The tip points down from the bottom side when DOWN, else up from the top side.
fn bubble(cr: &Context, [x, y, w, h]: [f64; 4], r: f64, tx: f64, t: f64, down: bool) {
    let q = std::f64::consts::FRAC_PI_2;
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -q, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, q);
    if down {
        cr.line_to(tx + t, y + h);
        cr.line_to(tx, y + h + t);
        cr.line_to(tx - t, y + h);
    }
    cr.arc(x + r, y + h - r, r, q, 2.0 * q);
    cr.arc(x + r, y + r, r, 2.0 * q, 3.0 * q);
    if !down {
        cr.line_to(tx - t, y);
        cr.line_to(tx, y - t);
        cr.line_to(tx + t, y);
    }
    cr.close_path();
}

/// A soft shadow or glow around a rounded box. The halo of each box size is an image made
/// once in nine parts: the four corners come from a small sprite (one for each corner radius),
/// and the sides repeat its middle row and column. So a frame draws a halo with one copy and
/// no blur, and a zoom makes one image for each new box size.
struct Halo {
    /// Corner radius in pixels, pixel scale, color, opacity factor and kind (`halo`) of the sprite.
    key: (f64, f64, u32, f64, u8),
    sprite: ImageSurface,
    /// The middle row and the middle column of the sprite, repeated.
    row: SurfacePattern,
    col: SurfacePattern,
    /// The box in the sprite is at (M, M) and has a side of 2 K + 1. A corner part is K wide.
    m: f64,
    k: f64,
    /// Extents of the halo outside the box.
    side: f64,
    top: f64,
    bottom: f64,
    /// Halo images by box size in pixels, with the last frame that used them.
    sized: HashMap<(i64, i64), (ImageSurface, u64)>,
}

impl Halo {
    /// LAYERS are (y offset, spread, opacity) in pixels. They add up to a soft edge.
    fn new(key: (f64, f64, u32, f64, u8), layers: &[(f64, f64, f64)]) -> Result<Halo, cairo::Error> {
        let (r, _, color, k_alpha, _) = key;
        let max = |f: fn(&(f64, f64, f64)) -> f64| layers.iter().map(f).fold(0.0, f64::max);
        let (side, top, bottom) = (max(|l| l.1), max(|l| l.1 - l.0), max(|l| l.0 + l.1));
        let m = side.max(top).max(bottom);
        let k = r + max(|l| l.0.abs());
        let (b, size) = (2.0 * k + 1.0, 2.0 * (m + k) + 1.0);
        let sprite = ImageSurface::create(Format::ARgb32, size as i32, size as i32)?;
        let c = Context::new(&sprite)?;
        for &(dy, s, a) in layers {
            rounded(&c, m - s, m - s + dy, b + 2.0 * s, b + 2.0 * s, r + s);
            rgba(&c, color, a * k_alpha);
            c.fill()?;
        }
        // Clear the box (1 pixel smaller: the node covers its edge), so that the halo does
        // not show through a faded node.
        c.set_operator(cairo::Operator::Clear);
        rounded(&c, m + 1.0, m + 1.0, b - 2.0, b - 2.0, (r - 1.0).max(0.0));
        c.fill()?;
        drop(c);
        let strip = |w: f64, h: f64| -> Result<SurfacePattern, cairo::Error> {
            let s = ImageSurface::create(Format::ARgb32, w as i32, h as i32)?;
            let c = Context::new(&s)?;
            let mid = -(m + k);
            c.set_source_surface(&sprite, if w == 1.0 { mid } else { 0.0 }, if h == 1.0 { mid } else { 0.0 })?;
            c.paint()?;
            let p = SurfacePattern::create(&s);
            p.set_extend(cairo::Extend::Repeat);
            Ok(p)
        };
        let (row, col) = (strip(size, 1.0)?, strip(1.0, size)?);
        Ok(Halo { key, sprite, row, col, m, k, side, top, bottom, sized: HashMap::new() })
    }

    /// Draws the halo around the box X0 Y0 X1 Y1 in whole pixels in FRAME. CR has the
    /// identity matrix. A box smaller than the corner parts gets no halo. A box larger than
    /// HALO_MAX_PX gets its nine parts each time, so that the cache stays small.
    /// ALPHA under 1 paints the halo with that opacity.
    // ponytail: the nine-part path of a box larger than HALO_MAX_PX ignores ALPHA; such a
    // box is a very large selected node or card at a large zoom.
    fn draw(&mut self, cr: &Context, [x0, y0, x1, y1]: [f64; 4], frame: u64, alpha: f64) -> Result<(), cairo::Error> {
        let (k, side, top, bottom) = (self.k, self.side, self.top, self.bottom);
        let (w, h) = (x1 - x0, y1 - y0);
        if w < 2.0 * k + 1.0 || h < 2.0 * k + 1.0 {
            return Ok(());
        }
        if (w + 2.0 * side) * (h + top + bottom) > HALO_MAX_PX {
            return self.pieces(cr, [x0, y0, x1, y1]);
        }
        let size = (w as i64, h as i64);
        if !self.sized.contains_key(&size) {
            let img = ImageSurface::create(Format::ARgb32, (w + 2.0 * side) as i32, (h + top + bottom) as i32)?;
            self.pieces(&Context::new(&img)?, [side, top, side + w, top + h])?;
            self.sized.insert(size, (img, frame));
        }
        let (img, used) = self.sized.get_mut(&size).unwrap();
        *used = frame;
        cr.set_source_surface(&*img, x0 - side, y0 - top)?;
        // The four sides out of the box, and the four corner squares in it.
        for [x, y, w, h] in [
            [x0 - side, y0 - top, w + 2.0 * side, top],
            [x0 - side, y1, w + 2.0 * side, bottom],
            [x0 - side, y0, side, h],
            [x1, y0, side, h],
            [x0, y0, k, k],
            [x1 - k, y0, k, k],
            [x0, y1 - k, k, k],
            [x1 - k, y1 - k, k, k],
        ] {
            if w > 0.0 && h > 0.0 {
                cr.rectangle(x, y, w, h);
            }
        }
        if alpha >= 1.0 {
            return cr.fill();
        }
        cr.save()?;
        cr.clip();
        cr.paint_with_alpha(alpha)?;
        cr.restore()
    }

    /// Draws the halo of the box X0 Y0 X1 Y1 in nine parts.
    fn pieces(&self, cr: &Context, [x0, y0, x1, y1]: [f64; 4]) -> Result<(), cairo::Error> {
        let (m, k, side, top, bottom) = (self.m, self.k, self.side, self.top, self.bottom);
        let (w, h) = (x1 - x0, y1 - y0);
        let size = self.sprite.width() as f64;
        let (lx, rx, ty, by) = (x0 - m, x1 + m - size, y0 - m, y1 + m - size);
        for (sx, sy, x, y, h) in
            [(lx, ty, x0 - side, y0 - top, top + k), (rx, ty, x1 - k, y0 - top, top + k), (lx, by, x0 - side, y1 - k, k + bottom), (rx, by, x1 - k, y1 - k, k + bottom)]
        {
            cr.set_source_surface(&self.sprite, sx, sy)?;
            cr.rectangle(x, y, side + k, h);
            cr.fill()?;
        }
        for (p, dx, dy, [x, y, w, h]) in [
            (&self.row, lx, 0.0, [x0 - side, y0 + k, side, h - 2.0 * k]),
            (&self.row, rx, 0.0, [x1, y0 + k, side, h - 2.0 * k]),
            (&self.col, 0.0, by, [x0 + k, y1, w - 2.0 * k, bottom]),
            (&self.col, 0.0, ty, [x0 + k, y0 - top, w - 2.0 * k, top]),
        ] {
            if w > 0.0 && h > 0.0 {
                p.set_matrix(cairo::Matrix::new(1.0, 0.0, 0.0, 1.0, -dx, -dy));
                cr.set_source(p)?;
                cr.rectangle(x, y, w, h);
                cr.fill()?;
            }
        }
        Ok(())
    }
}

/// Theme T with each color mixed with the background by D (the focus fade).
fn dim_theme(t: &Theme, d: f64) -> Theme {
    let f = |c: u32| mix(c, t.background, d);
    Theme { fill: f(t.fill), border: f(t.border), title: f(t.title), text: f(t.text), edge: f(t.edge), selection: f(t.selection), ..t.clone() }
}

/// Color A mixed with color B: T = 0 gives A, T = 1 gives B.
pub(crate) fn mix(a: u32, b: u32, t: f64) -> u32 {
    let ch = |s: u32| {
        let (x, y) = (((a >> s) & 0xff) as f64, ((b >> s) & 0xff) as f64);
        ((x + (y - x) * t).round() as u32) << s
    };
    ch(16) | ch(8) | ch(0)
}

/// One edge to draw in a frame.
struct Visible<'a> {
    p: Route,
    e: &'a Edge,
    /// The edge or one of its nodes is selected.
    sel: bool,
    alpha: f64,
    fx: EdgeFx,
    /// The fade of the focus toward the background, 0 when the edge is in focus.
    dim: f64,
    /// The color of the edge (`Scene::edge_colors`) as it draws, None for the theme edge color.
    ink: Option<u32>,
}

/// NODE moved up by its hover lift, PX world units per logical pixel.
fn lifted(n: &Node, fx: Fx, px: f64) -> Node {
    Node { y: n.y - fx.lift * LIFT_PX * px, ..n.clone() }
}

/// The part of the Bezier curve P from its start to the parameter T (de Casteljau).
fn sub_curve(p: &[(f64, f64); 4], t: f64) -> [(f64, f64); 4] {
    let l = |a: (f64, f64), b: (f64, f64)| (a.0 + (b.0 - a.0) * t, a.1 + (b.1 - a.1) * t);
    let (p01, p12, p23) = (l(p[0], p[1]), l(p[1], p[2]), l(p[2], p[3]));
    let (p012, p123) = (l(p01, p12), l(p12, p23));
    [p[0], p01, p012, l(p012, p123)]
}

/// Dash style of an edge kind: 0 solid, 1 dashed, 2 flow.
fn dash_style(k: EdgeKind) -> u8 {
    match k {
        EdgeKind::Dashed => 1,
        EdgeKind::Flow => 2,
        _ => 0,
    }
}

/// Strokes the edges of G (one selection state and one dash style) in COLOR with opacity
/// ALPHA, then fills their arrow heads. PX is world units per logical pixel. TIME is the board clock.
/// Solid edges go through MASK (see stroke.rs): Cairo strokes many long edges much slower.
/// VECTOR: solid edges are Cairo strokes too, not the pixel mask (an export to SVG).
#[allow(clippy::too_many_arguments)]
fn edge_group(cr: &Context, mask: &mut Mask, g: &[&Visible], color: u32, alpha: f64, px: f64, time: f64, vector: bool) -> Result<(), cairo::Error> {
    let sel = g[0].sel;
    // The effects of the first edge: a group of more than one edge has the default effects.
    let fx = g[0].fx;
    let head = HEAD_PX * px * if sel { 1.15 } else { 1.0 } * fx.width.sqrt();
    let width = (if sel { EDGE_SEL_PX } else { EDGE_PX }) * px * fx.width;
    // A growing edge draws the first part of its curve, and its head fades in at the tip.
    let len = fx.length;
    if len <= 0.0 {
        return Ok(());
    }
    let part = |v: &Visible| if len < 1.0 { v.p.part(len) } else { v.p };
    let head_alpha = if len < 1.0 { ((len - 0.7) / 0.3).clamp(0.0, 1.0) } else { 1.0 };
    let cut = head_alpha >= 1.0;
    if dash_style(g[0].e.kind) == 0 && !vector {
        // The same curves as `add_curve`, in pixels.
        let m = cr.matrix();
        for v in g {
            let q = part(v);
            let p = if v.e.kind == EdgeKind::Line || !cut { q } else { q.cut_end(head * 0.7) };
            p.to_mask(mask, &m, width * m.xx() / 2.0);
        }
        let f = |s: u32| ((color >> s) & 0xff) as f64 / 255.0;
        mask.paint(cr, (f(16), f(8), f(0), alpha))?;
        if head_alpha <= 0.0 {
            return Ok(());
        }
        for v in g.iter().filter(|v| v.e.kind != EdgeKind::Line) {
            part(v).add_head(cr, head);
        }
        rgba(cr, color, alpha * head_alpha);
        return cr.fill();
    }
    for v in g {
        part(v).add(cr, (v.e.kind != EdgeKind::Line && cut).then_some(head));
    }
    cr.set_line_width(width);
    match dash_style(g[0].e.kind) {
        1 => cr.set_dash(&[5.0 * px, 4.0 * px], 0.0),
        2 => {
            // A faint track, and dashes that move from the source to the target:
            // a smaller dash offset moves the pattern forward on the path.
            rgba(cr, color, alpha * 0.3);
            cr.stroke_preserve()?;
            let period = 2.0 * FLOW_DASH_PX * px;
            cr.set_dash(&[FLOW_DASH_PX * px, FLOW_DASH_PX * px], (-time * FLOW_SPEED_PX * px).rem_euclid(period));
        }
        _ => {}
    }
    rgba(cr, color, alpha);
    cr.stroke()?;
    cr.set_dash(&[], 0.0);
    if head_alpha <= 0.0 {
        return Ok(());
    }
    for v in g.iter().filter(|v| v.e.kind != EdgeKind::Line) {
        part(v).add_head(cr, head);
    }
    rgba(cr, color, alpha * head_alpha);
    cr.fill()
}

impl Default for Scene {
    fn default() -> Self {
        let pango = pangocairo::FontMap::new().create_context();
        // Slight hinting, hinted metrics and gray antialias: at one pixel per layout unit (zoom 1,
        // and the text with a screen size) the glyphs start on whole pixels and their stems
        // fit the pixel grid, so the text is crisper (measured at zoom 1: 14 to 25 % fewer
        // gray edge pixels). Other zooms keep the same crispness.
        // The layout does not depend on the zoom: Cairo scales it, and the text keeps its shape.
        let mut opts = cairo::FontOptions::new().expect("cairo font options");
        opts.set_hint_metrics(cairo::HintMetrics::On);
        opts.set_hint_style(cairo::HintStyle::Slight);
        opts.set_antialias(cairo::Antialias::Gray);
        pangocairo::functions::context_set_font_options(&pango, Some(&opts));
        pango.set_round_glyph_positions(false);
        let theme = Theme::default();
        let (font, bold) = fonts(&theme.font);
        Scene {
            slots: Vec::new(),
            index: HashMap::new(),
            edges: Vec::new(),
            selected_nodes: HashSet::new(),
            selected_edges: HashSet::new(),
            overlay_rect: None,
            overlay_line: None,
            link: None,
            edge_sides: HashMap::new(),
            flow_pulse: false,
            backdrop: Vec::new(),
            hud: Vec::new(),
            hud_style: None,
            text_min_px: MIN_TEXT_PX,
            image_label: ImageLabel::default(),
            caption_screen: false,
            decor: Vec::new(),
            popover: None,
            popover_hover: None,
            popover_map: None,
            toolbar: None,
            toolbar_hover: None,
            toolbar_map: None,
            actions: None,
            actions_map: None,
            chrome: panel::Chrome::default(),
            theme,
            font,
            bold,
            labels: HashMap::new(),
            zoom: 1.0,
            pixel_scale: 1.0,
            drawn: 0,
            time: 0.0,
            animated: false,
            minimap: false,
            minimap_map: None,
            halos: Vec::new(),
            exact_colors: false,
            mask: None,
            frame: 0,
            pango,
            edge_fx: HashMap::new(),
            focus: None,
            crossfade: None,
            veil: None,
            guide: None,
            pattern: Pattern::Dots,
            edge_colors: HashMap::new(),
            decor_cache: None,
            last: None,
            cull: None,
            show_dirty: false,
            dirty: None,
            scratch: None,
            clean: false,
        }
    }
}

fn fonts(desc: &str) -> (pango::FontDescription, pango::FontDescription) {
    let font = pango::FontDescription::from_string(desc);
    let mut bold = font.clone();
    bold.set_weight(pango::Weight::Semibold);
    (font, bold)
}

impl Scene {
    /// Nodes in z-order.
    pub fn nodes(&self) -> impl Iterator<Item = &Node> {
        self.slots.iter().map(|s| &s.node)
    }

    pub fn node(&self, id: &str) -> Option<&Node> {
        self.index.get(id).map(|&i| &self.slots[i].node)
    }

    fn reindex(&mut self, from: usize) {
        for i in from..self.slots.len() {
            self.index.insert(self.slots[i].node.id.clone(), i);
        }
    }

    /// Replaces all nodes. Keeps the layouts of a node whose text and size did not change,
    /// and the image, the effects and the highlight of a node whose ID stays.
    /// Returns the duplicate ID if there is one; the scene does not change then.
    pub fn set_nodes(&mut self, nodes: Vec<Node>) -> Result<(), String> {
        let mut index = HashMap::with_capacity(nodes.len());
        for (i, n) in nodes.iter().enumerate() {
            if index.insert(n.id.clone(), i).is_some() {
                return Err(n.id.clone());
            }
        }
        let mut old: HashMap<String, Slot> = self.slots.drain(..).map(|s| (s.node.id.clone(), s)).collect();
        self.slots = nodes
            .into_iter()
            .map(|node| match old.remove(&node.id) {
                Some(s) => Slot { text: s.text.filter(|_| s.node.same_text(&node)), node, alpha: 1.0, image: s.image, frames: s.frames, fx: s.fx, highlight: s.highlight, style: s.style },
                None => Slot { node, text: None, alpha: 1.0, image: None, frames: None, fx: Fx::default(), highlight: None, style: None },
            })
            .collect();
        self.index = index;
        Ok(())
    }

    /// Adds the node on top, or replaces the node with the same ID in its place.
    pub fn put_node(&mut self, node: Node) {
        match self.index.get(&node.id) {
            Some(&i) => {
                let slot = &mut self.slots[i];
                if !slot.node.same_text(&node) {
                    slot.text = None;
                }
                slot.node = node;
            }
            None => {
                self.index.insert(node.id.clone(), self.slots.len());
                self.slots.push(Slot { node, text: None, alpha: 1.0, image: None, frames: None, fx: Fx::default(), highlight: None, style: None });
            }
        }
    }

    /// Returns false when the ID is unknown.
    pub fn remove_node(&mut self, id: &str) -> bool {
        let Some(i) = self.index.remove(id) else { return false };
        self.slots.remove(i);
        self.selected_nodes.remove(id);
        self.reindex(i);
        true
    }

    /// Removes the nodes IDS in one pass. Returns the count of nodes removed.
    pub fn remove_nodes(&mut self, ids: &HashSet<String>) -> usize {
        let Some(from) = ids.iter().filter_map(|id| self.index.get(id)).min().copied() else { return 0 };
        let n = self.slots.len();
        self.slots.retain(|s| !ids.contains(&s.node.id));
        for id in ids {
            self.index.remove(id);
            self.selected_nodes.remove(id);
        }
        self.reindex(from);
        n - self.slots.len()
    }

    /// Returns false when the ID is unknown.
    pub fn move_node(&mut self, id: &str, x: f64, y: f64) -> bool {
        let Some(&i) = self.index.get(id) else { return false };
        let n = &mut self.slots[i].node;
        n.x = x;
        n.y = y;
        true
    }

    /// Sets the box [X Y W H] of the node. A new size drops the text layout. Returns false
    /// when the ID is unknown.
    pub fn set_node_box(&mut self, id: &str, [x, y, w, h]: [f64; 4]) -> bool {
        let Some(&i) = self.index.get(id) else { return false };
        let s = &mut self.slots[i];
        if (s.node.w, s.node.h) != (w, h) {
            s.text = None;
        }
        (s.node.x, s.node.y, s.node.w, s.node.h) = (x, y, w, h);
        true
    }

    /// Moves the node to the top of the z-order. Returns false when the ID is unknown.
    pub fn raise_node(&mut self, id: &str) -> bool {
        let Some(&i) = self.index.get(id) else { return false };
        let slot = self.slots.remove(i);
        self.slots.push(slot);
        self.reindex(i);
        true
    }

    /// Sets the opacity of the node, 0 to 1. Returns false when the ID is unknown.
    pub fn set_node_opacity(&mut self, id: &str, alpha: f64) -> bool {
        let Some(&i) = self.index.get(id) else { return false };
        self.slots[i].alpha = alpha.clamp(0.0, 1.0);
        true
    }

    /// Sets the effect PROP of the node to V: "scale" (0 to 4), "alpha", "lift", "ring", "port",
    /// "grow", "select", "drop" (0 to 1) or "ghost" (non-zero is true). Err for an unknown ID, an
    /// unknown PROP or a value out of range.
    pub fn set_node_fx(&mut self, id: &str, prop: &str, v: f64) -> Result<(), String> {
        let &i = self.index.get(id).ok_or_else(|| format!("Unknown node ID: {id}"))?;
        let fx = &mut self.slots[i].fx;
        let (slot, max) = match prop {
            "scale" => (&mut fx.scale, 4.0),
            "alpha" => (&mut fx.alpha, 1.0),
            "lift" => (&mut fx.lift, 1.0),
            "ring" => (&mut fx.ring, 1.0),
            "port" => (&mut fx.port, 1.0),
            "grow" => (&mut fx.grow, 1.0),
            "select" => (&mut fx.select, 1.0),
            "drop" => (&mut fx.drop, 1.0),
            "ghost" => {
                fx.ghost = v != 0.0;
                return Ok(());
            }
            _ => return Err(format!("Unknown node effect: {prop}")),
        };
        if !(0.0..=max).contains(&v) {
            return Err(format!("Bad value {v} for the node effect {prop}"));
        }
        *slot = v;
        Ok(())
    }

    /// Sets the effect PROP of the edge to V: "width" (0.5 to 4), "mix", "length" or "alpha"
    /// (0 to 1).
    /// Err for an unknown ID, an unknown PROP or a value out of range.
    pub fn set_edge_fx(&mut self, id: &str, prop: &str, v: f64) -> Result<(), String> {
        if !self.edges.iter().any(|e| e.id == id) {
            return Err(format!("Unknown edge ID: {id}"));
        }
        let (range, f): (_, fn(&mut EdgeFx) -> &mut f64) = match prop {
            "width" => (0.5..=4.0, |f| &mut f.width),
            "mix" => (0.0..=1.0, |f| &mut f.mix),
            "length" => (0.0..=1.0, |f| &mut f.length),
            "alpha" => (0.0..=1.0, |f| &mut f.alpha),
            _ => return Err(format!("Unknown edge effect: {prop}")),
        };
        if !range.contains(&v) {
            return Err(format!("Bad value {v} for the edge effect {prop}"));
        }
        let fx = self.edge_fx.entry(id.to_string()).or_default();
        *f(fx) = v;
        if *fx == EdgeFx::default() {
            self.edge_fx.remove(id);
        }
        Ok(())
    }

    /// Fades the nodes and edges that are not in NODES and EDGES toward the background by DIM
    /// (0 to 1). DIM 0 turns the focus off.
    pub fn set_focus(&mut self, dim: f64, nodes: HashSet<String>, edges: HashSet<String>) {
        self.focus = (dim > 0.0).then_some(Focus { dim: dim.min(1.0), nodes, edges });
    }

    /// Highlights the body characters START..END of the node, or nothing for None.
    /// Returns false when the ID is unknown.
    pub fn set_highlight(&mut self, id: &str, range: Option<(usize, usize)>) -> bool {
        let Some(&i) = self.index.get(id) else { return false };
        let s = &mut self.slots[i];
        if s.highlight != range {
            s.highlight = range;
            s.text = None;
        }
        true
    }

    /// Keeps a copy of PIXELS (a frame of W x H pixels, ARGB32). The next renders paint it
    /// over the new frame with the opacity of `set_crossfade` (1 at the start).
    pub fn crossfade_start(&mut self, pixels: &[u32], w: i32, h: i32) -> Result<(), cairo::Error> {
        let data: Vec<u8> = pixels.iter().flat_map(|p| p.to_ne_bytes()).collect();
        let copy = ImageSurface::create_for_data(data, Format::ARgb32, w, h, w * 4)?;
        self.crossfade = Some((copy, 1.0));
        Ok(())
    }

    /// Draws the veil of a screen transition over the canvas. CR has the identity matrix.
    fn draw_veil(&self, cr: &Context, width: f64, height: f64) -> Result<(), cairo::Error> {
        let Some(v) = self.veil else { return Ok(()) };
        rgba(cr, v.color, v.alpha);
        cr.rectangle(0.0, 0.0, width, height);
        if let Some(r) = v.radius {
            // The hole: 1 is the distance from its center to the farthest corner of the canvas.
            let (cx, cy) = v.center.unwrap_or((width / 2.0, height / 2.0));
            let far = cx.max(width - cx).hypot(cy.max(height - cy));
            cr.new_sub_path();
            cr.arc_negative(cx, cy, r * far, 0.0, -std::f64::consts::TAU);
        }
        cr.fill()
    }

    /// Sets the opacity of the crossfade copy, 0 to 1. 0 drops the copy.
    pub fn set_crossfade(&mut self, alpha: f64) {
        match &mut self.crossfade {
            Some(c) if alpha > 0.0 => c.1 = alpha.min(1.0),
            _ => self.crossfade = None,
        }
    }

    /// Sets the image of the node: the file at PATH (`.svg` or PNG), or no image for None.
    /// Returns None when the ID is unknown, else true when the file is read.
    pub fn set_node_image(&mut self, id: &str, path: Option<&Path>, tint: Option<u32>, flip: bool) -> Option<bool> {
        let &i = self.index.get(id)?;
        let image = path.and_then(image::load);
        let ok = image.is_some();
        self.slots[i].image = image.map(|image| NodeImage { image, tint, flip });
        Some(ok)
    }

    /// Sets the images of an animated node: the files PATHS at FPS images per second, with
    /// the clock offset PHASE in seconds. No file removes the animation. A file that cannot
    /// be read is not in the animation. Returns None when the ID is unknown, else true when
    /// all files are read.
    pub fn set_node_frames(&mut self, id: &str, paths: &[&Path], fps: f64, phase: f64) -> Option<bool> {
        let &i = self.index.get(id)?;
        let images: Vec<_> = paths.iter().filter_map(|p| image::load(p)).collect();
        let ok = images.len() == paths.len();
        self.slots[i].frames = (!images.is_empty()).then_some(Frames { images, fps, phase });
        Some(ok)
    }

    /// Bounding box [X Y W H] of all nodes, or None when there is no node.
    pub fn bounds(&self) -> Option<[f64; 4]> {
        let mut it = self.slots.iter().filter(|s| !s.fx.ghost).map(|s| &s.node);
        let n = it.next()?;
        let b = it.fold([n.x, n.y, n.x + n.w, n.y + n.h], |b, n| {
            [b[0].min(n.x), b[1].min(n.y), b[2].max(n.x + n.w), b[3].max(n.y + n.h)]
        });
        Some([b[0], b[1], b[2] - b[0], b[3] - b[1]])
    }

    /// Draws the minimap in each frame when ON.
    pub fn set_minimap(&mut self, on: bool) {
        self.minimap = on;
        if !on {
            self.minimap_map = None;
        }
    }

    /// The world point that the minimap of the last frame shows at pixel PX, PY,
    /// or None when the pixel is outside the minimap or there is no minimap.
    pub fn minimap_hit(&self, px: f64, py: f64) -> Option<(f64, f64)> {
        let m = self.minimap_map?;
        let [x, y, w, h] = m.panel;
        inside(px, py, x, y, w, h).then(|| ((px - m.ox) / m.k, (py - m.oy) / m.k))
    }

    /// The popover of the last frame at the world point X, Y as (NODE-ID, KEY), or None.
    /// KEY is empty outside the buttons. The space between the card and the node is a part of the card.
    pub fn popover_hit(&self, x: f64, y: f64) -> Option<(String, String)> {
        let m = self.popover_map.as_ref()?;
        let on = |[x0, y0, x1, y1]: [f64; 4]| x0 <= x && x <= x1 && y0 <= y && y <= y1;
        if !on(m.card) {
            return None;
        }
        let key = m.buttons.iter().find(|b| on(b.1)).map_or("", |b| &b.0);
        Some((m.node.clone(), key.to_string()))
    }

    /// Replaces all edges.
    pub fn set_edges(&mut self, edges: Vec<Edge>) {
        self.edge_fx.retain(|id, _| edges.iter().any(|e| &e.id == id));
        self.edge_colors.clear();
        self.edges = edges;
        self.labels.clear();
    }

    /// Adds the edge, or replaces the edge with the same ID.
    pub fn put_edge(&mut self, edge: Edge) {
        match self.edges.iter_mut().find(|e| e.id == edge.id) {
            Some(e) => *e = edge,
            None => self.edges.push(edge),
        }
    }

    /// Returns false when the ID is unknown.
    pub fn remove_edge(&mut self, id: &str) -> bool {
        let Some(i) = self.edges.iter().position(|e| e.id == id) else { return false };
        self.edges.remove(i);
        self.selected_edges.remove(id);
        self.edge_fx.remove(id);
        self.edge_colors.remove(id);
        true
    }

    /// Replaces the selection. Unknown IDs are kept but match nothing.
    pub fn set_selection(&mut self, nodes: HashSet<String>, edges: HashSet<String>) {
        self.selected_nodes = nodes;
        self.selected_edges = edges;
    }

    pub fn set_theme(&mut self, theme: Theme) {
        if theme.font != self.theme.font {
            (self.font, self.bold) = fonts(&theme.font);
            for s in &mut self.slots {
                s.text = None;
            }
            self.labels.clear();
        }
        self.theme = theme;
    }

    /// Font size in pixels at zoom 1.
    fn font_px(&self) -> f64 {
        match self.font.size() {
            0 => 10.0 * PX_PER_PT,
            s if self.font.is_size_absolute() => units(s),
            s => units(s) * PX_PER_PT,
        }
    }

    /// Sets the look of the labels of image nodes.
    pub fn set_image_label(&mut self, label: ImageLabel) {
        for s in self.slots.iter_mut().filter(|s| s.node.kind == NodeKind::Image) {
            s.text = None;
        }
        self.image_label = label;
    }

    /// Font size in world units at zoom 1 of the labels of image nodes.
    fn image_label_px(&self) -> f64 {
        match self.image_label {
            ImageLabel { text: true, size: Some(pt), .. } => pt * PX_PER_PT,
            _ => self.font_px(),
        }
    }

    /// The reach of the label of an image node of width W, in world units: the half width
    /// from the middle of the node and the height below the node. PX is world units per
    /// logical pixel. A label with a screen size has logical pixels in place of world units.
    fn label_reach(&self, w: f64, px: f64) -> (f64, f64) {
        let (half, below) = (w.max(IMAGE_LABEL_W) / 2.0 + 6.0, 3.0 * self.image_label_px() + 4.0);
        match self.image_label.screen {
            true => (half * px, below * px + IMAGE_LABEL_GAP_PX * px),
            false => (half, below + IMAGE_LABEL_GAP_PX * px),
        }
    }

    fn text(&mut self, i: usize) -> &Text {
        if self.slots[i].text.is_none() && self.slots[i].node.kind == NodeKind::Caption {
            // The body only, centered on the two axes, with no margin and no clip.
            let n = &self.slots[i].node;
            let body = new_layout(&self.pango, &self.font, n.w);
            body.set_wrap(pango::WrapMode::WordChar);
            body.set_alignment(pango::Alignment::Center);
            let images = set_body(&body, &n.markup);
            let top = (n.h - units(body.size().1)) / 2.0;
            let mut bars = line_bars(&body, 0.0, top);
            inline::bars(&body, &images, 0.0, top, &mut bars);
            let title = new_layout(&self.pango, &self.bold, 1.0);
            self.slots[i].text = Some(Text { title, body, title_h: 0.0, body_top: top, fits: true, bars, images, footer: None, footer_h: 0.0, prefix: 0, prefix_ink: Cell::new(None) });
        }
        if self.slots[i].text.is_none() && self.slots[i].node.kind == NodeKind::Image {
            // The title is a one line label below the node. No body.
            let n = &self.slots[i].node;
            let font = match self.image_label {
                ImageLabel { text: false, .. } => self.font.clone(),
                ImageLabel { size: None, .. } => self.bold.clone(),
                ImageLabel { size: Some(pt), .. } => {
                    let mut f = self.bold.clone();
                    f.set_size((pt * pango::SCALE as f64) as i32);
                    f
                }
            };
            let title = new_layout(&self.pango, &font, n.w.max(IMAGE_LABEL_W));
            title.set_ellipsize(pango::EllipsizeMode::End);
            title.set_single_paragraph_mode(true);
            title.set_text(&n.title);
            let title_h = if n.title.is_empty() { 0.0 } else { units(title.size().1) };
            let body = new_layout(&self.pango, &self.font, 1.0);
            self.slots[i].text = Some(Text { title, body, title_h, body_top: 0.0, fits: true, bars: Vec::new(), images: Vec::new(), footer: None, footer_h: 0.0, prefix: 0, prefix_ink: Cell::new(None) });
        }
        if self.slots[i].text.is_none() {
            let n = &self.slots[i].node;
            let title = new_layout(&self.pango, &self.bold, inner_width(n));
            title.set_ellipsize(pango::EllipsizeMode::End);
            title.set_single_paragraph_mode(true);
            let prefix = set_title(&title, n);
            let title_h = if title.text().is_empty() { 0.0 } else { units(title.size().1) };
            let body_top = PAD + title_h + if title_h > 0.0 && !n.markup.is_empty() { TITLE_GAP } else { 0.0 };
            let (footer, footer_h) = self.footer_layout(n);
            // The same layout as `text_height`. A height limit only when the body does not
            // fit: Pango can drop the last line at a limit equal to the height of the text.
            let (body, images) = body_layout(&self.pango, &self.font, n);
            if let Some((a, b)) = self.slots[i].highlight {
                highlight(&body, a, b, self.theme.selection);
            }
            let room = n.h - PAD - body_top - footer_h;
            // A body with images that does not fit is cut by the clip of the node: the
            // ellipsis drops whole lines, and an image line is tall.
            if units(body.size().1) > room + 0.01 && images.is_empty() {
                body.set_height(((room * pango::SCALE as f64) as i32).max(1));
                body.set_ellipsize(pango::EllipsizeMode::End);
                // Pango shows at least one line. Show no body when its first line does not fit.
                if units(body.iter().line_extents().1.height()) > room + 0.5 {
                    body.set_text("");
                }
            }
            let (bw, bottom) = match body.text().is_empty() {
                true => (0, PAD + title_h),
                false => (body.size().0, body_top + units(body.size().1)),
            };
            let fw = footer.as_ref().map_or(0, |f| f.size().0);
            let fits = PAD + units(title.size().0).max(units(bw)).max(units(fw)) <= n.w + 0.01 && bottom + footer_h <= n.h + 0.01;
            let mut bars = Vec::new();
            if title_h > 0.0 {
                let (x, y) = if n.kind == NodeKind::Frame { (0.0, -title_h - GAP) } else { (PAD, PAD) };
                bars.push([x, y + title_h * 0.25, units(title.size().0), title_h * 0.5]);
            }
            if n.kind != NodeKind::Frame && !n.markup.is_empty() {
                bars.extend(line_bars(&body, PAD, body_top));
                inline::bars(&body, &images, PAD, body_top, &mut bars);
            }
            if let Some(f) = &footer {
                bars.extend(line_bars(f, PAD, n.h - PAD - units(f.size().1)));
            }
            self.slots[i].text = Some(Text { title, body, title_h, body_top, fits, bars, images, footer, footer_h, prefix, prefix_ink: Cell::new(None) });
        }
        self.slots[i].text.as_ref().unwrap()
    }

    /// Height in world units that node ID needs to show all its title and body.
    pub fn text_height(&mut self, id: &str) -> Option<f64> {
        let i = *self.index.get(id)?;
        match self.slots[i].node.kind {
            NodeKind::Image => return Some(self.slots[i].node.h),
            NodeKind::Caption => return Some(units(self.text(i).body.size().1)),
            _ => {}
        }
        let (body_top, footer_h) = (self.text(i).body_top, self.text(i).footer_h);
        let n = &self.slots[i].node;
        let body_h = if n.markup.is_empty() { 0.0 } else { units(body_layout(&self.pango, &self.font, n).0.size().1) };
        Some(body_top + body_h + footer_h + PAD)
    }

    /// The footer layout of node N (one line, the theme font at `FOOTER_SIZE` of its size,
    /// an ellipsis at the end) and its height with `FOOTER_GAP`, or (None, 0) without a footer.
    /// A frame has no footer.
    fn footer_layout(&self, n: &Node) -> (Option<pango::Layout>, f64) {
        if n.footer.is_empty() || n.kind == NodeKind::Frame {
            return (None, 0.0);
        }
        let l = new_layout(&self.pango, &panel::scaled(&self.font, FOOTER_SIZE), inner_width(n));
        l.set_text(&n.footer);
        l.set_ellipsize(pango::EllipsizeMode::End);
        l.set_single_paragraph_mode(true);
        let h = units(l.size().1) + FOOTER_GAP;
        (Some(l), h)
    }

    /// Character index in the body text under the world point X, Y.
    /// The outer None means an unknown ID, the inner None means no body text there.
    pub fn text_index_at(&mut self, id: &str, x: f64, y: f64) -> Option<Option<usize>> {
        let i = *self.index.get(id)?;
        let n = self.slots[i].node.clone();
        if matches!(n.kind, NodeKind::Frame | NodeKind::Image | NodeKind::Caption) || !inside(x, y, n.x, n.y, n.w, n.h) {
            return Some(None);
        }
        // The text draws at the text zoom, from the top left corner of the padding.
        let k = self.zoom / text_zoom(self.zoom, self.pixel_scale) * pango::SCALE as f64;
        let text = self.text(i);
        let (lx, ly) = ((x - n.x - PAD) * k, (y - n.y - PAD) * k - (text.body_top - PAD) * pango::SCALE as f64);
        let (hit, byte, _) = text.body.xy_to_index(lx as i32, ly as i32);
        if !hit {
            return Some(None);
        }
        let body = text.body.text();
        Some(body.as_str().get(..byte as usize).map(|t| t.chars().count()))
    }

    /// The top element at the world point X, Y as (TYPE, ID, PART), or None.
    /// The port and the resize handle have their pixel size at the zoom of the last frame.
    pub fn hit(&mut self, x: f64, y: f64, tol: f64) -> Option<(&'static str, String, &'static str)> {
        let px = self.pixel_scale / self.zoom;
        // The grab handles of the selected edges are above the nodes.
        let r = route::END_PX * px + tol;
        for (id, p, q) in self.edge_handles(px) {
            for (c, part) in [(q, "to"), (p, "from")] {
                if (x - c.0).hypot(y - c.1) <= r {
                    return Some(("edge", id.to_string(), part));
                }
            }
        }
        for i in (0..self.slots.len()).rev() {
            let (n, fx) = (&self.slots[i].node, self.slots[i].fx);
            if n.kind == NodeKind::Caption || fx.ghost {
                continue;
            }
            let (nx, ny, w, h) = (n.x, n.y, n.w, n.h);
            let selected = self.selected_nodes.contains(&n.id);
            // An image node has no port and no resize handle. A port hint that shows is a port.
            let port = selected || (fx.port >= 0.5 && matches!(n.kind, NodeKind::Card | NodeKind::Text));
            if n.kind != NodeKind::Image
                && port
                && route::port_at(nx, ny, w, h, (x, y), PORT_PX * (1.0 + PORT_GROW * fx.grow) * px + tol)
            {
                return Some(("node", n.id.clone(), "port"));
            }
            if n.kind != NodeKind::Image && selected {
                let half = HANDLE_PX / 2.0 * px + tol;
                if (x - nx - w).abs() <= half && (y - ny - h).abs() <= half {
                    return Some(("node", n.id.clone(), "resize"));
                }
            }
            let on = if n.kind == NodeKind::Frame {
                let border = inside(x, y, nx - tol, ny - tol, w + 2.0 * tol, h + 2.0 * tol)
                    && !inside(x, y, nx + tol, ny + tol, w - 2.0 * tol, h - 2.0 * tol);
                border || {
                    let t = self.text(i);
                    let tw = units(t.title.size().0);
                    t.title_h > 0.0 && inside(x, y, nx, ny - t.title_h - GAP, tw, t.title_h + GAP)
                }
            } else if n.kind == NodeKind::Image && !n.title.is_empty() {
                // The label below an image node is part of the node: a press on it takes the node.
                // ponytail: the box is the label reach with about one and a half lines of text,
                // not the exact text box; measure the text if two labels get too near.
                let (half, below) = self.label_reach(w, px);
                inside(x, y, nx, ny, w, h) || inside(x, y, nx + w / 2.0 - half, ny + h, 2.0 * half, below * 0.55)
            } else {
                inside(x, y, nx, ny, w, h)
            };
            if on {
                return Some(("node", self.slots[i].node.id.clone(), "body"));
            }
        }
        let mut best: Option<(f64, &Edge)> = None;
        for e in &self.edges {
            let (Some(a), Some(b)) = (self.node(&e.from), self.node(&e.to)) else { continue };
            let p = route::edge_path(a, b, e.kind, self.edge_sides.get(&e.id).copied().unwrap_or_default());
            let on_label = self.label_box(e, &p).is_some_and(|[lx, ly, lw, lh]| inside(x, y, lx, ly, lw, lh));
            let Some(d) = (if on_label { Some(0.0) } else { p.distance((x, y), tol) }) else { continue };
            if d <= tol && best.is_none_or(|(bd, _)| d < bd) {
                best = Some((d, e));
            }
        }
        best.map(|(_, e)| ("edge", e.id.clone(), ""))
    }

    /// Draws the full frame into `pixels`.
    ///
    /// # Safety
    ///
    /// `pixels` must point to `width * height` writable u32 values (ARGB32, row-major),
    /// valid until this function returns.
    pub unsafe fn render(&mut self, pixels: *mut u32, width: i32, height: i32, view: View) -> Result<(), cairo::Error> {
        unsafe { self.render_part(pixels, width, height, view, false) }
    }

    /// Draws into `pixels` only the parts of the frame that changed since the last frame
    /// (see `dirty`). The other pixels must be the pixels of the last frame. A change of the
    /// view, the theme, the canvas or of most of the canvas draws the full frame.
    ///
    /// # Safety
    ///
    /// As `render`.
    pub unsafe fn render_partial(&mut self, pixels: *mut u32, width: i32, height: i32, view: View) -> Result<(), cairo::Error> {
        unsafe { self.render_part(pixels, width, height, view, true) }
    }

    /// `render` (PARTIAL false) or `render_partial`.
    unsafe fn render_part(&mut self, pixels: *mut u32, width: i32, height: i32, view: View, partial: bool) -> Result<(), cairo::Error> {
        let region = self.plan_frame((pixels as usize, width, height), view, partial);
        let region = match region {
            Ok(r) => r,
            Err(e) => {
                self.last = None;
                return Err(e);
            }
        };
        self.dirty = region.as_ref().map(|r| (0..r.num_rectangles()).map(|k| r.rectangle(k)).map(|b| [b.x(), b.y(), b.width(), b.height()]).collect());
        let surface = unsafe {
            ImageSurface::create_for_data_unsafe(pixels.cast(), Format::ARgb32, width, height, width * 4)?
        };
        let cr = Context::new(&surface)?;
        // A partial frame draws its paths without a clip, as a full frame, into a copy of
        // the canvas, and copies its region to the canvas: a clip changes the antialiasing.
        let drawn = match &region {
            None => self.draw(&cr, width as f64, height as f64, view),
            Some(r) if r.is_empty() => Ok(()),
            Some(r) => (|| {
                let copy = match self.scratch.take() {
                    Some(c) if (c.width(), c.height()) == (width, height) => c,
                    _ => ImageSurface::create(Format::ARgb32, width, height)?,
                };
                self.draw(&Context::new(&copy)?, width as f64, height as f64, view)?;
                dirty::add_region(&cr, r);
                cr.clip();
                cr.set_operator(cairo::Operator::Source);
                cr.set_source_surface(&copy, 0.0, 0.0)?;
                cr.paint()?;
                cr.set_operator(cairo::Operator::Over);
                self.scratch = Some(copy);
                Ok(())
            })(),
        };
        self.cull = None;
        if let Err(e) = drawn {
            self.last = None;
            return Err(e);
        }
        // The crossfade copy over the new frame. A copy of another size does not draw.
        if let Some((copy, a)) = &self.crossfade {
            if (copy.width(), copy.height()) == (width, height) {
                cr.identity_matrix();
                cr.set_source_surface(copy, 0.0, 0.0)?;
                cr.paint_with_alpha(*a)?;
            }
        }
        if self.show_dirty {
            self.tint_dirty(&cr, region.is_some())?;
        }
        drop(cr);
        surface.flush();
        Ok(())
    }

    /// The shadow (KIND 0), the glow (KIND 1), the lift shadow (KIND 2) or the panel shadow
    /// (KIND 3) for the corner radius R in pixels.
    fn halo(&mut self, r: f64, kind: u8) -> Result<&mut Halo, cairo::Error> {
        let s = self.pixel_scale;
        let t = &self.theme;
        let glow = kind == 1;
        let key = match glow {
            true => (r, s, t.selection, 1.0, kind),
            false => (r, s, 0x000000, if tone::dark(t.background) { 3.0 } else { 1.0 }, kind),
        };
        if let Some(i) = self.halos.iter().position(|h| h.key == key) {
            return Ok(&mut self.halos[i]);
        }
        let whole = |v: f64| (v * s).round();
        let layers: Vec<_> = match kind {
            1 => GLOW.iter().map(|&(w, a)| (0.0, whole(w), a)).collect(),
            0 => SHADOW.iter().map(|&(dy, w, a)| (whole(dy), whole(w), a)).collect(),
            3 => panel::panel_shadow(s),
            _ => LIFT_SHADOW.iter().map(|&(dy, w, a)| (whole(dy), whole(w), a)).collect(),
        };
        // ponytail: a small cache that drops all sprites when it is full; a zoom makes at most
        // one sprite for each whole pixel of corner radius.
        if self.halos.len() >= 16 {
            self.halos.clear();
        }
        self.halos.push(Halo::new(key, &layers)?);
        Ok(self.halos.last_mut().unwrap())
    }

    /// Background dots in world space, on pixel centers like the node boxes. One row of dots
    /// goes into a small strip, then each row of dots is one copy of the strip. Between two
    /// spacing steps, the dots of the finer step fade in, so that the grid never becomes noise.
    /// The pattern `Scene::pattern` sets the shape: dots, plus marks in the same strips, or
    /// lines (see `grid_lines`).
    fn grid(&self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        if self.pattern == Pattern::None {
            return Ok(());
        }
        let cross = self.pattern == Pattern::Cross;
        let (z, scale) = (view.zoom, self.pixel_scale);
        let min = GRID_MIN_PX * scale;
        let mut s = GRID;
        while s * z < min {
            s *= 2.0;
        }
        // Opacity of the dots that are not on the grid of twice the spacing.
        let fine = if s > GRID { ((s * z - min) / min).clamp(0.0, 1.0) } else { 1.0 };
        // A plus mark has arms of CROSS_PX and a line of whole pixels.
        let (lw, arm) = (scale.round().max(1.0), (CROSS_PX * scale).round());
        let r = if cross { arm + lw } else { DOT_PX * scale };
        let half = r.ceil() as i32;
        let strip_h = 2 * half + 1;
        // A small lightness step from the background, and less at a small zoom, where the
        // dots are many on the screen.
        let c = tone::dot(self.theme.background, self.theme.title);
        let zoom_fade = DOT_FADE_MIN + (1.0 - DOT_FADE_MIN) * ((z / scale - DOT_FADE_ZOOM[0]) / (DOT_FADE_ZOOM[1] - DOT_FADE_ZOOM[0])).clamp(0.0, 1.0);
        // Index of the first visible column and row, and their pixel positions.
        let first = |v: f64| (v / s).ceil() as i64;
        let pos = |k: i64, v: f64| ((k as f64 * s - v) * z).floor() + 0.5;
        let even = |k: i64| k.rem_euclid(2) == 0;
        if matches!(self.pattern, Pattern::Grid | Pattern::Lines) {
            // Opaque lines: a crossing has the color of one line, not two.
            let ink = |a: f64| mix(self.theme.background, c, a * zoom_fade * LINE_SOFT);
            let levels = [(false, fine), (true, 1.0)];
            if self.pattern == Pattern::Grid {
                // The vertical lines go into a strip of rows, then each band of rows is one
                // copy of the strip: a column of 1 pixel costs much more to fill.
                let sh = (LINE_STRIP as f64).min(height).max(1.0);
                let strip = ImageSurface::create(Format::Rgb24, width as i32, sh as i32)?;
                let sc = Context::new(&strip)?;
                rgb(&sc, self.theme.background);
                sc.paint()?;
                for (coarse, a) in levels.into_iter().filter(|l| l.1 >= 0.02) {
                    let mut k = first(view.x);
                    while pos(k, view.x) < width + lw {
                        if even(k) == coarse {
                            sc.rectangle(pos(k, view.x) - 0.5, 0.0, lw, sh);
                        }
                        k += 1;
                    }
                    rgb(&sc, ink(a));
                    sc.fill()?;
                }
                drop(sc);
                let mut top = 0.0;
                while top < height {
                    cr.set_source_surface(&strip, 0.0, top)?;
                    cr.rectangle(0.0, top, width, sh.min(height - top));
                    cr.fill()?;
                    top += sh;
                }
            }
            for (coarse, a) in levels {
                if a < 0.02 {
                    continue;
                }
                let mut k = first(view.y);
                while pos(k, view.y) < height + lw {
                    if even(k) == coarse {
                        cr.rectangle(0.0, pos(k, view.y) - 0.5, width, lw);
                    }
                    k += 1;
                }
                rgb(cr, ink(a));
                cr.fill()?;
            }
            return Ok(());
        }
        let row = |coarse_row: bool| -> Result<ImageSurface, cairo::Error> {
            // An opaque strip on the background color: its copy is a plain blit.
            let strip = ImageSurface::create(Format::Rgb24, width as i32, strip_h)?;
            let sc = Context::new(&strip)?;
            rgb(&sc, self.theme.background);
            sc.paint()?;
            for (coarse, a) in [(true, 1.0), (false, fine)] {
                if a < 0.02 {
                    continue;
                }
                let mut k = first(view.x);
                while pos(k, view.x) < width + r {
                    if (coarse_row && even(k)) == coarse {
                        let (cx, cy) = (pos(k, view.x), half as f64 + 0.5);
                        if cross {
                            // On whole pixels from the pixel of the dot. The two arms are one
                            // path: the middle is filled once.
                            let (x0, y0) = (cx - 0.5, cy - 0.5);
                            sc.rectangle(x0 - arm, y0, 2.0 * arm + lw, lw);
                            sc.rectangle(x0, y0 - arm, lw, 2.0 * arm + lw);
                        } else {
                            sc.arc(cx, cy, r, 0.0, std::f64::consts::TAU);
                            sc.close_path();
                        }
                    }
                    k += 1;
                }
                rgba(&sc, c, a * zoom_fade * if cross { CROSS_SOFT } else { 1.0 });
                sc.fill()?;
            }
            Ok(strip)
        };
        // When all dots have the same opacity, all rows are the same strip.
        let coarse_row = row(true)?;
        let fine_row = match fine {
            f if f < 0.02 => None,
            f if f >= 1.0 => Some(coarse_row.clone()),
            _ => Some(row(false)?),
        };
        let mut k = first(view.y);
        while pos(k, view.y) < height + r {
            let src = if even(k) { Some(&coarse_row) } else { fine_row.as_ref() };
            if let Some(src) = src {
                let top = pos(k, view.y) - 0.5 - half as f64;
                cr.set_source_surface(src, 0.0, top)?;
                cr.rectangle(0.0, top, width, strip_h as f64);
                cr.fill()?;
            }
            k += 1;
        }
        Ok(())
    }

    /// The backdrop rectangles in pixel coordinates (identity matrix). Each rectangle is cut
    /// to the canvas first, so that very large rectangles stay in the coordinate range of
    /// Cairo, and its gradient goes between the colors at the cut ends.
    fn draw_backdrop(&self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        let z = view.zoom;
        // Whole pixels: two rectangles with a common side have no seam.
        let dx = |v: f64| ((v - view.x) * z).clamp(-1.0, width + 1.0).round();
        let dy = |v: f64| ((v - view.y) * z).clamp(-1.0, height + 1.0).round();
        for b in &self.backdrop {
            let [x0, y0, x1, y1] = b.rect;
            let (px0, py0, px1, py1) = (dx(x0), dy(y0), dx(x1), dy(y1));
            if px1 <= px0 || py1 <= py0 {
                continue;
            }
            cr.rectangle(px0, py0, px1 - px0, py1 - py0);
            if b.top == b.bottom {
                rgb(cr, b.top);
            } else {
                let g = cairo::LinearGradient::new(0.0, py0, 0.0, py1);
                g.set_extend(cairo::Extend::Pad);
                let f = |c: u32, s: u32| ((c >> s) & 0xff) as f64 / 255.0;
                for py in [py0, py1] {
                    let t = ((py / z + view.y - y0) / (y1 - y0)).clamp(0.0, 1.0);
                    let ch = |s: u32| f(b.top, s) + (f(b.bottom, s) - f(b.top, s)) * t;
                    g.add_color_stop_rgb(if py == py0 { 0.0 } else { 1.0 }, ch(16), ch(8), ch(0));
                }
                cr.set_source(&g)?;
            }
            cr.fill()?;
        }
        Ok(())
    }

    /// The HUD texts in pixel coordinates (identity matrix), on an outline in the background color.
    fn draw_hud(&self, cr: &Context, width: f64, height: f64) -> Result<(), cairo::Error> {
        let s = self.pixel_scale;
        for item in &self.hud {
            if let Some(icon) = &item.image {
                cr.identity_matrix();
                image::draw_box(cr, &icon.0, hud_image_box(item, &icon.0, width, height, s), 1.0)?;
                continue;
            }
            // ponytail: a new layout for each item and frame (some microseconds); cache them
            // in the scene if a HUD gets many items.
            let mut font = self.bold.clone();
            font.set_size((item.size * pango::SCALE as f64) as i32);
            let l = pango::Layout::new(&self.pango);
            l.set_font_description(Some(&font));
            l.set_text(&item.text);
            let (lw, lh) = (units(l.size().0) * s, units(l.size().1) * s);
            let x = item.fx * width - item.align * lw;
            let y = if item.py >= 0.0 { item.py * s } else { height + item.py * s - lh };
            text_origin(cr, s, x, y);
            let (outline, lw) = self.hud_style.unwrap_or((Some(self.theme.background), HUD_OUTLINE_PX));
            if let Some(c) = outline.filter(|_| lw > 0.0) {
                pangocairo::functions::layout_path(cr, &l);
                rgb(cr, c);
                cr.set_line_width(2.0 * lw);
                cr.stroke()?;
            }
            rgb(cr, item.color.unwrap_or(self.theme.title));
            cr.move_to(0.0, 0.0);
            pangocairo::functions::show_layout(cr, &l);
        }
        cr.identity_matrix();
        Ok(())
    }

    /// The decor items of the front layer (FRONT true) or of the back layer, for a canvas of
    /// WIDTH x HEIGHT. WORLD is the world matrix, set again at the end. Each run of items with the same parallax (see `DecorLayer`) draws at
    /// the view of its layer rounded to a whole pixel, from its image or directly: the two
    /// give the same pixels. `prepare_decor` must run first in the frame.
    fn draw_decor(&mut self, cr: &Context, front: bool, world: Matrix, view: View, width: f64, height: f64) -> Result<(), cairo::Error> {
        let z = view.zoom;
        // World units per logical pixel.
        let px = self.pixel_scale / z;
        let region = self.cull.as_ref().map(|c| c.region.clone());
        let Some(c) = self.decor_cache.as_mut() else { return Ok(()) };
        let budget = DECOR_CACHE_CANVASES * width * height;
        for i in 0..c.layers.len() {
            if c.layers[i].front != front {
                continue;
            }
            let used: f64 = c.layers.iter().enumerate().filter(|&(k, _)| k != i).filter_map(|(_, l)| l.image.as_ref()).map(|(s, _, _)| s.width() as f64 * s.height() as f64).sum();
            let l = &mut c.layers[i];
            let (sx, sy) = ((l.parallax * view.x * z).round(), (view.y * z).round());
            if c.warm && l.cache && !l.region.is_some_and(|r| r[0] <= sx && r[1] <= sy && r[2] >= sx + width && r[3] >= sy + height) {
                // A new image around the view, cut to the box of the items.
                let (mw, mh) = ((width * DECOR_MARGIN).round(), (height * DECOR_MARGIN).round());
                let r = [sx - mw, sy - mh, sx + width + mw, sy + height + mh];
                let b = l.bbox;
                let [x0, y0, x1, y1] = [r[0].max((b[0] * z).floor() - 2.0), r[1].max((b[1] * z).floor() - 2.0), r[2].min((b[2] * z).ceil() + 2.0), r[3].min((b[3] * z).ceil() + 2.0)];
                let (old_region, old_image) = (l.region.replace(r), l.image.take());
                if x1 > x0 && y1 > y0 {
                    if used + (x1 - x0) * (y1 - y0) > budget {
                        // ponytail: the first layers in draw order get the space; choose by
                        // the draw cost if a decor has more large layers than the budget.
                        l.cache = false;
                        l.region = None;
                    } else {
                        let image = ImageSurface::create(Format::ARgb32, (x1 - x0) as i32, (y1 - y0) as i32)?;
                        let icr = Context::new(&image)?;
                        icr.set_line_join(cairo::LineJoin::Round);
                        // Keep the pixels of the old image, and draw the items only out of
                        // the old region: a slide of the view draws a strip, not the image.
                        let mut parts = vec![[x0, y0, x1, y1]];
                        if let Some(o) = old_region {
                            if let Some((old, ox, oy)) = &old_image {
                                icr.set_source_surface(old, ox - x0, oy - y0)?;
                                icr.paint()?;
                            }
                            parts = outside([x0, y0, x1, y1], o);
                        }
                        let items = l.items.iter().map(|&k| &c.decor[k]);
                        for [ax, ay, bx, by] in parts {
                            icr.save()?;
                            icr.identity_matrix();
                            icr.rectangle(ax - x0, ay - y0, bx - ax, by - ay);
                            icr.clip();
                            draw_items(&icr, items.clone(), Matrix::new(z, 0.0, 0.0, z, -x0, -y0), [ax / z, ay / z, bx / z, by / z], px)?;
                            icr.restore()?;
                        }
                        drop(icr);
                        image.flush();
                        l.image = Some((image, x0, y0));
                    }
                }
            }
            if c.warm && l.cache {
                if let Some((image, x0, y0)) = &l.image {
                    cr.identity_matrix();
                    cr.set_source_surface(image, x0 - sx, y0 - sy)?;
                    // A partial frame copies only its region.
                    cr.save()?;
                    if let Some(r) = &region {
                        dirty::add_region(cr, r);
                        cr.clip();
                    }
                    cr.paint()?;
                    cr.restore()?;
                }
                continue;
            }
            let items = l.items.iter().map(|&k| &c.decor[k]);
            draw_items(cr, items, Matrix::new(z, 0.0, 0.0, z, -sx, -sy), [sx / z, sy / z, (sx + width) / z, (sy + height) / z], px)?;
        }
        cr.set_matrix(world);
        Ok(())
    }

    /// Make the decor layers for this frame, or keep them: see `DecorCache`.
    fn prepare_decor(&mut self, width: f64, height: f64, view: View) {
        let key = [width.to_bits(), height.to_bits(), view.zoom.to_bits(), self.pixel_scale.to_bits()];
        match &mut self.decor_cache {
            Some(c) if c.key == key && c.decor == self.decor => c.warm = true,
            _ => self.decor_cache = Some(DecorCache::new(&self.decor, key, self.pixel_scale / view.zoom)),
        }
    }

    /// The popover in pixel coordinates (identity matrix), and its map for the hit test.
    /// No popover when its node is unknown or not in the view.
    fn draw_popover(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        self.popover_map = None;
        let (s, z, t) = (self.pixel_scale, view.zoom, self.theme.clone());
        let Some(p) = &self.popover else { return Ok(()) };
        let Some(n) = self.node(&p.node) else { return Ok(()) };
        let (nx0, ny0) = ((n.x - view.x) * z, (n.y - view.y) * z);
        let (nx1, ny1) = (nx0 + n.w * z, ny0 + n.h * z);
        if nx1 < 0.0 || nx0 > width || ny1 < 0.0 || ny0 > height {
            return Ok(());
        }
        // ponytail: two new layouts for each frame (some microseconds), like the HUD.
        let line = |font: &pango::FontDescription, text: &str| {
            let l = new_layout(&self.pango, font, POP_TEXT_W);
            l.set_ellipsize(pango::EllipsizeMode::End);
            l.set_single_paragraph_mode(true);
            l.set_text(text);
            let size = if text.is_empty() { (0.0, 0.0) } else { (units(l.size().0), units(l.size().1)) };
            (l, size)
        };
        let ((title, (tw, th)), (sub, (sw, sh))) = (line(&self.bold, &p.title), line(&self.font, &p.subtitle));
        let sub_y = if th > 0.0 { th + 2.0 } else { 0.0 };
        let text_h = if sh > 0.0 { sub_y + sh } else { th };
        // Sizes in logical pixels.
        let nb = p.buttons.len() as f64;
        let buttons_w = if nb > 0.0 { nb * POP_BUTTON + (nb - 1.0) * POP_BUTTON_GAP + 16.0 } else { 0.0 };
        let text_x = POP_PAD_X + POP_BAR + 8.0;
        let (w, h) = ((text_x + tw.max(sw) + buttons_w + POP_PAD_X) * s, (text_h.max(if nb > 0.0 { POP_BUTTON } else { 0.0 }) + 2.0 * POP_PAD_Y) * s);
        let (w, h) = (w.round(), h.round());
        // Centered on the node and in the canvas, above the node, or below it when there is no room above.
        let (cx, m, gap) = ((nx0 + nx1) / 2.0, 8.0 * s, POP_GAP * s);
        let x = if width - w > 2.0 * m { (cx - w / 2.0).clamp(m, width - m - w) } else { cx - w / 2.0 }.round();
        let down = ny0 - gap - h >= 0.0;
        let y = if down { ny0 - gap - h } else { ny1 + gap }.round();
        let (node, accent) = (p.node.clone(), p.accent);
        let buttons: Vec<_> = p.buttons.iter().map(|(k, i, tip)| (k.clone(), i.clone(), tip.clone())).collect();
        let frame = self.frame;
        self.halo((POP_RADIUS * s).round(), 0)?.draw(cr, [x, y, x + w, y + h], frame, 1.0)?;
        let (r, tip_h, lw) = (POP_RADIUS * s, POP_TIP * s, s.round().max(1.0));
        let tx = cx.clamp(x + r + tip_h, x + w - r - tip_h);
        bubble(cr, [x + lw / 2.0, y + lw / 2.0, w - lw, h - lw], r, tx, tip_h, down);
        rgb(cr, t.fill);
        cr.fill_preserve()?;
        rgba(cr, t.border, 0.6);
        cr.set_line_width(lw);
        cr.stroke()?;
        rounded(cr, x + POP_PAD_X * s, y + POP_PAD_Y * s, POP_BAR * s, h - 2.0 * POP_PAD_Y * s, POP_BAR * s / 2.0);
        rgb(cr, accent);
        cr.fill()?;
        let ty = y + (h - text_h * s) / 2.0;
        for (l, ly, c) in [(&title, 0.0, t.title), (&sub, sub_y, t.text)] {
            text_origin(cr, s, x + text_x * s, ty + ly * s);
            rgb(cr, c);
            pangocairo::functions::show_layout(cr, l);
        }
        cr.identity_matrix();
        let world = |[x0, y0, x1, y1]: [f64; 4]| [x0 / z + view.x, y0 / z + view.y, x1 / z + view.x, y1 / z + view.y];
        let (bs, by) = (POP_BUTTON * s, (y + (h - POP_BUTTON * s) / 2.0).round());
        let mut map = Vec::with_capacity(buttons.len());
        let mut tip = None;
        for (i, (key, icon, text)) in buttons.into_iter().enumerate() {
            let bx = (x + w - (POP_PAD_X + buttons_w - 16.0 - i as f64 * (POP_BUTTON + POP_BUTTON_GAP)) * s).round();
            let hover = self.popover_hover.as_ref() == Some(&key);
            rounded(cr, bx, by, bs, bs, 6.0 * s);
            rgb(cr, mix(t.fill, t.title, if hover { 0.16 } else { 0.07 }));
            cr.fill()?;
            if hover && !text.is_empty() {
                tip = Some((text, [bx, by, bx + bs, by + bs]));
            }
            if let Some(image) = icon {
                let o = ((POP_BUTTON - POP_ICON) / 2.0 * s).round();
                image::draw(cr, &NodeImage { image, tint: Some(t.text), flip: false }, [bx + o, by + o, bs - 2.0 * o, bs - 2.0 * o])?;
            }
            map.push((key, world([bx, by, bx + bs, by + bs])));
        }
        // The tip of the hovered button: below the card and its point, or above it when
        // there is no room below.
        if let Some((text, button)) = tip {
            let bar = if down { [x, y, x + w, y + h + tip_h] } else { [x, y - tip_h, x + w, y + h] };
            self.draw_tip(cr, width, height, &text, bar, button, (false, (0.5, 0.0)))?;
        }
        // The card and the space to the node: the pointer goes from the node to the card on the popover.
        let card = if down { [x, y, x + w, ny0] } else { [x, ny1, x + w, y + h] };
        self.popover_map = Some(PopoverMap { node, card: world(card), buttons: map });
        Ok(())
    }

    /// The look of an image node without an image: a dashed rounded box in the edge color
    /// with a "?" in the middle. X0 Y0 X1 Y1 are on pixel edges, R is the corner radius, and
    /// PX is world units per logical pixel. CR has the world matrix.
    fn placeholder(&self, cr: &Context, [x0, y0, x1, y1]: [f64; 4], r: f64, px: f64) -> Result<(), cairo::Error> {
        let lw = 1.5 * px;
        rounded(cr, x0 + lw / 2.0, y0 + lw / 2.0, x1 - x0 - lw, y1 - y0 - lw, (r - lw / 2.0).max(0.0));
        rgb(cr, self.theme.edge);
        cr.set_line_width(lw);
        cr.set_dash(&[5.0 * px, 4.0 * px], 0.0);
        cr.stroke()?;
        cr.set_dash(&[], 0.0);
        let family = self.font.family().map_or_else(|| "Sans".to_string(), |f| f.to_string());
        cr.select_font_face(&family, cairo::FontSlant::Normal, cairo::FontWeight::Bold);
        cr.set_font_size((x1 - x0).min(y1 - y0) * 0.5);
        let e = cr.text_extents("?")?;
        cr.move_to((x0 + x1 - e.width()) / 2.0 - e.x_bearing(), (y0 + y1 - e.height()) / 2.0 - e.y_bearing());
        cr.show_text("?")
    }

    /// Minimap in the bottom right corner, in pixel coordinates (identity matrix).
    fn draw_minimap(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        let s = self.pixel_scale;
        let (w, h, m, pad) = ((MINIMAP_W * s).round(), (MINIMAP_H * s).round(), MINIMAP_MARGIN * s, MINIMAP_PAD * s);
        let (x0, y0) = ((width - m - w).round(), (height - m - h).round());
        let line = s.round().max(1.0);
        let frame = self.frame;
        self.halo((RADIUS * s).round(), 0)?.draw(cr, [x0, y0, x0 + w, y0 + h], frame, 1.0)?;
        let t = &self.theme;
        rounded(cr, x0 + line / 2.0, y0 + line / 2.0, w - line, h - line, RADIUS * s);
        rgba(cr, t.fill, 0.92);
        cr.fill_preserve()?;
        rgb(cr, t.border);
        cr.set_line_width(line);
        cr.stroke()?;
        self.minimap_map = None;
        // The box of the nodes and of the view.
        let z = view.zoom;
        let Some([bx, by, bw, bh]) = self.bounds() else { return Ok(()) };
        let (vx1, vy1) = (view.x + width / z, view.y + height / z);
        let (bx1, by1) = ((bx + bw).max(vx1), (by + bh).max(vy1));
        let (bx, by) = (bx.min(view.x), by.min(view.y));
        let (bw, bh) = (bx1 - bx, by1 - by);
        let (iw, ih) = (w - 2.0 * pad, h - 2.0 * pad);
        let k = (iw / bw.max(1.0)).min(ih / bh.max(1.0));
        let (ox, oy) = (x0 + pad + (iw - bw * k) / 2.0 - bx * k, y0 + pad + (ih - bh * k) / 2.0 - by * k);
        cr.save()?;
        rounded(cr, x0 + line, y0 + line, w - 2.0 * line, h - 2.0 * line, RADIUS * s - line);
        cr.clip();
        // One fill for each color and kind. A node without a color has the border color.
        let mut boxes: Vec<(u32, u8, [f64; 4])> = self
            .nodes()
            .filter(|n| n.kind != NodeKind::Caption)
            .map(|n| {
                let c = match n.color {
                    Some(c) if n.kind == NodeKind::Card && tone::dark(t.background) && !self.exact_colors => tone::dark_card(c, t.fill),
                    c => c.unwrap_or(t.border),
                };
                let r = [ox + n.x * k, oy + n.y * k, (n.w * k).max(1.0), (n.h * k).max(1.0)];
                (c, n.kind as u8, r)
            })
            .collect();
        boxes.sort_by_key(|b| (b.1, b.0));
        for g in boxes.chunk_by(|a, b| (a.0, a.1) == (b.0, b.1)) {
            for (_, _, [x, y, w, h]) in g {
                cr.rectangle(*x, *y, *w, *h);
            }
            let (c, kind) = (g[0].0, g[0].1);
            // A frame is a light region, a text node is a faint box.
            let a = match kind {
                k if k == NodeKind::Frame as u8 => 0.18,
                k if k == NodeKind::Text as u8 => 0.5,
                _ => 1.0,
            };
            rgba(cr, if kind == NodeKind::Card as u8 && c != t.border { mix(c, t.title, 0.12) } else { c }, a);
            cr.fill()?;
        }
        // The visible view.
        let r = [ox + view.x * k, oy + view.y * k, width / z * k, height / z * k];
        cr.rectangle(r[0], r[1], r[2], r[3]);
        rgba(cr, t.selection, 0.08);
        cr.fill_preserve()?;
        rgb(cr, t.selection);
        cr.set_line_width(1.5 * s);
        cr.stroke()?;
        cr.restore()?;
        self.minimap_map = Some(MiniMap { panel: [x0, y0, w, h], ox, oy, k });
        Ok(())
    }

    /// Writes the world box [X Y W H] of the board to PATH, without the UI (background
    /// pattern, selection, hover, overlays, popover, action bar, HUD, title, minimap,
    /// toolbar, panel, toast, guide). A PNG has SCALE pixels per world unit; an SVG has
    /// one unit per world unit and draws the edges and text as vectors (the glyphs as
    /// paths, the card shadows as embedded images). Returns the size in pixels or units.
    pub fn export(&mut self, path: &Path, format: Export, [x, y, w, h]: [f64; 4], scale: f64) -> Result<(i32, i32), String> {
        if !(w > 0.0 && h > 0.0 && scale.is_finite() && scale > 0.0) {
            return Err(format!("Bad export box {w}x{h} or scale {scale}"));
        }
        let scale = if format == Export::Svg { 1.0 } else { scale };
        let (pw, ph) = ((w * scale).ceil() as i32, (h * scale).ceil() as i32);
        if pw > 32767 || ph > 32767 {
            return Err(format!("Export of {pw}x{ph} pixels is too large, choose a smaller scale"));
        }
        // The state that the UI and the screen set: put back after the export.
        let selected = (std::mem::take(&mut self.selected_nodes), std::mem::take(&mut self.selected_edges));
        let (pixel_scale, pulse, zoom) = (self.pixel_scale, self.flow_pulse, self.zoom);
        let (mask, focus) = (self.mask.take(), self.focus.take());
        self.pixel_scale = scale;
        self.flow_pulse = false;
        self.clean = true;
        self.cull = None;
        let view = View { x, y, zoom: scale };
        let result = (|| -> Result<(), String> {
            let err = |e: cairo::Error| e.to_string();
            match format {
                Export::Png => {
                    let img = ImageSurface::create(Format::ARgb32, pw, ph).map_err(err)?;
                    self.draw(&Context::new(&img).map_err(err)?, pw as f64, ph as f64, view).map_err(err)?;
                    let mut f = std::fs::File::create(path).map_err(|e| e.to_string())?;
                    img.write_to_png(&mut f).map_err(|e| e.to_string())
                }
                Export::Svg => {
                    let mut svg = cairo::SvgSurface::new(pw as f64, ph as f64, Some(path)).map_err(err)?;
                    svg.set_document_unit(cairo::SvgUnit::User);
                    self.draw(&Context::new(&svg).map_err(err)?, pw as f64, ph as f64, view).map_err(err)?;
                    svg.finish();
                    match svg.status() {
                        Ok(()) => Ok(()),
                        Err(e) => Err(e.to_string()),
                    }
                }
            }
        })();
        (self.selected_nodes, self.selected_edges) = selected;
        (self.pixel_scale, self.flow_pulse, self.zoom) = (pixel_scale, pulse, zoom);
        (self.mask, self.focus) = (mask, focus);
        self.clean = false;
        // The next frame on screen is a full frame.
        self.last = None;
        result.map(|()| (pw, ph))
    }

    fn draw(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        let z = view.zoom;
        self.zoom = z;
        self.frame += 1;
        let frame = self.frame;
        // World units per screen pixel, and per logical pixel.
        let dev = 1.0 / z;
        let scale = self.pixel_scale;
        let px = scale / z;
        // A width of N logical pixels in whole screen pixels.
        let whole = |n: f64| (n * scale).round().max(1.0) * dev;
        let t = self.theme.clone();
        // A partial frame paints the background only in its region (fills of whole pixels).
        cr.save()?;
        self.clip_to_region(cr);
        // The strips of the grid pattern cover the whole canvas.
        if self.clean || !(self.backdrop.is_empty() && self.pattern == Pattern::Grid) {
            rgb(cr, t.background);
            cr.paint()?;
        }
        if self.clean && self.backdrop.is_empty() {
            // An export has no background pattern.
        } else if self.backdrop.is_empty() {
            self.grid(cr, width, height, view)?;
        } else {
            self.draw_backdrop(cr, width, height, view)?;
        }
        cr.restore()?;
        // Edge ends are under a node or an arrow head, so they keep butt caps (round caps
        // cost much more with many edges). Only the edge in creation has a round end.
        cr.set_line_join(cairo::LineJoin::Round);
        cr.translate(-view.x * z, -view.y * z);
        cr.scale(z, z);
        let world = cr.matrix();
        // Draw text from the world point X, Y at the text zoom, on a whole pixel. Set `world`
        // back after it.
        let zt = text_zoom(z, scale);
        let text_at = |x: f64, y: f64| text_origin(cr, zt, (x - view.x) * z, (y - view.y) * z);
        // Visible world rectangle.
        let (vx0, vy0, vx1, vy1) = (view.x, view.y, view.x + width / z, view.y + height / z);
        let outside = |x0: f64, y0: f64, x1: f64, y1: f64| x1 < vx0 || x0 > vx1 || y1 < vy0 || y0 > vy1;
        // Round a world coordinate to the nearest screen pixel edge.
        let snap_x = |v: f64| ((v - view.x) * z).round() * dev + view.x;
        let snap_y = |v: f64| ((v - view.y) * z).round() * dev + view.y;
        let font_px = self.font_px() / px;
        let draw_text = font_px >= self.text_min_px;
        let draw_bars = !draw_text && font_px >= MIN_BAR_PX;
        // The labels of image nodes can have their own font size.
        // A label with a screen size always shows as text.
        let (label, label_px) = (self.image_label, self.image_label_px());
        let label_text = label.screen || label_px / px >= self.text_min_px;
        let label_bars = !label_text && label_px / px >= MIN_BAR_PX;
        self.prepare_decor(width, height, view);
        self.draw_decor(cr, false, world, view, width, height)?;

        // Edges: one stroke and one fill for each group (selected, dash style) of opaque
        // edges (the faded edges of the focus first), then one for each faded edge or edge
        // with effects.
        let focus_dim = self.focus.as_ref().map_or(0.0, |f| f.dim);
        let mut visible = Vec::new();
        // The drawn tone of each edge color: few colors, many edges.
        let mut tones: HashMap<u32, u32> = HashMap::new();
        for (k, e) in self.edges.iter().enumerate() {
            // A partial frame draws only the edges in its region.
            if self.cull.as_ref().is_some_and(|c| !c.edges[k]) {
                continue;
            }
            let (Some(&ia), Some(&ib)) = (self.index.get(&e.from), self.index.get(&e.to)) else { continue };
            let (a, b) = (&self.slots[ia], &self.slots[ib]);
            let fx = self.edge_fx.get(&e.id).copied().unwrap_or_default();
            let alpha = (a.alpha * a.fx.alpha).min(b.alpha * b.fx.alpha) * fx.alpha;
            if alpha <= 0.0 {
                continue;
            }
            let side = if self.edge_sides.is_empty() { (None, None) } else { self.edge_sides.get(&e.id).copied().unwrap_or_default() };
            let p = match (a.fx.lift, b.fx.lift) {
                (0.0, 0.0) => route::edge_path(&a.node, &b.node, e.kind, side),
                _ => route::edge_path(&lifted(&a.node, a.fx, px), &lifted(&b.node, b.fx, px), e.kind, side),
            };
            let [bx0, by0, bx1, by1] = p.bbox();
            if !outside(bx0, by0, bx1, by1) {
                let sel = self.selected_edges.contains(&e.id)
                    || (!self.selected_nodes.is_empty()
                        && (self.selected_nodes.contains(&e.from) || self.selected_nodes.contains(&e.to)));
                let dim = match &self.focus {
                    Some(f) if !f.edges.contains(&e.id) => focus_dim,
                    _ => 0.0,
                };
                let ink = match self.edge_colors.is_empty() {
                    true => None,
                    false => self.edge_colors.get(&e.id).map(|&c| match self.exact_colors {
                        true => c,
                        false => *tones.entry(c).or_insert_with(|| tone::edge(c, t.background)),
                    }),
                };
                visible.push(Visible { p, e, sel, alpha, fx, dim, ink });
            }
        }
        // The emphasis color of the `mix` effect: the selection color, or the title color when
        // the selection color has less contrast than the edge color (an emphasis never fades).
        let emph = match contrast(t.selection, t.background) >= contrast(t.edge, t.background) {
            true => t.selection,
            false => t.title,
        };
        // The color of an edge: the emphasis mix of its effects, then the fade of the focus.
        let color = |v: &Visible| {
            let c = if v.sel { t.selection } else { v.ink.unwrap_or(t.edge) };
            let c = if v.fx.mix > 0.0 { mix(c, emph, v.fx.mix) } else { c };
            if v.dim > 0.0 { mix(c, t.background, v.dim) } else { c }
        };
        let plain = |v: &Visible| v.alpha >= 1.0 && v.fx == EdgeFx::default();
        let size = (width as i32, height as i32);
        let mut mask = self.mask.take().filter(|m| m.size() == size).unwrap_or_else(|| Mask::new(size.0, size.1));
        // The pulse of a `flow` edge: the selection color, or the color of a colored edge.
        let pulse = |v: &Visible| if v.sel { t.selection } else { v.ink.unwrap_or(t.selection) };
        // The edge colors of the frame: one group for each color (None first).
        let mut inks: Vec<Option<u32>> = vec![None];
        for v in &visible {
            if !inks.contains(&v.ink) {
                inks.push(v.ink);
            }
        }
        for dimmed in [true, false] {
            for sel in [false, true] {
                for style in 0..3 {
                    for ink in &inks {
                        let g: Vec<_> = visible
                            .iter()
                            .filter(|v| (v.dim > 0.0) == dimmed && v.sel == sel && plain(v) && dash_style(v.e.kind) == style && v.ink == *ink)
                            .collect();
                        if !g.is_empty() && style == 2 && self.flow_pulse {
                            route::pulse_group(cr, &mut mask, &g, color(g[0]), pulse(g[0]), 1.0, px, self.time)?;
                        } else if !g.is_empty() {
                            edge_group(cr, &mut mask, &g, color(g[0]), 1.0, px, self.time, self.clean)?;
                        }
                    }
                }
            }
        }
        for v in visible.iter().filter(|v| !plain(v)) {
            if self.flow_pulse && dash_style(v.e.kind) == 2 {
                route::pulse_group(cr, &mut mask, &[v], color(v), pulse(v), v.alpha, px, self.time)?;
            } else {
                edge_group(cr, &mut mask, &[v], color(v), v.alpha, px, self.time, self.clean)?;
            }
        }
        self.mask = Some(mask);
        if draw_text {
            for v in visible.iter().filter(|v| !v.e.label.is_empty()) {
                let l = self.labels.entry(v.e.label.clone()).or_insert_with(|| dirty::new_label(&self.pango, &self.font, &v.e.label));
                // Centered lines start at the logical x, not at 0.
                let r = l.extents().1;
                let (lx, lw, lh) = (units(r.x()), units(r.width()), units(r.height()));
                let (mx, my) = v.p.middle();
                let radius = if l.line_count() > 1 { LABEL_RADIUS } else { (lh + 4.0) / 2.0 };
                rounded(cr, mx - lw / 2.0 - 6.0, my - lh / 2.0 - 2.0, lw + 12.0, lh + 4.0, radius);
                // A growing edge shows its label with the part of the curve that it draws.
                let alpha = v.alpha * v.fx.length;
                rgba(cr, t.background, alpha);
                cr.fill_preserve()?;
                // A colored edge has a pill border in its color.
                let (mut border, mut ink) = match (v.sel, v.ink) {
                    (true, _) => (t.selection, t.selection),
                    (false, Some(c)) => (mix(c, t.background, LABEL_INK_SOFT), t.text),
                    (false, None) => (t.border, t.text),
                };
                if v.fx != EdgeFx::default() || v.dim > 0.0 {
                    // A wider edge has a stronger pill border, in the tone of the edge.
                    let strong = ((v.fx.width - 1.0) * 2.0).clamp(0.0, 1.0);
                    border = mix(border, if v.sel { t.selection } else { v.ink.unwrap_or(t.edge) }, strong);
                    border = mix(border, emph, v.fx.mix);
                    ink = mix(ink, emph, v.fx.mix);
                    border = mix(border, t.background, v.dim);
                    ink = mix(ink, t.background, v.dim);
                }
                rgba(cr, border, alpha);
                cr.set_line_width(px * v.fx.width.max(1.0));
                cr.stroke()?;
                rgba(cr, ink, alpha);
                text_at(mx - lw / 2.0 - lx, my - lh / 2.0);
                pangocairo::functions::show_layout(cr, l);
                cr.set_matrix(world);
            }
        }

        let dark = tone::dark(t.background) && !self.exact_colors;
        // Text colors by fill color: few colors, many cards.
        let mut colors: HashMap<u32, (u32, u32)> = HashMap::new();
        // The theme of the nodes that the focus fades.
        let faded_theme = self.focus.as_ref().map(|f| dim_theme(&t, f.dim));
        self.drawn = 0;
        self.animated = false;
        for i in 0..self.slots.len() {
            let fx = self.slots[i].fx;
            let nd = &self.slots[i].node;
            let (x, y, w, h, kind, color) = (nd.x, nd.y, nd.w, nd.h, nd.kind, nd.color);
            // The card style: only a card draws it.
            let st = if kind == NodeKind::Card { self.slots[i].style.clone() } else { None };
            let d = match &self.focus {
                Some(f) if !f.nodes.contains(&nd.id) => f.dim,
                _ => 0.0,
            };
            // An image fades with its opacity: it has no theme colors.
            let alpha = self.slots[i].alpha * fx.alpha * if kind == NodeKind::Image { 1.0 - d } else { 1.0 };
            // A faded card mixes its colors toward the background, as the focus does: the look
            // of an opacity on a plain background, without a group. Its mark keeps its color.
            let df = d;
            let d = match &st {
                Some(s) if s.presence == Some(style::Presence::Faded) => d.max(1.0 - style::FADED),
                _ => d,
            };
            let y = if fx.lift != 0.0 { y - fx.lift * LIFT_PX * px } else { y };
            // The box of the node and its text: a frame title is above the frame, the label
            // of an image is below it.
            let [bx0, by0, bx1, by1] = match kind {
                NodeKind::Frame => [x, y - 4.0 * PAD, x + w, y + h],
                NodeKind::Image => {
                    let (half, below) = self.label_reach(w, px);
                    let (half, bottom) = (half.max(GROUND_HALO_W * w / 2.0), y + h + below.max(GROUND_HALO_H * w / 2.0));
                    [x.min(x + w / 2.0 - half), y, (x + w).max(x + w / 2.0 + half), bottom]
                }
                _ => [x, y, x + w, y + h],
            };
            // A style can reach out of the box (a halo, a tab, a sticker, a stack).
            let [bx0, by0, bx1, by1] = match &st {
                Some(s) => {
                    let e = s.reach(z, scale);
                    [bx0 - e, by0 - e, bx1 + e, by1 + e]
                }
                None => [bx0, by0, bx1, by1],
            };
            if alpha <= 0.0 || outside(bx0, by0, bx1, by1) {
                continue;
            }
            self.drawn += 1;
            // A partial frame draws only the nodes in its region.
            if self.cull.as_ref().is_some_and(|c| !c.nodes[i]) {
                self.animated |= kind == NodeKind::Image && self.slots[i].frames.as_ref().is_some_and(|f| f.images.len() > 1);
                continue;
            }
            let selected = self.selected_nodes.contains(&nd.id);
            // In a dark theme, a card shows a dark tone of its color.
            let color = match color {
                Some(c) if kind == NodeKind::Card && dark => Some(tone::dark_card(c, t.fill)),
                c => c,
            };
            let fill = color.unwrap_or(t.fill);
            // The style color, and the fill with its surface.
            let sc = st.as_ref().map_or(0, |s| s.color(nd.color, &t));
            let fill = st.as_ref().map_or(fill, |s| s.fill(fill, sc, &t));
            let (title_c, text_c) = match kind {
                NodeKind::Card => *colors.entry(fill).or_insert_with(|| text_colors(&t, fill)),
                NodeKind::Caption => (t.title, color.unwrap_or(t.text)),
                _ => (t.title, t.text),
            };
            // A colored card has a border of its own hue, a bit darker or lighter than its fill.
            let border = match (selected, color) {
                (true, _) => t.selection,
                (false, Some(c)) if kind == NodeKind::Card => mix(c, title_c, 0.18),
                _ => t.border,
            };
            // The selection look grows in, and a lifted card has a stronger border.
            let border = match (selected, color) {
                (true, Some(c)) if fx.select < 1.0 && kind == NodeKind::Card => mix(mix(c, title_c, 0.18), t.selection, fx.select),
                (true, _) if fx.select < 1.0 => mix(t.border, t.selection, fx.select),
                (false, _) if fx.lift > 0.0 => mix(border, title_c, 0.15 * fx.lift),
                _ => border,
            };
            let bw = whole(if selected { 1.0 + fx.select } else { 1.0 });
            // The focus fades the colors of the other nodes toward the background.
            let (fill, title_c, text_c, border, color) = match d > 0.0 {
                true => (mix(fill, t.background, d), mix(title_c, t.background, d), mix(text_c, t.background, d),
                         mix(border, t.background, d), color.map(|c| mix(c, t.background, d))),
                false => (fill, title_c, text_c, border, color),
            };
            let t = match &faded_theme {
                Some(ft) if d > 0.0 => ft,
                _ => &t,
            };
            let (sc, mark_c) = (mix(sc, t.background, d), mix(sc, t.background, df));
            let (x0, y0) = (snap_x(x), snap_y(y));
            let (x1, y1) = (snap_x(x + w).max(x0 + dev), snap_y(y + h).max(y0 + dev));
            // Corner radius in whole screen pixels. Under 2 pixels or the border width, the corners are square.
            let r = (RADIUS * z).min((x1 - x0).min(y1 - y0) * z / 2.0).floor() * dev;
            let r = if r < 2.0 * dev || r < bw { 0.0 } else { r };
            // A faded node draws into a group of its size (with its shadow and handles), then
            // paints it with its opacity. An opaque node needs no group.
            let faded = alpha < 1.0 || fx.scale != 1.0;
            if faded {
                let m = (GLOW_PX + HANDLE_PX + 4.0) * px;
                cr.save()?;
                cr.rectangle(bx0 - m, by0 - m, bx1 - bx0 + 2.0 * m, by1 - by0 + 2.0 * m);
                cr.clip();
                cr.push_group();
            }
            // The shadow and the glow draw in pixels. Skip the shadow of a card that is small on screen.
            let shadow = kind == NodeKind::Card && r >= 4.0 * px && st.as_ref().is_none_or(|s| s.shadow());
            let lift = match &st {
                Some(s) if s.presence == Some(style::Presence::Raised) => 1.0,
                _ => fx.lift,
            };
            let shape = match &st {
                Some(s) => {
                    let k = self.style_shape(s, [x0, y0, x1, y1], r, z);
                    self.style_under(cr, s, &k, view, shadow, (fill, border, sc), d, frame)?;
                    Some(k)
                }
                None => None,
            };
            // A selected image node has a halo on the ground in place of the glow and the border.
            // A caption has no selection look.
            let tools = selected && !matches!(kind, NodeKind::Image | NodeKind::Caption);
            if tools || shadow {
                let to_px = |v: f64, o: f64| ((v - o) * z).round();
                let b = [to_px(x0, view.x), to_px(y0, view.y), to_px(x1, view.x), to_px(y1, view.y)];
                cr.identity_matrix();
                let shade = 1.0 - d;
                if tools {
                    self.halo((r * z).round(), 1)?.draw(cr, b, frame, fx.select * shade)?;
                }
                if shadow {
                    self.halo((r * z).round(), 0)?.draw(cr, b, frame, shade)?;
                    if lift > 0.0 {
                        self.halo((r * z).round(), 2)?.draw(cr, b, frame, lift * shade)?;
                    }
                }
                cr.set_matrix(world);
            }
            if let (Some(s), Some(k)) = (&st, &shape) {
                // The lined surface follows the body lines: their top and pitch.
                let lines = match s.surface {
                    Some(style::Surface::Lined) => {
                        let tx = self.text(i);
                        Some((tx.body_top, units(tx.body.size().1) / tx.body.line_count().max(1) as f64))
                    }
                    _ => None,
                };
                self.style_card(cr, s, k, view, bw, (fill, border, title_c, sc, mix(sc, title_c, 0.28)), lines)?;
            } else if kind == NodeKind::Card {
                card(cr, [x0, y0, x1, y1], r, bw, fill, border)?;
            } else if kind == NodeKind::Frame || tools {
                // The border is on pixel centers.
                rounded(cr, x0 + bw / 2.0, y0 + bw / 2.0, x1 - x0 - bw, y1 - y0 - bw, (r - bw / 2.0).max(0.0));
                if kind == NodeKind::Frame {
                    rgba(cr, color.unwrap_or(t.border), FRAME_ALPHA);
                    cr.fill_preserve()?;
                }
                rgb(cr, if kind == NodeKind::Frame && !selected { mix(t.border, t.background, 0.2) } else { border });
                cr.set_line_width(bw);
                cr.stroke()?;
            }
            if fx.ring > 0.0 {
                // A neighbor in focus: a thin ring in the selection color around the node.
                let (gap, rw, ra) = RING;
                let g = (gap + rw / 2.0) * px;
                rounded(cr, x0 - g, y0 - g, x1 - x0 + 2.0 * g, y1 - y0 + 2.0 * g, r + g);
                rgba(cr, t.selection, ra * fx.ring);
                cr.set_line_width(rw * px);
                cr.stroke()?;
            }
            if fx.drop > 0.0 {
                // A drop target: a light fill and a border of 2 pixels in the selection color.
                let lw = DROP_PX * px;
                rounded(cr, x0 + lw / 2.0, y0 + lw / 2.0, x1 - x0 - lw, y1 - y0 - lw, (r - lw / 2.0).max(0.0));
                rgba(cr, t.selection, DROP_FILL * fx.drop);
                cr.fill_preserve()?;
                rgba(cr, t.selection, fx.drop);
                cr.set_line_width(lw);
                cr.stroke()?;
            }

            if kind == NodeKind::Image {
                if selected && w > 0.0 {
                    let (cx, cy, rx, ry) = (x + w / 2.0, y + h, GROUND_HALO_W * w / 2.0, GROUND_HALO_H * w / 2.0);
                    let g = cairo::RadialGradient::new(0.0, 0.0, 0.0, 0.0, 0.0, 1.0);
                    stops(&g, (t.selection, GROUND_HALO_ALPHA), (t.selection, 0.0));
                    // The pattern matrix goes from the world to the unit circle of the gradient.
                    g.set_matrix(Matrix::new(1.0 / rx, 0.0, 0.0, 1.0 / ry, -cx / rx, -cy / ry));
                    ellipse(cr, cx, cy, rx, ry);
                    cr.set_source(&g)?;
                    cr.fill()?;
                }
                let slot = &self.slots[i];
                let shown = match &slot.frames {
                    Some(f) => {
                        self.animated |= f.images.len() > 1;
                        let (tint, flip) = slot.image.as_ref().map_or((None, false), |m| (m.tint, m.flip));
                        Some(NodeImage { image: f.at(self.time).clone(), tint, flip })
                    }
                    None => slot.image.clone(),
                };
                match &shown {
                    Some(img) => {
                        let to_px = |v: f64, o: f64| ((v - o) * z).round();
                        let (px0, py0) = (to_px(x0, view.x), to_px(y0, view.y));
                        cr.identity_matrix();
                        image::draw(cr, img, [px0, py0, to_px(x1, view.x) - px0, to_px(y1, view.y) - py0])?;
                        cr.set_matrix(world);
                    }
                    None => self.placeholder(cr, [x0, y0, x1, y1], r, px)?,
                }
                if label_text || label_bars {
                    // The label draws with the matrix LM: the world, or for a screen size a
                    // matrix of SCALE pixels per unit with the middle of the bottom side of
                    // the node at its place. LPX is units per logical pixel, LK the pixels
                    // per layout unit.
                    let (lm, lpx, lk) = match label.screen {
                        true => {
                            let (ax, ay, sx, sy) = (x + w / 2.0, y + h, (x + w / 2.0 - view.x) * z, (y + h - view.y) * z);
                            (Matrix::new(scale, 0.0, 0.0, scale, sx - ax * scale, sy - ay * scale), 1.0, scale)
                        }
                        false => (world, px, zt),
                    };
                    let text = self.text(i);
                    if text.title_h > 0.0 {
                        let (lw, lh) = (units(text.title.size().0), text.title_h);
                        let (lx, ly) = (x + w / 2.0 - lw / 2.0, y + h + IMAGE_LABEL_GAP_PX * lpx + 2.0);
                        let (tx, ty) = lm.transform_point(lx, ly);
                        let ink = if label.text { label.color.unwrap_or(t.title) } else { t.text };
                        cr.set_matrix(lm);
                        if label_bars {
                            rgba(cr, ink, 0.35);
                            cr.rectangle(lx, ly + lh * 0.3, lw, lh * 0.4);
                            cr.fill()?;
                        } else if label.text {
                            // Text with no pill. It keeps its color when the node is selected.
                            text_origin(cr, lk, tx, ty);
                            if let Some(o) = label.outline {
                                pangocairo::functions::layout_path(cr, &text.title);
                                rgb(cr, o);
                                cr.set_line_width(2.0 * IMAGE_LABEL_OUTLINE_PX * scale / lk);
                                cr.stroke()?;
                                cr.move_to(0.0, 0.0);
                            }
                            rgb(cr, ink);
                            pangocairo::functions::show_layout(cr, &text.title);
                        } else {
                            // The look of an edge label.
                            rounded(cr, lx - 6.0, ly - 2.0, lw + 12.0, lh + 4.0, (lh + 4.0) / 2.0);
                            rgb(cr, t.background);
                            cr.fill_preserve()?;
                            rgb(cr, if selected { t.selection } else { t.border });
                            cr.set_line_width(lpx);
                            cr.stroke()?;
                            rgb(cr, if selected { t.selection } else { t.text });
                            text_origin(cr, lk, tx, ty);
                            pangocairo::functions::show_layout(cr, &text.title);
                        }
                        cr.set_matrix(world);
                    }
                }
            } else if draw_text || draw_bars || (kind == NodeKind::Caption && self.caption_screen) {
                // A caption with a screen size always shows as text.
                let screen = kind == NodeKind::Caption && self.caption_screen;
                let text = self.text(i);
                if draw_bars && !screen {
                    for b in &text.bars {
                        let (bx, by) = (snap_x(x + b[0]), snap_y(y + b[1]));
                        let (bx1, by1) = (snap_x(x + b[0] + b[2]).max(bx + dev), snap_y(y + b[1] + b[3]).max(by + dev));
                        if matches!(kind, NodeKind::Frame | NodeKind::Caption) || by1 <= y1 {
                            cr.rectangle(bx, by, bx1 - bx, by1 - by);
                        }
                    }
                    rgba(cr, text_c, 0.35);
                    cr.fill()?;
                } else if kind == NodeKind::Caption {
                    // A screen size: SCALE pixels per layout unit, centered on the middle of
                    // the box (the layout is centered in its box).
                    let (cx, cy) = (x + w / 2.0, y + h / 2.0);
                    let (k, ox, oy) = match screen {
                        true => (scale, (cx - view.x) * z - w / 2.0 * scale, (cy - view.y) * z + (text.body_top - h / 2.0) * scale),
                        false => (zt, (x - view.x) * z, (y + text.body_top - view.y) * z),
                    };
                    rgb(cr, text_c);
                    text_origin(cr, k, ox, oy);
                    pangocairo::functions::show_layout(cr, &text.body);
                    if !text.images.is_empty() {
                        cr.identity_matrix();
                        inline::draw(cr, &text.images, &text.body, (ox.round(), oy.round()), k, text_c, 1.0 - d)?;
                    }
                    cr.set_matrix(world);
                } else if kind == NodeKind::Frame {
                    if text.title_h > 0.0 {
                        let ink = if selected { t.selection } else { t.text };
                        prefix_ink(text, mix(ink, t.background, PREFIX_DIM));
                        rgb(cr, ink);
                        text_at(x, y - text.title_h - GAP);
                        pangocairo::functions::show_layout(cr, &text.title);
                        cr.set_matrix(world);
                    }
                } else {
                    if !text.fits {
                        cr.save()?;
                        cr.rectangle(x, y, w, h);
                        cr.clip();
                    }
                    if text.title_h > 0.0 {
                        // The title after a prefix is dimmer than the body text.
                        prefix_ink(text, mix(text_c, fill, PREFIX_DIM));
                        text_at(x + PAD, y + PAD);
                        rgb(cr, title_c);
                        pangocairo::functions::show_layout(cr, &text.title);
                    }
                    // The body has its own whole pixel origin, a whole number of pixels below
                    // the origin of the title: the two move together when the view moves.
                    let (ox, oy) = (((x + PAD - view.x) * z).round(), ((y + PAD - view.y) * z).round() + ((text.body_top - PAD) * zt).round());
                    text_origin(cr, zt, ox, oy);
                    rgb(cr, text_c);
                    pangocairo::functions::show_layout(cr, &text.body);
                    if !text.images.is_empty() {
                        cr.identity_matrix();
                        inline::draw(cr, &text.images, &text.body, (ox, oy), zt, text_c, 1.0 - d)?;
                    }
                    if let Some(f) = &text.footer {
                        // A dim line at the bottom, under a thin separator line. On the fill of
                        // the theme, the shadow color of the theme, else a mix that keeps contrast.
                        let ink = if fill == t.fill { mix(t.edge, t.background, d) } else { mix(text_c, fill, 0.35) };
                        let fy = y + h - PAD - units(f.size().1);
                        cr.set_matrix(world);
                        let ly = snap_y(fy - FOOTER_GAP / 2.0) + dev / 2.0;
                        cr.move_to(snap_x(x + PAD), ly);
                        cr.line_to(snap_x(x + w - PAD), ly);
                        rgba(cr, ink, 0.35);
                        cr.set_line_width(dev);
                        cr.stroke()?;
                        text_at(x + PAD, fy);
                        rgb(cr, ink);
                        pangocairo::functions::show_layout(cr, f);
                    }
                    if text.fits {
                        cr.set_matrix(world);
                    } else {
                        cr.restore()?;
                    }
                }
            }

            if let (Some(s), Some(k)) = (&st, &shape) {
                let title_box = match s.presence {
                    Some(style::Presence::Struck) if draw_text => {
                        let tx = self.text(i);
                        (tx.title_h > 0.0).then(|| [x + PAD, y + PAD, units(tx.title.size().0), tx.title_h])
                    }
                    _ => None,
                };
                // The mark of a faded card stays sharp: it draws after the group.
                self.style_over(cr, s, k, view, (fill, title_c, mix(sc, title_c, 0.28)), title_box, draw_text)?;
                self.style_mark(cr, s, k, view, (fill, border, title_c, mark_c, mix(mark_c, title_c, 0.28)), draw_text)?;
            }
            // The ports of a selected node, or the port hint of a card that is not selected.
            let port = match tools {
                true => fx.select,
                false if matches!(kind, NodeKind::Card | NodeKind::Text) => fx.port,
                false => 0.0,
            };
            let ink = |c: u32, a: f64| if a >= 1.0 { rgb(cr, c) } else { rgba(cr, c, a) };
            if port > 0.0 {
                // Ports: discs in the middle of the sides, with a ring in the background color.
                let k = 1.0 + PORT_GROW * fx.grow;
                route::draw_ports(cr, [x, y, w, h], PORT_PX * k * px, 1.5 * px, t.background, t.selection, port)?;
            }
            if tools {
                // Resize handle: a hollow square centered on the corner, on pixel edges.
                let (hx, hy) = (snap_x(x + w - HANDLE_PX / 2.0 * px), snap_y(y + h - HANDLE_PX / 2.0 * px));
                let side = whole(HANDLE_PX);
                ink(t.selection, fx.select);
                cr.rectangle(hx, hy, side, side);
                cr.fill()?;
                ink(t.background, fx.select);
                let b = whole(HANDLE_BORDER_PX);
                cr.rectangle(hx + b, hy + b, side - 2.0 * b, side - 2.0 * b);
                cr.fill()?;
            }
            if faded {
                if fx.scale != 1.0 {
                    // Scale the group around the center of the node, in pixels. The pattern
                    // matrix of the group is the world matrix.
                    let group = cr.pop_group()?;
                    let (cx, cy) = world.transform_point(x + w / 2.0, y + h / 2.0);
                    let k = 1.0 / fx.scale;
                    group.set_matrix(Matrix::multiply(&group.matrix(), &Matrix::new(k, 0.0, 0.0, k, cx * (1.0 - k), cy * (1.0 - k))));
                    cr.set_source(&group)?;
                } else {
                    cr.pop_group_to_source()?;
                }
                cr.paint_with_alpha(alpha)?;
                cr.restore()?;
            }
        }

        self.draw_decor(cr, true, world, view, width, height)?;
        if self.clean {
            return Ok(());
        }
        if let Some([x, y, w, h]) = self.overlay_rect {
            cr.rectangle(x, y, w, h);
            rgba(cr, t.selection, 0.08);
            cr.fill_preserve()?;
            rgb(cr, t.selection);
            cr.set_line_width(px);
            cr.stroke()?;
        }
        if let Some(line) = self.overlay_line {
            let p = overlay_curve(line);
            let head = HEAD_PX * px;
            rgb(cr, t.selection);
            add_curve(cr, &p, Some(head));
            cr.set_line_width(EDGE_PX * px);
            cr.set_line_cap(cairo::LineCap::Round);
            cr.stroke()?;
            add_head(cr, &p, head);
            cr.fill()?;
        }
        self.draw_edge_handles(cr, px)?;
        self.draw_link(cr, view, px)?;
        cr.identity_matrix();
        self.draw_popover(cr, width, height, view)?;
        self.draw_actions(cr, width, height, view)?;
        self.draw_hud(cr, width, height)?;
        self.draw_chrome(cr, width, height, view)?;
        if self.minimap && self.cull.as_ref().is_none_or(|c| c.minimap) {
            self.draw_minimap(cr, width, height, view)?;
        }
        self.draw_toolbar(cr, width, height, view)?;
        self.draw_veil(cr, width, height)?;
        self.draw_panel(cr, width, height, view)?;
        self.draw_toast(cr, width, height, view)?;
        self.draw_guide(cr, width, height)?;
        // A partial frame does not use all the halos of the view: keep them.
        if self.cull.is_none() {
            for h in &mut self.halos {
                h.sized.retain(|_, (_, used)| *used == frame);
            }
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn node(id: &str, x: f64, y: f64) -> Node {
        Node {
            id: id.into(), x, y, w: 100.0, h: 50.0,
            title: "T".into(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new(),
        }
    }

    fn edge(id: &str, from: &str, to: &str) -> Edge {
        Edge { id: id.into(), from: from.into(), to: to.into(), label: String::new(), kind: EdgeKind::Arrow }
    }

    fn ids(s: &Scene) -> Vec<&str> {
        s.nodes().map(|n| n.id.as_str()).collect()
    }

    fn render(s: &mut Scene, w: i32, h: i32, view: View) -> Vec<u32> {
        let mut px = vec![0u32; (w * h) as usize];
        unsafe { s.render(px.as_mut_ptr(), w, h, view) }.unwrap();
        px
    }

    #[test]
    fn export_writes_the_box_without_the_selection() {
        let dir = std::env::temp_dir().join(format!("rary-export-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let mut s = Scene::default();
        s.set_nodes(vec![node("a", 0.0, 0.0), node("b", 200.0, 0.0)]).unwrap();
        s.set_edges(vec![edge("ab", "a", "b")]);
        s.set_selection(["a".to_string()].into(), HashSet::new());
        s.set_minimap(true);
        let png = dir.join("b.png");
        assert_eq!(s.export(&png, Export::Png, [-10.0, -10.0, 320.0, 70.0], 2.0), Ok((640, 140)));
        let img = ImageSurface::create_from_png(&mut std::fs::File::open(&png).unwrap()).unwrap();
        assert_eq!((img.width(), img.height()), (640, 140));
        // An SVG has one unit per world unit, whatever the scale, and the edge is a path.
        let svg = dir.join("b.svg");
        assert_eq!(s.export(&svg, Export::Svg, [-10.0, -10.0, 320.0, 70.0], 2.0), Ok((320, 70)));
        let text = std::fs::read_to_string(&svg).unwrap();
        assert!(text.contains("width=\"320\" height=\"70\""), "{}", &text[..200]);
        // The export puts the selection back and does not keep its look.
        assert!(s.selected_nodes.contains("a") && !s.clean && s.minimap);
        assert!(s.export(&png, Export::Png, [0.0, 0.0, 0.0, 10.0], 1.0).is_err());
        std::fs::remove_dir_all(&dir).unwrap();
    }

    #[test]
    fn node_and_background_colors() {
        let mut scene = Scene::default();
        let n = Node { w: 160.0, h: 160.0, color: Some(0xaabbcc), ..node("a", 20.0, 20.0) };
        scene.set_nodes(vec![n]).unwrap();
        let px = render(&mut scene, 200, 200, View { x: 0.0, y: 0.0, zoom: 1.0 });
        assert_eq!(px[150 * 200 + 100], 0xffaabbcc);
        assert_eq!(px[5 * 200 + 5], 0xfff6f7f9);
        assert_eq!(scene.drawn, 1);
        // Small on screen: the node is a box on pixel edges, with its border and fill.
        // A colored card has a border of its own hue.
        let px = render(&mut scene, 200, 200, View { x: 0.0, y: 0.0, zoom: 0.2 });
        let border = mix(0xaabbcc, text_colors(&Theme::default(), 0xaabbcc).0, 0.18);
        assert_eq!(px[4 * 200 + 4], 0xff000000 | border);
        assert_eq!(px[10 * 200 + 10], 0xffaabbcc);
        assert_eq!(px[3 * 200 + 3], 0xfff6f7f9);
    }

    #[test]
    fn put_remove_move_raise() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 0.0, 0.0));
        s.put_node(node("c", 0.0, 0.0));
        s.put_node(Node { title: "new".into(), ..node("a", 5.0, 5.0) });
        assert_eq!(ids(&s), ["a", "b", "c"]);
        assert_eq!(s.node("a").unwrap().title, "new");
        assert!(s.raise_node("a"));
        assert_eq!(ids(&s), ["b", "c", "a"]);
        assert!(s.remove_node("b"));
        assert_eq!(ids(&s), ["c", "a"]);
        assert!(s.move_node("a", 7.0, 8.0));
        assert_eq!((s.node("a").unwrap().x, s.node("a").unwrap().y), (7.0, 8.0));
        // A new box keeps the text, and drops its layout only for a new size.
        s.text_height("a");
        assert!(s.set_node_box("a", [1.0, 2.0, 100.0, 50.0]));
        assert!(s.slots[s.index["a"]].text.is_some());
        assert!(s.set_node_box("a", [7.0, 8.0, 120.0, 40.0]));
        let a = s.node("a").unwrap();
        assert_eq!((a.x, a.y, a.w, a.h, a.title.as_str()), (7.0, 8.0, 120.0, 40.0, "new"));
        assert!(s.slots[s.index["a"]].text.is_none());
        assert!(!s.set_node_box("zz", [0.0; 4]));
        assert!(!s.remove_node("b"));
        assert!(!s.move_node("zz", 0.0, 0.0));
        assert!(!s.raise_node("zz"));
        assert_eq!(s.set_nodes(vec![node("x", 0.0, 0.0), node("x", 1.0, 1.0)]), Err("x".into()));
        assert_eq!(ids(&s), ["c", "a"]);
        s.put_edge(edge("e", "c", "a"));
        s.put_edge(Edge { label: "L".into(), ..edge("e", "c", "a") });
        assert_eq!(s.edges.len(), 1);
        assert_eq!(s.edges[0].label, "L");
        assert!(s.remove_edge("e"));
        assert!(!s.remove_edge("e"));
    }

    #[test]
    fn remove_nodes_in_one_pass() {
        let mut s = Scene::default();
        for id in ["a", "b", "c", "d", "e"] {
            s.put_node(node(id, 0.0, 0.0));
        }
        s.set_selection(["b".to_string(), "e".to_string()].into(), HashSet::new());
        let gone: HashSet<String> = ["b", "d", "zz"].map(String::from).into();
        assert_eq!(s.remove_nodes(&gone), 2);
        assert_eq!(ids(&s), ["a", "c", "e"]);
        assert_eq!(s.selected_nodes, ["e".to_string()].into());
        // The index follows: a raise and a move find the nodes after the gap.
        assert!(s.raise_node("c"));
        assert_eq!(ids(&s), ["a", "e", "c"]);
        assert!(s.move_node("e", 3.0, 4.0) && s.node("e").unwrap().x == 3.0);
        assert!(s.node("b").is_none() && !s.move_node("d", 0.0, 0.0));
        assert_eq!(s.remove_nodes(&gone), 0);
    }

    #[test]
    fn selection_draws_and_hits_handles() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.set_selection(["a".to_string()].into(), HashSet::new());
        let px = render(&mut s, 200, 100, View { x: 0.0, y: 0.0, zoom: 1.0 });
        // The border of the resize handle at the bottom right corner, and the port.
        assert_eq!(px[46 * 200 + 96], 0xff2563eb);
        assert_eq!(px[25 * 200 + 100], 0xff2563eb);
        assert_eq!(s.hit(100.0, 25.0, 1.0), Some(("node", "a".into(), "port")));
        assert_eq!(s.hit(95.0, 45.0, 1.0), Some(("node", "a".into(), "resize")));
        assert_eq!(s.hit(88.0, 38.0, 1.0), Some(("node", "a".into(), "body")));
        // The handles keep their pixel size: at zoom 4 the same world point is on the body.
        render(&mut s, 200, 100, View { x: 0.0, y: 0.0, zoom: 4.0 });
        assert_eq!(s.hit(95.0, 45.0, 0.25), Some(("node", "a".into(), "body")));
        assert_eq!(s.hit(99.0, 49.0, 0.25), Some(("node", "a".into(), "resize")));
        s.remove_node("a");
        assert!(s.selected_nodes.is_empty());
    }

    #[test]
    fn hit_node_edge_nothing_frame() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 300.0, 0.0));
        s.put_node(node("top", 50.0, 10.0));
        s.put_edge(edge("e", "a", "b"));
        s.put_edge(edge("lost", "a", "nobody"));
        assert_eq!(s.hit(60.0, 20.0, 1.0), Some(("node", "top".into(), "body")));
        assert_eq!(s.hit(5.0, 5.0, 1.0), Some(("node", "a".into(), "body")));
        // The curve goes through the middle point between the two sides.
        assert_eq!(s.hit(200.0, 27.0, 3.0), Some(("edge", "e".into(), "")));
        assert_eq!(s.hit(200.0, 40.0, 3.0), None);
        assert_eq!(s.hit(-50.0, -50.0, 3.0), None);
        let frame = Node { kind: NodeKind::Frame, title: "Group".into(), w: 400.0, h: 300.0, ..node("f", -100.0, -100.0) };
        s.put_node(frame);
        s.raise_node("f");
        // Inside the frame, the click reaches the node under it, and the background.
        assert_eq!(s.hit(5.0, 5.0, 1.0), Some(("node", "a".into(), "body")));
        assert_eq!(s.hit(-50.0, 150.0, 1.0), None);
        assert_eq!(s.hit(-100.5, 0.0, 1.0), Some(("node", "f".into(), "body")));
        assert_eq!(s.hit(-95.0, -105.0, 1.0), Some(("node", "f".into(), "body")));
    }

    #[test]
    fn anchor_sides() {
        let a = node("a", 0.0, 0.0);
        assert_eq!(sides(&a, &node("b", 300.0, 20.0)), (Side::Right, Side::Left));
        assert_eq!(sides(&a, &node("b", -300.0, -20.0)), (Side::Left, Side::Right));
        assert_eq!(sides(&a, &node("b", 30.0, 200.0)), (Side::Bottom, Side::Top));
        assert_eq!(sides(&a, &node("b", -30.0, -200.0)), (Side::Top, Side::Bottom));
        // Diagonal: the larger gap wins (x gap 100, y gap 150).
        assert_eq!(sides(&a, &node("b", 200.0, 200.0)), (Side::Bottom, Side::Top));
        // The curve stays between the nodes: no sample inside A or B.
        for b in [node("b", 300.0, 120.0), node("b", 40.0, -260.0), node("b", -320.0, 10.0)] {
            let c = curve(&a, &b);
            for k in 1..32 {
                let (x, y) = bezier(&c, k as f64 / 32.0);
                assert!(!inside(x, y, a.x + 1.0, a.y + 1.0, a.w - 2.0, a.h - 2.0), "{b:?} {x} {y}");
                assert!(!inside(x, y, b.x + 1.0, b.y + 1.0, b.w - 2.0, b.h - 2.0), "{b:?} {x} {y}");
            }
        }
    }

    #[test]
    fn arrow_geometry() {
        // Bottom to top edge: the head points down at the top side of B.
        let c = curve(&node("a", 0.0, 0.0), &node("b", 0.0, 200.0));
        let [tip, l, r] = arrow_head(&c, 9.0);
        assert_eq!(tip, (50.0, 200.0));
        assert!((l.1 - 191.0).abs() < 1e-9 && (r.1 - 191.0).abs() < 1e-9, "{l:?} {r:?}");
        assert!(((l.0 - r.0).abs() - 9.0).abs() < 1e-9);
        // Head of the edge in creation: along the line to the pointer.
        let [tip, l, r] = arrow_head(&overlay_curve([0.0, 0.0, 100.0, 100.0]), 10.0);
        assert_eq!(tip, (100.0, 100.0));
        let mid = ((l.0 + r.0) / 2.0, (l.1 + r.1) / 2.0);
        assert!(mid.0 < 100.0 && mid.1 < 100.0, "{mid:?}");
    }

    #[test]
    fn edge_hit_follows_drawn_curve() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 200.0, 300.0));
        // B is below A: the edge goes from the bottom of A to the top of B.
        s.put_edge(edge("e", "b", "a"));
        let c = curve(s.node("b").unwrap(), s.node("a").unwrap());
        assert_eq!((c[0], c[3]), ((250.0, 300.0), (50.0, 50.0)));
        let (x, y) = bezier(&c, 0.3);
        assert_eq!(s.hit(x + 1.0, y, 2.0), Some(("edge", "e".into(), "")));
        // The straight line between the anchors is far from the curve here.
        assert_eq!(s.hit(250.0 - 0.3 * 200.0, 300.0 - 0.3 * 250.0, 2.0), None);
        // A drawn pixel of the edge is on the curve.
        let px = render(&mut s, 400, 400, View { x: 0.0, y: 0.0, zoom: 1.0 });
        let at = |(x, y): (f64, f64)| px[y as usize * 400 + x as usize];
        assert_ne!(at(bezier(&c, 0.5)), 0xfff6f7f9);
        assert_eq!(at((190.0, 225.0)), 0xfff6f7f9);
        // The cut curve under the head is a part of the same curve.
        let cut = cut_end(&c, 9.0);
        assert!(curve_distance(bezier(&cut, 0.5), &c) < 0.05);
        let end = cut[3];
        assert!((((end.0 - 50.0).powi(2) + (end.1 - 50.0).powi(2)).sqrt() - 9.0).abs() < 0.01);
    }

    #[test]
    fn label_cache() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 300.0, 0.0));
        s.put_edge(Edge { label: "one".into(), ..edge("e", "a", "b") });
        let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
        render(&mut s, 400, 100, view);
        assert_eq!(s.labels.keys().collect::<Vec<_>>(), ["one"]);
        s.put_edge(Edge { label: "two".into(), ..edge("e", "a", "b") });
        render(&mut s, 400, 100, view);
        assert_eq!(s.labels["two"].text().as_str(), "two");
        let one = s.labels["one"].clone();
        s.set_theme(Theme { selection: 0xff0000, ..Theme::default() });
        assert!(s.labels["one"] == one, "a color change keeps the layouts");
        s.set_theme(Theme { font: "Sans 20".into(), ..Theme::default() });
        assert!(s.labels.is_empty());
        s.set_edges(Vec::new());
        render(&mut s, 400, 100, view);
        assert!(s.labels.is_empty());
    }

    #[test]
    fn long_label_wraps() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 600.0, 0.0));
        let long = "this label has many words and it is much too long for one line of the label box";
        let longer = long.repeat(4);
        s.set_edges(vec![
            Edge { label: "short".into(), ..edge("e1", "a", "b") },
            Edge { label: long.into(), ..edge("e2", "b", "a") },
            Edge { label: longer.clone(), ..edge("e3", "a", "b") },
        ]);
        render(&mut s, 900, 200, View { x: 0.0, y: 0.0, zoom: 1.0 });
        let (short, long, longer) = (&s.labels["short"], &s.labels[long], &s.labels[&longer]);
        assert_eq!(short.line_count(), 1);
        assert!(long.line_count() > 1 && !long.is_ellipsized());
        assert!(long.size().1 > short.size().1);
        assert!(units(long.extents().1.width()) <= LABEL_W);
        assert_eq!(longer.line_count(), LABEL_LINES);
        assert!(longer.is_ellipsized());
    }

    #[test]
    fn text_contrast() {
        let light = Theme::default();
        let dark = Theme { fill: 0x27272a, title: 0xf4f4f5, text: 0xa1a1aa, ..Theme::default() };
        assert_eq!(text_colors(&light, 0xdbeafe), (light.title, light.text));
        assert_eq!(text_colors(&dark, 0x27272a), (dark.title, dark.text));
        // A light fill in a dark theme gets dark text, a dark fill in a light theme light text.
        assert_eq!(text_colors(&dark, 0xdbeafe).0, 0x18181b);
        assert_eq!(text_colors(&light, 0x1e3a8a).0, 0xfafafa);
        assert!(contrast(0x000000, 0xffffff) > 20.9);
    }

    #[test]
    fn invalid_markup_shows_as_text() {
        let mut s = Scene::default();
        s.put_node(Node { markup: "<b>bold</b> a".into(), h: 80.0, ..node("ok", 0.0, 0.0) });
        s.put_node(Node { markup: "a < b & <i>c".into(), h: 80.0, ..node("bad", 0.0, 0.0) });
        let ok = s.index["ok"];
        let bad = s.index["bad"];
        assert_eq!(s.text(ok).body.text().as_str(), "bold a");
        assert_eq!(s.text(bad).body.text().as_str(), "a < b & <i>c");
    }

    #[test]
    fn text_fits_or_clips() {
        let mut s = Scene::default();
        s.put_node(Node { markup: "short".into(), h: 80.0, ..node("a", 0.0, 0.0) });
        s.put_node(Node { markup: "short".into(), h: 40.0, ..node("b", 0.0, 0.0) });
        assert!(s.text(0).fits);
        // No room for the first body line: no body, and the title fits.
        assert_eq!(s.text(1).body.text().as_str(), "");
        assert!(s.text(1).fits);
        s.put_node(Node { title: "A title that is much too wide".into(), h: 20.0, w: 40.0, ..node("c", 0.0, 0.0) });
        assert!(!s.text(2).fits);
    }

    #[test]
    fn footer_line() {
        let mut s = Scene::default();
        let body = "A body of two lines in a card of this width";
        s.put_node(Node { markup: body.into(), w: 160.0, ..node("a", 0.0, 0.0) });
        let plain = s.text_height("a").unwrap();
        let footer = "opus \u{b7} 38 s \u{b7} $0.04 and a long text that does not fit on the line";
        s.put_node(Node { markup: body.into(), w: 160.0, footer: footer.into(), ..node("a", 0.0, 0.0) });
        let h = s.text_height("a").unwrap();
        let i = s.index["a"];
        let fh = s.text(i).footer_h;
        // The footer adds its line and its gap, and is one line with an ellipsis, smaller than the body.
        assert!(fh > FOOTER_GAP && (h - plain - fh).abs() < 0.01, "{plain} {h} {fh}");
        let f = s.text(i).footer.clone().unwrap();
        assert_eq!(f.line_count(), 1);
        assert!(f.is_ellipsized());
        assert!(f.font_description().unwrap().size() < s.font.size());
        // At its fitted height the body shows whole above the footer.
        s.put_node(Node { markup: body.into(), w: 160.0, h, footer: footer.into(), ..node("a", 0.0, 0.0) });
        assert!(s.text(i).fits && !s.text(i).body.is_ellipsized());
        // A frame has no footer.
        s.put_node(Node { kind: NodeKind::Frame, footer: "x".into(), ..node("f", 0.0, 0.0) });
        assert!(s.text(s.index["f"]).footer.is_none());
    }

    #[test]
    fn title_prefix_before_the_title() {
        let mut s = Scene::default();
        let title = "Disposal saves";
        s.put_node(Node { title: title.into(), w: 400.0, ..node("a", 0.0, 0.0) });
        let (plain_w, plain_h) = (units(s.text(0).title.size().0), s.text_height("a").unwrap());
        s.put_node(Node { title: title.into(), title_prefix: "silver-crow".into(), w: 400.0, ..node("a", 0.0, 0.0) });
        let t = s.text(0);
        // One line: the prefix, a space, the title. The title is in the regular weight.
        assert_eq!(t.title.text().as_str(), "silver-crow Disposal saves");
        assert_eq!(t.prefix, 12);
        assert!(units(t.title.size().0) > plain_w + 20.0);
        assert_eq!(t.title.line_count(), 1);
        assert!(t.fits);
        let weights: Vec<_> = t.title.attributes().unwrap().attributes().iter()
            .filter_map(|a| a.downcast_ref::<pango::AttrInt>().map(|w| (w.start_index(), w.end_index(), w.value())))
            .collect();
        assert_eq!(weights, vec![(12, u32::MAX, 400)]);
        assert_eq!(s.text_height("a").unwrap(), plain_h);
        // A prefix alone is a title line.
        s.put_node(Node { title: String::new(), title_prefix: "silver-crow".into(), ..node("p", 0.0, 0.0) });
        assert!(s.text(s.index["p"]).title_h > 0.0);
        // Narrow: the title wraps to a second line, and a longer one ends there with an
        // ellipsis, within the card.
        s.put_node(Node { title: title.into(), title_prefix: "silver-crow".into(), w: 160.0, ..node("n", 0.0, 0.0) });
        let t = s.text(s.index["n"]);
        assert!(t.title.line_count() == 2 && !t.title.is_ellipsized() && t.fits);
        let long = "Disposal saves the workflow before the session ends";
        s.put_node(Node { title: long.into(), title_prefix: "silver-crow".into(), w: 160.0, ..node("n", 0.0, 0.0) });
        let t = s.text(s.index["n"]);
        assert!(t.title.line_count() == 2 && t.title.is_ellipsized() && t.fits);
        // A plain title has no attributes.
        s.put_node(Node { title: title.into(), w: 400.0, ..node("a", 0.0, 0.0) });
        assert!(s.text(0).title.attributes().is_none_or(|a| a.attributes().is_empty()));
        assert_eq!(s.text(0).prefix, 0);
    }

    #[test]
    fn title_after_a_prefix_is_dimmer_than_the_prefix() {
        let mut s = Scene::default();
        s.put_node(Node { title: "Title".into(), title_prefix: "slug-word".into(), w: 300.0, h: 40.0, ..node("a", 0.0, 0.0) });
        let v = View { x: 0.0, y: 0.0, zoom: 2.0 };
        let px = render(&mut s, 600, 80, v);
        let t = s.text(0);
        let split = (PAD + units(t.title.index_to_pos(t.prefix as i32 - 1).x())) * 2.0;
        let th = Theme::default();
        let ink = mix(th.text, th.fill, PREFIX_DIM);
        assert_eq!(t.prefix_ink.get(), Some(ink));
        let darkest = |x0: usize, x1: usize| {
            (0..80).flat_map(|y| (x0..x1).map(move |x| (x, y))).map(|(x, y)| px[y * 600 + x] & 0xffffff)
                .min_by(|a, b| luminance(*a).total_cmp(&luminance(*b))).unwrap()
        };
        // The prefix: the title color. The title after it: no pixel darker than its color.
        let p = darkest((PAD * 2.0) as usize + 2, split as usize - 2);
        assert!(near(p, th.title, 24), "{p:06x}");
        let q = darkest(split as usize + 2, 400);
        assert!(near(q, ink, 24), "{q:06x} {ink:06x}");
    }

    #[test]
    fn frame_title_prefix_is_hit() {
        let mut s = Scene::default();
        s.put_node(Node { kind: NodeKind::Frame, title: "G".into(), w: 400.0, h: 200.0, ..node("f", 0.0, 100.0) });
        let i = s.index["f"];
        let y = 100.0 - GAP - s.text(i).title_h / 2.0;
        assert_eq!(s.hit(60.0, y, 0.0), None);
        s.put_node(Node { kind: NodeKind::Frame, title: "G".into(), title_prefix: "silver-crow".into(), w: 400.0, h: 200.0, ..node("f", 0.0, 100.0) });
        assert_eq!(s.hit(60.0, y, 0.0).map(|h| h.1), Some("f".into()));
    }

    #[test]
    fn text_height_fits_the_drawn_text() {
        // Org-like bodies: larger headings, `<tt>` lines, tabs, an empty last line.
        // At a height limit equal to the text height, Pango drops the last line of some of them.
        let bodies = [
            "\tindented\n<span size=\"larger\">** Sub heading</span>\n<tt>| a   | 1     |</tt>\n<span size=\"larger\"><b>* Heading</b></span>",
            "<tt>| key | value |</tt>\n<tt>#+begin_src emacs-lisp</tt>\n<tt>| key | value |</tt>\n- item one\nlast line",
            "- item <i>two</i> with <u>under</u>\n<tt>(message \"hi\")</tt>\n\n<tt>#+begin_src emacs-lisp</tt>\n",
            "\tindented\n<tt>| key | value |</tt>",
        ];
        let mut s = Scene::default();
        for body in bodies {
            for w in [150.0, 220.0, 296.2, 300.2, 304.0, 374.7, 403.2] {
                s.put_node(Node { markup: body.into(), w, ..node("a", 0.0, 0.0) });
                let h = s.text_height("a").unwrap();
                s.put_node(Node { markup: body.into(), w, h, ..node("a", 0.0, 0.0) });
                let i = s.index["a"];
                let full = body_layout(&s.pango, &s.font, &s.slots[i].node).0.line_count();
                let t = s.text(i);
                assert!(!t.body.is_ellipsized() && t.body.line_count() == full, "{body:?} w {w} h {h}");
                assert!(t.fits && t.body_top + units(t.body.size().1) + PAD <= h + 0.01);
            }
        }
        // The text never draws larger than its zoom, so it stays in the node at every zoom.
        for z in [0.3, 0.9, 1.0, 1.1, 1.21, 1.35, 1.7, 2.0, 2.2, 3.1] {
            for scale in [1.0, 1.5, 2.0] {
                let zt = text_zoom(z, scale);
                assert!(zt <= z * (1.0 + 1e-9) && zt > z / TEXT_STEP, "{z} {scale} {zt}");
            }
        }
        // The zoom steps of rary.el are on the grid: the text draws at the exact zoom.
        let mut z = 1.0;
        for _ in 0..12 {
            z *= 1.1;
            assert!((text_zoom(z, 1.0) / z - 1.0).abs() < 1e-9 && (text_zoom(2.0 * z, 2.0) / (2.0 * z) - 1.0).abs() < 1e-9);
        }
    }

    #[test]
    fn body_is_no_larger_than_the_title() {
        let mut s = Scene::default();
        s.put_node(Node { markup: "Body".into(), ..node("titled", 0.0, 0.0) });
        s.put_node(Node { markup: "Body".into(), title_prefix: "key".into(), ..node("prefixed", 0.0, 0.0) });
        s.put_node(Node { markup: "Body".into(), title: String::new(), ..node("bare", 0.0, 0.0) });
        let size = |s: &Scene, id: &str| {
            let (body, _) = body_layout(&s.pango, &s.font, &s.slots[s.index[id]].node);
            body.font_description().unwrap().size() as f64
        };
        let full = s.font.size() as f64;
        // With a title, the body has the size of the title after a prefix; without, the full size.
        assert_eq!(size(&s, "titled"), (full * PREFIXED_TITLE_SIZE).trunc());
        assert_eq!(size(&s, "prefixed"), (full * PREFIXED_TITLE_SIZE).trunc());
        assert_eq!(size(&s, "bare"), full);
    }

    #[test]
    fn pixel_scale_keeps_logical_sizes() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.set_selection(["a".to_string()].into(), HashSet::new());
        // Scale 2 and user zoom 1: the module zoom is 2, the port radius is 10 screen pixels.
        s.pixel_scale = 2.0;
        let px = render(&mut s, 400, 200, View { x: 0.0, y: 0.0, zoom: 2.0 });
        assert_eq!(px[50 * 400 + 208], 0xff2563eb);
        assert_eq!(s.hit(103.5, 25.0, 0.0), Some(("node", "a".into(), "port")));
        s.pixel_scale = 1.0;
        render(&mut s, 400, 200, View { x: 0.0, y: 0.0, zoom: 2.0 });
        assert_eq!(s.hit(103.5, 25.0, 0.0), None);
    }

    #[test]
    fn text_height_and_index() {
        let mut s = Scene::default();
        let words = "word ".repeat(60);
        s.put_node(Node { markup: words.clone(), ..node("long", 0.0, 0.0) });
        s.put_node(Node { markup: "x".into(), h: 80.0, ..node("short", 0.0, 0.0) });
        s.put_node(Node { title: String::new(), ..node("empty", 0.0, 0.0) });
        let long = s.text_height("long").unwrap();
        let short = s.text_height("short").unwrap();
        assert!(long > short * 3.0, "{long} {short}");
        assert_eq!(s.text_height("empty"), Some(2.0 * PAD));
        assert_eq!(s.text_height("zz"), None);
        // The first character of the body, and a point in the title.
        let bottom = s.text_height("short").unwrap() - PAD - 2.0;
        assert_eq!(s.text_index_at("short", PAD + 1.0, bottom), Some(Some(0)));
        assert_eq!(s.text_index_at("short", PAD + 1.0, PAD + 1.0), Some(None));
        assert_eq!(s.text_index_at("zz", 0.0, 0.0), None);
    }

    #[test]
    fn theme_font_drops_layouts() {
        let mut s = Scene::default();
        s.put_node(Node { markup: "word ".repeat(60), ..node("a", 0.0, 0.0) });
        let small = s.text_height("a").unwrap();
        s.set_theme(Theme { font: "Sans 20".into(), ..Theme::default() });
        assert!(s.slots[0].text.is_none());
        assert!(s.text_height("a").unwrap() > small * 1.5);
    }

    #[test]
    fn flow_dashes_follow_the_clock() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 300.0, 0.0));
        s.put_edge(Edge { kind: EdgeKind::Flow, ..edge("e", "a", "b") });
        let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let first = render(&mut s, 400, 60, view);
        assert_eq!(render(&mut s, 400, 60, view), first, "no clock change: the same frame");
        s.time = 0.1;
        assert_ne!(render(&mut s, 400, 60, view), first, "the dashes move");
        // An arrow does not change with the clock.
        s.put_edge(edge("e", "a", "b"));
        let arrow = render(&mut s, 400, 60, view);
        s.time = 0.0;
        assert_eq!(render(&mut s, 400, 60, view), arrow);
        assert_eq!(EdgeKind::parse("flow"), EdgeKind::Flow);
    }

    #[test]
    fn minimap_draws_and_maps_pixels() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 600.0, 400.0));
        let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let off = render(&mut s, 400, 300, view);
        assert_eq!(s.minimap_hit(300.0, 220.0), None);
        s.set_minimap(true);
        let on = render(&mut s, 400, 300, view);
        // The panel is 200 x 140 with a margin of 12: from (188, 148) to (388, 288).
        assert_ne!(on[220 * 400 + 300], off[220 * 400 + 300]);
        assert_eq!(on[100 * 400 + 100], off[100 * 400 + 100], "the scene does not change");
        assert_eq!(s.minimap_hit(150.0, 220.0), None);
        // The box of the nodes and the view is (0, 0) to (700, 450): the center of the panel shows its center.
        let (x, y) = s.minimap_hit(288.0, 218.0).unwrap();
        assert!((x - 350.0).abs() < 1e-9 && (y - 225.0).abs() < 1e-9, "{x} {y}");
        let (x, y) = s.minimap_hit(288.0 + 10.0, 218.0).unwrap();
        assert!((x - 350.0 - 10.0 / s.minimap_map.unwrap().k).abs() < 1e-9 && (y - 225.0).abs() < 1e-9);
        s.set_minimap(false);
        assert_eq!(s.minimap_hit(288.0, 218.0), None);
        assert_eq!(render(&mut s, 400, 300, view), off);
    }

    #[test]
    fn node_opacity() {
        let mut s = Scene::default();
        let n = Node { w: 160.0, h: 160.0, color: Some(0x0000ff), ..node("a", 20.0, 20.0) };
        s.set_nodes(vec![n.clone()]).unwrap();
        let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
        assert_eq!(render(&mut s, 200, 200, view)[150 * 200 + 100], 0xff0000ff);
        assert!(s.set_node_opacity("a", 0.4));
        assert!(!s.set_node_opacity("zz", 0.4));
        // 40 % of the fill on the background 0xf6f7f9.
        let p = render(&mut s, 200, 200, view)[150 * 200 + 100];
        assert_eq!(p, 0xff000000 | mix(0xf6f7f9, 0x0000ff, 0.4), "{p:x}");
        // put_node keeps the opacity, set_nodes resets it.
        s.put_node(Node { title: "new".into(), ..n.clone() });
        assert_eq!(render(&mut s, 200, 200, view)[150 * 200 + 100], p);
        s.set_nodes(vec![n]).unwrap();
        assert_eq!(render(&mut s, 200, 200, view)[150 * 200 + 100], 0xff0000ff);
        s.set_node_opacity("a", 0.0);
        render(&mut s, 200, 200, view);
        assert_eq!(s.drawn, 0);
    }

    #[test]
    fn bounds_of_all_nodes() {
        let mut s = Scene::default();
        assert_eq!(s.bounds(), None);
        s.put_node(node("a", -10.0, 5.0));
        assert_eq!(s.bounds(), Some([-10.0, 5.0, 100.0, 50.0]));
        s.put_node(node("b", 200.0, -20.0));
        assert_eq!(s.bounds(), Some([-10.0, -20.0, 310.0, 75.0]));
    }

    #[test]
    fn backdrop_gradient_and_no_grid() {
        let mut s = Scene::default();
        let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let grid = render(&mut s, 100, 200, view);
        s.backdrop = vec![
            Backdrop { rect: [0.0, 0.0, 100.0, 100.0], top: 0xff0000, bottom: 0x0000ff },
            Backdrop { rect: [-1e6, 100.0, 1e6, 1e6], top: 0x00aa00, bottom: 0x00aa00 },
        ];
        let px = render(&mut s, 100, 200, view);
        let near = |p: u32, c: u32| (0..3).all(|k| (((p >> (8 * k)) & 0xff) as i32 - ((c >> (8 * k)) & 0xff) as i32).abs() <= 3);
        assert!(near(px[50], 0xff0000), "{:x}", px[50]);
        assert!(near(px[99 * 100 + 50], 0x0000ff), "{:x}", px[99 * 100 + 50]);
        assert!(near(px[50 * 100 + 50], mix(0xff0000, 0x0000ff, 0.5)), "{:x}", px[50 * 100 + 50]);
        // The plain band has no dots, also at a large zoom with its far corners.
        assert!(px[100 * 100..].iter().all(|&p| p == 0xff00aa00));
        let far = render(&mut s, 100, 200, View { x: -50.0, y: 200.0, zoom: 40.0 });
        assert!(far.iter().all(|&p| p == 0xff00aa00));
        // In the gradient at zoom 40: the color of the world point.
        let mid = render(&mut s, 100, 200, View { x: 0.0, y: 50.0 - 2.5, zoom: 40.0 });
        assert!(near(mid[100 * 100 + 50], mix(0xff0000, 0x0000ff, 0.5)), "{:x}", mid[100 * 100 + 50]);
        s.backdrop.clear();
        assert_eq!(render(&mut s, 100, 200, view), grid, "the dots come back");
    }

    #[test]
    fn hud_text_is_fixed_on_the_canvas() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        let item = HudItem { text: "Mardi 8".into(), fx: 0.5, py: 8.0, align: 0.5, size: 14.0, color: Some(0xff0000), image: None };
        s.hud = vec![item.clone()];
        let red = |px: &[u32], x0: usize, x1: usize, y0: usize, y1: usize| {
            (y0..y1).any(|y| (x0..x1).any(|x| px[y * 400 + x] == 0xffff0000))
        };
        let px = render(&mut s, 400, 100, View { x: 0.0, y: 0.0, zoom: 1.0 });
        assert!(red(&px, 150, 250, 8, 30));
        assert!(!red(&px, 0, 400, 0, 7) && !red(&px, 0, 400, 32, 100) && !red(&px, 0, 140, 0, 100));
        // The view and the zoom do not move it. A negative PY is from the bottom.
        let moved = render(&mut s, 400, 100, View { x: -30.0, y: 12.0, zoom: 2.0 });
        assert!(red(&moved, 150, 250, 8, 30));
        s.hud = vec![HudItem { py: -8.0, align: 1.0, fx: 0.95, ..item }];
        let px = render(&mut s, 400, 100, View { x: 0.0, y: 0.0, zoom: 1.0 });
        assert!(red(&px, 300, 380, 70, 92) && !red(&px, 0, 400, 0, 70) && !red(&px, 382, 400, 0, 100));
    }

    #[test]
    fn hud_image_is_fixed_on_the_canvas_in_its_own_colors() {
        const GREEN: u32 = 0xff16a34a;
        let f = std::env::temp_dir().join(format!("rary-hud-{}-green.svg", std::process::id()));
        std::fs::write(&f, r##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="#16a34a"/></svg>"##).unwrap();
        let mut s = Scene::default();
        let empty = render(&mut s, 400, 100, View { x: 0.0, y: 0.0, zoom: 1.0 });
        // A 2:1 image in a square of 20: 20 x 10 pixels, centered on x 200, its top at y 30.
        let item = HudItem { text: String::new(), fx: 0.5, py: 30.0, align: 0.5, size: 20.0, color: Some(0xff0000), image: image::load(&f).map(style::Icon) };
        s.hud = vec![item.clone()];
        let greens = |px: &[u32], x0: usize, x1: usize, y0: usize, y1: usize| (y0..y1).map(|y| (x0..x1).filter(|&x| px[y * 400 + x] == GREEN).count()).sum::<usize>();
        let px = render(&mut s, 400, 100, View { x: 0.0, y: 0.0, zoom: 1.0 });
        assert_eq!(greens(&px, 190, 210, 30, 40), 200);
        assert_eq!(greens(&px, 0, 400, 0, 100), 200);
        // The view and the zoom do not move it.
        let moved = render(&mut s, 400, 100, View { x: -30.0, y: 12.0, zoom: 2.0 });
        assert_eq!(greens(&moved, 190, 210, 30, 40), 200);
        // At the scale 2, it is sharp: 40 x 20 pixels at twice the place.
        s.pixel_scale = 2.0;
        let px2 = render(&mut s, 400, 200, View { x: 0.0, y: 0.0, zoom: 1.0 });
        assert_eq!((0..200).map(|y| (0..400).filter(|&x| px2[y * 400 + x] == GREEN).count()).sum::<usize>(), 800);
        s.pixel_scale = 1.0;
        // A file that cannot be read shows nothing.
        s.hud = vec![HudItem { image: None, ..item }];
        assert_eq!(render(&mut s, 400, 100, View { x: 0.0, y: 0.0, zoom: 1.0 }), empty);
    }

    #[test]
    fn halo_cache_follows_box_sizes() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.set_selection(["a".to_string()].into(), HashSet::new());
        let view = View { x: -20.0, y: -20.0, zoom: 1.0 };
        let first = render(&mut s, 200, 100, view);
        // One shadow and one glow image for the 100 x 50 box, the same frame from the cache.
        assert_eq!(s.halos.iter().map(|h| h.sized.len()).sum::<usize>(), 2);
        assert_eq!(render(&mut s, 200, 100, view), first);
        // The shadow shows below the card: darker than the background.
        assert!(first[(20 + 50 + 2) * 200 + 70] & 0xff < 0xf9, "{:x}", first[72 * 200 + 70]);
        // A new size drops the old images. A box that is too large has no cached image.
        render(&mut s, 200, 100, View { zoom: 1.1, ..view });
        assert_eq!(s.halos.iter().map(|h| h.sized.len()).sum::<usize>(), 2);
        let big = render(&mut s, 200, 800, View { x: -1.0, y: -1.0, zoom: 40.0 });
        assert_eq!(s.halos.iter().map(|h| h.sized.len()).sum::<usize>(), 0);
        // Its glow still draws: left of the card at x = 40 pixels, below the round corner.
        assert_ne!(big[500 * 200 + 37], 0xfff6f7f9);
        assert_eq!(big[500 * 200 + 20], 0xfff6f7f9);
    }

    /// A plain white scene with DECOR, drawn at VIEW on 400 x 100 pixels.
    fn decor_px(decor: Vec<Decor>, view: View) -> Vec<u32> {
        let backdrop = vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: 0xffffff, bottom: 0xffffff }];
        render(&mut Scene { backdrop, decor, ..Scene::default() }, 400, 100, view)
    }

    fn item(shape: Shape, fill: Fill) -> Decor {
        Decor { front: false, shape, fill, parallax: 1.0, saturation: false }
    }

    /// True when the RGB channels of P and C differ by TOL or less.
    fn near(p: u32, c: u32, tol: i32) -> bool {
        (0..3).all(|k| (((p >> (8 * k)) & 0xff) as i32 - ((c >> (8 * k)) & 0xff) as i32).abs() <= tol)
    }

    #[test]
    fn decor_shapes_and_fills() {
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let px = decor_px(
            vec![
                item(Shape::Rect([10.0, 10.0, 90.0, 90.0, 20.0]), Fill::Solid((0xff0000, 1.0))),
                item(Shape::Ellipse([150.0, 50.0, 40.0, 20.0]), Fill::Solid((0x0000ff, 1.0))),
                item(Shape::Rect([200.0, 0.0, 300.0, 100.0, 0.0]), Fill::Linear([200.0, 0.0, 300.0, 0.0], (0xff0000, 1.0), (0x0000ff, 1.0))),
                item(Shape::Rect([300.0, 0.0, 400.0, 100.0, 0.0]), Fill::Radial([350.0, 50.0, 50.0], (0x00ff00, 1.0), (0xffffff, 0.0))),
                item(Shape::Path(vec![300.0, 0.0, 310.0, 0.0, 300.0, 10.0]), Fill::Solid((0x000000, 0.5))),
            ],
            v,
        );
        let at = |x: usize, y: usize| px[y * 400 + x];
        // The rounded rectangle: the middle and the middle of a side, not the corner.
        assert_eq!(at(50, 50), 0xffff0000);
        assert_eq!(at(50, 11), 0xffff0000);
        assert_eq!(at(11, 11), 0xffffffff);
        // The ellipse: 40 wide and 20 high around (150, 50).
        assert_eq!(at(150, 50), 0xff0000ff);
        assert_eq!(at(185, 50), 0xff0000ff);
        assert_eq!(at(150, 25), 0xffffffff);
        assert_eq!(at(150, 75), 0xffffffff);
        // The linear gradient goes from red to blue along x, the radial one is green at its center.
        assert!(near(at(201, 50), 0xff0000, 8), "{:x}", at(201, 50));
        assert!(near(at(298, 50), 0x0000ff, 8), "{:x}", at(298, 50));
        assert!(near(at(250, 50), mix(0xff0000, 0x0000ff, 0.5), 4), "{:x}", at(250, 50));
        assert!(near(at(350, 50), 0x00ff00, 8), "{:x}", at(350, 50));
        assert_eq!(at(399, 0), 0xffffffff);
        // The path: a triangle at 50 % black on the corner of the radial fill.
        assert!(near(at(301, 1), 0x7f7f7f, 2), "{:x}", at(301, 1));
    }

    #[test]
    fn decor_line_parallax_layers_and_saturation() {
        // A line keeps its width in logical pixels, also when it is very long.
        let line = item(Shape::Line([20.0, -1e7, 20.0, 1e7, 4.0]), Fill::Solid((0x000000, 1.0)));
        let px = decor_px(vec![line.clone()], View { x: 0.0, y: 0.0, zoom: 8.0 });
        assert_eq!(px[50 * 400 + 160], 0xff000000);
        assert_eq!(px[50 * 400 + 155], 0xffffffff);
        // Parallax: at view x = -100, an item at x 0 moves 50 units with 0.5, 100 units with 0.
        let block = |parallax: f64| Decor { parallax, ..item(Shape::Rect([0.0, 0.0, 10.0, 10.0, 0.0]), Fill::Solid((0xff0000, 1.0))) };
        let view = View { x: -100.0, y: 0.0, zoom: 1.0 };
        let red = |px: &[u32]| (0..400).filter(|&x| px[5 * 400 + x] == 0xffff0000).collect::<Vec<_>>();
        assert_eq!(red(&decor_px(vec![block(1.0)], view)), (100..110).collect::<Vec<_>>());
        assert_eq!(red(&decor_px(vec![block(0.5)], view)), (50..60).collect::<Vec<_>>());
        assert_eq!(red(&decor_px(vec![block(0.0)], view)), (0..10).collect::<Vec<_>>());
        // The parallax moves the culling box too: the item at 0.0 shows at a far view.
        assert_eq!(red(&decor_px(vec![block(0.0)], View { x: 5000.0, ..view })), (0..10).collect::<Vec<_>>());
        // Back is below the nodes, front is above them. Saturation makes the colors gray.
        let mut s = Scene::default();
        s.put_node(Node { color: Some(0x00aa00), ..node("a", 0.0, 0.0) });
        let cover = |front: bool, saturation: bool, c: u32| Decor {
            front,
            saturation,
            ..item(Shape::Rect([-10.0, -10.0, 400.0, 100.0, 0.0]), Fill::Solid((c, 1.0)))
        };
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        s.decor = vec![cover(false, false, 0xff0000)];
        let px = render(&mut s, 200, 100, v);
        assert_eq!((px[25 * 200 + 50], px[80 * 200 + 150]), (0xff00aa00, 0xffff0000));
        s.decor.push(cover(true, false, 0x0000ff));
        assert_eq!(render(&mut s, 200, 100, v)[25 * 200 + 50], 0xff0000ff);
        s.decor = vec![cover(false, false, 0xff0000), cover(true, true, 0x808080)];
        let px = render(&mut s, 200, 100, v);
        for p in [px[25 * 200 + 50], px[80 * 200 + 150]] {
            let (r, g, b) = ((p >> 16) & 0xff, (p >> 8) & 0xff, p & 0xff);
            assert!(r == g && g == b && r > 0, "{p:x}");
        }
        // The fast path of a gray rectangle gives the colors of the Cairo operator (here
        // on a rounded rectangle) at 40 %.
        let part = |r: f64| Decor { shape: Shape::Rect([-10.0, -10.0, 400.0, 100.0, r]), fill: Fill::Solid((0x808080, 0.4)), ..cover(true, true, 0) };
        s.decor = vec![cover(false, false, 0xff0000), part(0.0)];
        let fast = render(&mut s, 200, 100, v);
        s.decor = vec![cover(false, false, 0xff0000), part(0.5)];
        let slow = render(&mut s, 200, 100, v);
        for i in [25 * 200 + 50, 80 * 200 + 150] {
            assert!(near(fast[i], slow[i], 2) && fast[i] != px[i], "{:x} {:x}", fast[i], slow[i]);
        }
    }

    /// Layers at three parallax values with gradients, a line, a gray item with the
    /// saturation operator between two runs, and a front layer.
    fn layered_decor() -> Vec<Decor> {
        let solid = |shape, c: u32, a: f64, parallax: f64| Decor { parallax, ..item(shape, Fill::Solid((c, a))) };
        vec![
            item(Shape::Rect([-1e6, -1e6, 1e6, 0.0, 0.0]), Fill::Linear([0.0, 0.0, 300.0, 0.0], (0xff8800, 1.0), (0xff8800, 0.0))),
            solid(Shape::Ellipse([120.0, -40.0, 30.0, 20.0]), 0xffffff, 0.7, 0.35),
            solid(Shape::Ellipse([380.0, -30.0, 25.0, 25.0]), 0xffffff, 0.7, 0.35),
            solid(Shape::Path(vec![-400.0, 0.0, 100.0, -60.0, 600.0, 0.0, 600.0, 80.0, -400.0, 80.0]), 0x4060a0, 0.6, 0.5),
            item(Shape::Rect([-1e6, 0.0, 1e6, 1e6, 0.0]), Fill::Solid((0x806040, 1.0))),
            item(Shape::Ellipse([200.0, 10.0, 60.0, 8.0]), Fill::Radial([200.0, 10.0, 60.0], (0x000000, 0.4), (0x000000, 0.0))),
            item(Shape::Line([250.0, -80.0, 250.0, 0.0, 1.5]), Fill::Solid((0x202020, 0.3))),
            Decor { saturation: true, ..item(Shape::Rect([-1e6, -1e6, 150.0, 1e6, 0.0]), Fill::Solid((0x808080, 0.4))) },
            item(Shape::Rect([20.0, 2.0, 60.0, 9.0, 3.0]), Fill::Solid((0xd0a000, 1.0))),
            Decor { front: true, ..item(Shape::Ellipse([300.0, -50.0, 40.0, 40.0]), Fill::Radial([300.0, -50.0, 40.0], (0xffd000, 0.5), (0xffd000, 0.0))) },
        ]
    }

    fn decor_scene(decor: Vec<Decor>) -> Scene {
        let backdrop = vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: 0x88aaff, bottom: 0xffffff }];
        let mut s = Scene { backdrop, decor, ..Scene::default() };
        s.put_node(Node { color: Some(0x00aa00), ..node("a", 100.0, -30.0) });
        s
    }

    /// A and B differ by 2 or less on each channel. The scan converter of Cairo gives some
    /// edge pixels a coverage that changes with the size of the target (also without a
    /// cache, for a larger canvas): 0.1 % of the pixels can differ by 8 or less.
    fn assert_near(a: &[u32], b: &[u32], what: &str) {
        let bad = a.iter().zip(b).filter(|(p, q)| !near(**p, **q, 2)).count();
        let far = a.iter().zip(b).filter(|(p, q)| !near(**p, **q, 8)).count();
        assert!(far == 0 && bad * 1000 <= a.len(), "{what}: {bad} pixels differ, {far} by more than 8");
    }

    fn images(s: &Scene) -> usize {
        s.decor_cache.as_ref().map_or(0, |c| c.layers.iter().filter(|l| l.image.is_some()).count())
    }

    #[test]
    fn decor_cache_draws_as_the_items() {
        let (w, h) = (240, 120);
        for zoom in [1.0, 0.7, 1.6] {
            for (x, y) in [(-20.0, -60.0), (13.3, -71.6), (-147.45, -52.2), (310.7, -90.01)] {
                let v = View { x, y, zoom };
                // The first frame of a decor draws the items.
                let direct = render(&mut decor_scene(layered_decor()), w, h, v);
                // The images made at V, a translation of images made near V, images
                // that move when the view leaves the margin, and new images.
                for from in [v, View { x: x - 21.7, y: y + 9.4, zoom }, View { x: x - 70.0, y: y + 25.0, zoom }, View { x: x + 900.0, ..v }] {
                    let mut s = decor_scene(layered_decor());
                    render(&mut s, w, h, from);
                    render(&mut s, w, h, from);
                    let cached = render(&mut s, w, h, v);
                    assert!(images(&s) >= 4, "{}", images(&s));
                    assert_near(&direct, &cached, &format!("view {x} {y} {zoom} from {} {}", from.x, from.y));
                }
            }
        }
    }

    #[test]
    fn decor_cache_invalidation() {
        let (w, h) = (240, 120);
        let v = View { x: -20.0, y: -60.0, zoom: 1.0 };
        let fresh = |s: &Scene, w: i32, h: i32, v: View| {
            let mut f = decor_scene(s.decor.clone());
            f.pixel_scale = s.pixel_scale;
            render(&mut f, w, h, v)
        };
        let mut s = decor_scene(layered_decor());
        render(&mut s, w, h, v);
        render(&mut s, w, h, v);
        assert!(images(&s) > 0);
        // A new decor, a new zoom, size or pixel scale: the first frame draws the items.
        s.decor[4] = item(Shape::Rect([-1e6, 0.0, 1e6, 1e6, 0.0]), Fill::Solid((0x20a040, 1.0)));
        assert_near(&render(&mut s, w, h, v), &fresh(&s, w, h, v), "decor");
        assert_eq!(images(&s), 0);
        assert_near(&render(&mut s, w, h, v), &fresh(&s, w, h, v), "decor, cached");
        let z = View { zoom: 1.25, ..v };
        assert_near(&render(&mut s, w, h, z), &fresh(&s, w, h, z), "zoom");
        assert_eq!(images(&s), 0);
        assert_near(&render(&mut s, 300, 90, v), &fresh(&s, 300, 90, v), "size");
        assert_near(&render(&mut s, 300, 90, v), &fresh(&s, 300, 90, v), "size, cached");
        s.pixel_scale = 2.0;
        s.decor[6] = item(Shape::Line([250.0, -80.0, 250.0, 0.0, 3.0]), Fill::Solid((0x202020, 0.8)));
        render(&mut s, w, h, v);
        assert_near(&render(&mut s, w, h, v), &fresh(&s, w, h, v), "pixel scale");
        assert!(images(&s) > 0);
        // A decor that changes at each frame never makes images.
        for k in 0..4 {
            s.decor[1] = Decor { parallax: 0.35, ..item(Shape::Ellipse([121.0 + k as f64, -40.0, 30.0, 20.0]), Fill::Solid((0xffffff, 0.7))) };
            render(&mut s, w, h, v);
            assert_eq!(images(&s), 0);
        }
    }

    #[test]
    fn popover_draws_and_hits() {
        let mut s = Scene::default();
        s.put_node(node("a", 100.0, 200.0));
        s.put_node(node("b", 400.0, 200.0));
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let plain = render(&mut s, 600, 400, v);
        let buttons = ["done", "later", "open"].map(|k| (k.to_string(), None, String::new())).into();
        s.popover = Some(Popover { node: "a".into(), title: "Migration".into(), subtitle: "10:00-12:00".into(), accent: 0xe8705e, buttons });
        let px = render(&mut s, 600, 400, v);
        let map = s.popover_map.as_ref().unwrap();
        let [x0, y0, x1, y1] = map.card;
        // Above the node, centered on it, the space to the node included.
        assert!(y1 == 200.0 && y0 < 200.0 - POP_GAP - 40.0, "{:?}", map.card);
        assert!(((x0 + x1) / 2.0 - 150.0).abs() <= 1.0, "{:?}", map.card);
        assert_ne!(px[(y0 as usize + 10) * 600 + 150], plain[(y0 as usize + 10) * 600 + 150]);
        // A button gives its key, the rest of the card an empty key.
        assert_eq!(map.buttons.len(), 3);
        let [bx0, by0, bx1, by1] = map.buttons[1].1;
        assert_eq!(bx1 - bx0, POP_BUTTON);
        assert_eq!(s.popover_hit((bx0 + bx1) / 2.0, (by0 + by1) / 2.0), Some(("a".into(), "later".into())));
        assert_eq!(s.popover_hit(x0 + 5.0, y1 - 2.0), Some(("a".into(), "".into())));
        assert_eq!(s.popover_hit(150.0, 225.0), None);
        assert_eq!(s.popover_hit(x0 - 1.0, y0 + 5.0), None);
        // No room above: below the node.
        s.move_node("a", 100.0, 10.0);
        render(&mut s, 600, 400, v);
        let [_, y0, _, _] = s.popover_map.as_ref().unwrap().card;
        assert_eq!(y0, 60.0);
        assert!(s.popover_hit(150.0, 60.0 + POP_GAP + 5.0).is_some());
        // An unknown node: no popover, no hit.
        s.popover.as_mut().unwrap().node = "zz".into();
        assert_eq!(render(&mut s, 600, 400, v), {
            s.move_node("a", 100.0, 10.0);
            let mut t = Scene::default();
            t.put_node(node("a", 100.0, 10.0));
            t.put_node(node("b", 400.0, 200.0));
            render(&mut t, 600, 400, v)
        });
        assert_eq!(s.popover_hit(150.0, 70.0), None);
    }

    #[test]
    fn clip_segment_cuts_to_the_box() {
        assert_eq!(clip_segment([-10.0, 5.0, 20.0, 5.0], [0.0, 0.0, 10.0, 10.0]), Some([0.0, 5.0, 10.0, 5.0]));
        assert_eq!(clip_segment([-10.0, 20.0, 20.0, 20.0], [0.0, 0.0, 10.0, 10.0]), None);
        assert_eq!(clip_segment([1.0, 1.0, 2.0, 2.0], [0.0, 0.0, 10.0, 10.0]), Some([1.0, 1.0, 2.0, 2.0]));
    }

    #[test]
    fn edge_mask_follows_the_canvas_size() {
        let mut s = Scene::default();
        s.set_nodes(vec![node("a", 0.0, 0.0), node("b", 300.0, 0.0)]).unwrap();
        s.set_edges(vec![edge("ab", "a", "b")]);
        let view = View { x: -10.0, y: -10.5, zoom: 1.0 };
        for (w, h) in [(420, 80), (500, 120), (420, 80)] {
            let px = render(&mut s, w, h, view);
            // The edge is on the pixel row 35 (the middle height of the nodes is at 35.5 pixels),
            // in the edge color.
            assert_eq!(px[(35 * w + 200) as usize], 0xff000000 | s.theme.edge, "{w}x{h}");
            assert_eq!(s.mask.as_ref().unwrap().size(), (w, h));
        }
        // Dark theme: a colored card shows a dark tone, and not with the exact colors.
        s.set_theme(Theme { background: 0x000000, fill: 0x0f0f0f, title: 0xffffff, text: 0xd9d9d9, ..Theme::default() });
        s.put_node(Node { color: Some(0xdbeafe), ..node("a", 0.0, 0.0) });
        let px = render(&mut s, 420, 80, view);
        assert_eq!(px[50 * 420 + 60], 0xff000000 | tone::dark_card(0xdbeafe, 0x0f0f0f));
        s.exact_colors = true;
        let px = render(&mut s, 420, 80, view);
        assert_eq!(px[50 * 420 + 60], 0xffdbeafe);
    }

    /// Count of the pixels near the color C in the rows Y0..Y1 of a canvas of width W.
    fn count(px: &[u32], w: usize, y0: usize, y1: usize, c: u32, tol: i32) -> usize {
        px[y0 * w..y1 * w].iter().filter(|&&p| near(p, c, tol)).count()
    }

    #[test]
    fn image_label_is_part_of_the_hit() {
        let mut s = Scene::default();
        s.put_node(Node { kind: NodeKind::Image, title: "Rado".into(), w: 60.0, h: 40.0, ..node("i", 100.0, 20.0) });
        s.put_node(Node { kind: NodeKind::Image, title: String::new(), w: 60.0, h: 40.0, ..node("j", 300.0, 20.0) });
        // The body, then just below it on the label.
        assert_eq!(s.hit(130.0, 40.0, 0.0), Some(("node", "i".into(), "body")));
        assert_eq!(s.hit(130.0, 68.0, 0.0), Some(("node", "i".into(), "body")));
        // Far below the label: nothing.
        assert_eq!(s.hit(130.0, 120.0, 0.0), None);
        // A node without a label has no label area.
        assert_eq!(s.hit(330.0, 68.0, 0.0), None);
    }

    #[test]
    fn image_label_text_look() {
        // A green ground: the pill fill (the theme background) shows on it.
        let ground = vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: 0x336633, bottom: 0x336633 }];
        let mut s = Scene { backdrop: ground, ..Scene::default() };
        s.put_node(Node { kind: NodeKind::Image, title: "Dentiste".into(), w: 60.0, h: 40.0, ..node("i", 120.0, 20.0) });
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let bg = s.theme.background;
        // The label rows are below the box (bottom at y 60).
        let pill = render(&mut s, 300, 100, v);
        assert!(count(&pill, 300, 62, 100, bg, 2) > 50);
        // Text look: no pill, the text in COLOR, no outline.
        s.set_image_label(ImageLabel { text: true, color: Some(0xff0000), outline: None, size: Some(12.0), screen: false });
        let px = render(&mut s, 300, 100, v);
        assert_eq!(count(&px, 300, 62, 100, bg, 8), 0);
        assert!(count(&px, 300, 62, 100, 0xff0000, 40) > 20);
        assert_eq!(count(&px, 300, 62, 100, 0x0000ff, 60), 0);
        // With an outline.
        s.set_image_label(ImageLabel { outline: Some(0x0000ff), ..s.image_label });
        let px = render(&mut s, 300, 100, v);
        assert!(count(&px, 300, 62, 100, 0x0000ff, 60) > 20);
        assert!(count(&px, 300, 62, 100, 0xff0000, 40) > 20);
        // A selected node keeps the color of its label.
        s.set_selection(["i".to_string()].into(), HashSet::new());
        let px = render(&mut s, 300, 100, v);
        assert!(count(&px, 300, 66, 100, 0xff0000, 40) > 20);
        // The pill look again: the label layout follows.
        s.set_image_label(ImageLabel::default());
        s.set_selection(HashSet::new(), HashSet::new());
        assert_eq!(render(&mut s, 300, 100, v), pill);
    }

    #[test]
    fn hud_outline_style() {
        let mut s = Scene {
            backdrop: vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: 0x336633, bottom: 0x336633 }],
            hud: vec![HudItem { text: "Mardi 8".into(), fx: 0.5, py: 8.0, align: 0.5, size: 14.0, color: Some(0xff0000), image: None }],
            ..Scene::default()
        };
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let bg = s.theme.background;
        let px = render(&mut s, 400, 60, v);
        assert!(count(&px, 400, 0, 60, bg, 8) > 50);
        s.hud_style = Some((None, 3.0));
        let px = render(&mut s, 400, 60, v);
        assert_eq!(count(&px, 400, 0, 60, bg, 8), 0);
        assert!(count(&px, 400, 0, 60, 0xff0000, 40) > 20);
        s.hud_style = Some((Some(0x0000ff), 2.0));
        let px = render(&mut s, 400, 60, v);
        assert!(count(&px, 400, 0, 60, 0x0000ff, 60) > 20);
        // A width of 0 draws no outline.
        s.hud_style = Some((Some(0x0000ff), 0.0));
        let px = render(&mut s, 400, 60, v);
        assert_eq!(count(&px, 400, 0, 60, 0x0000ff, 60), 0);
    }

    #[test]
    fn text_min_px_sets_the_bars() {
        let mut s = Scene::default();
        s.put_node(Node { title: "Title".into(), markup: "Body text".into(), w: 400.0, h: 120.0, ..node("a", 0.0, 0.0) });
        // Sans 10 is 13.3 pixels at zoom 1: about 5 pixels at zoom 0.375.
        let v = View { x: 0.0, y: 0.0, zoom: 0.375 };
        let bars = render(&mut s, 160, 60, v);
        s.text_min_px = 4.0;
        let text = render(&mut s, 160, 60, v);
        assert_ne!(text, bars);
        s.text_min_px = 0.0;
        assert_eq!(render(&mut s, 160, 60, v), text);
    }

    #[test]
    fn caption_is_centered_and_not_hit() {
        let mut s = Scene::default();
        let cap = Node { kind: NodeKind::Caption, title: String::new(), markup: "10 h".into(), color: Some(0xff0000), w: 200.0, h: 100.0, ..node("c", 0.0, 0.0) };
        s.put_node(cap.clone());
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let px = render(&mut s, 200, 100, v);
        let red: Vec<(usize, usize)> = (0..200 * 100).filter(|&i| near(px[i], 0xff0000, 60)).map(|i| (i % 200, i / 200)).collect();
        assert!(red.len() > 10);
        let (x0, x1) = (red.iter().map(|p| p.0).min().unwrap(), red.iter().map(|p| p.0).max().unwrap());
        let (y0, y1) = (red.iter().map(|p| p.1).min().unwrap(), red.iter().map(|p| p.1).max().unwrap());
        assert!(((x0 + x1) as f64 / 2.0 - 100.0).abs() <= 3.0, "x {x0}..{x1}");
        assert!(((y0 + y1) as f64 / 2.0 - 50.0).abs() <= 4.0, "y {y0}..{y1}");
        // No card, no border, no selection look.
        assert_eq!(px[2 * 200 + 2], 0xff000000 | s.theme.background);
        s.set_selection(["c".to_string()].into(), HashSet::new());
        assert_eq!(render(&mut s, 200, 100, v), px);
        // The hit test skips it and finds the node below.
        assert_eq!(s.hit(100.0, 50.0, 3.0), None);
        s.set_nodes(vec![node("a", 50.0, 25.0), cap.clone()]).unwrap();
        assert_eq!(s.hit(100.0, 50.0, 3.0), Some(("node", "a".into(), "body")));
        assert_eq!(s.text_index_at("c", 100.0, 50.0), Some(None));
        let th = s.text_height("c").unwrap();
        assert!(th > 5.0 && th < 30.0, "{th}");
        // The minimap does not show it: a caption in the box of a card changes nothing.
        // The view is far from the nodes, so that only the minimap shows them.
        let far = View { x: 5000.0, y: 0.0, zoom: 1.0 };
        let minimap = |nodes: Vec<Node>| {
            let mut t = Scene::default();
            t.set_nodes(nodes).unwrap();
            t.set_minimap(true);
            render(&mut t, 400, 300, far)
        };
        let card = minimap(vec![node("a", 0.0, 0.0)]);
        assert_eq!(minimap(vec![node("a", 0.0, 0.0), Node { id: "c".into(), x: 20.0, y: 10.0, w: 40.0, h: 20.0, ..cap.clone() }]), card);
        assert_ne!(minimap(vec![node("a", 0.0, 0.0), Node { kind: NodeKind::Card, x: 20.0, y: 10.0, w: 40.0, h: 20.0, ..cap }]), card);
    }

    /// True when a pixel of PX (W wide) in rows Y0..Y1 differs from the same pixel of PLAIN.
    fn changed(px: &[u32], plain: &[u32], w: usize, y0: usize, y1: usize) -> bool {
        (y0 * w..y1 * w).any(|i| px[i] != plain[i])
    }

    #[test]
    fn popover_button_tip() {
        let mut s = Scene::default();
        s.put_node(node("a", 100.0, 200.0));
        let v = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let buttons = vec![("done".to_string(), None, "Marquer fait".to_string()), ("later".to_string(), None, String::new())];
        s.popover = Some(Popover { node: "a".into(), title: "Migration".into(), subtitle: String::new(), accent: 0xe8705e, buttons });
        let plain = render(&mut s, 600, 400, v);
        let done = s.popover_map.as_ref().unwrap().buttons[0].1;
        let center = ((done[0] + done[2]) / 2.0, (done[1] + done[3]) / 2.0);
        let t = s.theme.clone();
        // A hover on a button with a TIP: a stronger fill, and the tip below the bubble (the
        // bubble ends 10 pixels above the node at y 200, its point 7 pixels lower).
        s.popover_hover = Some("done".into());
        let px = render(&mut s, 600, 400, v);
        let corner = (done[1] as usize + 3) * 600 + done[0] as usize + 3;
        assert!(near(plain[corner], mix(t.fill, t.title, 0.07), 2), "{:x}", plain[corner]);
        assert!(near(px[corner], mix(t.fill, t.title, 0.16), 2), "{:x}", px[corner]);
        assert!(changed(&px, &plain, 600, 205, 260));
        assert!(!changed(&px, &plain, 600, 0, done[1] as usize - 12));
        // The hit test does not change: the tip is not a part of the popover.
        assert_eq!(s.popover_hit(center.0, center.1), Some(("a".into(), "done".into())));
        assert_eq!(s.popover_hit(center.0, 225.0), None);
        // A button without a TIP gets the fill only.
        s.popover_hover = Some("later".into());
        let px = render(&mut s, 600, 400, v);
        assert!(!changed(&px, &plain, 600, 205, 400));
        assert_ne!(px, plain);
        // No room below the bubble: the tip is above it.
        s.move_node("a", 100.0, 395.0);
        s.popover_hover = None;
        let plain = render(&mut s, 600, 400, v);
        let top = s.popover_map.as_ref().unwrap().buttons[0].1[1] as usize - 10;
        s.popover_hover = Some("done".into());
        let px = render(&mut s, 600, 400, v);
        assert!(changed(&px, &plain, 600, top - 50, top - 8));
    }

    /// The largest channel difference between the box [X0 Y0 X1 Y1] of A and the box of B
    /// moved by 0 or -1 pixel on each axis, for the best move.
    fn moved_diff(a: &[u32], b: &[u32], w: usize, [x0, y0, x1, y1]: [usize; 4]) -> i32 {
        let ch = |p: u32, k: u32| ((p >> (8 * k)) & 0xff) as i32;
        [(0, 0), (1, 0), (0, 1), (1, 1)].iter().map(|&(dx, dy)| {
            let mut m = 0;
            for y in y0..y1 {
                for x in x0..x1 {
                    let (p, q) = (a[y * w + x], b[(y - dy) * w + x - dx]);
                    m = m.max((0..3).map(|k| (ch(p, k) - ch(q, k)).abs()).max().unwrap());
                }
            }
            m
        }).min().unwrap()
    }

    #[test]
    fn text_is_on_whole_pixels_when_the_view_moves() {
        let mut s = Scene { pattern: Pattern::None, ..Scene::default() };
        s.set_nodes(vec![
            Node { title: "Card title".into(), markup: "Body text here".into(), w: 140.0, h: 60.0, ..node("c", 20.3, 10.6) },
            Node { kind: NodeKind::Image, title: "Dentiste".into(), w: 60.0, h: 40.0, ..node("i", 200.3, 10.6) },
            Node { kind: NodeKind::Caption, title: String::new(), markup: "<span size=\"8pt\">9 h</span>".into(), color: Some(0xff0000), w: 200.0, h: 40.0, ..node("t", 20.3, 100.6) },
        ]).unwrap();
        s.set_image_label(ImageLabel { text: true, color: Some(0xff0000), outline: Some(0x0000ff), size: Some(12.0), screen: false });
        // The boxes in world units: the card, the label rows below the image, the caption.
        let boxes = [[18.0, 8.0, 166.0, 74.0], [172.0, 54.0, 290.0, 76.0], [18.0, 98.0, 224.0, 144.0]];
        for zoom in [1.0, 0.8] {
            let base = render(&mut s, 360, 200, View { x: 0.0, y: 0.0, zoom });
            for k in 1..4 {
                // The content moves up and left by a quarter, a half and three quarters of a pixel.
                let off = k as f64 * 0.25 / zoom;
                let px = render(&mut s, 360, 200, View { x: off, y: off, zoom });
                for b in boxes {
                    let b = b.map(|v| (v * zoom) as usize);
                    let d = moved_diff(&base, &px, 360, [b[0] + 1, b[1] + 1, b[2], b[3]]);
                    assert!(d <= 2, "zoom {zoom}, offset {k}/4, box {b:?}: {d}");
                }
            }
        }
    }

    /// The columns X0..X1 and the rows Y0..Y1 of the pixels of PX (W wide) near the color C.
    fn ink(px: &[u32], w: usize, c: u32) -> [usize; 4] {
        let p: Vec<(usize, usize)> = (0..px.len()).filter(|&i| near(px[i], c, 90)).map(|i| (i % w, i / w)).collect();
        assert!(p.len() > 10, "no ink of {c:x}");
        [p.iter().map(|p| p.0).min().unwrap(), p.iter().map(|p| p.1).min().unwrap(), p.iter().map(|p| p.0).max().unwrap(), p.iter().map(|p| p.1).max().unwrap()]
    }

    #[test]
    fn screen_size_labels_and_captions() {
        let mut s = Scene { pattern: Pattern::None, ..Scene::default() };
        s.set_nodes(vec![
            Node { kind: NodeKind::Image, title: "Dentiste".into(), w: 60.0, h: 40.0, ..node("i", 100.0, 40.0) },
            Node { kind: NodeKind::Caption, title: String::new(), markup: "<span size=\"12pt\" weight=\"bold\">10 h</span>".into(), color: Some(0x0000ff), w: 80.0, h: 20.0, ..node("t", 100.0, 120.0) },
        ]).unwrap();
        let label = ImageLabel { text: true, color: Some(0xff0000), outline: None, size: Some(12.0), screen: false };
        s.set_image_label(label);
        let widths = |s: &mut Scene| {
            [0.6, 2.0].map(|zoom| {
                let px = render(s, 800, 600, View { x: 0.0, y: 0.0, zoom });
                let (l, c) = (ink(&px, 800, 0xff0000), ink(&px, 800, 0x0000ff));
                // The caption stays centered on its box (the text zoom is at most 4.9 % smaller).
                assert!(((c[0] + c[2]) as f64 / 2.0 - 140.0 * zoom).abs() <= 4.0, "{zoom} {c:?}");
                assert!(((c[1] + c[3]) as f64 / 2.0 - 130.0 * zoom).abs() <= 3.0, "{zoom} {c:?}");
                (l[2] - l[0], c[2] - c[0])
            })
        };
        // The zoom scales the text.
        let [(l0, c0), (l1, c1)] = widths(&mut s);
        assert!(l1 > 5 * l0 / 2 && c1 > 5 * c0 / 2, "{l0} {l1} {c0} {c1}");
        // With a screen size, the same width at zoom 0.6 and 2.
        s.set_image_label(ImageLabel { screen: true, ..label });
        s.caption_screen = true;
        let [(l0, c0), (l1, c1)] = widths(&mut s);
        assert!(l0.abs_diff(l1) <= 1 && c0.abs_diff(c1) <= 1, "{l0} {l1} {c0} {c1}");
        // The text threshold does not apply: at zoom 0.05 the text shows.
        let px = render(&mut s, 800, 600, View { x: 0.0, y: 0.0, zoom: 0.05 });
        assert!(count(&px, 800, 0, 600, 0xff0000, 40) > 20 && count(&px, 800, 0, 600, 0x0000ff, 40) > 20);
        // The partial draw covers the new boxes: it gives the pixels of a full draw.
        let v = View { x: 0.0, y: 0.0, zoom: 0.5 };
        let mut full = render(&mut s, 800, 600, v);
        unsafe { s.render_partial(full.as_mut_ptr(), 800, 600, v) }.unwrap();
        s.move_node("i", 300.0, 40.0);
        s.move_node("t", 300.0, 120.0);
        unsafe { s.render_partial(full.as_mut_ptr(), 800, 600, v) }.unwrap();
        assert!(s.dirty.is_some());
        assert_eq!(full, render(&mut s, 800, 600, v));
    }
}

#[cfg(test)]
#[path = "fx_tests.rs"]
mod fx_tests;

#[cfg(test)]
#[path = "look_tests.rs"]
mod look_tests;

#[cfg(test)]
#[path = "style_tests.rs"]
mod style_tests;
