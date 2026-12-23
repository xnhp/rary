//! Partial redraw (`Scene::render_partial`). Each frame keeps a copy of what each element
//! looked like and the canvas box that it covered. The next frame compares the scene with
//! that copy: the old and the new boxes of each element that changed are dirty. The frame
//! then draws only in the dirty region (a clip), and skips the nodes and edges out of it.
//! The other pixels of the canvas stay as the last frame left them. A child module of
//! `render`: it uses its private fields and helpers.

use std::hash::{DefaultHasher, Hash, Hasher};
use std::ops::Range;

use cairo::{Content, RecordingSurface, Rectangle, RectangleInt, Region, RegionOverlap};

use super::*;

/// A frame with a dirty region larger than this part of the canvas draws in full.
pub const FULL_COVER: f64 = 0.4;
/// Pixels added around each dirty box: antialiasing reaches 1 to 2 pixels out of a shape.
const PAD_PX: f64 = 2.0;
/// Logical pixels that the look of a node reaches out of its box: the lift shadow (24 below
/// the box), the ports, the ring, the glow and the resize handle.
const NODE_MARGIN_PX: f64 = 26.0;
/// An edge box covers a piece of its curve at most this many pixels wide and high: a long
/// edge gets a chain of small boxes, not one large box.
const EDGE_PIECE_PX: f64 = 96.0;
/// The debug look of the dirty region (`show_dirty`): a fill of the region in a partial
/// frame, a border of the canvas in a full frame.
const TINT: u32 = 0xe0218a;
const TINT_ALPHA: f64 = 0.22;
const TINT_BORDER_PX: i32 = 4;

/// A box [X0 Y0 X1 Y1] in whole canvas pixels.
pub type Px = [i32; 4];

/// What all the elements depend on. A change draws the full frame.
#[derive(PartialEq)]
pub(super) struct Global {
    /// The pixel buffer and its size.
    target: (usize, i32, i32),
    view: (f64, f64, f64),
    pixel_scale: f64,
    theme: Theme,
    pattern: Pattern,
    backdrop: Vec<Backdrop>,
    hud_style: Option<(Option<u32>, f64)>,
    image_label: ImageLabel,
    caption_screen: bool,
    text_min_px: f64,
    exact_colors: bool,
    flow_pulse: bool,
    minimap: bool,
    crossfade: bool,
    /// The opacity of the scrim of a centered panel: it covers the canvas.
    scrim: u64,
    /// The veil of a screen transition: it covers the canvas.
    veil: Option<Veil>,
}

/// The state of a node that its look depends on, besides the `Node` fields.
#[derive(PartialEq)]
struct Look {
    alpha: f64,
    fx: Fx,
    selected: bool,
    dim: f64,
    highlight: Option<(usize, usize)>,
    /// The ID of the image that draws, its tint and its flip.
    image: Option<(u64, Option<u32>, bool)>,
    /// The card style.
    style: Option<Rc<style::Style>>,
}

struct NodeState {
    node: Node,
    look: Look,
    /// The canvas box of the node and of all its effects (None out of the canvas), or None
    /// when no frame needed it yet: a frame that changes many nodes does not make the boxes.
    /// A caption and a frame have their box at once (it depends on their text).
    b: Option<Option<Px>>,
}

struct EdgeState {
    id: String,
    /// A hash of the shape of the edge: its path, label and width.
    geo: u64,
    /// A hash of all that the edge looks like: its shape, colors and effects.
    key: u64,
    /// The group of the edge in the draw, None for an edge that draws alone (see `rows`).
    group: Option<u64>,
    /// The path, the width effect and the label, None for an edge that does not draw.
    shape: Option<(Route, f64, String)>,
    /// The canvas boxes, None when no frame needed them yet (as `NodeState::b`).
    boxes: Option<Vec<Px>>,
}

/// The rows Y0..Y1 of BOXES, or None without a box.
fn rows(boxes: &[Px]) -> Option<(i32, i32)> {
    let y0 = boxes.iter().map(|b| b[1]).min()?;
    Some((y0, boxes.iter().map(|b| b[3]).max()?))
}

/// Most changed edges of a group for a partial frame (see `rows`): more go to a full frame.
const MAX_GROUP_CHANGES: usize = 32;
/// Most changed nodes or edges for a partial frame. A frame with more changes is full, and
/// it does not make the boxes (a layout moves all nodes at each frame).
const MAX_CHANGES: usize = 96;

/// The copy of the last frame.
pub(super) struct Last {
    global: Global,
    nodes: Vec<NodeState>,
    edges: Vec<EdgeState>,
    decor: Vec<Decor>,
    hud: Vec<HudItem>,
    /// The ink boxes of the toolbar, the action bar, the popover, the link preview, the
    /// grab handles of the selected edges, the selection frame, the edge in creation, the
    /// panel, the title pill, the empty hint and the guide.
    overlays: Vec<Px>,
    /// The state and the boxes of the chrome (see `Scene::chrome_key`).
    chrome: Option<(panel::ChromeKey, Vec<Px>)>,
    /// The state and the box of the toast: a toast frame does not draw the panel again.
    toast: Option<(Option<panel::ToastKey>, Vec<Px>)>,
    minimap: Option<Px>,
    /// The boxes that the debug look painted: the next frame draws them again.
    tinted: Vec<Px>,
    /// False: the copy has only GLOBAL, so the next frame is full (see `plan_frame`).
    boxed: bool,
}

impl Last {
    /// A copy with only GLOBAL, after a full frame: the next frame is full and makes the copy.
    fn only(global: Global, show_dirty: bool) -> Last {
        let (_, w, h) = global.target;
        let tinted = if show_dirty { border(w, h) } else { Vec::new() };
        Last { global, nodes: Vec::new(), edges: Vec::new(), decor: Vec::new(), hud: Vec::new(), overlays: Vec::new(), chrome: None, toast: None, minimap: None, tinted, boxed: false }
    }
}

/// The debug border of a full frame on a canvas of W x H pixels.
fn border(w: i32, h: i32) -> Vec<Px> {
    let b = TINT_BORDER_PX;
    vec![[0, 0, w, b], [0, h - b, w, h], [0, 0, b, h], [w - b, 0, w, h]]
}

/// The nodes (by index in `slots`), the edges (by index in `edges`) and the minimap that a
/// partial frame draws, and its region.
pub(super) struct Cull {
    pub nodes: Vec<bool>,
    pub edges: Vec<bool>,
    pub minimap: bool,
    pub region: Region,
}

/// The canvas box of the world box [X0 Y0 X1 Y1] with MARGIN pixels around it, rounded out.
fn to_px([x0, y0, x1, y1]: [f64; 4], view: View, margin: f64) -> Px {
    let z = view.zoom;
    let f = |v: f64, o: f64| (v - o) * z;
    [
        (f(x0, view.x) - margin).floor() as i32,
        (f(y0, view.y) - margin).floor() as i32,
        (f(x1, view.x) + margin).ceil() as i32,
        (f(y1, view.y) + margin).ceil() as i32,
    ]
}

/// B cut to the canvas of W x H pixels, or None when nothing is left.
fn cut([x0, y0, x1, y1]: Px, w: i32, h: i32) -> Option<Px> {
    let b = [x0.max(0), y0.max(0), x1.min(w), y1.min(h)];
    (b[2] > b[0] && b[3] > b[1]).then_some(b)
}

fn rect([x0, y0, x1, y1]: Px) -> RectangleInt {
    RectangleInt::new(x0, y0, x1 - x0, y1 - y0)
}

/// The index ranges of the items of A and of B between their common start and common end.
fn changed<T: PartialEq>(a: &[T], b: &[T]) -> (Range<usize>, Range<usize>) {
    let p = a.iter().zip(b).take_while(|(x, y)| x == y).count();
    let s = a[p..].iter().rev().zip(b[p..].iter().rev()).take_while(|(x, y)| x == y).count();
    (p..a.len() - s, p..b.len() - s)
}

/// Pushes to OUT the boxes of the pieces of the cubic C (in pixels after the matrix M),
/// split in halves until a piece is at most EDGE_PIECE_PX wide and high. The control points
/// of a piece hold it, so each box holds its piece. PAD is the margin in pixels.
fn curve_boxes(c: &[(f64, f64); 4], m: &Matrix, pad: f64, depth: u32, out: &mut Vec<Px>) {
    let p = c.map(|(x, y)| m.transform_point(x, y));
    let (x0, x1) = p.iter().fold((f64::INFINITY, f64::NEG_INFINITY), |(a, b), q| (a.min(q.0), b.max(q.0)));
    let (y0, y1) = p.iter().fold((f64::INFINITY, f64::NEG_INFINITY), |(a, b), q| (a.min(q.1), b.max(q.1)));
    if !(x0.is_finite() && y0.is_finite() && x1.is_finite() && y1.is_finite()) {
        return;
    }
    if depth < 10 && (x1 - x0 > EDGE_PIECE_PX || y1 - y0 > EDGE_PIECE_PX) {
        let (a, b) = route::split(c, 0.5);
        curve_boxes(&a, m, pad, depth + 1, out);
        curve_boxes(&b, m, pad, depth + 1, out);
        return;
    }
    out.push([(x0 - pad).floor() as i32, (y0 - pad).floor() as i32, (x1 + pad).ceil() as i32, (y1 + pad).ceil() as i32]);
}

/// Adds the rectangles of R to the path of CR.
pub(super) fn add_region(cr: &Context, r: &Region) {
    for k in 0..r.num_rectangles() {
        let b = r.rectangle(k);
        cr.rectangle(b.x() as f64, b.y() as f64, b.width() as f64, b.height() as f64);
    }
}

fn hash_f64(h: &mut DefaultHasher, v: f64) {
    v.to_bits().hash(h);
}

/// The layout of the edge label TEXT, as the draw makes it.
pub(super) fn new_label(pango: &pango::Context, font: &pango::FontDescription, text: &str) -> pango::Layout {
    let l = new_layout(pango, font, LABEL_W);
    l.set_wrap(pango::WrapMode::WordChar);
    l.set_height(-LABEL_LINES);
    l.set_ellipsize(pango::EllipsizeMode::End);
    l.set_alignment(pango::Alignment::Center);
    l.set_single_paragraph_mode(true);
    l.set_text(text);
    l
}

impl Scene {
    /// The world box of node N with the effects FX, without the text of a caption or the
    /// title of a frame.
    fn node_world_box(&self, n: &Node, fx: Fx, st: Option<&style::Style>, view: View) -> [f64; 4] {
        let px = self.pixel_scale / view.zoom;
        let (x, w_, h_, kind) = (n.x, n.w, n.h, n.kind);
        let y = n.y - fx.lift * LIFT_PX * px;
        // As the box of the draw, with the halo of a selected image on the ground.
        let mut b = match kind {
            NodeKind::Frame => [x, y - 4.0 * PAD, x + w_, y + h_],
            NodeKind::Image => {
                let (half, below) = self.label_reach(w_, px);
                let (half, bottom) = (half.max(GROUND_HALO_W * w_ / 2.0), y + h_ + below.max(GROUND_HALO_H * w_ / 2.0));
                [x.min(x + w_ / 2.0 - half), y.min(y + h_ - GROUND_HALO_H * w_ / 2.0), (x + w_).max(x + w_ / 2.0 + half), bottom]
            }
            _ => [x, y, x + w_, y + h_],
        };
        // A card style can reach out of the box.
        if let (Some(s), NodeKind::Card) = (st, kind) {
            let e = s.reach(view.zoom, self.pixel_scale);
            b = [b[0] - e, b[1] - e, b[2] + e, b[3] + e];
        }
        // A scale above 1 grows the node around its center.
        if fx.scale > 1.0 {
            let (cx, cy, k) = ((b[0] + b[2]) / 2.0, (b[1] + b[3]) / 2.0, fx.scale);
            b = [cx + (b[0] - cx) * k, cy + (b[1] - cy) * k, cx + (b[2] - cx) * k, cy + (b[3] - cy) * k];
        }
        b
    }

    /// The canvas box of the state O of a node (see `NodeState::b`).
    fn state_box(&self, o: &NodeState, view: View, w: i32, h: i32) -> Option<Px> {
        o.b.unwrap_or_else(|| cut(to_px(self.node_world_box(&o.node, o.look.fx, o.look.style.as_deref(), view), view, NODE_MARGIN_PX * self.pixel_scale + PAD_PX), w, h))
    }

    /// The canvas box of node I with all its effects, or None out of the canvas.
    fn node_box(&mut self, i: usize, view: View, w: i32, h: i32) -> Option<Px> {
        let (n, fx) = (&self.slots[i].node, self.slots[i].fx);
        let (x, y, w_, h_, kind) = (n.x, n.y - fx.lift * LIFT_PX * self.pixel_scale / view.zoom, n.w, n.h, n.kind);
        let mut b = self.node_world_box(n, fx, self.slots[i].style.as_deref(), view);
        let margin = NODE_MARGIN_PX * self.pixel_scale + PAD_PX;
        let screen = cut(to_px(b, view, margin), w, h);
        // The text of a caption and the title of a frame can be out of the box.
        if screen.is_some() && matches!(kind, NodeKind::Caption | NodeKind::Frame) {
            // F is world units per layout unit: a caption with a screen size has logical pixels.
            let f = if kind == NodeKind::Caption && self.caption_screen { self.pixel_scale / view.zoom } else { 1.0 };
            let t = self.text(i);
            let (layout, ox, oy) = match kind {
                NodeKind::Caption => (&t.body, x + w_ / 2.0 * (1.0 - f), y + h_ / 2.0 + (t.body_top - h_ / 2.0) * f),
                _ => (&t.title, x, y - t.title_h - GAP),
            };
            let (ink, log) = layout.extents();
            for r in [ink, log] {
                let (rx, ry) = (ox + units(r.x()) * f, oy + units(r.y()) * f);
                let rb = [rx, ry, rx + units(r.width()) * f, ry + units(r.height()) * f];
                b = [b[0].min(rb[0]), b[1].min(rb[1]), b[2].max(rb[2]), b[3].max(rb[3])];
            }
            return cut(to_px(b, view, margin), w, h);
        }
        screen
    }

    fn look(&self, i: usize) -> Look {
        let slot = &self.slots[i];
        let image = match (&slot.frames, &slot.image) {
            (Some(f), m) => Some((f.at(self.time).id(), m.as_ref().and_then(|m| m.tint), m.as_ref().is_some_and(|m| m.flip))),
            (None, Some(m)) => Some((m.image.id(), m.tint, m.flip)),
            (None, None) => None,
        };
        let dim = match &self.focus {
            Some(f) if !f.nodes.contains(&slot.node.id) => f.dim,
            _ => 0.0,
        };
        Look { alpha: slot.alpha, fx: slot.fx, selected: self.selected_nodes.contains(&slot.node.id), dim, highlight: slot.highlight, image, style: slot.style.clone() }
    }

    /// The canvas boxes of an edge with the path P, the width effect WIDTH and the label LABEL.
    fn edge_boxes(&mut self, (p, width, label): &(Route, f64, String), view: View, w: i32, h: i32) -> Vec<Px> {
        let (z, s) = (view.zoom, self.pixel_scale);
        let px = s / z;
        let world = Matrix::new(z, 0.0, 0.0, z, -view.x * z, -view.y * z);
        let mut boxes = Vec::new();
        let wf = width.max(1.0);
        let pad = (HEAD_PX * 1.15 * wf.sqrt() + EDGE_SEL_PX * wf + 4.0) * s + PAD_PX;
        for c in p.segs() {
            curve_boxes(c, &world, pad, 0, &mut boxes);
        }
        if !label.is_empty() && self.font_px() / px >= self.text_min_px {
            let l = self.labels.entry(label.clone()).or_insert_with(|| new_label(&self.pango, &self.font, label));
            let r = l.extents().1;
            let (lw, lh) = (units(r.width()), units(r.height()));
            let (mx, my) = p.middle();
            let pill = [mx - lw / 2.0 - 6.0, my - lh / 2.0 - 2.0, mx + lw / 2.0 + 6.0, my + lh / 2.0 + 2.0];
            boxes.push(to_px(pill, view, wf * s + PAD_PX));
        }
        boxes.retain_mut(|b| cut(*b, w, h).map(|c| *b = c).is_some());
        boxes
    }

    /// The boxes of the edge state E, made now when no frame needed them yet.
    fn state_boxes<'a>(&mut self, e: &'a mut EdgeState, view: View, w: i32, h: i32) -> &'a [Px] {
        if e.boxes.is_none() {
            e.boxes = Some(e.shape.as_ref().map_or_else(Vec::new, |sh| self.edge_boxes(sh, view, w, h)));
        }
        e.boxes.as_deref().unwrap()
    }

    /// The HUD item ITEM on a canvas of W x H pixels: its canvas box with its outline.
    fn hud_box(&self, item: &HudItem, w: f64, h: f64) -> Px {
        let s = self.pixel_scale;
        if let Some(icon) = &item.image {
            let [x, y, bw, bh] = hud_image_box(item, &icon.0, w, h, s);
            return [(x - PAD_PX) as i32, (y - PAD_PX) as i32, (x + bw + PAD_PX) as i32, (y + bh + PAD_PX) as i32];
        }
        let mut font = self.bold.clone();
        font.set_size((item.size * pango::SCALE as f64) as i32);
        let l = pango::Layout::new(&self.pango);
        l.set_font_description(Some(&font));
        l.set_text(&item.text);
        let (lw, lh) = (units(l.size().0) * s, units(l.size().1) * s);
        // As the draw: the origin on a whole pixel.
        let x = (item.fx * w - item.align * lw).round();
        let y = (if item.py >= 0.0 { item.py * s } else { h + item.py * s - lh }).round();
        let (_, ow) = self.hud_style.unwrap_or((Some(self.theme.background), HUD_OUTLINE_PX));
        let m = ow.max(0.0) * s + PAD_PX;
        let (ink, log) = l.extents();
        let b = [ink, log].iter().fold([f64::INFINITY, f64::INFINITY, f64::NEG_INFINITY, f64::NEG_INFINITY], |b, r| {
            let (rx, ry) = (x + units(r.x()) * s, y + units(r.y()) * s);
            [b[0].min(rx), b[1].min(ry), b[2].max(rx + units(r.width()) * s), b[3].max(ry + units(r.height()) * s)]
        });
        [(b[0] - m).floor() as i32, (b[1] - m).floor() as i32, (b[2] + m).ceil() as i32, (b[3] + m).ceil() as i32]
    }

    /// The canvas box of decor item D.
    fn decor_box(&self, d: &Decor, view: View) -> Px {
        let z = view.zoom;
        let [x0, y0, x1, y1] = d.bbox(self.pixel_scale / z);
        let (sx, sy) = ((d.parallax * view.x * z).round(), (view.y * z).round());
        let m = PAD_PX;
        [(x0 * z - sx - m).floor() as i32, (y0 * z - sy - m).floor() as i32, (x1 * z - sx + m).ceil() as i32, (y1 * z - sy + m).ceil() as i32]
    }

    /// The ink box of what DRAW paints on a canvas of W x H pixels, or None when it paints nothing.
    fn ink<F>(&mut self, w: i32, h: i32, draw: F) -> Result<Option<Px>, cairo::Error>
    where
        F: FnOnce(&mut Scene, &Context) -> Result<(), cairo::Error>,
    {
        let rec = RecordingSurface::create(Content::ColorAlpha, Some(Rectangle::new(0.0, 0.0, w as f64, h as f64)))?;
        let cr = Context::new(&rec)?;
        cr.set_line_join(cairo::LineJoin::Round);
        draw(self, &cr)?;
        drop(cr);
        let (x, y, bw, bh) = rec.ink_extents();
        if bw <= 0.0 || bh <= 0.0 {
            return Ok(None);
        }
        let m = PAD_PX;
        Ok(Some([(x - m).floor() as i32, (y - m).floor() as i32, (x + bw + m).ceil() as i32, (y + bh + m).ceil() as i32]))
    }

    /// The ink boxes of the overlays (see `Last::overlays`).
    fn overlay_boxes(&mut self, view: View, w: i32, h: i32) -> Result<Vec<Px>, cairo::Error> {
        let (z, s) = (view.zoom, self.pixel_scale);
        let px = s / z;
        let (fw, fh) = (w as f64, h as f64);
        let mut out = Vec::new();
        if self.toolbar.is_some() {
            out.extend(self.ink(w, h, |sc, cr| sc.draw_toolbar(cr, fw, fh, view))?);
        }
        if self.actions.is_some() {
            out.extend(self.ink(w, h, |sc, cr| sc.draw_actions(cr, fw, fh, view))?);
        }
        if self.popover.is_some() {
            out.extend(self.ink(w, h, |sc, cr| sc.draw_popover(cr, fw, fh, view))?);
        }
        if self.link.is_some() {
            out.extend(self.ink(w, h, |sc, cr| {
                cr.translate(-view.x * z, -view.y * z);
                cr.scale(z, z);
                sc.draw_link(cr, view, px)
            })?);
        }
        // One box per grab handle: the handles of two far edges do not make a large box.
        let r = (route::END_PX + route::END_HALO_PX) * s + PAD_PX;
        for (_, p, q) in self.edge_handles(px) {
            for c in [p, q] {
                out.push(to_px([c.0, c.1, c.0, c.1], view, r));
            }
        }
        if let Some([x, y, rw, rh]) = self.overlay_rect {
            out.push(to_px([x.min(x + rw), y.min(y + rh), x.max(x + rw), y.max(y + rh)], view, s + PAD_PX));
        }
        if let Some(line) = self.overlay_line {
            let pad = (HEAD_PX + EDGE_PX) * s + PAD_PX;
            curve_boxes(&overlay_curve(line), &Matrix::new(z, 0.0, 0.0, z, -view.x * z, -view.y * z), pad, 0, &mut out);
        }
        if self.guide.is_some() {
            out.extend(self.ink(w, h, |sc, cr| sc.draw_guide(cr, fw, fh))?);
        }
        Ok(out)
    }

    /// The canvas box of the minimap panel with its shadow.
    fn minimap_box(&self, w: i32, h: i32) -> Px {
        let s = self.pixel_scale;
        let (mw, mh, m) = ((MINIMAP_W * s).round(), (MINIMAP_H * s).round(), MINIMAP_MARGIN * s);
        let (x0, y0) = ((w as f64 - m - mw).round(), (h as f64 - m - mh).round());
        let out = 8.0 * s + PAD_PX;
        [(x0 - out).floor() as i32, (y0 - out).floor() as i32, (x0 + mw + out).ceil() as i32, (y0 + mh + out).ceil() as i32]
    }

    /// Compares the scene with the last frame and keeps the new state in `last`. Returns the
    /// region to draw for a partial frame (PARTIAL true), or None for a full frame. A partial
    /// frame needs the same pixels TARGET (pointer, width, height) and the same view, theme,
    /// pattern and canvas settings as the last frame, nodes and edges in the same order, and
    /// a dirty region of at most FULL_COVER of the canvas. It sets `cull`.
    pub(super) fn plan_frame(&mut self, target: (usize, i32, i32), view: View, partial: bool) -> Result<Option<Region>, cairo::Error> {
        let (_, w, h) = target;
        let z = view.zoom;
        let s = self.pixel_scale;
        let px = s / z;
        self.zoom = z;
        let global = Global {
            target,
            view: (view.x, view.y, z),
            pixel_scale: s,
            theme: self.theme.clone(),
            pattern: self.pattern,
            backdrop: self.backdrop.clone(),
            hud_style: self.hud_style,
            image_label: self.image_label,
            caption_screen: self.caption_screen,
            text_min_px: self.text_min_px,
            exact_colors: self.exact_colors,
            flow_pulse: self.flow_pulse,
            minimap: self.minimap,
            crossfade: self.crossfade.is_some(),
            scrim: self.scrim().to_bits(),
            veil: self.veil,
        };
        let old = self.last.take();
        // A new view (a pan, a zoom) or look: a full frame, and most likely another one next.
        // The copy of the elements waits for a frame with the same view and look, so that the
        // frames of a pan or a zoom do not pay for it.
        if !old.as_ref().is_some_and(|o| o.global == global) {
            self.last = Some(Last::only(global, self.show_dirty));
            return Ok(None);
        }
        // KEEP: the old boxes are good for this frame. CAN: this frame can be partial.
        let keep = old.as_ref().is_some_and(|o| o.boxed);
        let mut can = partial && keep;
        let mut dirty: Vec<Px> = Vec::new();
        let (old_nodes, old_edges, old_decor, old_hud, old_overlays, old_minimap, old_tinted, old_chrome, old_toast) = match old {
            Some(o) => (o.nodes, o.edges, o.decor, o.hud, o.overlays, o.minimap, o.tinted, o.chrome, o.toast),
            None => Default::default(),
        };

        // Nodes, matched by ID: by index first, by a map when the order changed. CHANGES
        // counts the changed nodes and edges; above MAX_CHANGES the frame is full and makes
        // no more boxes.
        let mut changes = 0;
        let mut old_nodes: Vec<Option<NodeState>> = old_nodes.into_iter().map(Some).collect();
        let mut map: Option<HashMap<String, usize>> = None;
        let mut last_j: Option<usize> = None;
        let mut nodes = Vec::with_capacity(self.slots.len());
        for i in 0..self.slots.len() {
            let look = self.look(i);
            let id = &self.slots[i].node.id;
            let j = match old_nodes.get(i) {
                Some(Some(o)) if &o.node.id == id => Some(i),
                _ => map
                    .get_or_insert_with(|| old_nodes.iter().enumerate().filter_map(|(j, o)| o.as_ref().map(|o| (o.node.id.clone(), j))).collect())
                    .get(id)
                    .copied(),
            };
            let mut o = j.and_then(|j| old_nodes[j].take());
            if let (Some(j), true) = (j, o.is_some()) {
                // A node that went below or above another one: the full frame.
                if last_j.is_some_and(|l| j < l) {
                    can = false;
                }
                last_j = Some(j);
            }
            if let Some(o) = o.take_if(|o| keep && o.node == self.slots[i].node && o.look == look) {
                nodes.push(o);
                continue;
            }
            changes += 1;
            let boxes = keep && changes <= MAX_CHANGES;
            // The same node with the same lift and scale in other colors: the same box.
            let same_box = o.as_ref().is_some_and(|o| o.node == self.slots[i].node && (o.look.fx.lift, o.look.fx.scale) == (look.fx.lift, look.fx.scale));
            let kind = self.slots[i].node.kind;
            let b = match (&o, same_box && keep) {
                (Some(o), true) => o.b,
                _ if boxes || matches!(kind, NodeKind::Caption | NodeKind::Frame) => Some(self.node_box(i, view, w, h)),
                _ => None,
            };
            if boxes {
                if let Some(o) = &o {
                    dirty.extend(self.state_box(o, view, w, h));
                }
                dirty.extend(b.flatten());
            }
            nodes.push(NodeState { node: self.slots[i].node.clone(), look, b });
        }
        if keep {
            for o in old_nodes.into_iter().flatten() {
                changes += 1;
                dirty.extend(self.state_box(&o, view, w, h));
            }
        }

        // Edges, the same way, with a hash of their look.
        let mut old_edges: Vec<Option<EdgeState>> = old_edges.into_iter().map(Some).collect();
        let mut emap: Option<HashMap<String, usize>> = None;
        let mut last_j: Option<usize> = None;
        let mut edges: Vec<EdgeState> = Vec::with_capacity(self.edges.len());
        // The group and the rows of each edge that changed, before and after.
        let mut coupled: Vec<(u64, (i32, i32))> = Vec::new();
        for k in 0..self.edges.len() {
            let e = &self.edges[k];
            let (mut gs, mut hs) = (DefaultHasher::new(), DefaultHasher::new());
            let ends = (self.index.get(&e.from), self.index.get(&e.to));
            let mut path = None;
            let mut group = None;
            if let (Some(&ia), Some(&ib)) = ends {
                let (a, b) = (&self.slots[ia], &self.slots[ib]);
                let fx = self.edge_fx.get(&e.id).copied().unwrap_or_default();
                let alpha = (a.alpha * a.fx.alpha).min(b.alpha * b.fx.alpha) * fx.alpha;
                if alpha > 0.0 {
                    let side = self.edge_sides.get(&e.id).copied().unwrap_or_default();
                    let p = match (a.fx.lift, b.fx.lift) {
                        (0.0, 0.0) => route::edge_path(&a.node, &b.node, e.kind, side),
                        _ => route::edge_path(&lifted(&a.node, a.fx, px), &lifted(&b.node, b.fx, px), e.kind, side),
                    };
                    for c in p.segs() {
                        for q in c {
                            hash_f64(&mut gs, q.0);
                            hash_f64(&mut gs, q.1);
                        }
                    }
                    (&e.label, e.kind as u8).hash(&mut gs);
                    hash_f64(&mut gs, fx.width);
                    let sel = self.selected_edges.contains(&e.id)
                        || (!self.selected_nodes.is_empty() && (self.selected_nodes.contains(&e.from) || self.selected_nodes.contains(&e.to)));
                    let dim = match &self.focus {
                        Some(f) if !f.edges.contains(&e.id) => f.dim,
                        _ => 0.0,
                    };
                    (e.kind as u8, &e.label, sel, self.edge_colors.get(&e.id)).hash(&mut hs);
                    for v in [alpha, fx.width, fx.mix, fx.length, fx.alpha, dim] {
                        hash_f64(&mut hs, v);
                    }
                    if dash_style(e.kind) == 2 {
                        hash_f64(&mut hs, self.time);
                    }
                    // The plain edges of a group draw in one Cairo call (see `rows`).
                    if alpha >= 1.0 && fx == EdgeFx::default() {
                        let mut g = DefaultHasher::new();
                        (dim > 0.0, sel, dash_style(e.kind), self.edge_colors.get(&e.id)).hash(&mut g);
                        group = Some(g.finish());
                    }
                    path = Some((p, fx.width));
                }
            }
            let geo = gs.finish();
            geo.hash(&mut hs);
            let key = hs.finish();
            let j = match old_edges.get(k) {
                Some(Some(o)) if o.id == e.id => Some(k),
                _ => emap
                    .get_or_insert_with(|| old_edges.iter().enumerate().filter_map(|(j, o)| o.as_ref().map(|o| (o.id.clone(), j))).collect())
                    .get(&e.id)
                    .copied(),
            };
            let mut o = j.and_then(|j| old_edges[j].take());
            if let (Some(j), true) = (j, o.is_some()) {
                if last_j.is_some_and(|l| j < l) {
                    can = false;
                }
                last_j = Some(j);
            }
            if let Some(o) = o.take_if(|o| keep && o.key == key) {
                edges.push(o);
                continue;
            }
            changes += 1;
            let boxes = keep && changes <= MAX_CHANGES;
            let shape = path.map(|(p, wf)| (p, wf, e.label.clone()));
            let mut n = EdgeState { id: e.id.clone(), geo, key, group, shape, boxes: None };
            // The same shape in other colors: the same boxes.
            if let Some(o) = o.as_mut().filter(|o| keep && o.geo == geo) {
                n.boxes = o.boxes.take();
            }
            if boxes {
                if let Some(o) = o.as_mut() {
                    let g = o.group;
                    let b = self.state_boxes(o, view, w, h);
                    dirty.extend(b.iter().copied());
                    coupled.extend(g.zip(rows(b)));
                }
                let g = n.group;
                let b = self.state_boxes(&mut n, view, w, h);
                dirty.extend(b.iter().copied());
                coupled.extend(g.zip(rows(b)));
            }
            edges.push(n);
        }
        if keep {
            for mut o in old_edges.into_iter().flatten() {
                changes += 1;
                if changes <= MAX_CHANGES {
                    let g = o.group;
                    let b = self.state_boxes(&mut o, view, w, h);
                    dirty.extend(b.iter().copied());
                    coupled.extend(g.zip(rows(b)));
                }
            }
        }
        // The Cairo scan converter works on whole rows of pixels: the paths of one call on the
        // same rows change each other's antialiasing a little. So a changed edge of a group
        // makes dirty the parts of the other edges of its group on its rows.
        // Two entries (before and after) for each changed edge.
        if changes > MAX_CHANGES || coupled.len() > 2 * MAX_GROUP_CHANGES {
            can = false;
        } else if !coupled.is_empty() {
            for k in 0..edges.len() {
                if edges[k].group.is_none() || !coupled.iter().any(|c| Some(c.0) == edges[k].group) {
                    continue;
                }
                let g = edges[k].group;
                let mut e = std::mem::replace(&mut edges[k], EdgeState { id: String::new(), geo: 0, key: 0, group: None, shape: None, boxes: None });
                let b = self.state_boxes(&mut e, view, w, h);
                for &(cg, (y0, y1)) in &coupled {
                    if Some(cg) == g {
                        dirty.extend(b.iter().filter(|b| b[1] < y1 && b[3] > y0).map(|b| [b[0], b[1].max(y0), b[2], b[3].min(y1)]));
                    }
                }
                edges[k] = e;
            }
        }
        let scene_changed = !dirty.is_empty();

        // Decor items and HUD texts: the items between the common start and end changed.
        let (a, b) = changed(&old_decor, &self.decor);
        dirty.extend(old_decor[a].iter().chain(&self.decor[b]).map(|d| self.decor_box(d, view)));
        let (a, b) = changed(&old_hud, &self.hud);
        dirty.extend(old_hud[a].iter().chain(&self.hud[b]).map(|i| self.hud_box(i, w as f64, h as f64)));

        // The overlays draw again at each frame: they are small.
        let overlays = self.overlay_boxes(view, w, h)?;
        dirty.extend(old_overlays.iter().chain(&overlays).copied());
        // The chrome (the panel is large) draws again only when it changed.
        let boxes: Vec<Px> = self
            .chrome_boxes(w as f64, h as f64, view)
            .into_iter()
            .map(|[x0, y0, x1, y1]| [(x0 - PAD_PX).floor() as i32, (y0 - PAD_PX).floor() as i32, (x1 + PAD_PX).ceil() as i32, (y1 + PAD_PX).ceil() as i32])
            .collect();
        let chrome = (self.chrome_key(), boxes);
        if old_chrome.as_ref() != Some(&chrome) {
            dirty.extend(old_chrome.iter().flat_map(|c| c.1.iter()).chain(&chrome.1).copied());
        }
        let toast = (self.toast_key(), self.toast_box(w as f64, h as f64).map(|[x0, y0, x1, y1]| [(x0 - PAD_PX).floor() as i32, (y0 - PAD_PX).floor() as i32, (x1 + PAD_PX).ceil() as i32, (y1 + PAD_PX).ceil() as i32]).into_iter().collect::<Vec<Px>>());
        if old_toast.as_ref() != Some(&toast) {
            dirty.extend(old_toast.iter().flat_map(|c| c.1.iter()).chain(&toast.1).copied());
        }
        let minimap = self.minimap.then(|| self.minimap_box(w, h));
        if scene_changed || minimap != old_minimap {
            dirty.extend(minimap.into_iter().chain(old_minimap));
        }
        let region = Region::create();
        for b in dirty.into_iter().filter_map(|b| cut(b, w, h)) {
            region.union_rectangle(&rect(b))?;
        }
        // The debug look shows the region of the changes, and the frame also draws the pixels
        // that the last frame painted in the debug look.
        let changed: Vec<Px> = (0..region.num_rectangles()).map(|k| region.rectangle(k)).map(|r| [r.x(), r.y(), r.x() + r.width(), r.y() + r.height()]).collect();
        for b in old_tinted {
            region.union_rectangle(&rect(b))?;
        }
        let area: i64 = (0..region.num_rectangles()).map(|k| region.rectangle(k)).map(|r| r.width() as i64 * r.height() as i64).sum();
        if area as f64 > FULL_COVER * w as f64 * h as f64 {
            can = false;
        }
        let tinted = match (self.show_dirty, can) {
            (false, _) => Vec::new(),
            (true, true) => changed,
            (true, false) => border(w, h),
        };
        self.cull = None;
        if can {
            let on = |b: &Px| region.contains_rectangle(&rect(*b)) != RegionOverlap::Out;
            // An edge of a group on the rows of the region draws: see `coupled`.
            let bands: Vec<(i32, i32)> = (0..region.num_rectangles()).map(|k| region.rectangle(k)).map(|r| (r.y(), r.y() + r.height())).collect();
            let in_rows = |g: Option<u64>, b: &[Px]| g.is_some() && rows(b).is_some_and(|(y0, y1)| bands.iter().any(|&(a, b)| y0 < b && y1 > a));
            // The first partial frame after a frame with many changes makes the missing boxes.
            let mut cull_nodes = Vec::with_capacity(nodes.len());
            for n in nodes.iter_mut() {
                if n.b.is_none() {
                    n.b = Some(self.state_box(n, view, w, h));
                }
                cull_nodes.push(n.b.flatten().as_ref().is_some_and(on));
            }
            let mut cull_edges = Vec::with_capacity(edges.len());
            for e in edges.iter_mut() {
                let g = e.group;
                let b = self.state_boxes(e, view, w, h);
                cull_edges.push(b.iter().any(on) || in_rows(g, b));
            }
            self.cull = Some(Cull { nodes: cull_nodes, edges: cull_edges, minimap: minimap.as_ref().is_some_and(on), region: region.clone() });
        }
        self.last = Some(Last { global, nodes, edges, decor: self.decor.clone(), hud: self.hud.clone(), overlays, chrome: Some(chrome), toast: Some(toast), minimap, tinted, boxed: true });
        Ok(can.then_some(region))
    }

    /// The view of the last frame, or None before the first frame.
    pub(super) fn last_view(&self) -> Option<View> {
        self.last.as_ref().map(|l| View { x: l.global.view.0, y: l.global.view.1, zoom: l.global.view.2 })
    }

    /// Clips CR to the region of a partial frame. Only for the fills of whole pixels and the
    /// copies of images: a clip changes the antialiasing of a path near its sides.
    pub(super) fn clip_to_region(&self, cr: &Context) {
        if let Some(c) = &self.cull {
            add_region(cr, &c.region);
            cr.clip();
        }
    }

    /// True when the pixel box [X0 Y0 X1 Y1] meets the region of a partial frame, or in a
    /// full frame.
    pub(super) fn in_region(&self, [x0, y0, x1, y1]: [f64; 4]) -> bool {
        self.cull.as_ref().is_none_or(|c| {
            let b = [x0.floor() as i32, y0.floor() as i32, x1.ceil() as i32, y1.ceil() as i32];
            c.region.contains_rectangle(&rect(b)) != RegionOverlap::Out
        })
    }

    /// The debug look of the frame (see `show_dirty`). CR has the clip of the frame.
    pub(super) fn tint_dirty(&self, cr: &Context, partial: bool) -> Result<(), cairo::Error> {
        cr.identity_matrix();
        rgba(cr, TINT, if partial { TINT_ALPHA } else { 0.8 });
        for b in self.last.as_ref().map_or(&[][..], |l| &l.tinted) {
            cr.rectangle(b[0] as f64, b[1] as f64, (b[2] - b[0]) as f64, (b[3] - b[1]) as f64);
        }
        cr.fill()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    const W: i32 = 900;
    const H: i32 = 640;

    fn view() -> View {
        View { x: -20.0, y: -30.0, zoom: 1.0 }
    }

    fn card(id: &str, x: f64, y: f64) -> Node {
        Node {
            id: id.into(), x, y, w: 180.0, h: 90.0, title: format!("Card {id}"),
            markup: "Body <i>text</i> that wraps at word boundaries in the card.".into(),
            kind: NodeKind::Card, color: if x as i32 % 3 == 0 { Some(0xdcfce7) } else { None }, footer: String::new(), title_prefix: String::new(),
        }
    }

    fn button(key: &str) -> ToolButton {
        ToolButton { key: key.into(), icon: None, tip: format!("Tip of {key}"), state: ButtonState::Normal, badge: String::new(), progress: None, color: None, spin: false }
    }

    /// A grid of 4 x 3 cards with edges and labels, a frame, a caption, a toolbar, a HUD
    /// text and the minimap.
    fn board() -> Scene {
        let mut s = Scene::default();
        let mut nodes = vec![Node { kind: NodeKind::Frame, title: "Frame".into(), markup: String::new(), w: 440.0, h: 260.0, ..card("f", 600.0, 380.0) }];
        for k in 0..12 {
            nodes.push(card(&format!("n{k}"), 30.0 + (k % 4) as f64 * 220.0, 30.0 + (k / 4) as f64 * 140.0));
        }
        nodes.push(Node { kind: NodeKind::Caption, markup: "A caption in the corner".into(), w: 160.0, h: 30.0, ..card("g", 40.0, 470.0) });
        s.set_nodes(nodes).unwrap();
        let mut edges = Vec::new();
        for k in 0..11 {
            let kind = [EdgeKind::Arrow, EdgeKind::Line, EdgeKind::Dashed, EdgeKind::Flow, EdgeKind::Step][k % 5];
            let label = if k % 3 == 0 { "next" } else { "" };
            edges.push(Edge { id: format!("e{k}"), from: format!("n{k}"), to: format!("n{}", k + 1), label: label.into(), kind });
        }
        edges.push(Edge { id: "long".into(), from: "n0".into(), to: "n11".into(), label: String::new(), kind: EdgeKind::Arrow });
        s.set_edges(edges);
        s.toolbar = Some(Toolbar { anchor: (1.0, 0.0), vertical: false, buttons: vec![button("a"), button("b"), button("c")] });
        s.hud = vec![HudItem { text: "Board".into(), fx: 0.0, py: 8.0, align: 0.0, size: 10.0, color: None, image: None }];
        s.set_minimap(true);
        s.time = 0.25;
        s
    }

    fn full(s: &mut Scene) -> Vec<u32> {
        full_at(s, view())
    }

    fn full_at(s: &mut Scene, v: View) -> Vec<u32> {
        let mut px = vec![0u32; (W * H) as usize];
        unsafe { s.render(px.as_mut_ptr(), W, H, v) }.unwrap();
        px
    }

    /// Draws S in full, then for each change: applies it, draws a partial frame in the same
    /// pixels, and compares them with a full frame of a new buffer, pixel by pixel. Returns
    /// the dirty boxes of each partial frame (None for a full frame).
    fn partial_equals_full(s: &mut Scene, changes: Vec<Box<dyn Fn(&mut Scene)>>) -> Vec<Option<Vec<[i32; 4]>>> {
        partial_equals_full_at(s, view(), changes)
    }

    fn partial_equals_full_at(s: &mut Scene, v: View, changes: Vec<Box<dyn Fn(&mut Scene)>>) -> Vec<Option<Vec<[i32; 4]>>> {
        let mut px = vec![0u32; (W * H) as usize];
        // The first frame of a view keeps only the view, the second one makes the copy.
        unsafe { s.render(px.as_mut_ptr(), W, H, v) }.unwrap();
        unsafe { s.render(px.as_mut_ptr(), W, H, v) }.unwrap();
        let mut out = Vec::new();
        for (n, change) in changes.iter().enumerate() {
            change(s);
            unsafe { s.render_partial(px.as_mut_ptr(), W, H, v) }.unwrap();
            out.push(s.dirty.clone());
            let reference = full_at(s, v);
            let bad: Vec<usize> = (0..px.len()).filter(|&i| px[i] != reference[i]).collect();
            if !bad.is_empty() {
                for &i in bad.iter().take(12) {
                    eprintln!("({}, {}) partial {:08x} full {:08x}", i as i32 % W, i as i32 / W, px[i], reference[i]);
                }
                eprintln!("dirty {:?}", out.last());
            }
            assert!(bad.is_empty(), "step {n}: {} pixels differ, the first at ({}, {})", bad.len(), bad[0] as i32 % W, bad[0] as i32 / W);
            // The next partial frame follows the full frame of the reference: draw PX in
            // full again, twice, so that LAST is for PX with its copy of the elements.
            unsafe { s.render(px.as_mut_ptr(), W, H, v) }.unwrap();
            unsafe { s.render(px.as_mut_ptr(), W, H, v) }.unwrap();
        }
        out
    }

    /// A lift, a move, a selection and a fade, in a light and a dark theme, at three zooms
    /// (text bars at the smallest) and at two pixel scales.
    fn mixed_changes() -> Vec<Box<dyn Fn(&mut Scene)>> {
        vec![
            step(|s| s.set_node_fx("n5", "lift", 0.8).unwrap()),
            step(|s| assert!(s.move_node("n6", 505.0, 190.0))),
            step(|s| s.set_selection(["n6".to_string()].into(), ["e1".to_string()].into())),
            step(|s| s.set_node_fx("n2", "alpha", 0.5).unwrap()),
            step(|s| s.set_node_fx("n5", "lift", 0.0).unwrap()),
        ]
    }

    #[test]
    fn partial_equals_full_at_other_zooms_themes_and_scales() {
        for (zoom, dark, scale) in [(0.45, false, 1.0), (1.8, true, 1.0), (0.2, false, 1.0), (1.0, true, 2.0)] {
            let mut s = board();
            s.pixel_scale = scale;
            if dark {
                s.set_theme(Theme { background: 0x1e1e2e, fill: 0x2a2a3c, border: 0x45475a, title: 0xcdd6f4, text: 0xbac2de, edge: 0x7f849c, selection: 0x89b4fa, font: "Sans 10".into() });
            }
            let v = View { x: 40.0, y: 20.0, zoom };
            let d = partial_equals_full_at(&mut s, v, mixed_changes());
            assert!(d.iter().any(|d| d.is_some()), "zoom {zoom}: no partial frame");
        }
    }

    /// 60 random small changes (moves, effects, selection, opacity, labels, edge effects),
    /// each frame partial in the same pixels and compared with a full frame.
    #[test]
    fn random_changes_draw_the_pixels_of_full_frames() {
        let mut seed = 7u64;
        let mut rnd = move |n: usize| {
            seed = seed.wrapping_mul(6364136223846793005).wrapping_add(1442695040888963407);
            ((seed >> 33) as usize) % n
        };
        let mut changes = Vec::new();
        for _ in 0..60 {
            let (id, k, v) = (format!("n{}", rnd(12)), rnd(9), rnd(100) as f64 / 100.0);
            let (e, d) = (format!("e{}", rnd(11)), rnd(40) as f64 - 20.0);
            changes.push(step(move |s: &mut Scene| match k {
                0 => {
                    let n = s.node(&id).unwrap().clone();
                    s.move_node(&id, n.x + d, n.y + d / 2.0);
                }
                1 => s.set_node_fx(&id, "lift", v).unwrap(),
                2 => s.set_node_fx(&id, "port", v).unwrap(),
                3 => s.set_selection([id.clone()].into(), HashSet::new()),
                4 => s.set_node_fx(&id, "alpha", v).unwrap(),
                5 => s.set_edge_fx(&e, "width", 1.0 + v).unwrap(),
                6 => s.set_edge_fx(&e, "mix", v).unwrap(),
                7 => {
                    let mut x = s.edges.iter().find(|x| x.id == e).unwrap().clone();
                    x.label = if x.label.is_empty() { "label".into() } else { String::new() };
                    s.put_edge(x);
                }
                _ => s.time += 0.05,
            }));
        }
        let d = partial_equals_full_at(&mut board(), View { x: -10.0, y: 15.0, zoom: 0.8 }, changes);
        assert!(d.iter().filter(|d| d.is_some()).count() > 30);
    }

    /// A spinning toolbar button: each time step redraws only the toolbar.
    #[test]
    fn spinning_toolbar_draws_a_partial_frame() {
        let mut s = board();
        s.set_edges(Vec::new());
        s.toolbar.as_mut().unwrap().buttons[0].spin = true;
        let changes = vec![step(|s| s.time = 0.5), step(|s| s.time = 0.55), step(|s| s.time = 1.9)];
        for d in partial_equals_full(&mut s, changes) {
            let d = d.expect("a partial frame");
            assert!(area(&d) < (W * H) as i64 / 20, "dirty area {}", area(&d));
        }
    }

    #[test]
    fn animated_image_draws_a_partial_frame() {
        let mut s = board();
        let dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets");
        let (a, b) = (dir.join("flag-0.svg"), dir.join("flag-1.svg"));
        s.put_node(Node { kind: NodeKind::Image, title: "Flag".into(), markup: String::new(), w: 60.0, h: 80.0, ..card("img", 480.0, 470.0) });
        assert_eq!(s.set_node_frames("img", &[a.as_path(), b.as_path()], 2.0, 0.0), Some(true));
        let changes = vec![
            step(|s| s.time = 0.75),
            step(|s| s.set_selection(["img".to_string()].into(), HashSet::new())),
            step(|s| s.time = 1.25),
        ];
        let d = partial_equals_full(&mut s, changes);
        assert!(d.iter().all(|d| d.is_some()));
        assert!(s.animated);
    }

    fn area(boxes: &[[i32; 4]]) -> i64 {
        boxes.iter().map(|b| b[2] as i64 * b[3] as i64).sum()
    }

    fn step(f: impl Fn(&mut Scene) + 'static) -> Box<dyn Fn(&mut Scene)> {
        Box::new(f)
    }

    #[test]
    fn hover_lift_and_its_end_draw_partial_frames() {
        let mut s = board();
        let mut changes = Vec::new();
        for v in [0.3, 0.7, 1.0, 0.5, 0.0] {
            changes.push(step(move |s: &mut Scene| {
                s.set_node_fx("n5", "lift", v).unwrap();
                s.set_node_fx("n5", "port", v).unwrap();
                s.set_node_fx("n5", "grow", v / 2.0).unwrap();
            }));
        }
        for d in partial_equals_full(&mut s, changes) {
            let d = d.expect("a partial frame");
            assert!(area(&d) < (W * H) as i64 / 4, "dirty area {}", area(&d));
        }
    }

    #[test]
    fn moved_card_selection_and_fade_draw_partial_frames() {
        let mut s = board();
        let changes = vec![
            step(|s| assert!(s.move_node("n6", 500.0, 200.0))),
            step(|s| assert!(s.move_node("n6", 503.0, 204.0))),
            step(|s| s.set_selection(["n2".to_string()].into(), HashSet::new())),
            step(|s| s.set_node_fx("n2", "select", 0.5).unwrap()),
            step(|s| s.set_node_fx("n9", "alpha", 0.4).unwrap()),
            step(|s| s.set_node_fx("n9", "scale", 1.01).unwrap()),
            step(|s| assert!(s.set_node_opacity("n9", 0.5))),
            step(|s| s.set_node_fx("n1", "ring", 0.6).unwrap()),
        ];
        for d in partial_equals_full(&mut s, changes) {
            assert!(d.is_some());
        }
    }

    #[test]
    fn edge_emphasis_draws_a_partial_frame() {
        let mut s = board();
        let changes = vec![
            step(|s| s.set_edge_fx("e4", "width", 1.6).unwrap()),
            step(|s| s.set_edge_fx("e4", "mix", 0.5).unwrap()),
            step(|s| s.set_edge_fx("long", "width", 2.0).unwrap()),
            step(|s| s.set_edge_fx("e3", "length", 0.4).unwrap()),
            step(|s| s.time = 0.5),
        ];
        let d = partial_equals_full(&mut s, changes);
        assert!(d.iter().all(|d| d.is_some()));
        // A long diagonal edge gets a chain of small boxes, not its large bounding box.
        assert!(area(d[2].as_ref().unwrap()) < (W * H) as i64 / 4);
    }

    /// A move of a card with a halo, a sticker, a tab or a stack, and a change of its style,
    /// leave no trace: their look reaches out of the node box.
    #[test]
    fn styled_card_moves_leave_no_trace() {
        use super::style::{Icon, Mark, Silhouette, Style};
        let icon = crate::image::load(&Path::new(env!("CARGO_MANIFEST_DIR")).join("icons/marks/lock.svg")).map(Icon);
        assert!(icon.is_some());
        for (zoom, scale) in [(1.0, 1.0), (2.0, 1.0), (0.3, 1.0), (2.0, 2.0)] {
            let mut s = board();
            s.pixel_scale = scale;
            s.set_node_style("n1", Some(Style { halo: true, color: Some(0xf43f5e), ..Style::default() }));
            s.set_node_style("n2", Some(Style { mark: Some(Mark::Sticker), icon: icon.clone(), ..Style::default() }));
            s.set_node_style("n5", Some(Style { silhouette: Some(Silhouette::Tab), label: "ref".into(), ..Style::default() }));
            s.set_node_style("n6", Some(Style { stack: 5, mark: Some(Mark::Badge), label: "5 cards".into(), ..Style::default() }));
            let v = View { x: 40.0, y: 20.0, zoom };
            let d = partial_equals_full_at(&mut s, v, vec![
                step(|s| assert!(s.move_node("n1", 262.0, 205.0))),
                step(|s| assert!(s.move_node("n2", 474.0, 41.0))),
                step(|s| assert!(s.move_node("n5", 73.0, 331.0))),
                step(|s| assert!(s.move_node("n6", 521.0, 303.0))),
                step(|s| assert!(s.set_node_style("n6", None))),
                step(|s| assert!(s.set_node_style("n1", Some(Style { silhouette: Some(Silhouette::BubbleLeft), halo: true, ..Style::default() })))),
            ]);
            assert!(d.iter().filter(|d| d.is_some()).count() >= 2, "zoom {zoom}, scale {scale}: {d:?}");
        }
    }

    #[test]
    fn delete_and_undo_leave_no_stale_pixels() {
        let mut s = board();
        let changes = vec![
            step(|s| {
                assert!(s.remove_node("n5"));
                assert!(s.remove_edge("e4"));
                assert!(s.remove_edge("e5"));
            }),
            step(|s| {
                s.put_node(card("n5", 250.0, 170.0));
                s.put_edge(Edge { id: "e4".into(), from: "n4".into(), to: "n5".into(), label: String::new(), kind: EdgeKind::Flow });
            }),
            step(|s| s.put_node(Node { title: "New title".into(), ..card("n5", 250.0, 170.0) })),
        ];
        let d = partial_equals_full(&mut s, changes);
        assert!(d[0].is_some() && d[2].is_some());
    }

    #[test]
    fn overlays_action_bar_guides_and_link_draw_partial_frames() {
        let mut s = board();
        let bar = |a: f64| ActionBar { node: "n6".into(), bar: Toolbar { anchor: (1.0, 0.0), vertical: false, buttons: vec![button("edit"), button("copy")] }, hover: None, alpha: a };
        let changes = vec![
            step(move |s| s.actions = Some(bar(0.3))),
            step(move |s| s.actions = Some(bar(1.0))),
            step(|s| s.actions.as_mut().unwrap().hover = Some("copy".into())),
            step(|s| s.actions = None),
            step(|s| s.toolbar_hover = Some("b".into())),
            step(|s| {
                let fill = Fill::Solid((0xd6336c, 0.95));
                s.decor.push(Decor { front: true, shape: Shape::Line([250.5, 0.0, 250.5, 600.0, 1.0]), fill, parallax: 1.0, saturation: false });
                s.hud.push(HudItem { text: "40".into(), fx: 0.3, py: 300.0, align: 0.5, size: 8.0, color: Some(0xd6336c), image: None });
                let flag = crate::image::load(&Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets/flag-0.svg"));
                s.hud.push(HudItem { text: String::new(), fx: 0.6, py: -40.0, align: 1.0, size: 20.0, color: None, image: flag.map(super::style::Icon) });
            }),
            step(|s| {
                s.decor.clear();
                s.hud.truncate(1);
            }),
            step(|s| s.overlay_rect = Some([100.0, 100.0, 300.0, 200.0])),
            step(|s| s.overlay_rect = None),
            step(|s| s.overlay_line = Some([200.0, 70.0, 420.0, 330.0])),
            step(|s| s.overlay_line = None),
        ];
        for d in partial_equals_full(&mut s, changes) {
            assert!(d.is_some());
        }
    }

    #[test]
    fn edge_handles_draw_partial_frames() {
        let mut s = board();
        let changes = vec![
            step(|s| s.set_selection(HashSet::new(), ["e1".to_string(), "long".to_string()].into())),
            step(|s| assert!(s.move_node("n2", 505.0, 60.0))),
            step(|s| s.set_node_fx("n1", "lift", 0.8).unwrap()),
            step(|s| s.set_edge_fx("e1", "alpha", 0.0).unwrap()),
            step(|s| s.set_edge_fx("e1", "alpha", 1.0).unwrap()),
            step(|s| s.set_selection(HashSet::new(), HashSet::new())),
        ];
        let d = partial_equals_full(&mut s, changes);
        assert!(d.iter().all(|d| d.is_some()));
        // The handles of the long edge are two small boxes, not the box of the edge.
        assert!(area(d[0].as_ref().unwrap()) < (W * H) as i64 / 4);
    }

    #[test]
    fn focus_of_all_others_falls_back_to_a_full_frame() {
        let mut s = board();
        let changes = vec![
            step(|s| s.set_focus(0.5, ["n5".to_string()].into(), HashSet::new())),
            step(|s| s.set_focus(0.0, HashSet::new(), HashSet::new())),
        ];
        let d = partial_equals_full(&mut s, changes);
        assert!(d[0].is_none(), "the focus fades most of the canvas");
    }

    #[test]
    fn view_theme_order_and_large_changes_draw_full_frames() {
        let mut s = board();
        let mut px = vec![0u32; (W * H) as usize];
        let mut draw = |s: &mut Scene, v: View| unsafe { s.render_partial(px.as_mut_ptr(), W, H, v) }.unwrap();
        draw(&mut s, view());
        assert!(s.dirty.is_none(), "the first frame is full");
        draw(&mut s, view());
        assert!(s.dirty.is_none(), "the second frame makes the copy");
        draw(&mut s, view());
        assert!(s.dirty.is_some(), "the same frame is partial");
        draw(&mut s, View { x: 0.0, ..view() });
        assert!(s.dirty.is_none(), "a pan");
        draw(&mut s, View { x: 0.0, zoom: 1.1, ..view() });
        assert!(s.dirty.is_none(), "a zoom");
        s.set_theme(Theme { background: 0x1e1e2e, ..Theme::default() });
        draw(&mut s, View { x: 0.0, zoom: 1.1, ..view() });
        assert!(s.dirty.is_none(), "a theme");
        draw(&mut s, View { x: 0.0, zoom: 1.1, ..view() });
        assert!(s.dirty.is_none(), "the first frame after a new view or look makes the copy");
        draw(&mut s, View { x: 0.0, zoom: 1.1, ..view() });
        assert!(s.dirty.is_some(), "then partial frames");
        assert!(s.raise_node("n0"));
        draw(&mut s, View { x: 0.0, zoom: 1.1, ..view() });
        assert!(s.dirty.is_none(), "a new z-order");
        for k in 0..12 {
            let id = format!("n{k}");
            let n = s.node(&id).unwrap().clone();
            s.move_node(&id, n.x + 5.0, n.y);
        }
        draw(&mut s, View { x: 0.0, zoom: 1.1, ..view() });
        assert!(s.dirty.is_none(), "most of the canvas");
        // Another buffer of the same size draws in full.
        let mut other = vec![0u32; (W * H) as usize];
        unsafe { s.render_partial(other.as_mut_ptr(), W, H, View { x: 0.0, zoom: 1.1, ..view() }) }.unwrap();
        assert!(s.dirty.is_none(), "another buffer");
    }

    #[test]
    fn region_holds_the_change_and_culls_the_rest() {
        let mut s = board();
        let mut px = vec![0u32; (W * H) as usize];
        s.set_edge_fx("e8", "width", 1.5).unwrap();
        unsafe { s.render(px.as_mut_ptr(), W, H, view()) }.unwrap();
        unsafe { s.render(px.as_mut_ptr(), W, H, view()) }.unwrap();
        s.set_node_fx("n0", "lift", 1.0).unwrap();
        let region = s.plan_frame((px.as_mut_ptr() as usize, W, H), view(), true).unwrap().expect("partial");
        let on = |b: Px| region.contains_rectangle(&rect(b)) != RegionOverlap::Out;
        // The lifted card with its shadow is in the region, a far card is not (n11 is not
        // far: the edge "long" goes from n0 to n11).
        let n0 = to_px([30.0, 30.0 - LIFT_PX, 210.0, 120.0 + 20.0], view(), 0.0);
        assert_eq!(region.contains_rectangle(&rect(n0)), RegionOverlap::In);
        assert!(!on(to_px([30.0, 310.0, 210.0, 400.0], view(), 0.0)));
        let cull = s.cull.take().unwrap();
        let i = |id: &str| s.index[id];
        assert!(cull.nodes[i("n0")] && cull.nodes[i("n1")] && !cull.nodes[i("n8")]);
        // The edge from n0 to n1 changed with the lift. e8 (n8 to n9) is far, and it draws
        // alone (its width effect): it is culled. e9 is far too, but its group has edges on
        // the rows of the region: it draws.
        assert!(cull.edges[0] && !cull.edges[8] && cull.edges[9]);
        // The first dirty boxes cut to the canvas.
        let f = |b: [i32; 4]| b[0] >= 0 && b[1] >= 0 && b[2] <= W && b[3] <= H;
        assert!((0..region.num_rectangles()).map(|k| region.rectangle(k)).all(|r| f([r.x(), r.y(), r.x() + r.width(), r.y() + r.height()])));
    }

    #[test]
    fn dirty_overlay_paints_the_region_and_goes_away() {
        let mut s = board();
        s.show_dirty = true;
        let mut px = vec![0u32; (W * H) as usize];
        unsafe { s.render_partial(px.as_mut_ptr(), W, H, view()) }.unwrap();
        // A full frame: a border in the tint color.
        let red = |p: u32| ((p >> 16) & 0xff) > ((p >> 8) & 0xff) + 60;
        assert!(red(px[(H / 2 * W + 1) as usize]));
        unsafe { s.render_partial(px.as_mut_ptr(), W, H, view()) }.unwrap();
        assert!(red(px[(H / 2 * W + 1) as usize]), "the second frame is full too: it makes the copy");
        s.set_node_fx("n5", "lift", 1.0).unwrap();
        unsafe { s.render_partial(px.as_mut_ptr(), W, H, view()) }.unwrap();
        assert!(s.dirty.is_some());
        assert!(!red(px[(H / 2 * W + 1) as usize]), "the border of the last frame is drawn again");
        s.show_dirty = false;
        s.set_node_fx("n5", "lift", 0.0).unwrap();
        unsafe { s.render_partial(px.as_mut_ptr(), W, H, view()) }.unwrap();
        assert!(px == full(&mut s), "no tint is left");
    }
}
