//! The chrome of a board: the panel (a dialog on the canvas), the board title pill and the
//! empty hint. They have a constant size on the canvas. A child module of `render`: it uses
//! its private helpers.

use super::*;

/// The look of a text item.
#[derive(Clone, Copy, PartialEq, Debug)]
pub enum Face {
    Dim,
    Normal,
    Code,
}

/// A row of a choice list.
pub struct Row {
    pub title: String,
    /// A second line in the dim color. Empty: none.
    pub detail: String,
    pub icon: Option<Rc<Image>>,
    /// A dot of this color #xRRGGBB in the place of the icon, when there is no icon.
    pub color: Option<u32>,
    /// A square thumbnail in the colors of the image, in the place of the icon. Some(None):
    /// the file cannot be read, an empty box shows.
    pub image: Option<Option<Rc<Image>>>,
    /// A short pill at the right. Empty: none.
    pub badge: String,
    pub disabled: bool,
}

/// An option of a segmented control.
pub struct Chip {
    pub label: String,
    pub disabled: bool,
    /// A dot of this color #xRRGGBB before the label. With an empty label: a swatch.
    pub color: Option<u32>,
    /// An icon before the label, in the ink of the label. With an empty label: an icon segment.
    pub icon: Option<Rc<Image>>,
    /// A card drawn by the node code: when an option of the item has one, the item is a grid of
    /// tiles, each with the small drawing of its card and its label under it.
    pub node: Option<Sample>,
    /// An image in its own colors in the place of the card of NODE: the option is a tile.
    /// Some(None): the file cannot be read, an empty box shows.
    pub image: Option<Option<Rc<Image>>>,
}

/// A card that a panel draws with the code of the nodes: the node (its box gives the size
/// in world units), its style, and the theme and the pattern of its background (None: those
/// of the board).
#[derive(Clone, PartialEq)]
pub struct Sample {
    pub node: Node,
    pub style: Option<style::Style>,
    pub theme: Option<Theme>,
    pub pattern: Option<Pattern>,
}

/// A button in the body of a panel: a click calls the client and the panel stays.
pub struct ItemButton {
    pub label: String,
    /// The key hint after the label. Empty: none.
    pub hint: String,
    pub icon: Option<Rc<Image>>,
    pub disabled: bool,
}

pub enum Item {
    /// Selectable rows. SCROLL is the first row that shows. RADIO false: the rows of a menu,
    /// with no radio mark and no fill for the selected row.
    Choice { rows: Vec<Row>, selected: Option<usize>, scroll: usize, radio: bool },
    /// A segmented control.
    Chips { options: Vec<Chip>, selected: Option<usize> },
    /// A switch with a label.
    Toggle { label: String, detail: String, on: bool },
    /// A paragraph.
    Text { text: String, face: Face },
    /// Key hints: (KEY, DESCRIPTION).
    Keys { rows: Vec<(String, String)> },
    /// A one-line text box with a LABEL above and a DETAIL below (empty: none). PLACEHOLDER
    /// shows dim while VALUE is empty. CARET: the char index of the caret during an edit.
    /// ERROR (empty: none) shows in place of DETAIL in the danger color, which is also the
    /// color of the box border.
    Field { label: String, value: String, placeholder: String, detail: String, caret: Option<usize>, error: String },
    /// A card on a piece of the board background, HEIGHT logical pixels high and as wide as its
    /// column, drawn by the node code at the zoom that fits it (1 at most).
    Preview { sample: Sample, height: f64 },
    /// A row of buttons.
    Buttons { buttons: Vec<ItemButton> },
    /// A month: a header with the TITLE between two buttons (previous and next month), the
    /// 7 NAMES of the days, and a grid of 6 weeks of 7 DAYS.
    Calendar { title: String, names: Vec<String>, days: Vec<Day> },
}

/// A day of a calendar item.
pub struct Day {
    pub label: String,
    /// Out of the month that shows: pale.
    pub out: bool,
    /// A full disc in the selection color.
    pub selected: bool,
    /// A ring in the selection color.
    pub today: bool,
    /// A small dot under the label.
    pub mark: bool,
}

pub struct Section {
    /// Empty: no label.
    pub label: String,
    pub items: Vec<Item>,
    /// The index of its column (see `Panel::columns`).
    pub column: usize,
}

pub struct PanelButton {
    pub label: String,
    /// The key hint after the label. Empty: none.
    pub hint: String,
    pub primary: bool,
}

/// A large image in its own colors at the top of a panel, centered.
pub struct Banner {
    /// None: the SVG cannot be read, the banner does not draw but keeps its place.
    pub image: Option<Rc<Image>>,
    /// Height in logical pixels. The width follows the proportions of the image, and the image
    /// gets smaller when that width is more than the content width of the panel.
    pub height: f64,
}

pub struct Panel {
    /// None: no banner. With a banner, the title and the subtitle are centered and the icon
    /// does not show.
    pub banner: Option<Banner>,
    pub title: String,
    pub subtitle: String,
    pub icon: Option<Rc<Image>>,
    /// Width in logical pixels. With COLUMNS, the columns give the width.
    pub width: f64,
    /// The widths of the columns of the body in logical pixels, left to right. Empty: one
    /// column of the panel width.
    pub columns: Vec<f64>,
    /// None: centered on the canvas with a scrim. Some(ID): next to node ID, no scrim.
    pub anchor: Option<String>,
    pub sections: Vec<Section>,
    pub buttons: Vec<PanelButton>,
    /// A dim text at the bottom left. Empty: none.
    pub footer: String,
    /// The index of the focused item, all sections in order.
    pub focus: Option<usize>,
    /// The icon in the colors of its image, not in the title color.
    pub icon_colors: bool,
}

impl Panel {
    /// The width of the panel in logical pixels: WIDTH, or the columns with their gaps and
    /// the padding.
    fn logical_width(&self) -> f64 {
        if self.columns.is_empty() {
            self.width.round()
        } else {
            self.columns.iter().map(|c| c.round()).sum::<f64>() + COL_GAP * (self.columns.len() - 1) as f64 + 2.0 * PAD
        }
    }
}

/// The part of the panel under a point.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Part {
    /// The panel, out of the parts below.
    Body,
    /// Row I of the choice item N.
    Row,
    /// Option I of the chips item N.
    Chip,
    /// The toggle item N.
    Toggle,
    /// The box of the field item N.
    Field,
    /// Button N.
    Button,
    /// Button I of the buttons item N.
    Action,
    /// Day I of the calendar item N.
    Day,
    /// The button of the calendar item N: I 0 is the previous month, 1 the next month.
    Nav,
    /// The banner.
    Banner,
}

impl Part {
    pub fn name(self) -> &'static str {
        match self {
            Part::Body => "",
            Part::Row => "row",
            Part::Chip => "chip",
            Part::Toggle => "toggle",
            Part::Field => "field",
            Part::Button => "button",
            Part::Action => "action",
            Part::Day => "day",
            Part::Nav => "nav",
            Part::Banner => "banner",
        }
    }

    pub fn parse(s: &str) -> Option<Part> {
        Some(match s {
            "" => Part::Body,
            "row" => Part::Row,
            "chip" => Part::Chip,
            "toggle" => Part::Toggle,
            "field" => Part::Field,
            "button" => Part::Button,
            "action" => Part::Action,
            "day" => Part::Day,
            "nav" => Part::Nav,
            "banner" => Part::Banner,
            _ => return None,
        })
    }
}

/// A part, the item or button index N and the row or option index I.
pub type Spot = (Part, usize, usize);

pub struct BoardTitle {
    pub title: String,
    pub subtitle: String,
    pub icon: Option<Rc<Image>>,
    pub hover: bool,
}

pub struct EmptyHint {
    pub title: String,
    pub text: String,
    /// (KEY, LABEL) pairs.
    pub keys: Vec<(String, String)>,
    /// Opacity, 0 to 1.
    pub alpha: f64,
}

/// A short message at the bottom center of the canvas, with one text button.
pub struct Toast {
    pub text: String,
    pub icon: Option<Rc<Image>>,
    /// The label of the text button at the right. Empty: no button.
    pub action: String,
    /// A dim text after the action label. Empty: none.
    pub hint: String,
    /// The icon in the colors of its image, not in the text color.
    pub icon_colors: bool,
}

/// The toast in a `ToastKey`: the text, the icon, the action, the hint, the hover, and the
/// opacity and rise bits.
pub(super) type ToastKey = (String, Option<(u64, bool)>, String, String, bool, u64, u64);

/// The panel box and its parts in world units, each part with its box [X0 Y0 X1 Y1].
type PanelMap = ([f64; 4], Vec<(Spot, [f64; 4])>);

/// The empty hint in a `ChromeKey`: the title, the text, the keys and the opacity bits.
type HintKey = (String, String, Vec<(String, String)>, u64);

/// The chrome of a scene and the maps of its last frame.
pub struct Chrome {
    pub panel: Option<Panel>,
    pub hover: Option<Spot>,
    /// The open and close motion: the opacity (0 to 1) and the rise in logical pixels.
    pub alpha: f64,
    pub rise: f64,
    pub title: Option<BoardTitle>,
    pub hint: Option<EmptyHint>,
    /// A count of the panel changes: the key of the display list.
    generation: u64,
    list: Option<(ListKey, Rc<List>)>,
    /// The panel of the last frame in world units: its box and its parts.
    panel_map: Option<PanelMap>,
    /// The title pill of the last frame in world units.
    title_map: Option<[f64; 4]>,
    /// The scroll of the panel body in logical pixels (the draw clamps it to the content), and
    /// the opacity of its scroll bar (0 to 1).
    pub scroll: f64,
    pub bar: f64,
    /// The canvas size of the last frame, for `panel_body`.
    canvas: (f64, f64),
    pub toast: Option<Toast>,
    /// The pointer is on the toast action; the opacity (0 to 1) and the rise in logical pixels.
    pub toast_hover: bool,
    pub toast_alpha: f64,
    pub toast_rise: f64,
    /// The toast of the last frame in world units: its box and the box of its action.
    toast_map: Option<([f64; 4], Option<[f64; 4]>)>,
}

impl Default for Chrome {
    fn default() -> Self {
        Chrome { panel: None, hover: None, alpha: 1.0, rise: 0.0, title: None, hint: None, generation: 0, list: None, panel_map: None, title_map: None, scroll: 0.0, bar: 0.0, canvas: (0.0, 0.0), toast: None, toast_hover: false, toast_alpha: 1.0, toast_rise: 0.0, toast_map: None }
    }
}

impl Chrome {
    /// Sets the panel, or removes it with None.
    pub fn set_panel(&mut self, p: Option<Panel>) {
        self.forget_banner();
        self.panel = p;
        self.generation += 1;
    }

    /// Sets the image of the panel banner (None: it does not draw). False when the panel has
    /// no banner.
    pub fn set_banner(&mut self, image: Option<Rc<Image>>) -> bool {
        self.forget_banner();
        let Some(b) = self.panel.as_mut().and_then(|p| p.banner.as_mut()) else { return false };
        b.image = image;
        self.generation += 1;
        true
    }

    /// Removes the rasters of the banner image from the image cache. Each banner is a new
    /// image (an animation sets one for each frame), so its rasters never draw again.
    fn forget_banner(&self) {
        if let Some(img) = self.panel.as_ref().and_then(|p| p.banner.as_ref()?.image.as_ref()) {
            image::forget(img);
        }
    }
}

// Sizes in logical pixels.
const PAD: f64 = 20.0;
const TOP: f64 = 18.0;
const RADIUS: f64 = 12.0;
const ICON: f64 = 20.0;
const HEADER_GAP: f64 = 16.0;
const BANNER_GAP: f64 = 12.0;
const SECTION_GAP: f64 = 18.0;
const LABEL_GAP: f64 = 8.0;
const ITEM_GAP: f64 = 12.0;
const ROW_H: f64 = 34.0;
const ROW_DETAIL_H: f64 = 46.0;
const ROW_GAP: f64 = 2.0;
const ROW_PAD: f64 = 10.0;
const ROW_RADIUS: f64 = 8.0;
const RADIO: f64 = 16.0;
const ROW_ICON: f64 = 16.0;
/// The diameter of the color dot of a row, and the contrast of its rim with the panel fill.
const DOT: f64 = 12.0;
const DOT_CONTRAST: f64 = 3.0;
const BADGE_H: f64 = 20.0;
/// Most rows that a choice list shows: then it scrolls.
pub const MAX_ROWS: usize = 12;
const TRACK_PAD: f64 = 3.0;
const SEG_H: f64 = 26.0;
const SEG_PAD: f64 = 12.0;
const SEG_GAP: f64 = 2.0;
/// The dot of a chip with a color.
const SWATCH: f64 = 14.0;
/// The gap between the dot of a chip and its label.
const SEG_DOT_GAP: f64 = 6.0;
const SWITCH_W: f64 = 32.0;
const SWITCH_H: f64 = 18.0;
const CODE_PAD_X: f64 = 12.0;
const CODE_PAD_Y: f64 = 9.0;
const CODE_LINES: usize = 6;
const KEY_ROW_H: f64 = 28.0;
const KEY_H: f64 = 22.0;
const KEY_PAD: f64 = 7.0;
const FIELD_H: f64 = 34.0;
const FIELD_PAD: f64 = 10.0;
const CARET_W: f64 = 1.5;
const BOTTOM_GAP: f64 = 20.0;
const FOOT_H: f64 = 60.0;
const BUTTON_H: f64 = 32.0;
const BUTTON_PAD: f64 = 14.0;
const BUTTON_GAP: f64 = 8.0;
const RING_W: f64 = 2.0;
const RING_GAP: f64 = 2.0;
const MARGIN: f64 = 16.0;
/// The space above and below a centered panel that is too tall for the canvas.
const CENTER_MARGIN: f64 = 24.0;
/// The body of a panel keeps this height (or its content height) on a very small canvas.
const MIN_BODY: f64 = 80.0;
/// The height of the soft fade at an edge of a body that scrolls.
const FADE: f64 = 12.0;
/// The scroll bar of the body: its width, its space to the panel side and to the body ends,
/// and its smallest length.
const BAR_W: f64 = 4.0;
const BAR_SIDE: f64 = 4.0;
const BAR_END: f64 = 4.0;
const BAR_MIN: f64 = 24.0;
const ANCHOR_GAP: f64 = 10.0;
/// Tiles of a chips item with cards: the drawing box, its corner radius, the gaps.
const TILE_W: f64 = 72.0;
const TILE_H: f64 = 48.0;
const TILE_R: f64 = 8.0;
const TILE_GAP: f64 = 8.0;
const TILE_ROW_GAP: f64 = 10.0;
const TILE_LABEL_GAP: f64 = 4.0;
/// The thumbnail of a choice row, and the corner radius of an empty image box.
const ROW_THUMB: f64 = 24.0;
const IMAGE_R: f64 = 4.0;
/// The icon of a segment or of a button of a buttons item.
const SEG_ICON: f64 = 16.0;
/// The buttons of a buttons item: height and side padding.
const ITEM_BUTTON_H: f64 = 30.0;
const ITEM_BUTTON_PAD: f64 = 12.0;
/// The room around the card of a preview and of a tile, in logical pixels.
const PREVIEW_MARGIN: f64 = 14.0;
const TILE_MARGIN: f64 = 6.0;
/// The gap between two columns of the body.
const COL_GAP: f64 = 28.0;
/// A calendar: the header, the row of the day names, a row of the grid, a day disc.
const CAL_HEAD_H: f64 = 32.0;
const CAL_NAMES_H: f64 = 24.0;
const CAL_ROW_H: f64 = 36.0;
const CAL_DAY: f64 = 28.0;
/// The panel shadow: a tight contact layer, then STEPS layers that grow by 2 logical pixels
/// and go down by 1.25, each with a small opacity, so that the edge is soft. It reaches
/// SHADOW_PX out of the panel.
pub(super) fn panel_shadow(s: f64) -> Vec<(f64, f64, f64)> {
    let mut v = vec![(s.round(), s.round(), 0.05)];
    v.extend((1..=14).map(|i| ((i as f64 * 1.25 * s).round(), (i as f64 * 2.0 * s).round(), 0.009)));
    v
}
const SHADOW_PX: f64 = 48.0;
/// Opacity of the scrim in a light and a dark theme.
const SCRIM_LIGHT: f64 = 0.24;
const SCRIM_DARK: f64 = 0.45;
/// Title pill: height, padding, icon, gap, largest title width, margin and space to a toolbar.
const PILL_H: f64 = 44.0;
const PILL_PAD: f64 = 16.0;
const PILL_ICON: f64 = 18.0;
const PILL_GAP: f64 = 8.0;
const PILL_TITLE_W: f64 = 360.0;
const PILL_MARGIN: f64 = 8.0;
/// Toast: height, largest width, padding, icon, space to the canvas bottom, corner radius,
/// and the padding and height of the action button.
const TOAST_H: f64 = 40.0;
const TOAST_W: f64 = 480.0;
const TOAST_PAD: f64 = 16.0;
const TOAST_ICON: f64 = 16.0;
const TOAST_BOTTOM: f64 = 24.0;
const TOAST_RADIUS: f64 = 10.0;
/// The space between the toast and the minimap on a narrow canvas.
const TOAST_GAP: f64 = 12.0;
const ACTION_PAD: f64 = 8.0;
const ACTION_H: f64 = 28.0;
/// The red of a refused field value, before the contrast fix of `danger`.
const DANGER: u32 = 0xdc2626;
/// Empty hint: title size in points, text width, gaps.
const HINT_TITLE_PT: f64 = 20.0;
const HINT_TEXT_W: f64 = 420.0;

/// What the image of a sample depends on.
#[derive(PartialEq)]
struct SampleKey {
    sample: Sample,
    size: (i32, i32),
    margin: f64,
    text: bool,
    scale: f64,
    theme: Theme,
    pattern: Pattern,
    exact: bool,
}

thread_local! {
    /// The scene of one node that draws the samples, and the images of the last samples.
    static SAMPLES: std::cell::RefCell<(Option<Scene>, Vec<(SampleKey, ImageSurface)>)> = const { std::cell::RefCell::new((None, Vec::new())) };
}

/// A drawing step of the panel, in logical pixels from its top left corner.
enum Op {
    /// A rounded box: [X Y W H], radius, color, opacity.
    Fill([f64; 4], f64, u32, f64),
    /// The border of a rounded box: [X Y W H], radius, color, width.
    Stroke([f64; 4], f64, u32, f64),
    /// A soft shadow below a rounded box.
    Shade([f64; 4], f64),
    Text(f64, f64, pango::Layout, u32),
    /// A text at X, Y, clipped to the box [X Y W H].
    Clip([f64; 4], f64, f64, pango::Layout, u32),
    Icon([f64; 4], Rc<Image>, u32),
    Disc(f64, f64, f64, u32),
    /// An image of whole pixels in the box [X Y W H] with rounded corners: radius, opacity.
    Image([f64; 4], f64, ImageSurface, f64),
    /// An image file in its own colors in the box [X Y W H], with an opacity.
    Picture([f64; 4], Rc<Image>, f64),
}

/// The steps of IMAGE in its own colors, centered in the box B with its proportions, with
/// the opacity A. For None (the file cannot be read): an empty box in the ink C, the look of
/// a missing image of a card body.
fn picture(ops: &mut Vec<Op>, image: &Option<Rc<Image>>, [x, y, w, h]: [f64; 4], a: f64, fill: u32, c: u32) {
    match image {
        Some(img) => {
            let (iw, ih) = img.size();
            let k = (w / iw).min(h / ih);
            let (pw, ph) = (iw * k, ih * k);
            ops.push(Op::Picture([x + (w - pw) / 2.0, y + (h - ph) / 2.0, pw, ph], img.clone(), a));
        }
        None => {
            ops.push(Op::Fill([x, y, w, h], IMAGE_R, c, 0.05 * a));
            ops.push(Op::Stroke([x, y, w, h], IMAGE_R, mix(fill, c, 0.22 * a), 1.0));
        }
    }
}

/// What the display list depends on, besides the panel.
#[derive(PartialEq)]
struct ListKey {
    generation: u64,
    hover: Option<Spot>,
    scale: f64,
    theme: Theme,
}

/// The display list of a panel: its size, the steps and the parts for the hit test. The
/// body (the sections) is from TOP to BOTTOM: the steps and the parts in BODY_OPS and
/// BODY_HITS scroll, the header above and the footer below do not.
struct List {
    w: f64,
    h: f64,
    ops: Vec<Op>,
    hits: Vec<(Spot, [f64; 4])>,
    top: f64,
    bottom: f64,
    body_ops: std::ops::Range<usize>,
    body_hits: std::ops::Range<usize>,
    /// The span [Y0 Y1] of the focused item that must show, from the body top.
    focus: Option<(f64, f64)>,
}

/// A panel placed on the canvas: its box [X Y W H] in pixels, its list, the height of its
/// body in view and the scroll of the body, in logical pixels.
struct Placed {
    b: [f64; 4],
    list: Rc<List>,
    view: f64,
    scroll: f64,
}

/// FONT with K times its size.
pub(super) fn scaled(font: &pango::FontDescription, k: f64) -> pango::FontDescription {
    let mut f = font.clone();
    let size = if font.size() > 0 { font.size() as f64 } else { 10.0 * pango::SCALE as f64 };
    if font.is_size_absolute() {
        f.set_absolute_size(size * k);
    } else {
        f.set_size((size * k) as i32);
    }
    f
}

/// What the look of the chrome depends on, besides the theme and the scale (see
/// `Scene::chrome_key`).
#[derive(PartialEq)]
pub(super) struct ChromeKey {
    generation: u64,
    hover: Option<Spot>,
    fade: (u64, u64),
    scroll: (u64, u64),
    title: Option<(String, String, Option<u64>, bool)>,
    hint: Option<HintKey>,
}

/// The fonts of the chrome: normal, semibold, the panel title, small, small semibold, mono.
struct Fonts {
    normal: pango::FontDescription,
    bold: pango::FontDescription,
    title: pango::FontDescription,
    small: pango::FontDescription,
    small_bold: pango::FontDescription,
    mono: pango::FontDescription,
}

impl Scene {
    /// The fonts of the chrome: the family "Sans" (the user interface font of the system) at
    /// the size of the theme font, and "Monospace" for the code and the keys.
    fn chrome_fonts(&self) -> Fonts {
        let family = |f: &pango::FontDescription, name: &str| {
            let mut f = f.clone();
            f.set_family(name);
            f
        };
        let (normal, bold) = (family(&self.font, "Sans"), family(&self.bold, "Sans"));
        Fonts {
            title: scaled(&bold, 1.15),
            small: scaled(&normal, 0.88),
            small_bold: scaled(&bold, 0.88),
            mono: family(&scaled(&self.font, 0.92), "Monospace"),
            normal,
            bold,
        }
    }

    /// A layout of TEXT in FONT: one line with an ellipsis at WIDTH, or wrapped at WIDTH
    /// (WRAP true). Return it with its size in logical pixels.
    fn line(&self, font: &pango::FontDescription, text: &str, width: f64, wrap: bool) -> (pango::Layout, f64, f64) {
        let l = new_layout(&self.pango, font, width);
        if wrap {
            l.set_wrap(pango::WrapMode::WordChar);
        } else {
            l.set_ellipsize(pango::EllipsizeMode::End);
            l.set_single_paragraph_mode(true);
        }
        l.set_text(text);
        let (w, h) = l.size();
        (l, units(w), units(h))
    }

    /// The image of the card SAMPLE on the board background, W x H logical pixels, at the zoom
    /// that fits it with its style (1 at most) and a MARGIN, drawn by the node code of a scene
    /// of one node. TEXT false shows the text as bars. None for an empty size or a draw error.
    fn sample(&self, sample: &Sample, w: f64, h: f64, margin: f64, text: bool) -> Option<ImageSurface> {
        let s = self.pixel_scale;
        let size = ((w * s).round() as i32, (h * s).round() as i32);
        let (nw, nh) = (sample.node.w, sample.node.h);
        if size.0 <= 0 || size.1 <= 0 || nw <= 0.0 || nh <= 0.0 {
            return None;
        }
        let theme = sample.theme.clone().unwrap_or_else(|| self.theme.clone());
        let pattern = sample.pattern.unwrap_or(self.pattern);
        let key = SampleKey { sample: sample.clone(), size, margin, text, scale: s, theme: theme.clone(), pattern, exact: self.exact_colors };
        SAMPLES.with(|c| {
            let (scene, cache) = &mut *c.borrow_mut();
            if let Some((_, img)) = cache.iter().find(|(k, _)| *k == key) {
                return Some(img.clone());
            }
            let m = scene.get_or_insert_with(Scene::default);
            m.set_theme(theme);
            m.pixel_scale = s;
            m.exact_colors = self.exact_colors;
            m.pattern = pattern;
            m.text_min_px = if text { MIN_TEXT_PX } else { f64::INFINITY };
            let node = Node { id: "sample".into(), x: 0.0, y: 0.0, kind: NodeKind::Card, ..sample.node.clone() };
            m.set_nodes(vec![node]).ok()?;
            m.set_node_style("sample", sample.style.clone());
            // The zoom that fits the card and the part of its style out of its box.
            let fit = |e: f64| ((w - 2.0 * margin) / (nw + 2.0 * e)).min((h - 2.0 * margin) / (nh + 2.0 * e)).clamp(0.01, 1.0);
            let k0 = fit(0.0);
            let k = sample.style.as_ref().map_or(k0, |st| fit(st.reach(k0 * s, s)));
            let z = k * s;
            let view = View { x: nw / 2.0 - size.0 as f64 / 2.0 / z, y: nh / 2.0 - size.1 as f64 / 2.0 / z, zoom: z };
            let img = ImageSurface::create(Format::ARgb32, size.0, size.1).ok()?;
            m.draw(&Context::new(&img).ok()?, size.0 as f64, size.1 as f64, view).ok()?;
            img.flush();
            // ponytail: the cache empties at 256 samples; key it by board if many boards show panels.
            if cache.len() >= 256 {
                cache.clear();
            }
            cache.push((key, img.clone()));
            Some(img)
        })
    }

    /// The display list of the panel, made again when the panel, the hover, the scale or the
    /// theme changed.
    fn panel_list(&mut self) -> Option<Rc<List>> {
        let p = self.chrome.panel.as_ref()?;
        let key = ListKey { generation: self.chrome.generation, hover: self.chrome.hover, scale: self.pixel_scale, theme: self.theme.clone() };
        if let Some((k, l)) = &self.chrome.list {
            if *k == key {
                return Some(l.clone());
            }
        }
        let l = Rc::new(self.make_list(p));
        self.chrome.list = Some((key, l.clone()));
        Some(l)
    }

    fn make_list(&self, p: &Panel) -> List {
        let t = &self.theme;
        let dark = tone::dark(t.background);
        let f = self.chrome_fonts();
        let hover = self.chrome.hover;
        let w = p.logical_width();
        let cw = w - 2.0 * PAD;
        let mut ops = Vec::new();
        let mut hits = Vec::new();
        let mut ring = None;
        let dim_ink = mix(t.fill, t.text, 0.5);
        let soft = |k: f64| mix(t.fill, t.title, k);
        // The header: the banner, then the icon, the title and the subtitle. With a banner, the
        // title and the subtitle are centered and the icon does not show.
        let mut y = TOP;
        if let Some(b) = &p.banner {
            match &b.image {
                Some(img) => {
                    let (iw, ih) = img.size();
                    let k = (cw / iw).min(b.height / ih);
                    let (bw, bh) = ((iw * k).round().max(1.0), (ih * k).round().max(1.0));
                    let bb = [((w - bw) / 2.0).round(), y, bw, bh];
                    ops.push(Op::Picture(bb, img.clone(), 1.0));
                    hits.push(((Part::Banner, 0, 0), bb));
                    y += bh;
                }
                None => y += b.height.round(),
            }
            y += BANNER_GAP;
        }
        let align = if p.banner.is_some() { pango::Alignment::Center } else { pango::Alignment::Left };
        let icon = if p.banner.is_some() { None } else { p.icon.as_ref() };
        let tx = if icon.is_some() { PAD + ICON + 10.0 } else { PAD };
        let (title, _, th) = self.line(&f.title, &p.title, w - PAD - tx, false);
        title.set_alignment(align);
        if let Some(icon) = icon {
            let b = [PAD, y + ((th - ICON) / 2.0).round(), ICON, ICON];
            if p.icon_colors {
                picture(&mut ops, &Some(icon.clone()), b, 1.0, t.fill, t.text);
            } else {
                ops.push(Op::Icon(b, icon.clone(), t.title));
            }
        }
        ops.push(Op::Text(tx, y, title, t.title));
        let mut head = th.max(if icon.is_some() { ICON } else { 0.0 });
        if !p.subtitle.is_empty() {
            let (sub, _, sh) = self.line(&f.normal, &p.subtitle, w - PAD - tx, true);
            sub.set_alignment(align);
            ops.push(Op::Text(tx, (y + th + 2.0).round(), sub, t.text));
            head = head.max(th + 2.0 + sh);
        }
        y = (y + head).round();
        // The body starts in the middle of the gap below the header.
        let gap = if p.sections.is_empty() { 0.0 } else { HEADER_GAP / 2.0 };
        let top = y + gap;
        let (ops0, hits0) = (ops.len(), hits.len());
        let mut focus_span = None;
        y += 2.0 * gap;
        let mut n = 0;
        // The columns: their left edge, their width, the bottom of their content, and whether
        // they have a section yet.
        let mut cols: Vec<(f64, f64, f64, bool)> = if p.columns.is_empty() {
            vec![(PAD, cw, y, false)]
        } else {
            let mut x = PAD;
            p.columns.iter().map(|&c| { let col = (x, c.round(), y, false); x += c.round() + COL_GAP; col }).collect()
        };
        for sec in &p.sections {
            let c = sec.column.min(cols.len() - 1);
            let (x0, cw, mut y, used) = cols[c];
            if used {
                y += SECTION_GAP;
            }
            let sec_y = y;
            if !sec.label.is_empty() {
                let (l, _, lh) = self.line(&f.small_bold, &sec.label, cw, false);
                ops.push(Op::Text(x0, y, l, t.text));
                y = (y + lh + LABEL_GAP).round();
            }
            for (ii, item) in sec.items.iter().enumerate() {
                if ii > 0 {
                    y += ITEM_GAP;
                }
                let focus = p.focus == Some(n);
                let on = |part: Part, i: usize| hover == Some((part, n, i));
                // The focused item shows with the label of its section when it is the first.
                let item_y = if ii == 0 { sec_y } else { y };
                match item {
                    Item::Choice { rows, selected, scroll, radio } => {
                        let rh = if rows.iter().any(|r| !r.detail.is_empty()) { ROW_DETAIL_H } else { ROW_H };
                        let vis = rows.len().min(MAX_ROWS);
                        let first = (*scroll).min(rows.len() - vis);
                        // When a row has an icon or a dot, all titles start after its place.
                        let lead = rows.iter().any(|r| r.icon.is_some() || r.color.is_some() || r.image.is_some());
                        let lead_w = if rows.iter().any(|r| r.image.is_some()) { ROW_THUMB } else { ROW_ICON };
                        let top = y;
                        for (i, r) in rows.iter().enumerate().skip(first).take(vis) {
                            let b = [x0, y, cw, rh];
                            // In a menu, the selected row has the look of a hovered row: the
                            // arrows of a search field (:list) show the row that RET runs.
                            let sel = *selected == Some(i) && *radio;
                            let hov = (on(Part::Row, i) || !*radio && *selected == Some(i)) && !r.disabled;
                            let bg = match (sel, hov) {
                                (true, false) => Some(mix(t.fill, t.selection, if dark { 0.2 } else { 0.09 })),
                                (true, true) => Some(mix(t.fill, t.selection, if dark { 0.26 } else { 0.13 })),
                                (false, true) => Some(soft(0.05)),
                                _ => None,
                            };
                            if let Some(c) = bg {
                                ops.push(Op::Fill(b, ROW_RADIUS, c, 1.0));
                            }
                            let cy = y + rh / 2.0;
                            let rx = x0 + ROW_PAD + RADIO / 2.0;
                            if sel {
                                ops.push(Op::Disc(rx, cy, RADIO / 2.0, t.selection));
                                ops.push(Op::Disc(rx, cy, 3.0, on_color(t.selection)));
                            } else if *radio {
                                let ink = if r.disabled { mix(t.fill, t.border, 0.6) } else { mix(t.fill, t.text, 0.45) };
                                ops.push(Op::Stroke([rx - RADIO / 2.0, cy - RADIO / 2.0, RADIO, RADIO], RADIO / 2.0, ink, 1.5));
                            }
                            let mut x = x0 + ROW_PAD + if *radio { RADIO + 10.0 } else { 0.0 };
                            if let Some(image) = &r.image {
                                let tb = [x, (cy - ROW_THUMB / 2.0).round(), ROW_THUMB, ROW_THUMB];
                                picture(&mut ops, image, tb, if r.disabled { 0.45 } else { 1.0 }, t.fill, t.text);
                            } else if let Some(icon) = &r.icon {
                                ops.push(Op::Icon([x, (cy - ROW_ICON / 2.0).round(), ROW_ICON, ROW_ICON], icon.clone(), if r.disabled { dim_ink } else { t.text }));
                            } else if let Some(c) = r.color {
                                // A thin rim keeps a dot of the fill color in view.
                                let c = if r.disabled { mix(t.fill, c, 0.5) } else { c };
                                let (dx, dy) = (x + ROW_ICON / 2.0, cy.round());
                                ops.push(Op::Disc(dx, dy, DOT / 2.0, readable(c, t, DOT_CONTRAST)));
                                ops.push(Op::Disc(dx, dy, DOT / 2.0 - 1.0, c));
                            }
                            if lead {
                                x += lead_w + 8.0;
                            }
                            let mut right = x0 + cw - ROW_PAD;
                            if !r.badge.is_empty() {
                                let (l, bw, bh) = self.line(&f.small, &r.badge, 160.0, false);
                                let pw = (bw + 14.0).round();
                                let (px, py) = (right - pw, (cy - BADGE_H / 2.0).round());
                                ops.push(Op::Fill([px, py, pw, BADGE_H], BADGE_H / 2.0, if sel { mix(t.fill, t.selection, if dark { 0.32 } else { 0.16 }) } else { soft(0.07) }, 1.0));
                                ops.push(Op::Text(px + 7.0, (py + (BADGE_H - bh) / 2.0).round(), l, t.text));
                                right = px - 10.0;
                            }
                            let (tl, _, tlh) = self.line(&f.normal, &r.title, right - x, false);
                            let ink = if r.disabled { dim_ink } else { t.title };
                            if r.detail.is_empty() {
                                ops.push(Op::Text(x, (cy - tlh / 2.0).round(), tl, ink));
                            } else {
                                let (dl, _, dlh) = self.line(&f.small, &r.detail, right - x, false);
                                let ty = (cy - (tlh + 1.0 + dlh) / 2.0).round();
                                ops.push(Op::Text(x, ty, tl, ink));
                                ops.push(Op::Text(x, ty + (tlh + 1.0).round(), dl, if r.disabled { dim_ink } else { t.text }));
                            }
                            if !r.disabled {
                                hits.push(((Part::Row, n, i), [x0, y, cw, rh + ROW_GAP]));
                            }
                            if focus && (*selected == Some(i) || selected.is_none_or(|s| s < first || s >= first + vis) && i == first) {
                                ring = Some((b, ROW_RADIUS, 0.0, t.selection));
                                focus_span = Some((if i == first { item_y } else { y }, y + rh));
                            }
                            y += rh + ROW_GAP;
                        }
                        y -= ROW_GAP;
                        if rows.len() > vis {
                            // A thin scroll bar in the right padding.
                            let lh = y - top;
                            let (bh, by) = (lh * vis as f64 / rows.len() as f64, top + lh * first as f64 / rows.len() as f64);
                            ops.push(Op::Fill([x0 + cw + 6.0, by.round(), 3.0, bh.round()], 1.5, mix(t.fill, t.text, 0.3), 1.0));
                        }
                    }
                    Item::Chips { options, selected } if options.iter().any(|o| o.node.is_some() || o.image.is_some()) => {
                        // Tiles of the same width in rows: the drawing of the card, the label under it.
                        let tw = options
                            .iter()
                            .map(|o| (self.line(&f.small_bold, &o.label, cw, false).1 + 12.0).round())
                            .fold(TILE_W, f64::max)
                            .min(cw);
                        let per = (((cw + TILE_GAP) / (tw + TILE_GAP)).floor() as usize).max(1);
                        let lh = self.line(&f.small, "Ag", cw, false).2;
                        let th = TILE_H + TILE_LABEL_GAP + lh;
                        for (k, o) in options.iter().enumerate() {
                            let (bx, by) = (x0 + (k % per) as f64 * (tw + TILE_GAP), y + (k / per) as f64 * (th + TILE_ROW_GAP));
                            let b = [bx, by, tw, TILE_H];
                            let sel = *selected == Some(k);
                            let hov = on(Part::Chip, k) && !o.disabled;
                            let a = if o.disabled { 0.45 } else { 1.0 };
                            if let Some(image) = &o.image {
                                let m = TILE_MARGIN;
                                picture(&mut ops, image, [bx + m, by + m, tw - 2.0 * m, TILE_H - 2.0 * m], a, t.fill, t.text);
                            } else if let Some(img) = o.node.as_ref().and_then(|sm| self.sample(sm, tw, TILE_H, TILE_MARGIN, false)) {
                                ops.push(Op::Image(b, TILE_R, img, a));
                            }
                            let edge = if sel {
                                t.selection
                            } else if hov {
                                mix(t.border, t.text, 0.5)
                            } else {
                                mix(t.fill, t.border, 0.85)
                            };
                            ops.push(Op::Stroke(b, TILE_R, edge, if sel { 2.0 } else { 1.0 }));
                            let (l, lw, _) = self.line(if sel { &f.small_bold } else { &f.small }, &o.label, tw, false);
                            let ink = if o.disabled { dim_ink } else if sel || hov { t.title } else { t.text };
                            ops.push(Op::Text(bx + ((tw - lw) / 2.0).round().max(0.0), by + TILE_H + TILE_LABEL_GAP, l, ink));
                            if !o.disabled {
                                hits.push(((Part::Chip, n, k), [bx, by, tw, th]));
                            }
                            if focus && (sel || selected.is_none() && k == 0) {
                                ring = Some((b, TILE_R, RING_GAP, t.selection));
                            }
                        }
                        let rows = options.len().div_ceil(per) as f64;
                        y += rows * th + (rows - 1.0) * TILE_ROW_GAP;
                    }
                    Item::Chips { options, selected } => {
                        let track = soft(if dark { 0.07 } else { 0.05 });
                        // A dot or an icon before the label takes SWATCH + SEG_DOT_GAP; a swatch or
                        // an icon with no label is a square segment.
                        let segs: Vec<_> = options.iter().map(|o| {
                            let (l, lw, lh) = self.line(&f.normal, &o.label, cw - 2.0 * (TRACK_PAD + SEG_PAD), false);
                            let w = match (o.color.is_some() || o.icon.is_some(), o.label.is_empty()) {
                                (true, true) => SEG_H + 6.0,
                                (true, false) => lw + 2.0 * SEG_PAD - 2.0 + SWATCH + SEG_DOT_GAP,
                                _ => lw + 2.0 * SEG_PAD,
                            };
                            (l, w.round(), lh)
                        }).collect();
                        // Lines: as many segments as fit in the width.
                        let mut i = 0;
                        while i < segs.len() {
                            let mut end = i;
                            let mut lw = 2.0 * TRACK_PAD - SEG_GAP;
                            while end < segs.len() && (end == i || lw + SEG_GAP + segs[end].1 <= cw) {
                                lw += SEG_GAP + segs[end].1;
                                end += 1;
                            }
                            let th = SEG_H + 2.0 * TRACK_PAD;
                            ops.push(Op::Fill([x0, y, lw.min(cw), th], ROW_RADIUS, track, 1.0));
                            let mut x = x0 + TRACK_PAD;
                            for k in i..end {
                                let (l, sw, slh) = &segs[k];
                                let b = [x, y + TRACK_PAD, *sw, SEG_H];
                                let o = &options[k];
                                let sel = *selected == Some(k);
                                if sel {
                                    ops.push(Op::Shade(b, 6.0));
                                    ops.push(Op::Fill(b, 6.0, if dark { soft(0.16) } else { t.fill }, 1.0));
                                } else if on(Part::Chip, k) && !o.disabled {
                                    ops.push(Op::Fill(b, 6.0, mix(track, t.title, 0.07), 1.0));
                                }
                                let ink = if o.disabled { dim_ink } else if sel { t.title } else { t.text };
                                let mut tx = x + SEG_PAD;
                                if let Some(c) = o.color {
                                    // The dot of a row, larger, with the same rim.
                                    let c = if o.disabled { mix(t.fill, c, 0.5) } else { c };
                                    let dx = if o.label.is_empty() { x + sw / 2.0 } else { x + SEG_PAD - 2.0 + SWATCH / 2.0 };
                                    let dy = (y + TRACK_PAD + SEG_H / 2.0).round();
                                    ops.push(Op::Disc(dx, dy, SWATCH / 2.0, readable(c, t, DOT_CONTRAST)));
                                    ops.push(Op::Disc(dx, dy, SWATCH / 2.0 - 1.0, c));
                                    tx = x + SEG_PAD - 2.0 + SWATCH + SEG_DOT_GAP;
                                } else if let Some(icon) = &o.icon {
                                    let ix = if o.label.is_empty() { x + ((sw - SEG_ICON) / 2.0).round() } else { x + SEG_PAD - 2.0 };
                                    let iy = (y + TRACK_PAD + (SEG_H - SEG_ICON) / 2.0).round();
                                    ops.push(Op::Icon([ix, iy, SEG_ICON, SEG_ICON], icon.clone(), ink));
                                    tx = x + SEG_PAD - 2.0 + SWATCH + SEG_DOT_GAP;
                                }
                                ops.push(Op::Text(tx, (y + TRACK_PAD + (SEG_H - slh) / 2.0).round(), l.clone(), ink));
                                if !o.disabled {
                                    hits.push(((Part::Chip, n, k), b));
                                }
                                if focus && (sel || selected.is_none() && k == 0) {
                                    ring = Some((b, 6.0, 0.0, t.selection));
                                }
                                x += sw + SEG_GAP;
                            }
                            y += th + 6.0;
                            i = end;
                        }
                        y -= 6.0;
                    }
                    Item::Toggle { label, detail, on: state } => {
                        let tw = cw - SWITCH_W - 16.0;
                        let (l, _, lh) = self.line(&f.normal, label, tw, true);
                        let mut h = lh.max(SWITCH_H);
                        ops.push(Op::Text(x0, y + ((h - lh) / 2.0).round(), l, t.title));
                        if !detail.is_empty() {
                            let (d, _, dh) = self.line(&f.small, detail, tw, true);
                            ops.push(Op::Text(x0, (y + h + 2.0).round(), d, t.text));
                            h = (h + 2.0 + dh).round();
                        }
                        let hov = on(Part::Toggle, 0);
                        let sb = [x0 + cw - SWITCH_W, y + ((lh.max(SWITCH_H) - SWITCH_H) / 2.0).round(), SWITCH_W, SWITCH_H];
                        let track = match (*state, hov) {
                            (true, false) => t.selection,
                            (true, true) => mix(t.selection, t.title, 0.15),
                            (false, false) => mix(t.fill, t.text, if dark { 0.35 } else { 0.28 }),
                            (false, true) => mix(t.fill, t.text, if dark { 0.45 } else { 0.4 }),
                        };
                        ops.push(Op::Fill(sb, SWITCH_H / 2.0, track, 1.0));
                        let kx = if *state { sb[0] + SWITCH_W - SWITCH_H / 2.0 } else { sb[0] + SWITCH_H / 2.0 };
                        ops.push(Op::Disc(kx, sb[1] + SWITCH_H / 2.0, SWITCH_H / 2.0 - 2.0, 0xffffff));
                        hits.push(((Part::Toggle, n, 0), [x0, y, cw, h]));
                        if focus {
                            ring = Some((sb, SWITCH_H / 2.0, RING_GAP, t.selection));
                        }
                        y += h;
                    }
                    Item::Text { text, face } => {
                        if *face == Face::Code {
                            let all: Vec<&str> = text.lines().collect();
                            let mut shown = all.iter().take(CODE_LINES).copied().collect::<Vec<_>>().join("\n");
                            if all.len() > CODE_LINES {
                                shown.push_str(" \u{2026}");
                            }
                            let l = new_layout(&self.pango, &f.mono, cw - 2.0 * CODE_PAD_X);
                            l.set_ellipsize(pango::EllipsizeMode::End);
                            l.set_text(&shown);
                            let lh = units(l.size().1);
                            let h = (lh + 2.0 * CODE_PAD_Y).round();
                            ops.push(Op::Fill([x0, y, cw, h], ROW_RADIUS, soft(if dark { 0.05 } else { 0.035 }), 1.0));
                            ops.push(Op::Stroke([x0, y, cw, h], ROW_RADIUS, mix(t.fill, t.border, 0.7), 1.0));
                            ops.push(Op::Text(x0 + CODE_PAD_X, y + CODE_PAD_Y, l, t.title));
                            y += h;
                        } else {
                            let (l, _, lh) = self.line(&f.normal, text, cw, true);
                            ops.push(Op::Text(x0, y, l, if *face == Face::Dim { t.text } else { t.title }));
                            y = (y + lh).round();
                        }
                    }
                    Item::Field { label, value, placeholder, detail, caret, error } => {
                        if !label.is_empty() {
                            let (l, _, lh) = self.line(&f.normal, label, cw, false);
                            ops.push(Op::Text(x0, y, l, t.title));
                            y = (y + lh + 6.0).round();
                        }
                        let b = [x0, y, cw, FIELD_H];
                        let hov = on(Part::Field, 0);
                        ops.push(Op::Fill(b, ROW_RADIUS, if dark { soft(0.04) } else { t.fill }, 1.0));
                        let edge = if !error.is_empty() {
                            danger(t)
                        } else if hov {
                            mix(t.border, t.text, 0.45)
                        } else {
                            t.border
                        };
                        ops.push(Op::Stroke(b, ROW_RADIUS, edge, 1.0));
                        let (ix, iw) = (x0 + FIELD_PAD, cw - 2.0 * FIELD_PAD);
                        let clip = [ix - 2.0, y + 1.0, iw + 4.0, FIELD_H - 2.0];
                        match caret {
                            // During an edit: the whole line, moved left so that the caret shows.
                            Some(c) => {
                                let l = new_layout(&self.pango, &f.normal, 1.0);
                                l.set_width(-1);
                                l.set_single_paragraph_mode(true);
                                l.set_text(value);
                                let byte = value.char_indices().nth(*c).map_or(value.len(), |(b, _)| b);
                                let cx = units(l.index_to_pos(byte as i32).x());
                                let lh = units(l.size().1);
                                let dx = (cx + CARET_W - iw).max(0.0).round();
                                let ty = (y + (FIELD_H - lh) / 2.0).round();
                                if value.is_empty() && !placeholder.is_empty() {
                                    let (p, _, _) = self.line(&f.normal, placeholder, iw, false);
                                    ops.push(Op::Text(ix, ty, p, dim_ink));
                                }
                                ops.push(Op::Clip(clip, ix - dx, ty, l, t.title));
                                ops.push(Op::Fill([ix + cx - dx, ty, CARET_W, lh], 0.0, t.title, 1.0));
                            }
                            None => {
                                let (text, ink) = if value.is_empty() { (placeholder, dim_ink) } else { (value, t.title) };
                                let (l, _, lh) = self.line(&f.normal, text, iw, false);
                                ops.push(Op::Text(ix, (y + (FIELD_H - lh) / 2.0).round(), l, ink));
                            }
                        }
                        hits.push(((Part::Field, n, 0), b));
                        if focus {
                            ring = Some((b, ROW_RADIUS, 0.0, if error.is_empty() { t.selection } else { edge }));
                        }
                        y += FIELD_H;
                        let (note, ink) = if error.is_empty() { (detail, t.text) } else { (error, edge) };
                        if !note.is_empty() {
                            let (d, _, dh) = self.line(&f.small, note, cw, true);
                            ops.push(Op::Text(x0, y + 4.0, d, ink));
                            y = (y + 4.0 + dh).round();
                        }
                    }
                    Item::Preview { sample, height } => {
                        let b = [x0, y, cw, *height];
                        if let Some(img) = self.sample(sample, cw, *height, PREVIEW_MARGIN, true) {
                            ops.push(Op::Image(b, ROW_RADIUS, img, 1.0));
                        }
                        ops.push(Op::Stroke(b, ROW_RADIUS, mix(t.fill, t.border, 0.85), 1.0));
                        y += height;
                    }
                    Item::Buttons { buttons } => {
                        // Small buttons in rows, as many in a row as fit in the width.
                        let mut x = x0;
                        for (k, b) in buttons.iter().enumerate() {
                            let (l, lw, lh) = self.line(&f.normal, &b.label, cw, false);
                            let hint = (!b.hint.is_empty()).then(|| self.line(&f.small, &b.hint, 80.0, false));
                            let hw = hint.as_ref().map_or(0.0, |h| h.1 + 6.0);
                            let iw = if b.icon.is_some() { SEG_ICON + 6.0 } else { 0.0 };
                            let bw = (iw + lw + hw + 2.0 * ITEM_BUTTON_PAD).round().min(cw);
                            if k > 0 && x + bw > x0 + cw {
                                x = x0;
                                y += ITEM_BUTTON_H + 6.0;
                            }
                            let bb = [x, y, bw, ITEM_BUTTON_H];
                            let hov = on(Part::Action, k) && !b.disabled;
                            if hov {
                                ops.push(Op::Fill(bb, ROW_RADIUS, soft(0.06), 1.0));
                            }
                            ops.push(Op::Stroke(bb, ROW_RADIUS, if b.disabled { mix(t.fill, t.border, 0.6) } else { t.border }, 1.0));
                            let ink = if b.disabled { dim_ink } else { t.title };
                            let mut tx = x + ITEM_BUTTON_PAD;
                            if let Some(icon) = &b.icon {
                                ops.push(Op::Icon([tx, (y + (ITEM_BUTTON_H - SEG_ICON) / 2.0).round(), SEG_ICON, SEG_ICON], icon.clone(), ink));
                                tx += iw;
                            }
                            ops.push(Op::Text(tx, (y + (ITEM_BUTTON_H - lh) / 2.0).round(), l, ink));
                            if let Some((hl, _, hh)) = hint {
                                ops.push(Op::Text(tx + lw + 6.0, (y + (ITEM_BUTTON_H - hh) / 2.0).round(), hl, mix(t.fill, t.text, 0.75)));
                            }
                            if !b.disabled {
                                hits.push(((Part::Action, n, k), bb));
                            }
                            x += bw + BUTTON_GAP;
                        }
                        y += ITEM_BUTTON_H;
                    }
                    Item::Calendar { title, names, days } => {
                        let dw = cw / 7.0;
                        // The previous and the next month at the sides, the month title between them.
                        let side = CAL_HEAD_H - 4.0;
                        for (k, (glyph, bx)) in [("\u{2039}", x0), ("\u{203a}", x0 + cw - side)].into_iter().enumerate() {
                            let b = [bx, y + 2.0, side, side];
                            if on(Part::Nav, k) {
                                ops.push(Op::Fill(b, ROW_RADIUS, soft(0.06), 1.0));
                            }
                            let (l, lw, lh) = self.line(&f.title, glyph, side, false);
                            ops.push(Op::Text(bx + ((side - lw) / 2.0).round(), b[1] + ((side - lh) / 2.0).round(), l, t.title));
                            hits.push(((Part::Nav, n, k), b));
                        }
                        let (l, lw, lh) = self.line(&f.bold, title, cw - 2.0 * side, false);
                        ops.push(Op::Text(x0 + ((cw - lw) / 2.0).round(), y + ((CAL_HEAD_H - lh) / 2.0).round(), l, t.title));
                        y += CAL_HEAD_H;
                        for (c, name) in names.iter().enumerate() {
                            let (l, lw, lh) = self.line(&f.small, name, dw, false);
                            ops.push(Op::Text((x0 + c as f64 * dw + (dw - lw) / 2.0).round(), y + ((CAL_NAMES_H - lh) / 2.0).round(), l, t.text));
                        }
                        y += CAL_NAMES_H;
                        let d = CAL_DAY.min(dw - 2.0).floor();
                        let r = d / 2.0;
                        for (i, day) in days.iter().enumerate() {
                            let (cx, cy) = (x0 + (i % 7) as f64 * dw, y + (i / 7) as f64 * CAL_ROW_H);
                            let b = [(cx + (dw - d) / 2.0).round(), (cy + (CAL_ROW_H - d) / 2.0).round(), d, d];
                            // The hover of a day has the look of the hover of a tile.
                            let hov = on(Part::Day, i);
                            if day.selected {
                                let fill = if hov { mix(t.selection, if dark { 0xffffff } else { 0x000000 }, 0.1) } else { t.selection };
                                ops.push(Op::Fill(b, r, fill, 1.0));
                            } else if hov {
                                ops.push(Op::Stroke(b, r, mix(t.border, t.text, 0.5), 1.0));
                            }
                            let on_sel = on_color(t.selection);
                            if day.today {
                                // On the disc of the selected day, the ring is inside it in the ink of the disc.
                                let (rb, ink) = if day.selected { ([b[0] + 2.5, b[1] + 2.5, d - 5.0, d - 5.0], on_sel) } else { (b, t.selection) };
                                ops.push(Op::Stroke(rb, rb[2] / 2.0, ink, 1.5));
                            }
                            let ink = if day.selected { on_sel } else if day.out { dim_ink } else { t.title };
                            let (l, lw, lh) = self.line(if day.today { &f.small_bold } else { &f.small }, &day.label, dw, false);
                            ops.push(Op::Text(b[0] + ((d - lw) / 2.0).round(), b[1] + ((d - lh) / 2.0).round(), l, ink));
                            if day.mark {
                                let c = if day.selected { on_sel } else if day.out { dim_ink } else { t.selection };
                                ops.push(Op::Disc(b[0] + r, b[1] + d - 4.0, 1.75, c));
                            }
                            hits.push(((Part::Day, n, i), [cx, cy, dw, CAL_ROW_H]));
                            if focus && day.selected {
                                ring = Some((b, r, RING_GAP, t.selection));
                            }
                        }
                        let gh = (days.len().div_ceil(7)) as f64 * CAL_ROW_H;
                        if focus && !days.iter().any(|d| d.selected) {
                            ring = Some(([x0, y, cw, gh], ROW_RADIUS, 0.0, t.selection));
                        }
                        y += gh;
                    }
                    Item::Keys { rows } => {
                        let caps: Vec<_> = rows.iter().map(|(k, _)| self.line(&f.mono, k, 200.0, false)).collect();
                        let col = caps.iter().map(|c| (c.1 + 2.0 * KEY_PAD).round()).fold(KEY_H, f64::max);
                        for ((cap, cw_, chh), (_, d)) in caps.into_iter().zip(rows) {
                            let kw = (cw_ + 2.0 * KEY_PAD).round().max(KEY_H);
                            let ky = y + ((KEY_ROW_H - KEY_H) / 2.0).round();
                            ops.push(Op::Fill([x0, ky, kw, KEY_H], 5.0, soft(if dark { 0.08 } else { 0.045 }), 1.0));
                            ops.push(Op::Stroke([x0, ky, kw, KEY_H], 5.0, mix(t.fill, t.border, if dark { 0.9 } else { 0.8 }), 1.0));
                            ops.push(Op::Text(x0 + ((kw - cw_) / 2.0).round(), ky + ((KEY_H - chh) / 2.0).round(), cap, t.title));
                            let (dl, _, dh) = self.line(&f.normal, d, cw - col - 12.0, false);
                            ops.push(Op::Text(x0 + col + 12.0, y + ((KEY_ROW_H - dh) / 2.0).round(), dl, t.text));
                            y += KEY_ROW_H;
                        }
                    }
                }
                if focus && !matches!(item, Item::Choice { .. }) {
                    focus_span = Some((item_y, y));
                }
                n += 1;
            }
            cols[c] = (x0, cw, y, true);
        }
        let mut y = cols.iter().map(|c| c.2).fold(y, f64::max);
        // The focus ring: on the edge of a row or a segment (inside it), GAP out of a switch.
        if let Some((b, r, gap, c)) = ring {
            let o = if gap > 0.0 { gap + RING_W } else { 0.0 };
            ops.push(Op::Stroke([b[0] - o, b[1] - o, b[2] + 2.0 * o, b[3] + 2.0 * o], r + o, c, RING_W));
        }
        y += BOTTOM_GAP;
        let (body_ops, body_hits) = (ops0..ops.len(), hits0..hits.len());
        let bottom = y;
        let mut h = y;
        if !p.buttons.is_empty() || !p.footer.is_empty() {
            ops.push(Op::Fill([0.0, y, w, 1.0], 0.0, mix(t.fill, t.border, 0.7), 1.0));
            let by = y + ((FOOT_H - BUTTON_H) / 2.0).round();
            let mut x = w - PAD;
            for (k, b) in p.buttons.iter().enumerate().rev() {
                let (l, lw, lh) = self.line(&f.bold, &b.label, 240.0, false);
                let hint = (!b.hint.is_empty()).then(|| self.line(&f.small, &b.hint, 80.0, false));
                let hw = hint.as_ref().map_or(0.0, |h| h.1 + 6.0);
                let bw = (lw + hw + 2.0 * BUTTON_PAD).round();
                x -= bw;
                let bb = [x, by, bw, BUTTON_H];
                let hov = hover == Some((Part::Button, k, 0));
                let ink = if b.primary {
                    let fill = if hov { mix(t.selection, if dark { 0xffffff } else { 0x000000 }, 0.1) } else { t.selection };
                    ops.push(Op::Fill(bb, ROW_RADIUS, fill, 1.0));
                    on_color(t.selection)
                } else {
                    if hov {
                        ops.push(Op::Fill(bb, ROW_RADIUS, soft(0.06), 1.0));
                    }
                    ops.push(Op::Stroke(bb, ROW_RADIUS, t.border, 1.0));
                    t.title
                };
                ops.push(Op::Text(x + BUTTON_PAD, by + ((BUTTON_H - lh) / 2.0).round(), l, ink));
                if let Some((hl, _, hh)) = hint {
                    let hint_ink = if b.primary { mix(t.selection, ink, 0.7) } else { mix(t.fill, t.text, 0.75) };
                    ops.push(Op::Text(x + BUTTON_PAD + lw + 6.0, by + ((BUTTON_H - hh) / 2.0).round(), hl, hint_ink));
                }
                hits.push(((Part::Button, k, 0), bb));
                x -= BUTTON_GAP;
            }
            if !p.footer.is_empty() {
                let (l, _, lh) = self.line(&f.small, &p.footer, (x - PAD - 8.0).max(1.0), false);
                ops.push(Op::Text(PAD, y + ((FOOT_H - lh) / 2.0).round(), l, t.text));
            }
            h += FOOT_H;
        }
        let focus = focus_span.map(|(a, b)| (a - top, b - top));
        List { w, h: h.round(), ops, hits, top, bottom, body_ops, body_hits, focus }
    }

    /// The scrim opacity of this frame: 0 without a centered panel.
    pub(super) fn scrim(&self) -> f64 {
        match &self.chrome.panel {
            Some(p) if p.anchor.is_none() => self.chrome.alpha * if tone::dark(self.theme.background) { SCRIM_DARK } else { SCRIM_LIGHT },
            _ => 0.0,
        }
    }

    /// The height in logical pixels of the body of LIST in view on a canvas HEIGHT pixels
    /// high: all the body, or the room that the margins, the header and the footer leave
    /// (MIN_BODY at least).
    fn body_view(&self, list: &List, height: f64, anchored: bool) -> f64 {
        let body = list.bottom - list.top;
        let margin = if anchored { MARGIN } else { CENTER_MARGIN };
        let room = height / self.pixel_scale - 2.0 * margin - (list.h - body);
        body.min(room.round().max(body.min(MIN_BODY)))
    }

    /// The pixels per logical pixel of the panel on a canvas WIDTH pixels wide: the pixel
    /// scale of the board, or less when the panel and its margins are wider than the canvas
    /// (half of it at least). A panel that is too wide shows smaller, not cut.
    fn panel_scale(&self, width: f64) -> f64 {
        let s = self.pixel_scale;
        let Some(p) = self.chrome.panel.as_ref() else { return s };
        let m = if p.anchor.is_some() { MARGIN } else { CENTER_MARGIN };
        let fit = (width / s - 2.0 * m) / p.logical_width();
        if fit >= 1.0 { s } else { s * fit.max(0.5) }
    }

    /// Calls F with the pixel scale of the panel on a canvas WIDTH pixels wide (see
    /// `panel_scale`), then sets the pixel scale of the board back.
    fn at_panel_scale<T>(&mut self, width: f64, f: impl FnOnce(&mut Self) -> T) -> T {
        let s = self.pixel_scale;
        self.pixel_scale = self.panel_scale(width);
        let out = f(self);
        self.pixel_scale = s;
        out
    }

    /// The panel on a canvas of WIDTH x HEIGHT pixels. None without a panel, at opacity 0,
    /// or with an anchor node that is unknown or out of view.
    fn panel_place(&mut self, width: f64, height: f64, view: View) -> Option<Placed> {
        if self.chrome.alpha <= 0.0 {
            return None;
        }
        let list = self.panel_list()?;
        let s = self.pixel_scale;
        let anchored = self.chrome.panel.as_ref()?.anchor.is_some();
        let bv = self.body_view(&list, height, anchored);
        let body = list.bottom - list.top;
        // On whole pixels: the text of the body keeps its glyph pixels.
        let scroll = (self.chrome.scroll.clamp(0.0, body - bv) * s).round() / s;
        let (w, h) = ((list.w * s).round(), ((list.h - body + bv) * s).round());
        let m = if anchored { MARGIN } else { CENTER_MARGIN } * s;
        let (x, y) = match &self.chrome.panel.as_ref()?.anchor {
            None => ((width - w) / 2.0, ((height - h) / 2.0).max(m.min(height - h))),
            Some(id) => {
                let n = self.node(id)?;
                let z = view.zoom;
                let (nx0, ny0) = ((n.x - view.x) * z, (n.y - view.y) * z);
                let (nx1, ny1) = (nx0 + n.w * z, ny0 + n.h * z);
                if nx1 < 0.0 || nx0 > width || ny1 < 0.0 || ny0 > height {
                    return None;
                }
                let gap = ANCHOR_GAP * s;
                let fit = |lo: f64, hi: f64, v: f64| if hi - lo > 0.0 { v.clamp(lo, hi) } else { lo.max(0.0) };
                let x = fit(m, width - m - w, (nx0 + nx1 - w) / 2.0);
                if ny0 - gap - h >= m {
                    (x, ny0 - gap - h)
                } else if ny1 + gap + h <= height - m {
                    (x, ny1 + gap)
                } else {
                    // No room above or below: at the right of the node, else at its left.
                    let y = fit(m, height - m - h, (ny0 + ny1 - h) / 2.0);
                    let side = if nx1 + gap + w <= width - m { nx1 + gap } else if nx0 - gap - w >= m { nx0 - gap - w } else { x };
                    (side, y)
                }
            }
        };
        let rise = (self.chrome.rise * s).round();
        Some(Placed { b: [x.round(), y.round() + rise, w, h], list, view: bv, scroll })
    }

    /// The body of the panel for the client: the height in view, the content height and the
    /// span of the focused item from the body top, in logical pixels, on the canvas of the
    /// last frame. None without a panel or before the first frame.
    pub fn panel_body(&mut self) -> Option<(f64, f64, Option<(f64, f64)>)> {
        let height = self.chrome.canvas.1;
        if height <= 0.0 {
            return None;
        }
        self.at_panel_scale(self.chrome.canvas.0, |me| {
            let list = me.panel_list()?;
            let anchored = me.chrome.panel.as_ref()?.anchor.is_some();
            Some((me.body_view(&list, height, anchored), list.bottom - list.top, list.focus))
        })
    }

    /// Draws the scrim and the panel in pixels, and keeps its map. CR has the identity matrix.
    pub(super) fn draw_panel(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        self.chrome.panel_map = None;
        self.chrome.canvas = (width, height);
        self.at_panel_scale(width, |me| me.draw_panel_scaled(cr, width, height, view))
    }

    /// The part of `draw_panel` at the pixel scale of the panel.
    fn draw_panel_scaled(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        let scrim = self.scrim();
        if scrim > 0.0 {
            // A fill of whole pixels: the clip to the region of a partial frame keeps its pixels.
            cr.save()?;
            self.clip_to_region(cr);
            cr.rectangle(0.0, 0.0, width, height);
            rgba(cr, 0x000000, scrim);
            cr.fill()?;
            cr.restore()?;
        }
        let Some(Placed { b: [x, y, w, h], list, view: bv, scroll }) = self.panel_place(width, height, view) else { return Ok(()) };
        let s = self.pixel_scale;
        let at = |v: f64, o: f64| o + v * s;
        let z = view.zoom;
        // The body shows from TOP to END; the footer moves up by the body part out of view.
        let (top, end) = (list.top, list.top + bv);
        let lift = list.bottom - end;
        let world = |[bx, by, bw, bh]: [f64; 4]| [at(bx, x) / z + view.x, at(by, y) / z + view.y, (at(bx, x) + bw * s) / z + view.x, (at(by, y) + bh * s) / z + view.y];
        let hits = list
            .hits
            .iter()
            .enumerate()
            .filter_map(|(k, (spot, b))| {
                let mut b = *b;
                if list.body_hits.contains(&k) {
                    // Only the part in view of the body.
                    let (b0, b1) = ((b[1] - scroll).max(top), (b[1] + b[3] - scroll).min(end));
                    if b1 <= b0 {
                        return None;
                    }
                    (b[1], b[3]) = (b0, b1 - b0);
                } else if k >= list.body_hits.end {
                    b[1] -= lift;
                }
                Some((*spot, world(b)))
            })
            .collect();
        self.chrome.panel_map = Some((world([0.0, 0.0, list.w, h / s]), hits));
        // A partial frame out of the panel and its shadow does not draw it.
        let m = SHADOW_PX * s;
        if !self.in_region([x - m, y - m, x + w + m, y + h + m]) {
            return Ok(());
        }
        let t = self.theme.clone();
        let alpha = self.chrome.alpha.min(1.0);
        if alpha < 1.0 {
            cr.push_group();
        }
        let k = if tone::dark(t.background) { 2.5 } else { 1.0 };
        let r = RADIUS * s;
        let frame = self.frame;
        self.halo(r.round(), 3)?.draw(cr, [x, y, x + w, y + h], frame, 1.0)?;
        let lw = s.round().max(1.0);
        rounded(cr, x + lw / 2.0, y + lw / 2.0, w - lw, h - lw, r - lw / 2.0);
        rgb(cr, t.fill);
        cr.fill_preserve()?;
        rgba(cr, t.border, if tone::dark(t.background) { 1.0 } else { 0.8 });
        cr.set_line_width(lw);
        cr.stroke()?;
        draw_ops(cr, &list.ops[..list.body_ops.start], x, y, s, k)?;
        draw_ops(cr, &list.ops[list.body_ops.end..], x, y - lift * s, s, k)?;
        // The body: in its part of the panel (in the border), SCROLL logical pixels up.
        cr.save()?;
        let (y0, y1) = (y + (top * s).round(), y + (end * s).round());
        cr.rectangle(x, y0, w, y1 - y0);
        cr.clip();
        rounded(cr, x + lw, y + lw, w - 2.0 * lw, h - 2.0 * lw, r - lw);
        cr.clip();
        draw_ops(cr, &list.ops[list.body_ops.clone()], x, y - scroll * s, s, k)?;
        let max = list.bottom - list.top - bv;
        if max > 0.0 {
            // A soft fade at an edge with more content past it, stronger as that content grows
            // to FADE logical pixels, and the scroll bar.
            let f = |c: u32, sh: u32| ((c >> sh) & 0xff) as f64 / 255.0;
            let (cr_, cg, cb) = (f(t.fill, 16), f(t.fill, 8), f(t.fill, 0));
            for (edge, dir, a) in [(y0, 1.0, scroll / FADE), (y1, -1.0, (max - scroll) / FADE)] {
                let a = a.min(1.0);
                if a <= 0.0 {
                    continue;
                }
                let g = cairo::LinearGradient::new(0.0, edge, 0.0, edge + dir * FADE * s);
                g.add_color_stop_rgba(0.0, cr_, cg, cb, a);
                g.add_color_stop_rgba(0.5, cr_, cg, cb, a * 0.6);
                g.add_color_stop_rgba(1.0, cr_, cg, cb, 0.0);
                cr.set_source(&g)?;
                cr.rectangle(x, if dir > 0.0 { edge } else { edge - FADE * s }, w, FADE * s);
                cr.fill()?;
            }
            // A line below the header while the body is not at its top, as above the footer.
            if scroll > 0.0 {
                cr.rectangle(x, y0, w, lw);
                rgba(cr, mix(t.fill, t.border, 0.7), (scroll / FADE).min(1.0));
                cr.fill()?;
            }
            let bar = self.chrome.bar.min(1.0);
            if bar > 0.0 {
                let track = bv - 2.0 * BAR_END;
                let len = (track * bv / (bv + max)).max(BAR_MIN).min(track);
                let pos = top + BAR_END + (track - len) * scroll / max;
                rounded(cr, at(list.w - BAR_SIDE - BAR_W, x), at(pos, y), BAR_W * s, len * s, BAR_W / 2.0 * s);
                rgba(cr, mix(t.fill, t.text, 0.7), bar * 0.75);
                cr.fill()?;
            }
        }
        cr.restore()?;
        if alpha < 1.0 {
            cr.pop_group_to_source()?;
            cr.paint_with_alpha(alpha)?;
        }
        Ok(())
    }

    /// The panel of the last frame at the world point X, Y: Some(Some(SPOT)) on the panel,
    /// Some(None) out of it, None when the last frame drew no panel.
    pub fn panel_hit(&self, x: f64, y: f64) -> Option<Option<Spot>> {
        let (b, hits) = self.chrome.panel_map.as_ref()?;
        let on = |[x0, y0, x1, y1]: [f64; 4]| x0 <= x && x < x1 && y0 <= y && y < y1;
        if !on(*b) {
            return Some(None);
        }
        Some(Some(hits.iter().find(|h| on(h.1)).map_or((Part::Body, 0, 0), |h| h.0)))
    }

    /// The world box [X0 Y0 X1 Y1] of the panel part SPOT in the last frame, or None.
    pub(super) fn panel_part(&self, spot: Spot) -> Option<[f64; 4]> {
        self.chrome.panel_map.as_ref()?.1.iter().find(|h| h.0 == spot).map(|h| h.1)
    }

    /// The title pill of the last frame contains the world point X, Y.
    pub fn title_hit(&self, x: f64, y: f64) -> bool {
        self.chrome.title_map.is_some_and(|[x0, y0, x1, y1]| x0 <= x && x <= x1 && y0 <= y && y <= y1)
    }

    /// The title pill box [X Y W H] in pixels and its parts: the icon box, the title and
    /// subtitle layouts with their x. None without a title or without room.
    #[allow(clippy::type_complexity)]
    fn title_place(&self, width: f64, height: f64) -> Option<([f64; 4], Option<[f64; 4]>, (pango::Layout, f64), Option<(pango::Layout, f64)>)> {
        let bt = self.chrome.title.as_ref()?;
        let s = self.pixel_scale;
        let m = PILL_MARGIN * s;
        let tb = self.toolbar_box(width, height);
        let top_row = |b: &[f64; 4]| b[1] < m + PILL_H * s;
        let x = match tb {
            Some(b) if b[0] <= m + 1.0 && top_row(&b) => b[2] + m,
            _ => m,
        };
        let right = match tb {
            Some(b) if b[0] > x && top_row(&b) => b[0] - m,
            _ => width - m,
        };
        // Logical pixels from here.
        let room = (right - x) / s;
        let lead = if bt.icon.is_some() { PILL_PAD - 2.0 + PILL_ICON + PILL_GAP } else { PILL_PAD };
        let f = self.chrome_fonts();
        let (sub, sw) = if bt.subtitle.is_empty() {
            (None, 0.0)
        } else {
            let (l, sw, _) = self.line(&f.normal, &bt.subtitle, 200.0, false);
            (Some(l), sw)
        };
        let title_w = PILL_TITLE_W.min(room - lead - PILL_PAD - if sub.is_some() { sw + PILL_GAP } else { 0.0 });
        if title_w < 24.0 {
            return None;
        }
        let (tl, tw, _) = self.line(&f.bold, &bt.title, title_w, false);
        let w = (lead + tw + if sub.is_some() { PILL_GAP + sw } else { 0.0 } + PILL_PAD) * s;
        let b = [x.round(), m.round(), w.round(), (PILL_H * s).round()];
        let icon = bt.icon.as_ref().map(|_| [b[0] + (PILL_PAD - 2.0) * s, b[1] + ((PILL_H - PILL_ICON) / 2.0 * s).round(), PILL_ICON * s, PILL_ICON * s]);
        let tx = b[0] + lead * s;
        Some((b, icon, (tl, tx), sub.map(|l| (l, tx + (tw + PILL_GAP) * s))))
    }

    /// Draws the empty hint and the title pill in pixels, and keeps the map of the pill.
    pub(super) fn draw_chrome(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        self.draw_hint(cr, width, height)?;
        self.chrome.title_map = None;
        let Some(([x, y, w, h], icon, (tl, tx), sub)) = self.title_place(width, height) else { return Ok(()) };
        let (s, t) = (self.pixel_scale, self.theme.clone());
        let bt = self.chrome.title.as_ref().unwrap();
        let lw = s.round().max(1.0);
        let k = if tone::dark(t.background) { 3.0 } else { 1.0 };
        for &(dy, spread, a) in &SHADOW {
            let (d, sp) = (dy * s, spread * s);
            rounded(cr, x - sp, y - sp + d, w + 2.0 * sp, h + 2.0 * sp, h / 2.0 + sp);
            rgba(cr, 0x000000, a * k);
            cr.fill()?;
        }
        rounded(cr, x + lw / 2.0, y + lw / 2.0, w - lw, h - lw, h / 2.0 - lw / 2.0);
        rgb(cr, if bt.hover { mix(t.fill, t.title, 0.05) } else { t.fill });
        cr.fill_preserve()?;
        rgba(cr, t.border, 0.6);
        cr.set_line_width(lw);
        cr.stroke()?;
        if let (Some(b), Some(image)) = (icon, &bt.icon) {
            image::draw(cr, &NodeImage { image: image.clone(), tint: Some(t.title), flip: false }, b)?;
        }
        let th = units(tl.size().1) * s;
        text_origin(cr, s, tx, y + (h - th) / 2.0);
        rgb(cr, t.title);
        pangocairo::functions::show_layout(cr, &tl);
        if let Some((l, sx)) = sub {
            let sh = units(l.size().1) * s;
            text_origin(cr, s, sx, y + (h - sh) / 2.0);
            rgb(cr, t.text);
            pangocairo::functions::show_layout(cr, &l);
        }
        cr.identity_matrix();
        let z = view.zoom;
        self.chrome.title_map = Some([x / z + view.x, y / z + view.y, (x + w) / z + view.x, (y + h) / z + view.y]);
        Ok(())
    }

    /// The empty hint parts in pixels: the title, the text and the keys row with their
    /// origins, and the box [X0 Y0 X1 Y1] of all. None without a hint or at opacity 0.
    #[allow(clippy::type_complexity)]
    fn hint_place(&self, width: f64, height: f64) -> Option<(Vec<(pango::Layout, f64, f64, u32)>, Vec<[f64; 4]>, [f64; 4])> {
        let hint = self.chrome.hint.as_ref().filter(|h| h.alpha > 0.0)?;
        let (s, t) = (self.pixel_scale, &self.theme);
        let f = self.chrome_fonts();
        let mut big = f.bold.clone();
        big.set_size((HINT_TITLE_PT * pango::SCALE as f64) as i32);
        let mut texts = Vec::new();
        let (tl, tw, th) = self.line(&big, &hint.title, HINT_TEXT_W + 120.0, false);
        let (bl, bw, bh) = {
            let (l, _, _) = self.line(&f.normal, &hint.text, HINT_TEXT_W, true);
            l.set_alignment(pango::Alignment::Center);
            let (w, h) = l.size();
            (l, units(w), units(h))
        };
        let caps: Vec<_> = hint.keys.iter().map(|(k, d)| (self.line(&f.mono, k, 160.0, false), self.line(&f.normal, d, 240.0, false))).collect();
        let pair_w = |c: &((pango::Layout, f64, f64), (pango::Layout, f64, f64))| (c.0 .1 + 2.0 * KEY_PAD).max(KEY_H) + 8.0 + c.1 .1;
        let keys_w = caps.iter().map(pair_w).sum::<f64>() + 20.0 * (caps.len().max(1) - 1) as f64;
        let gap_text = if hint.text.is_empty() { 0.0 } else { 8.0 };
        let gap_keys = if caps.is_empty() { 0.0 } else { 20.0 };
        let total = th + gap_text + if hint.text.is_empty() { 0.0 } else { bh } + gap_keys + if caps.is_empty() { 0.0 } else { KEY_H };
        let (cx, mut y) = (width / 2.0, (height * 0.46 - total * s / 2.0).round());
        let y0 = y;
        texts.push((tl, (cx - tw * s / 2.0).round(), y, t.title));
        y += (th + gap_text) * s;
        if !hint.text.is_empty() {
            // The layout is HINT_TEXT_W wide with centered lines: its origin is at the left.
            let lx = (cx - HINT_TEXT_W * s / 2.0).round();
            texts.push((bl, lx, y.round(), t.text));
            y += bh * s;
        }
        y += gap_keys * s;
        let mut caps_boxes = Vec::new();
        let mut x = (cx - keys_w * s / 2.0).round();
        for c in &caps {
            let ((kl, kw, kh), (dl, dw, dh)) = c;
            let cap_w = (kw + 2.0 * KEY_PAD).max(KEY_H);
            caps_boxes.push([x, y.round(), cap_w * s, KEY_H * s]);
            texts.push((kl.clone(), x + ((cap_w - kw) / 2.0 * s).round(), (y + (KEY_H - kh) / 2.0 * s).round(), t.title));
            texts.push((dl.clone(), x + (cap_w + 8.0) * s, (y + (KEY_H - dh) / 2.0 * s).round(), t.text));
            x += (cap_w + 8.0 + dw + 20.0) * s;
        }
        let half = (tw.max(bw).max(keys_w) / 2.0 + 4.0) * s;
        let b = [cx - half, y0 - 4.0 * s, cx + half, y0 + (total + 8.0) * s];
        Some((texts, caps_boxes, b))
    }

    fn draw_hint(&self, cr: &Context, width: f64, height: f64) -> Result<(), cairo::Error> {
        let Some((texts, caps, _)) = self.hint_place(width, height) else { return Ok(()) };
        let (s, t) = (self.pixel_scale, &self.theme);
        let alpha = self.chrome.hint.as_ref().map_or(1.0, |h| h.alpha.min(1.0));
        let dark = tone::dark(t.background);
        if alpha < 1.0 {
            cr.push_group();
        }
        for [x, y, w, h] in caps {
            let lw = s;
            rounded(cr, x + lw / 2.0, y + lw / 2.0, w - lw, h - lw, 5.0 * s);
            rgb(cr, mix(t.fill, t.title, if dark { 0.08 } else { 0.03 }));
            cr.fill_preserve()?;
            rgb(cr, mix(t.fill, t.border, if dark { 0.9 } else { 0.85 }));
            cr.set_line_width(lw);
            cr.stroke()?;
        }
        for (l, x, y, c) in texts {
            text_origin(cr, s, x, y);
            rgb(cr, c);
            pangocairo::functions::show_layout(cr, &l);
            cr.identity_matrix();
        }
        if alpha < 1.0 {
            cr.pop_group_to_source()?;
            cr.paint_with_alpha(alpha)?;
        }
        Ok(())
    }

    /// The state of the chrome that its look depends on: a frame with the same key and the
    /// same boxes does not draw the chrome again.
    pub(super) fn chrome_key(&self) -> ChromeKey {
        let c = &self.chrome;
        ChromeKey {
            generation: c.generation,
            hover: c.hover,
            fade: (c.alpha.to_bits(), c.rise.to_bits()),
            scroll: (c.scroll.to_bits(), c.bar.to_bits()),
            title: c.title.as_ref().map(|t| (t.title.clone(), t.subtitle.clone(), t.icon.as_ref().map(|i| i.id()), t.hover)),
            hint: c.hint.as_ref().map(|h| (h.title.clone(), h.text.clone(), h.keys.clone(), h.alpha.to_bits())),
        }
    }

    /// The canvas boxes [X0 Y0 X1 Y1] of the chrome for the partial redraw: the panel with its
    /// shadow (the scrim is a part of the global state), the title pill and the empty hint.
    pub(super) fn chrome_boxes(&mut self, width: f64, height: f64, view: View) -> Vec<[f64; 4]> {
        let s = self.pixel_scale;
        let mut out = Vec::new();
        if let Some(([x, y, w, h], m)) = self.at_panel_scale(width, |me| me.panel_place(width, height, view).map(|p| (p.b, SHADOW_PX * me.pixel_scale))) {
            out.push([x - m, y - m, x + w + m, y + h + m]);
        }
        if let Some(([x, y, w, h], ..)) = self.title_place(width, height) {
            let m = 6.0 * s;
            out.push([x - m, y - m, x + w + m, y + h + m]);
        }
        if let Some((_, _, b)) = self.hint_place(width, height) {
            out.push(b);
        }
        out
    }
}

/// A toast placed on the canvas: its box [X Y W H] in pixels, its steps from its top left
/// corner and the box of its action in logical pixels.
type ToastPlace = ([f64; 4], Vec<Op>, Option<[f64; 4]>);

impl Scene {
    /// The toast on a canvas of WIDTH x HEIGHT pixels. None without a toast or at opacity 0.
    fn toast_place(&self, width: f64, height: f64) -> Option<ToastPlace> {
        let toast = self.chrome.toast.as_ref().filter(|_| self.chrome.toast_alpha > 0.0)?;
        let (s, t) = (self.pixel_scale, &self.theme);
        let f = self.chrome_fonts();
        // A light theme: an inverse surface, the title color with the panel fill as ink.
        // A dark theme: a raised dark surface with a thin border, the title color as ink.
        let dark = tone::dark(t.background);
        let (bg, ink) = if dark { (mix(t.fill, t.title, 0.06), t.title) } else { (t.title, t.fill) };
        let mut accent = t.selection;
        let mut k = 0.0;
        while contrast(accent, bg) < 4.5 && k < 1.0 {
            k += 0.1;
            accent = mix(t.selection, ink, k);
        }
        let mut ops = Vec::new();
        let lead = if toast.icon.is_some() { TOAST_PAD + TOAST_ICON + 10.0 } else { TOAST_PAD };
        let action = (!toast.action.is_empty()).then(|| {
            let (al, aw, ah) = self.line(&f.bold, &toast.action, 160.0, false);
            let hint = (!toast.hint.is_empty()).then(|| self.line(&f.small, &toast.hint, 80.0, false));
            let w = aw + hint.as_ref().map_or(0.0, |h| 6.0 + h.1) + 2.0 * ACTION_PAD;
            (al, aw, ah, hint, w.round())
        });
        // With an action, the right padding is the padding of its button.
        let tail = action.as_ref().map_or(TOAST_PAD, |a| 16.0 + a.4 + ACTION_PAD);
        let (tl, tw, th) = self.line(&f.normal, &toast.text, (TOAST_W - lead - tail).max(1.0), false);
        let w = (lead + tw + tail).round();
        ops.push(Op::Fill([0.0, 0.0, w, TOAST_H], TOAST_RADIUS, bg, 1.0));
        if dark {
            ops.push(Op::Stroke([0.0, 0.0, w, TOAST_H], TOAST_RADIUS, t.border, 1.0));
        }
        if let Some(icon) = &toast.icon {
            let b = [TOAST_PAD, ((TOAST_H - TOAST_ICON) / 2.0).round(), TOAST_ICON, TOAST_ICON];
            if toast.icon_colors {
                picture(&mut ops, &Some(icon.clone()), b, 1.0, bg, ink);
            } else {
                ops.push(Op::Icon(b, icon.clone(), ink));
            }
        }
        ops.push(Op::Text(lead, ((TOAST_H - th) / 2.0).round(), tl, ink));
        let mut action_box = None;
        if let Some((al, aw, ah, hint, bw)) = action {
            let b = [w - ACTION_PAD - bw, ((TOAST_H - ACTION_H) / 2.0).round(), bw, ACTION_H];
            if self.chrome.toast_hover {
                ops.push(Op::Fill(b, 6.0, mix(bg, ink, 0.14), 1.0));
            }
            ops.push(Op::Text(b[0] + ACTION_PAD, ((TOAST_H - ah) / 2.0).round(), al, accent));
            if let Some((hl, _, hh)) = hint {
                ops.push(Op::Text(b[0] + ACTION_PAD + aw + 6.0, ((TOAST_H - hh) / 2.0).round(), hl, mix(bg, ink, 0.6)));
            }
            action_box = Some(b);
        }
        let (pw, ph) = ((w * s).round(), (TOAST_H * s).round());
        let x = ((width - pw) / 2.0).round();
        let mut y = (height - (TOAST_BOTTOM + TOAST_H - self.chrome.toast_rise) * s).round();
        // A narrow canvas: the toast goes up above the minimap, so that they do not meet.
        if self.minimap && x + pw + TOAST_GAP * s > width - (MINIMAP_MARGIN + MINIMAP_W) * s {
            y = y.min((height - (MINIMAP_MARGIN + MINIMAP_H + TOAST_GAP + TOAST_H - self.chrome.toast_rise) * s).round());
        }
        Some(([x, y, pw, ph], ops, action_box))
    }

    /// Draws the toast in pixels, and keeps its map. CR has the identity matrix.
    pub(super) fn draw_toast(&mut self, cr: &Context, width: f64, height: f64, view: View) -> Result<(), cairo::Error> {
        self.chrome.toast_map = None;
        let Some(([x, y, w, h], ops, action)) = self.toast_place(width, height) else { return Ok(()) };
        let (s, z) = (self.pixel_scale, view.zoom);
        let world = |[bx, by, bw, bh]: [f64; 4]| [bx / z + view.x, by / z + view.y, (bx + bw) / z + view.x, (by + bh) / z + view.y];
        self.chrome.toast_map = Some((world([x, y, w, h]), action.map(|[ax, ay, aw, ah]| world([x + ax * s, y + ay * s, aw * s, ah * s]))));
        let m = SHADOW_PX * s;
        if !self.in_region([x - m, y - m, x + w + m, y + h + m]) {
            return Ok(());
        }
        let alpha = self.chrome.toast_alpha.min(1.0);
        if alpha < 1.0 {
            cr.push_group();
        }
        let r = (TOAST_RADIUS * s).round();
        let frame = self.frame;
        self.halo(r, 3)?.draw(cr, [x, y, x + w, y + h], frame, 1.0)?;
        draw_ops(cr, &ops, x, y, s, 1.0)?;
        if alpha < 1.0 {
            cr.pop_group_to_source()?;
            cr.paint_with_alpha(alpha)?;
        }
        Ok(())
    }

    /// The toast of the last frame at the world point X, Y: Some(true) on its action,
    /// Some(false) on the rest of it, None out of it.
    pub fn toast_hit(&self, x: f64, y: f64) -> Option<bool> {
        let on = |[x0, y0, x1, y1]: [f64; 4]| x0 <= x && x < x1 && y0 <= y && y < y1;
        let (b, action) = self.chrome.toast_map?;
        on(b).then(|| action.is_some_and(on))
    }

    /// The state of the toast that its look depends on.
    pub(super) fn toast_key(&self) -> Option<ToastKey> {
        let c = &self.chrome;
        c.toast.as_ref().map(|t| (t.text.clone(), t.icon.as_ref().map(|i| (i.id(), t.icon_colors)), t.action.clone(), t.hint.clone(), c.toast_hover, c.toast_alpha.to_bits(), c.toast_rise.to_bits()))
    }

    /// The canvas box [X0 Y0 X1 Y1] of the toast with its shadow, for the partial redraw.
    pub(super) fn toast_box(&self, width: f64, height: f64) -> Option<[f64; 4]> {
        let ([x, y, w, h], ..) = self.toast_place(width, height)?;
        let m = SHADOW_PX * self.pixel_scale;
        Some([x - m, y - m, x + w + m, y + h + m])
    }
}

/// Draws the panel steps OPS with their origin at the pixel point X, Y, S pixels per logical
/// pixel. K is the strength of the shades.
fn draw_ops(cr: &Context, ops: &[Op], x: f64, y: f64, s: f64, k: f64) -> Result<(), cairo::Error> {
    let at = |v: f64, o: f64| o + v * s;
    for op in ops {
        match op {
            Op::Fill([bx, by, bw, bh], br, c, a) => {
                rounded(cr, at(*bx, x), at(*by, y), bw * s, bh * s, br * s);
                rgba(cr, *c, *a);
                cr.fill()?;
            }
            Op::Stroke([bx, by, bw, bh], br, c, sw) => {
                let sw = sw * s;
                rounded(cr, at(*bx, x) + sw / 2.0, at(*by, y) + sw / 2.0, bw * s - sw, bh * s - sw, (br * s - sw / 2.0).max(0.0));
                rgb(cr, *c);
                cr.set_line_width(sw);
                cr.stroke()?;
            }
            Op::Shade([bx, by, bw, bh], br) => {
                for (dy, sp, a) in [(1.0, 0.5, 0.10), (1.0, 1.5, 0.04)] {
                    rounded(cr, at(*bx, x) - sp * s, at(*by, y) + (dy - sp) * s, (bw + 2.0 * sp) * s, (bh + 2.0 * sp) * s, (br + sp) * s);
                    rgba(cr, 0x000000, a * k);
                    cr.fill()?;
                }
            }
            Op::Text(tx, ty, l, c) => {
                text_origin(cr, s, at(*tx, x), at(*ty, y));
                rgb(cr, *c);
                pangocairo::functions::show_layout(cr, l);
                cr.identity_matrix();
            }
            Op::Clip([bx, by, bw, bh], tx, ty, l, c) => {
                cr.save()?;
                cr.rectangle(at(*bx, x), at(*by, y), bw * s, bh * s);
                cr.clip();
                text_origin(cr, s, at(*tx, x), at(*ty, y));
                rgb(cr, *c);
                pangocairo::functions::show_layout(cr, l);
                cr.restore()?;
            }
            Op::Icon([bx, by, bw, bh], image, c) => {
                image::draw(cr, &NodeImage { image: image.clone(), tint: Some(*c), flip: false }, [at(*bx, x), at(*by, y), bw * s, bh * s])?;
            }
            Op::Disc(cx, cy, rr, c) => {
                cr.new_path();
                cr.arc(at(*cx, x), at(*cy, y), rr * s, 0.0, 2.0 * std::f64::consts::PI);
                rgb(cr, *c);
                cr.fill()?;
            }
            Op::Image([bx, by, bw, bh], r, img, a) => {
                let (px, py) = (at(*bx, x).round(), at(*by, y).round());
                cr.save()?;
                rounded(cr, px, py, bw * s, bh * s, r * s);
                cr.clip();
                cr.set_source_surface(img, px, py)?;
                cr.paint_with_alpha(*a)?;
                cr.restore()?;
            }
            Op::Picture([bx, by, bw, bh], img, a) => {
                let (px, py) = (at(*bx, x).round(), at(*by, y).round());
                image::draw_box(cr, img, [px, py, (bw * s).round().max(1.0), (bh * s).round().max(1.0)], *a)?;
            }
        }
    }
    Ok(())
}

/// The danger color of the theme T: a red with a contrast of 4.5 with the panel fill.
fn danger(t: &Theme) -> u32 {
    readable(DANGER, t, 4.5)
}

/// C mixed toward the title color of the theme T until it has a contrast of MIN with the
/// panel fill (darker on a light fill, lighter on a dark fill).
fn readable(c: u32, t: &Theme, min: f64) -> u32 {
    let mut out = c;
    let mut k = 0.0;
    while contrast(out, t.fill) < min && k < 1.0 {
        k += 0.1;
        out = mix(c, t.title, k);
    }
    out
}

/// The text color on a fill C: white when it has a contrast of 3 or more, else near black.
fn on_color(c: u32) -> u32 {
    if contrast(0xffffff, c) >= 3.0 { 0xffffff } else { 0x111827 }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn render(s: &mut Scene, w: i32, h: i32) -> Vec<u32> {
        let mut px = vec![0u32; (w * h) as usize];
        unsafe { s.render(px.as_mut_ptr(), w, h, View { x: 0.0, y: 0.0, zoom: 1.0 }) }.unwrap();
        px
    }

    fn row(title: &str, detail: &str, badge: &str) -> Row {
        Row { title: title.into(), detail: detail.into(), icon: None, color: None, image: None, badge: badge.into(), disabled: false }
    }

    fn chips(labels: &[&str], selected: usize) -> Item {
        Item::Chips { options: labels.iter().map(|l| Chip { label: (*l).into(), disabled: false, color: None, icon: None, node: None, image: None }).collect(), selected: Some(selected) }
    }

    /// The send dialog of the README: a choice, chips, a toggle, a code text and two buttons.
    pub(crate) fn send_panel(anchor: Option<&str>) -> Panel {
        Panel {
            banner: None,
            columns: Vec::new(),
            title: "Send \"Refactor the parser\"".into(),
            subtitle: "Pick the agent and the context".into(),
            icon: None,
            width: 480.0,
            anchor: anchor.map(Into::into),
            sections: vec![
                Section { column: 0,
                    label: "Agent".into(),
                    items: vec![Item::Choice {
                        rows: vec![row("claude", "Continues conversation c3039ab9", "idle"), row("pi", "New conversation", ""), row("Custom...", "", "")],
                        selected: Some(0),
                        scroll: 0,
                        radio: true,
                    }],
                },
                Section { column: 0, label: "Model".into(), items: vec![chips(&["Default", "opus", "sonnet", "haiku", "Custom..."], 1)] },
                Section { column: 0,
                    label: String::new(),
                    items: vec![
                        Item::Toggle { label: "Clear context first".into(), detail: String::new(), on: true },
                        Item::Text { text: "line 1\nline 2\nline 3\nline 4\nline 5\nline 6\nline 7".into(), face: Face::Code },
                    ],
                },
            ],
            buttons: vec![
                PanelButton { label: "Cancel".into(), hint: String::new(), primary: false },
                PanelButton { label: "Send".into(), hint: "RET".into(), primary: true },
            ],
            footer: "Esc to cancel".into(),
            focus: Some(0),
            icon_colors: false,
        }
    }

    fn near(p: u32, c: u32, tol: i32) -> bool {
        (0..3).all(|k| (((p >> (8 * k)) & 0xff) as i32 - ((c >> (8 * k)) & 0xff) as i32).abs() <= tol)
    }

    /// The center of the world box B of the first part SPOT of the last frame.
    fn center(s: &Scene, spot: Spot) -> (f64, f64) {
        let (_, hits) = s.chrome.panel_map.as_ref().unwrap();
        let b = hits.iter().find(|h| h.0 == spot).unwrap().1;
        ((b[0] + b[2]) / 2.0, (b[1] + b[3]) / 2.0)
    }

    #[test]
    fn panel_draws_its_parts_and_hits_them() {
        let (w, h) = (900, 700);
        let mut s = Scene::default();
        s.put_node(Node { id: "n".into(), x: 0.0, y: 0.0, w: 900.0, h: 700.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
        let plain = render(&mut s, w, h);
        s.chrome.set_panel(Some(send_panel(None)));
        let px = render(&mut s, w, h);
        let t = s.theme.clone();
        let at = |x: f64, y: f64| px[y as usize * w as usize + x as usize];
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        // 480 wide, centered.
        assert_eq!((b[0], b[2] - b[0]), (210.0, 480.0));
        // The scrim dims the scene out of the panel.
        let (p, q) = (plain[5 * 900 + 5], at(5.0, 5.0));
        assert!((q & 0xff) < (p & 0xff) && (q >> 8 & 0xff) < (p >> 8 & 0xff), "{p:x} {q:x}");
        // The panel fill near its top left inside corner.
        assert!(near(at(b[0] + 14.0, b[1] + 6.0), t.fill, 1), "{:x}", at(b[0] + 14.0, b[1] + 6.0));
        // The selected row: a light fill of the selection color and its radio disc.
        let (rx, ry) = center(&s, (Part::Row, 0, 0));
        assert!(near(at(rx + 60.0, ry - 18.0), mix(t.fill, t.selection, 0.09), 2), "{:x}", at(rx + 60.0, ry - 18.0));
        assert!(near(at(b[0] + 20.0 + 10.0 + 8.0 + 5.0, ry), t.selection, 30));
        // The focus ring on the selected row: the selection color on its left edge.
        assert!(near(at(b[0] + 21.0, ry), t.selection, 40), "{:x}", at(b[0] + 21.0, ry));
        // The other rows have the panel fill.
        let (_, r1) = center(&s, (Part::Row, 0, 1));
        assert!(near(at(rx + 60.0, r1 - 15.0), t.fill, 1));
        // The toggle is on: the selection color in its track.
        let (tx, ty) = center(&s, (Part::Toggle, 2, 0));
        assert!(near(at(b[2] - 20.0 - 24.0, ty), t.selection, 30), "{:x} {tx}", at(b[2] - 20.0 - 24.0, ty));
        // The primary button: the selection color.
        let (bx, by) = center(&s, (Part::Button, 1, 0));
        assert!(near(at(bx - 20.0, by - 12.0), t.selection, 2));
        // The hits: rows, chips, the toggle, the buttons, the body, and the outside.
        assert_eq!(s.panel_hit(rx, r1), Some(Some((Part::Row, 0, 1))));
        let (cx, cy) = center(&s, (Part::Chip, 1, 3));
        assert_eq!(s.panel_hit(cx, cy), Some(Some((Part::Chip, 1, 3))));
        assert_eq!(s.panel_hit(tx, ty), Some(Some((Part::Toggle, 2, 0))));
        assert_eq!(s.panel_hit(bx, by), Some(Some((Part::Button, 1, 0))));
        assert_eq!(s.panel_hit(b[0] + 5.0, b[1] + 5.0), Some(Some((Part::Body, 0, 0))));
        assert_eq!(s.panel_hit(5.0, 5.0), Some(None));
        // A hover gives a row a fill.
        s.chrome.hover = Some((Part::Row, 0, 1));
        let hov = render(&mut s, w, h);
        assert!(near(hov[(r1 - 15.0) as usize * 900 + (rx + 60.0) as usize], mix(t.fill, t.title, 0.05), 2));
        // No panel: no scrim, no hit.
        s.chrome.set_panel(None);
        assert_eq!(render(&mut s, w, h), plain);
        assert_eq!(s.panel_hit(5.0, 5.0), None);
    }

    /// Draws S twice in full, then for each change: applies it, draws a partial frame in the
    /// same pixels and compares it with a full frame. Returns the dirty boxes of each frame.
    fn partial_equals_full(s: &mut Scene, changes: Vec<Box<dyn Fn(&mut Scene)>>) -> Vec<Option<Vec<[i32; 4]>>> {
        let (w, h, v) = (1400, 1000, View { x: -10.0, y: -20.0, zoom: 1.0 });
        let mut px = vec![0u32; (w * h) as usize];
        let mut out = Vec::new();
        for (n, change) in changes.iter().enumerate() {
            unsafe { s.render(px.as_mut_ptr(), w, h, v) }.unwrap();
            unsafe { s.render(px.as_mut_ptr(), w, h, v) }.unwrap();
            change(s);
            unsafe { s.render_partial(px.as_mut_ptr(), w, h, v) }.unwrap();
            out.push(s.dirty.clone());
            let mut full = vec![0u32; (w * h) as usize];
            unsafe { s.render(full.as_mut_ptr(), w, h, v) }.unwrap();
            let bad = (0..px.len()).filter(|&i| px[i] != full[i]).count();
            assert_eq!(bad, 0, "step {n}: {bad} pixels differ, dirty {:?}", out.last());
        }
        out
    }

    #[test]
    fn panel_title_and_hint_changes_leave_no_trace() {
        let mut s = Scene::default();
        for k in 0..12 {
            let (x, y) = (30.0 + (k % 4) as f64 * 220.0, 30.0 + (k / 4) as f64 * 140.0);
            s.put_node(Node { id: format!("n{k}"), x, y, w: 180.0, h: 90.0, title: format!("Card {k}"), markup: "Body text".into(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
        }
        type Step = Box<dyn Fn(&mut Scene)>;
        let changes: Vec<Step> = vec![
            // An anchored panel opens, fades, gets a hover and a new focus, and closes.
            Box::new(|s| {
                s.chrome.alpha = 0.3;
                s.chrome.rise = 5.0;
                s.chrome.set_panel(Some(send_panel(Some("n5"))));
            }),
            Box::new(|s| {
                s.chrome.alpha = 1.0;
                s.chrome.rise = 0.0;
            }),
            Box::new(|s| s.chrome.hover = Some((Part::Row, 0, 1))),
            Box::new(|s| {
                let mut p = send_panel(Some("n5"));
                p.focus = Some(2);
                s.chrome.set_panel(Some(p));
            }),
            Box::new(|s| s.chrome.set_panel(None)),
            // A centered panel: its hover and its change after the scrim is in place.
            Box::new(|s| s.chrome.set_panel(Some(send_panel(None)))),
            Box::new(|s| s.chrome.hover = Some((Part::Chip, 1, 2))),
            Box::new(|s| {
                let mut p = send_panel(None);
                p.sections.truncate(2);
                s.chrome.set_panel(Some(p));
            }),
            Box::new(|s| s.chrome.set_panel(None)),
            // The title pill and the empty hint.
            Box::new(|s| s.chrome.title = Some(BoardTitle { title: "Board".into(), subtitle: "12 cards".into(), icon: None, hover: false })),
            Box::new(|s| s.chrome.title.as_mut().unwrap().hover = true),
            Box::new(|s| s.chrome.title = None),
            Box::new(|s| s.chrome.hint = Some(EmptyHint { title: "Empty".into(), text: "Add a card.".into(), keys: vec![("n".into(), "New".into())], alpha: 0.4 })),
            Box::new(|s| s.chrome.hint.as_mut().unwrap().alpha = 1.0),
            Box::new(|s| s.chrome.hint = None),
        ];
        let d = partial_equals_full(&mut s, changes);
        // The anchored panel and the chrome draw partial frames; the scrim draws in full.
        for k in [0, 1, 2, 3, 4, 9, 10, 11, 12, 13, 14] {
            assert!(d[k].is_some(), "step {k}");
        }
        assert!(d[5].is_none() && d[8].is_none());
        // With the scrim in place, a hover is a partial frame.
        assert!(d[6].is_some() && d[7].is_some());
        // An open panel that does not change draws nothing.
        s.chrome.set_panel(Some(send_panel(None)));
        let d = partial_equals_full(&mut s, vec![Box::new(|_| {})]);
        assert_eq!(d[0], Some(Vec::new()));
    }

    /// A panel with N choice items of one selected row each: tinted blocks in a long body.
    fn tall_panel(n: usize, anchor: Option<&str>) -> Panel {
        let mut p = send_panel(anchor);
        p.sections = vec![Section { column: 0,
            label: "Many".into(),
            items: (0..n).map(|i| Item::Choice { rows: vec![row(&format!("Item {i}"), "", "")], selected: Some(0), scroll: 0, radio: true }).collect(),
        }];
        p
    }

    /// The blue of a pixel less its red: the tint of the selection color.
    fn tint(p: u32) -> i32 {
        (p & 0xff) as i32 - ((p >> 16) & 0xff) as i32
    }

    /// The pixel rows Y0 to Y1 of a canvas W pixels wide.
    fn rows(px: &[u32], w: usize, y0: f64, y1: f64) -> Vec<u32> {
        px[y0 as usize * w..y1 as usize * w].to_vec()
    }

    #[test]
    fn tall_panel_caps_its_height_and_scrolls_its_body() {
        let (w, h) = (900, 600);
        let mut s = Scene::default();
        s.chrome.set_panel(Some(tall_panel(30, None)));
        let px = render(&mut s, w, h);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        // 24 logical pixels above and below.
        assert_eq!((b[1], b[3]), (24.0, 576.0));
        let l = s.chrome.list.as_ref().unwrap().1.clone();
        let (view, content, focus) = s.panel_body().unwrap();
        assert_eq!(view, 552.0 - (l.h - (l.bottom - l.top)));
        assert_eq!(content, l.bottom - l.top);
        assert!(content > 1300.0, "{content}");
        // The focus is on the first item: its span starts at the section label.
        assert_eq!(focus.unwrap().0, HEADER_GAP / 2.0);
        // The buttons are in the canvas and take the hits.
        let (bx, by) = center(&s, (Part::Button, 1, 0));
        assert!(by < 576.0 && by > 520.0, "{by}");
        assert_eq!(s.panel_hit(bx, by), Some(Some((Part::Button, 1, 0))));
        // The rows out of view take no hit; the row at the bottom edge is cut to the body.
        let end = b[1] + l.top + view;
        let shown: Vec<_> = s.chrome.panel_map.as_ref().unwrap().1.iter().filter(|h| h.0 .0 == Part::Row).map(|h| h.1).collect();
        assert!(shown.len() < 15 && shown.iter().all(|r| r[3] <= end), "{shown:?}");
        // A scroll moves the body, not the header and the footer.
        let (_, y0) = center(&s, (Part::Row, 5, 0));
        s.chrome.scroll = 200.0;
        let moved = render(&mut s, w, h);
        let (_, y1) = center(&s, (Part::Row, 5, 0));
        assert_eq!(y0 - y1, 200.0);
        assert_eq!(center(&s, (Part::Button, 1, 0)), (bx, by));
        let (top, end) = (b[1] + l.top, end);
        assert_eq!(rows(&px, 900, b[1], top), rows(&moved, 900, b[1], top));
        assert_eq!(rows(&px, 900, end, b[3]), rows(&moved, 900, end, b[3]));
        assert_ne!(rows(&px, 900, top, end), rows(&moved, 900, top, end));
        // A scroll past the end stops at the end: the last row is in view.
        s.chrome.scroll = 1.0e5;
        render(&mut s, w, h);
        let (_, ly) = center(&s, (Part::Row, 29, 0));
        assert!(ly < end - 20.0, "{ly} {end}");
        // A smaller canvas gives a smaller panel; the scroll stays at the new end.
        render(&mut s, w, 400);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        assert_eq!((b[1], b[3]), (24.0, 376.0));
        assert_eq!(s.panel_body().unwrap().0, view - 200.0);
        // An anchored panel keeps 16 logical pixels from the canvas sides.
        let mut t = Scene::default();
        t.put_node(Node { id: "a".into(), x: 100.0, y: 250.0, w: 200.0, h: 60.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
        t.chrome.set_panel(Some(tall_panel(30, Some("a"))));
        render(&mut t, w, h);
        let (b, _) = t.chrome.panel_map.clone().unwrap();
        assert_eq!((b[0], b[1], b[3]), (310.0, 16.0, 584.0));
    }

    #[test]
    fn body_fades_and_scroll_bar_show_only_when_needed() {
        let (w, h) = (900, 600);
        let mut s = Scene::default();
        s.chrome.set_panel(Some(tall_panel(30, None)));
        s.chrome.bar = 1.0;
        let top_px = render(&mut s, w, h);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        let l = s.chrome.list.as_ref().unwrap().1.clone();
        let (view, ..) = s.panel_body().unwrap();
        let (y0, y1) = (b[1] + l.top, b[1] + l.top + view);
        let xr = (b[0] + 420.0) as usize;
        let at = |px: &[u32], y: f64| px[y as usize * 900 + xr];
        // Scroll so that a tinted row covers the top edge, and one the bottom edge.
        let blocks: Vec<f64> = l.hits.iter().filter(|h| h.0 .0 == Part::Row).map(|h| h.1[1] - l.top).collect();
        let k = blocks.iter().position(|&y| y > 400.0).unwrap();
        s.chrome.scroll = blocks[k] - 12.0;
        let mid = render(&mut s, w, h);
        let bottom = blocks.iter().map(|&y| y - s.chrome.scroll).find(|&y| y > view - 30.0 && y < view - 5.0);
        // Top: near the edge the row is almost the panel fill, below the fade it is tinted.
        assert!(tint(at(&mid, y0 + 1.0)) <= 3 && tint(at(&mid, y0 + 16.0)) >= 14, "{:x} {:x}", at(&mid, y0 + 1.0), at(&mid, y0 + 16.0));
        if let Some(by) = bottom {
            assert!(tint(at(&mid, b[1] + l.top + by + 2.0)) >= 14);
        }
        // Bottom: a row under the bottom edge fades out.
        let rows_mid: Vec<i32> = (1..6).map(|d| tint(at(&mid, y1 - d as f64))).collect();
        let below = blocks.iter().map(|&y| y - s.chrome.scroll).any(|y| y < view && y + ROW_H > view);
        if below {
            assert!(rows_mid[0] <= 3, "{rows_mid:?}");
        }
        // The scroll bar: a gray thumb at the right of the body, at the top at scroll 0, lower
        // in the middle; none at opacity 0 and none on a body in full view.
        let bx = (b[2] - BAR_SIDE - BAR_W / 2.0) as usize;
        let dark = |px: &[u32], y0: f64, y1: f64| (y0 as usize..y1 as usize).filter(|&y| (px[y * 900 + bx] & 0xff) < 0xf0).count();
        assert!(dark(&top_px, y0, y0 + 30.0) > 20 && dark(&top_px, y1 - 30.0, y1) == 0);
        // (The line below the header is at Y0.)
        assert!(dark(&mid, y0 + 2.0, y0 + 30.0) == 0 && dark(&mid, y0, y1) > 20);
        s.chrome.bar = 0.0;
        let off = render(&mut s, w, h);
        assert_eq!(dark(&off, y0 + 2.0, y1), 0);
        s.chrome.bar = 1.0;
        s.chrome.set_panel(Some(tall_panel(3, None)));
        let short = render(&mut s, w, h);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        assert!(b[3] - b[1] < 400.0);
        assert_eq!((b[1] as usize + 14..b[3] as usize - 70).filter(|&y| (short[y * 900 + (b[2] - 6.0) as usize] & 0xff) < 0xf0).count(), 0);
    }

    #[test]
    fn panel_scroll_leaves_no_trace() {
        let mut s = Scene::default();
        for k in 0..12 {
            let (x, y) = (30.0 + (k % 4) as f64 * 220.0, 30.0 + (k / 4) as f64 * 140.0);
            s.put_node(Node { id: format!("n{k}"), x, y, w: 180.0, h: 90.0, title: format!("Card {k}"), markup: "Body text".into(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
        }
        // 300 wide: the panel box with its shadow is less than 40 % of the canvas.
        fn narrow(n: usize) -> Panel {
            Panel { width: 300.0, ..tall_panel(n, None) }
        }
        type Step = Box<dyn Fn(&mut Scene)>;
        let changes: Vec<Step> = vec![
            // Open: the scrim draws the whole board.
            Box::new(|s| {
                s.chrome.alpha = 0.4;
                s.chrome.rise = 4.0;
                s.chrome.set_panel(Some(narrow(40)));
            }),
            Box::new(|s| {
                s.chrome.alpha = 1.0;
                s.chrome.rise = 0.0;
                s.chrome.bar = 1.0;
            }),
            // Wheel steps, a part of a pixel, the bar fades.
            Box::new(|s| s.chrome.scroll = 80.0),
            Box::new(|s| s.chrome.scroll = 160.5),
            Box::new(|s| s.chrome.bar = 0.4),
            Box::new(|s| s.chrome.bar = 0.0),
            // A focus scroll: a new focus and the scroll to it.
            Box::new(|s| {
                let mut p = narrow(40);
                p.focus = Some(30);
                s.chrome.set_panel(Some(p));
                s.chrome.scroll = 900.0;
            }),
            Box::new(|s| s.chrome.scroll = 1.0e5),
            Box::new(|s| s.chrome.hover = Some((Part::Row, 35, 0))),
            Box::new(|s| s.chrome.set_panel(None)),
        ];
        let d = partial_equals_full(&mut s, changes);
        // With the scrim in place (after the fade in), a scroll draws the panel box only.
        for k in 2..9 {
            let boxes = d[k].as_ref().unwrap_or_else(|| panic!("step {k}"));
            let area: i32 = boxes.iter().map(|b| b[2] * b[3]).sum();
            // The box of the panel and its shadow, on the grid of the dirty boxes.
            assert!(area <= (300 + 2 * 48 + 8) * 1000, "step {k}: {boxes:?}");
        }
    }

    #[test]
    fn row_color_draws_a_dot_with_a_rim_that_shows() {
        let dark = Theme { background: 0x1b1c20, fill: 0x25272c, border: 0x3b3e46, title: 0xececef, text: 0xa6abb5, edge: 0x6f7584, selection: 0x6d9bff, font: "Sans 10".into() };
        for theme in [Theme::default(), dark] {
            let mut s = Scene::default();
            s.set_theme(theme.clone());
            let colors = [Some(0xffffff), Some(0x111111), Some(0x2563eb), None];
            let mut p = send_panel(None);
            p.sections.truncate(1);
            p.focus = None;
            p.sections[0].items[0] = Item::Choice {
                rows: colors.iter().map(|&c| Row { color: c, ..row("tag", "", "") }).collect(),
                selected: None,
                scroll: 0,
                radio: false,
            };
            s.chrome.set_panel(Some(p));
            let px = render(&mut s, 900, 700);
            for (i, c) in colors.iter().enumerate() {
                let b = s.chrome.panel_map.as_ref().unwrap().1.iter().find(|h| h.0 == (Part::Row, 0, i)).unwrap().1;
                let (dx, dy) = ((b[0] + ROW_PAD + ROW_ICON / 2.0) as usize, (b[1] + ROW_H / 2.0) as usize);
                let ring = (dx - DOT as usize / 2..=dx + DOT as usize / 2).map(|x| px[dy * 900 + x]).collect::<Vec<_>>();
                match c {
                    // The center has the color, and the rim has a contrast with the fill.
                    Some(c) => {
                        assert!(near(px[dy * 900 + dx], *c, 2), "{:x} {c:x}", px[dy * 900 + dx]);
                        assert!(ring.iter().any(|&p| contrast(p & 0xffffff, theme.fill) >= 2.8), "{c:x} {ring:x?}");
                    }
                    // A row without a color keeps the place of the dot empty: its title
                    // starts with the titles of the other rows.
                    None => assert!(ring.iter().all(|&p| near(p, theme.fill, 1)), "{ring:x?}"),
                }
            }
        }
    }

    #[test]
    fn columns_preview_tiles_icons_and_item_buttons_draw_and_hit() {
        let mut s = Scene::default();
        let t = Theme::default();
        let card = |color: Option<u32>| Node { id: "x".into(), x: 0.0, y: 0.0, w: 200.0, h: 120.0, title: "Title".into(), markup: "Text".into(), kind: NodeKind::Card, color, footer: String::new(), title_prefix: String::new() };
        let rail = style::Style { outline: Some(style::Outline::Rail), color: Some(0xe11d48), ..Default::default() };
        let tile = |label: &str, style: Option<style::Style>| Chip { label: label.into(), disabled: false, color: None, icon: None, node: Some(Sample { node: card(None), style, theme: None, pattern: None }), image: None };
        // A tile with a look of its own: a dark theme with no pattern.
        let night = 0x1b1c20;
        let dark = Chip { node: Some(Sample { theme: Some(Theme { background: night, ..Theme::default() }), pattern: Some(Pattern::None), ..tile("Dark", None).node.unwrap() }), ..tile("Dark", None) };
        let check = image::load(&std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("icons/marks/check.svg"));
        assert!(check.is_some());
        let mut p = send_panel(None);
        p.focus = None;
        p.columns = vec![200.0, 300.0];
        p.sections = vec![
            Section {
                column: 0,
                label: "Preview".into(),
                items: vec![
                    Item::Preview { sample: Sample { node: card(Some(0xfde68a)), style: None, theme: None, pattern: None }, height: 150.0 },
                    Item::Buttons {
                        buttons: vec![
                            ItemButton { label: "Move up".into(), hint: "u".into(), icon: None, disabled: false },
                            ItemButton { label: "Move down".into(), hint: String::new(), icon: None, disabled: true },
                        ],
                    },
                ],
            },
            Section {
                column: 1,
                label: "Outline".into(),
                items: vec![
                    Item::Chips { options: vec![tile("None", None), tile("Rail", Some(rail)), dark], selected: Some(1) },
                    Item::Chips { options: vec![Chip { label: String::new(), disabled: false, color: None, icon: check, node: None, image: None }], selected: None },
                ],
            },
        ];
        s.chrome.set_panel(Some(p));
        let px = render(&mut s, 900, 700);
        let (b, hits) = s.chrome.panel_map.clone().unwrap();
        // The columns give the width: 200 + 28 + 300 and the padding.
        assert_eq!((b[2] - b[0]).round(), 200.0 + COL_GAP + 300.0 + 2.0 * PAD);
        let hit = |spot: Spot| hits.iter().find(|h| h.0 == spot).map(|h| h.1);
        let area = |b: [f64; 4]| (b[1] as usize..b[3] as usize).flat_map(|y| (b[0] as usize..b[2] as usize).map(move |x| (x, y))).map(|(x, y)| px[y * 900 + x]).collect::<Vec<_>>();
        // The buttons: the enabled one hits, the disabled one does not.
        let up = hit((Part::Action, 1, 0)).unwrap();
        assert!(hit((Part::Action, 1, 1)).is_none());
        // The tiles are in the second column, right of the preview and the buttons.
        let none = hit((Part::Chip, 2, 0)).unwrap();
        let railed = hit((Part::Chip, 2, 1)).unwrap();
        assert!(none[0] > up[2] && railed[0] > none[2]);
        // The preview draws the card in its fill color, left of the tiles.
        let preview = [b[0] + PAD, none[1], none[0] - COL_GAP, none[1] + 150.0];
        assert!(area(preview).iter().any(|&p| near(p, 0xfde68a, 2)));
        // The tile of the rail draws the red rail, and the tile of None has none; the
        // selected tile has a border in the selection color.
        let tile_box = |h: [f64; 4]| [h[0], h[1], h[2], h[1] + TILE_H];
        assert!(area(tile_box(railed)).iter().any(|&p| near(p, 0xe11d48, 40)));
        assert!(!area(tile_box(none)).iter().any(|&p| near(p, 0xe11d48, 40)));
        // The tile with its own theme has its background, the others the board background.
        let night_tile = hit((Part::Chip, 2, 2)).unwrap();
        assert!(area(tile_box(night_tile)).iter().any(|&p| near(p, night, 2)));
        assert!(!area(tile_box(none)).iter().any(|&p| near(p, night, 2)));
        let x = ((railed[0] + railed[2]) / 2.0) as usize;
        assert!(near(px[(railed[1] + 1.0) as usize * 900 + x], t.selection, 8));
        // The icon segment draws the icon in the ink of a label.
        let icon = hit((Part::Chip, 3, 0)).unwrap();
        assert!(area(icon).iter().any(|&p| contrast(p & 0xffffff, t.fill) > 3.0));
        // A second panel with the same samples takes their images from the cache.
        let n = SAMPLES.with(|c| c.borrow().1.len());
        let p2 = s.chrome.panel.take();
        s.chrome.set_panel(p2);
        assert_eq!(render(&mut s, 900, 700), px);
        assert_eq!(SAMPLES.with(|c| c.borrow().1.len()), n);
    }

    /// An SVG file of a green square in the temporary directory.
    fn green_svg() -> std::path::PathBuf {
        let f = std::env::temp_dir().join(format!("rary-panel-{}-green.svg", std::process::id()));
        std::fs::write(&f, r##"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="#16a34a"/></svg>"##).unwrap();
        f
    }

    #[test]
    fn image_tiles_and_row_thumbnails_draw_the_colors_of_the_image() {
        const GREEN: u32 = 0x16a34a;
        let green = image::load(&green_svg());
        assert!(green.is_some());
        let t = Theme::default();
        let tile = |label: &str, image: Option<Rc<Image>>| Chip { label: label.into(), disabled: false, color: None, icon: None, node: None, image: Some(image) };
        let mut s = Scene::default();
        let mut p = send_panel(None);
        p.focus = None;
        p.sections.truncate(2);
        p.sections[0].items[0] = Item::Choice { rows: vec![Row { image: Some(green.clone()), ..row("Green", "", "") }, Row { image: Some(None), ..row("Missing", "", "") }, row("Plain", "", "")], selected: None, scroll: 0, radio: false };
        p.sections[1].items[0] = Item::Chips { options: vec![tile("Green", green.clone()), tile("Missing", None)], selected: Some(0) };
        s.chrome.set_panel(Some(p));
        let px = render(&mut s, 900, 700);
        let hits = s.chrome.panel_map.clone().unwrap().1;
        let hit = |spot: Spot| hits.iter().find(|h| h.0 == spot).map(|h| h.1).unwrap();
        let area = |b: [f64; 4]| (b[1] as usize..b[3] as usize).flat_map(|y| (b[0] as usize..b[2] as usize).map(move |x| (x, y))).map(|(x, y)| px[y * 900 + x]).collect::<Vec<_>>();
        let greens = |b: [f64; 4]| area(b).iter().filter(|&&p| near(p, GREEN, 2)).count();
        // The tile draws the image in its own green with its proportions 2:1, fitted in the
        // drawing zone of the tile (TILE_W - 12 x TILE_H - 12 = 60 x 36): 60 x 30, centered.
        let gt = hit((Part::Chip, 1, 0));
        let n = greens([gt[0], gt[1], gt[2], gt[1] + TILE_H]);
        assert!((1700..=1800).contains(&n), "{n}");
        let (cx, cy) = (((gt[0] + gt[2]) / 2.0) as usize, (gt[1] + TILE_H / 2.0) as usize);
        assert!(near(px[cy * 900 + cx], GREEN, 2));
        assert!(!near(px[(gt[1] + TILE_MARGIN + 1.0) as usize * 900 + cx], GREEN, 2));
        // The selected tile keeps its border in the selection color, and both tiles hit.
        let x = ((gt[0] + gt[2]) / 2.0) as usize;
        assert!(near(px[(gt[1] + 1.0) as usize * 900 + x], t.selection, 8));
        // A missing file: an empty box in the drawing zone, no green.
        let mt = hit((Part::Chip, 1, 1));
        let zone = [mt[0] + TILE_MARGIN + 2.0, mt[1] + TILE_MARGIN + 2.0, mt[2] - TILE_MARGIN - 2.0, mt[1] + TILE_H - TILE_MARGIN - 2.0];
        assert_eq!(greens([mt[0], mt[1], mt[2], mt[1] + TILE_H]), 0);
        assert!(area(zone).iter().all(|&p| !near(p, t.fill, 1)));
        // The row thumbnail: the green in a square of ROW_THUMB in the place of the icon,
        // and the titles of all rows start after it.
        let r0 = hit((Part::Row, 0, 0));
        let lead = [r0[0] + ROW_PAD, r0[1], r0[0] + ROW_PAD + ROW_THUMB, r0[3]];
        let n = greens(lead);
        assert!((ROW_THUMB as usize * 10..=ROW_THUMB as usize * 12).contains(&n), "{n}");
        assert_eq!(greens([lead[2], r0[1], r0[2], r0[3]]), 0);
        let r1 = hit((Part::Row, 0, 1));
        assert!(area([r1[0] + ROW_PAD + 4.0, r1[1] + 12.0, r1[0] + ROW_PAD + ROW_THUMB - 4.0, r1[1] + ROW_H - 12.0]).iter().all(|&p| !near(p, t.fill, 1)));
        let r2 = hit((Part::Row, 0, 2));
        assert!(area([r2[0] + ROW_PAD, r2[1] + 4.0, r2[0] + ROW_PAD + ROW_THUMB + 8.0, r2[1] + ROW_H - 4.0]).iter().all(|&p| near(p, t.fill, 1)));
    }

    #[test]
    fn a_panel_wider_than_the_canvas_shows_smaller() {
        let mut s = Scene::default();
        let mut p = send_panel(None);
        p.width = 1200.0;
        s.chrome.set_panel(Some(p));
        // A wide canvas: the panel has its width.
        render(&mut s, 1400, 900);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        assert_eq!((b[2] - b[0]).round(), 1200.0);
        let tall = b[3] - b[1];
        // A narrow canvas: the panel and its margins fit its width, and the hits scale with it.
        render(&mut s, 900, 900);
        let (b, hits) = s.chrome.panel_map.clone().unwrap();
        assert!(((b[2] - b[0]) - (900.0 - 2.0 * CENTER_MARGIN)).abs() <= 1.0, "{b:?}");
        assert!(b[0] >= CENTER_MARGIN - 1.0 && b[2] <= 900.0 - CENTER_MARGIN + 1.0);
        assert!(((b[3] - b[1]) - tall * 852.0 / 1200.0).abs() <= 2.0);
        assert!(hits.iter().all(|h| h.1[0] >= b[0] && h.1[2] <= b[2]));
        // Half of its size at least.
        render(&mut s, 400, 900);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        assert_eq!((b[2] - b[0]).round(), 600.0);
    }

    #[test]
    fn menu_rows_have_no_radio_and_no_selected_tint() {
        let mut s = Scene::default();
        let accent = |px: &[u32], b: [f64; 4]| {
            (b[1] as usize..b[3] as usize).flat_map(|y| (b[0] as usize..b[2] as usize).map(move |x| (x, y))).filter(|&(x, y)| tint(px[y * 900 + x]) > 100).count()
        };
        let mut seen = Vec::new();
        for radio in [true, false] {
            let mut p = send_panel(None);
            p.sections.truncate(1);
            p.focus = None;
            if let Item::Choice { radio: r, .. } = &mut p.sections[0].items[0] {
                *r = radio;
            }
            s.chrome.set_panel(Some(p));
            let px = render(&mut s, 900, 700);
            let row = s.chrome.panel_map.as_ref().unwrap().1.iter().find(|h| h.0 == (Part::Row, 0, 0)).unwrap().1;
            // The accent of the radio disc, and the tint of the selected row at its right.
            seen.push((accent(&px, row), tint(px[((row[1] + row[3]) / 2.0) as usize * 900 + row[2] as usize - 80])));
            // A menu row still has the hover fill, and the selected row the focus ring.
            if !radio {
                s.chrome.hover = Some((Part::Row, 0, 1));
                let hov = render(&mut s, 900, 700);
                let (_, ry) = center(&s, (Part::Row, 0, 1));
                assert!(near(hov[(ry - 15.0) as usize * 900 + row[2] as usize - 80], mix(s.theme.fill, s.theme.title, 0.05), 2));
                s.chrome.hover = None;
                let mut p = send_panel(None);
                p.sections.truncate(1);
                if let Item::Choice { radio: r, .. } = &mut p.sections[0].items[0] {
                    *r = false;
                }
                s.chrome.set_panel(Some(p));
                let ring = render(&mut s, 900, 700);
                assert!(near(ring[((row[1] + row[3]) / 2.0) as usize * 900 + row[0] as usize + 1], s.theme.selection, 40));
            }
        }
        assert!(seen[0].0 > 20 && seen[0].1 >= 14, "{seen:?}");
        assert_eq!(seen[1].0, 0, "{seen:?}");
        assert!(seen[1].1 <= 1, "{seen:?}");
    }

    #[test]
    fn anchored_panel_has_no_scrim_and_fades() {
        let mut s = Scene::default();
        s.put_node(Node { id: "a".into(), x: 300.0, y: 500.0, w: 200.0, h: 100.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
        let plain = render(&mut s, 900, 700);
        let mut p = send_panel(Some("a"));
        p.sections.truncate(1);
        s.chrome.set_panel(Some(p));
        let px = render(&mut s, 900, 700);
        assert_eq!(px[5 * 900 + 5], plain[5 * 900 + 5]);
        // Above the node, centered on it.
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        assert_eq!(b[3], 490.0);
        assert_eq!(b[0], 400.0 - 240.0);
        // A node in the middle of a short canvas: at its right side, or its left side.
        for (x, side) in [(100.0, 310.0), (600.0, 600.0 - 10.0 - 480.0)] {
            let mut t = Scene::default();
            t.put_node(Node { id: "a".into(), x, y: 150.0, w: 200.0, h: 60.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
            t.chrome.set_panel(Some(send_panel(Some("a"))));
            render(&mut t, 900, 400);
            assert_eq!(t.chrome.panel_map.as_ref().unwrap().0[0], side);
        }
        // Half opacity: the panel fill mixes with the background; the rise moves it down.
        s.chrome.alpha = 0.5;
        s.chrome.rise = 8.0;
        let half = render(&mut s, 900, 700);
        assert_eq!(s.chrome.panel_map.as_ref().unwrap().0[3], 498.0);
        let (x, y) = (b[0] as usize + 100, b[1] as usize + 12);
        assert!(half[y * 900 + x] != px[y * 900 + x] && half[y * 900 + x] != plain[y * 900 + x]);
        // Opacity 0: no draw. An unknown node: no panel.
        s.chrome.alpha = 0.0;
        assert_eq!(render(&mut s, 900, 700), plain);
        s.chrome.alpha = 1.0;
        s.chrome.set_panel(Some(send_panel(Some("zz"))));
        assert_eq!(render(&mut s, 900, 700), plain);
    }

    #[test]
    fn long_choice_scrolls_and_dark_theme_draws() {
        let mut s = Scene::default();
        s.set_theme(Theme { background: 0x1b1c20, fill: 0x25272c, border: 0x3b3e46, title: 0xececef, text: 0xa6abb5, edge: 0x6f7584, selection: 0x6d9bff, font: "Sans 10".into() });
        let rows = (0..30).map(|i| row(&format!("Row {i}"), "", "")).collect();
        let mut p = send_panel(None);
        p.sections = vec![Section { column: 0, label: String::new(), items: vec![Item::Choice { rows, selected: Some(20), scroll: 15, radio: true }] }];
        s.chrome.set_panel(Some(p));
        render(&mut s, 900, 900);
        let (_, hits) = s.chrome.panel_map.clone().unwrap();
        let shown: Vec<usize> = hits.iter().filter(|h| h.0 .0 == Part::Row).map(|h| h.0 .2).collect();
        assert_eq!(shown, (15..27).collect::<Vec<_>>());
        // A scroll past the end shows the last 12 rows.
        if let Some(Item::Choice { scroll, .. }) = s.chrome.panel.as_mut().unwrap().sections[0].items.get_mut(0) {
            *scroll = 99;
        }
        s.chrome.generation += 1;
        render(&mut s, 900, 900);
        let (_, hits) = s.chrome.panel_map.clone().unwrap();
        assert_eq!(hits.iter().find(|h| h.0 .0 == Part::Row).unwrap().0 .2, 18);
    }

    #[test]
    fn keys_and_text_items_draw() {
        let mut s = Scene::default();
        let plain = render(&mut s, 700, 600);
        let mut p = send_panel(None);
        p.buttons.clear();
        p.footer.clear();
        p.sections = vec![Section { column: 0,
            label: "Keys".into(),
            items: vec![Item::Keys { rows: vec![("RET".into(), "Send".into()), ("C-g".into(), "Cancel".into())] }, Item::Text { text: "A dim paragraph that wraps.".into(), face: Face::Dim }],
        }];
        s.chrome.set_panel(Some(p));
        let px = render(&mut s, 700, 600);
        let (b, hits) = s.chrome.panel_map.clone().unwrap();
        assert!(hits.is_empty());
        // The keycaps have a light fill different from the panel fill at their left.
        let col = (b[0] + 20.0 + 3.0) as usize;
        let ink = (b[1] as usize..b[3] as usize).filter(|&y| px[y * 700 + col] != 0xff000000 | s.theme.fill).count();
        assert!(ink > 30, "{ink}");
        assert_ne!(px, plain);
    }

    /// A panel with one calendar item: day 0 and 1 out of the month, day 10 selected, day 12
    /// today, a mark on day 15, and no buttons.
    fn calendar_panel() -> Panel {
        let mut p = send_panel(None);
        p.buttons.clear();
        p.footer.clear();
        let days = (0..42)
            .map(|i: usize| Day { label: if i < 2 { (30 + i).to_string() } else { (i - 1).to_string() }, out: i < 2 || i > 32, selected: i == 10, today: i == 12, mark: i == 15 })
            .collect();
        let names = ["Mo", "Tu", "We", "Th", "Fr", "Sa", "Su"].map(String::from).to_vec();
        p.sections = vec![Section { column: 0, label: String::new(), items: vec![Item::Calendar { title: "December 2026".into(), names, days }] }];
        p.focus = Some(0);
        p
    }

    /// The darkest pixel of the box B [X0 Y0 X1 Y1], as the sum of its channels.
    fn darkest(px: &[u32], w: usize, b: [f64; 4]) -> u32 {
        let mut m = u32::MAX;
        for y in b[1].ceil() as usize..b[3].floor() as usize {
            for x in b[0].ceil() as usize..b[2].floor() as usize {
                let p = px[y * w + x];
                m = m.min((p & 0xff) + ((p >> 8) & 0xff) + ((p >> 16) & 0xff));
            }
        }
        m
    }

    #[test]
    fn calendar_draws_six_weeks_the_selected_day_and_today() {
        let (w, h) = (700, 700);
        let mut s = Scene::default();
        s.chrome.set_panel(Some(calendar_panel()));
        let px = render(&mut s, w, h);
        let t = s.theme.clone();
        let (_, hits) = s.chrome.panel_map.clone().unwrap();
        let day = |i: usize| hits.iter().find(|h| h.0 == (Part::Day, 0, i)).unwrap().1;
        // 42 days in 6 rows of 7, from the left edge, and the two buttons of the header.
        assert_eq!(hits.iter().filter(|h| h.0.0 == Part::Day).count(), 42);
        assert!(hits.iter().any(|h| h.0 == (Part::Nav, 0, 0)) && hits.iter().any(|h| h.0 == (Part::Nav, 0, 1)));
        assert_eq!(day(7)[0], day(0)[0]);
        assert_eq!(day(35)[0], day(0)[0]);
        assert!(day(1)[0] > day(0)[0] && day(1)[1] == day(0)[1]);
        assert!(day(7)[1] > day(0)[1] && day(41)[1] > day(34)[1]);
        let nav = hits.iter().find(|h| h.0 == (Part::Nav, 0, 0)).unwrap().1;
        assert!(nav[3] <= day(0)[1], "the header is above the grid");
        // The selected day is a full disc in the selection color.
        let (cx, cy) = center(&s, (Part::Day, 0, 10));
        assert!(near(px[cy as usize * w as usize + (cx - 9.0) as usize], t.selection, 2));
        // Today has a ring: its edge has the selection color, its inside the panel fill.
        let (tx, ty) = center(&s, (Part::Day, 0, 12));
        let edge = (tx - 13.5) as usize;
        let ring = px[ty as usize * w as usize + edge];
        let plain = px[ty as usize * w as usize + (center(&s, (Part::Day, 0, 13)).0 - 13.5) as usize];
        assert!(!near(ring, plain, 20), "{ring:x} {plain:x}");
        assert!(near(px[ty as usize * w as usize + (tx - 9.0) as usize], t.fill, 2));
        // The days out of the month are pale: their darkest ink is lighter.
        assert!(darkest(&px, w as usize, day(0)) > darkest(&px, w as usize, day(3)) + 60);
        // The mark is a dot under the label.
        let (mx, my) = center(&s, (Part::Day, 0, 15));
        assert!(near(px[(my + 10.0) as usize * w as usize + mx as usize], t.selection, 40));
        // A hovered button and a hovered day change their look.
        s.chrome.hover = Some((Part::Nav, 0, 1));
        assert_ne!(render(&mut s, w, h), px);
        s.chrome.hover = Some((Part::Day, 0, 20));
        let hov = render(&mut s, w, h);
        let (hx, hy) = center(&s, (Part::Day, 0, 20));
        assert_ne!(hov[hy as usize * w as usize + (hx - 13.5) as usize], px[hy as usize * w as usize + (hx - 13.5) as usize]);
    }

    #[test]
    fn veil_covers_the_board_and_the_hud_but_not_the_panel() {
        let (w, h) = (900, 700);
        let mut s = Scene::default();
        s.put_node(Node { id: "n".into(), x: 0.0, y: 0.0, w: 900.0, h: 700.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: Some(0x88cc88), footer: String::new(), title_prefix: String::new() });
        let plain = render(&mut s, w, h);
        // No transition: no veil, and the frame is the same.
        assert_eq!(render(&mut s, w, h), plain);
        // An iris: black out of the circle, the board in it.
        s.veil = Some(Veil { color: 0x000000, alpha: 1.0, radius: Some(0.3), center: Some((300.0, 300.0)) });
        let px = render(&mut s, w, h);
        let at = |px: &[u32], x: usize, y: usize| px[y * w as usize + x];
        assert_eq!(at(&px, 5, 5), 0xff000000);
        assert_eq!(at(&px, 895, 695), 0xff000000);
        assert_eq!(at(&px, 300, 300), at(&plain, 300, 300));
        // 1 is the distance to the farthest corner: 0.3 of it is about 223 pixels.
        assert_eq!(at(&px, 300 + 215, 300), at(&plain, 300 + 215, 300));
        assert_eq!(at(&px, 300 + 232, 300), 0xff000000);
        // A closed iris covers all; the default center is the canvas center.
        s.veil = Some(Veil { color: 0x102030, alpha: 1.0, radius: Some(0.0), center: None });
        assert!(render(&mut s, w, h).iter().all(|&p| p == 0xff102030));
        s.veil = Some(Veil { color: 0x000000, alpha: 1.0, radius: Some(0.1), center: None });
        let px = render(&mut s, w, h);
        assert_eq!(at(&px, 450, 350), at(&plain, 450, 350));
        assert_eq!(at(&px, 300, 300), 0xff000000);
        // A fade: a uniform veil at half opacity.
        s.veil = Some(Veil { color: 0x000000, alpha: 0.5, radius: None, center: None });
        let px = render(&mut s, w, h);
        assert!(near(at(&px, 450, 350), crate::render::mix(at(&plain, 450, 350) & 0xffffff, 0, 0.5), 2));
        // The panel draws above the veil.
        s.chrome.set_panel(Some(send_panel(None)));
        s.veil = None;
        let open = render(&mut s, w, h);
        s.veil = Some(Veil { color: 0x000000, alpha: 1.0, radius: Some(0.0), center: None });
        let veiled = render(&mut s, w, h);
        let (b, _) = s.chrome.panel_map.clone().unwrap();
        let (x, y) = (((b[0] + b[2]) / 2.0) as usize, ((b[1] + b[3]) / 2.0) as usize);
        assert_eq!(at(&veiled, x, y), at(&open, x, y));
        assert_eq!(at(&veiled, 5, 5), 0xff000000);
        // Back to no veil: the frame of the board again, and partial frames stay exact.
        s.chrome.set_panel(None);
        s.veil = None;
        assert_eq!(render(&mut s, w, h), plain);
        partial_equals_full(&mut s, vec![
            Box::new(|s: &mut Scene| s.veil = Some(Veil { color: 0, alpha: 1.0, radius: Some(0.5), center: None })),
            Box::new(|s: &mut Scene| s.veil = Some(Veil { color: 0, alpha: 1.0, radius: Some(0.4), center: None })),
            Box::new(|s: &mut Scene| s.veil = None),
        ]);
    }

    /// A panel with one field item and no buttons.
    fn field_panel(value: &str, placeholder: &str, caret: Option<usize>) -> Panel {
        let mut p = send_panel(None);
        p.buttons.clear();
        p.footer.clear();
        p.sections = vec![Section { column: 0,
            label: String::new(),
            items: vec![Item::Field { label: "Model".into(), value: value.into(), placeholder: placeholder.into(), detail: "Any model name".into(), caret, error: String::new() }],
        }];
        p
    }

    /// The pixels of the box B [X0 Y0 X1 Y1] in PX, a canvas 900 pixels wide.
    fn area(px: &[u32], b: [f64; 4]) -> Vec<u32> {
        (b[1] as usize..b[3] as usize).flat_map(|y| (b[0] as usize..b[2] as usize).map(move |x| px[y * 900 + x])).collect()
    }

    #[test]
    fn field_draws_its_box_placeholder_caret_and_scroll() {
        let mut s = Scene::default();
        let t = s.theme.clone();
        s.chrome.set_panel(Some(field_panel("", "Type a model", None)));
        let empty = render(&mut s, 900, 600);
        let b = s.chrome.panel_map.as_ref().unwrap().1.iter().find(|h| h.0 == (Part::Field, 0, 0)).unwrap().1;
        assert_eq!(b[2] - b[0], 480.0 - 2.0 * PAD);
        assert_eq!(b[3] - b[1], FIELD_H);
        let (cx, cy) = ((b[0] + b[2]) / 2.0, (b[1] + b[3]) / 2.0);
        assert_eq!(s.panel_hit(cx, cy), Some(Some((Part::Field, 0, 0))));
        // The focus ring on the left edge of the box.
        assert!(near(empty[cy as usize * 900 + b[0] as usize], t.selection, 40), "{:x}", empty[cy as usize * 900 + b[0] as usize]);
        // The placeholder is dim: some ink, none as dark as the title color.
        let inner = [b[0] + 8.0, b[1] + 4.0, b[2] - 8.0, b[3] - 4.0];
        let ink = |px: &[u32]| area(px, inner).iter().map(|p| 255 - (p & 0xff) as i32).max().unwrap();
        let dim = ink(&empty);
        assert!(dim > 40 && dim < 200, "{dim}");
        s.chrome.set_panel(Some(field_panel("sonnet", "Type a model", None)));
        let value = render(&mut s, 900, 600);
        assert!(ink(&value) > dim + 30, "{} {dim}", ink(&value));
        // A caret at the end of the value: a thin column of the title color after the text.
        let caret = |px: &[u32]| (inner[0] as usize..inner[2] as usize).filter(|&x| (b[1] as usize + 10..b[3] as usize - 10).all(|y| near(px[y * 900 + x], t.title, 60))).collect::<Vec<_>>();
        assert!(caret(&value).is_empty());
        s.chrome.set_panel(Some(field_panel("sonnet", "Type a model", Some(6))));
        let edit = render(&mut s, 900, 600);
        let c = caret(&edit);
        assert!(!c.is_empty() && c.len() <= 3 && (c[0] as f64) < cx, "{c:?}");
        // A long value: an ellipsis keeps the text in the box. During an edit with the caret at
        // the end, the text moves left: the caret is at the right end of the box, and the
        // start of the text does not show.
        let long = "a-very-long-model-name-".repeat(6);
        s.chrome.set_panel(Some(field_panel(&long, "", None)));
        let cut = render(&mut s, 900, 600);
        s.chrome.set_panel(Some(field_panel(&long, "", Some(long.chars().count()))));
        let moved = render(&mut s, 900, 600);
        let c = caret(&moved);
        assert!(!c.is_empty() && c[0] as f64 > b[2] - FIELD_PAD - 6.0, "{c:?}");
        let head = [b[0] + FIELD_PAD, b[1] + 4.0, b[0] + FIELD_PAD + 40.0, b[3] - 4.0];
        assert_ne!(area(&cut, head), area(&moved, head));
        // No ink out of the box: the panel fill at the right of the box.
        assert!((b[1] as usize..b[3] as usize).all(|y| near(moved[y * 900 + b[2] as usize + 4], t.fill, 1)));
        // A caret at the start of the long value: no move, the start shows as without edit.
        s.chrome.set_panel(Some(field_panel(&long, "", Some(0))));
        let start = render(&mut s, 900, 600);
        let head = [b[0] + FIELD_PAD + 4.0, b[1] + 4.0, b[0] + FIELD_PAD + 40.0, b[3] - 4.0];
        assert_eq!(area(&cut, head), area(&start, head));
        // A hover darkens the border.
        s.chrome.set_panel(Some(field_panel("x", "", None)));
        s.chrome.hover = Some((Part::Field, 0, 0));
        let mut p = field_panel("x", "", None);
        p.focus = None;
        s.chrome.set_panel(Some(p));
        let hov = render(&mut s, 900, 600);
        s.chrome.hover = None;
        let plain = render(&mut s, 900, 600);
        let edge = (cy as usize) * 900 + b[0] as usize;
        assert!((hov[edge] & 0xff) < (plain[edge] & 0xff), "{:x} {:x}", hov[edge], plain[edge]);
    }

    #[test]
    fn field_error_has_the_danger_color() {
        let dark = Theme { background: 0x1b1c20, fill: 0x25272c, border: 0x3b3e46, title: 0xececef, text: 0xa6abb5, edge: 0x6f7584, selection: 0x6d9bff, font: "Sans 10".into() };
        for theme in [Theme::default(), dark] {
            let mut s = Scene::default();
            s.set_theme(theme.clone());
            let red = danger(&theme);
            assert!(contrast(red, theme.fill) >= 4.5, "{red:x}");
            assert!((red >> 16) & 0xff > (red & 0xff) + 60, "not red: {red:x}");
            let with = |error: &str, focus: bool| {
                let mut p = field_panel("x", "", None);
                if let Item::Field { error: e, .. } = &mut p.sections[0].items[0] {
                    *e = error.into();
                }
                if !focus {
                    p.focus = None;
                }
                p
            };
            for focus in [false, true] {
                s.chrome.set_panel(Some(with("", focus)));
                let plain = render(&mut s, 900, 600);
                let b = s.chrome.panel_map.as_ref().unwrap().1.iter().find(|h| h.0 == (Part::Field, 0, 0)).unwrap().1;
                s.chrome.set_panel(Some(with("Use #rrggbb", focus)));
                let bad = render(&mut s, 900, 600);
                // The left edge of the box has the danger color, also with the focus ring.
                let edge = ((b[1] + b[3]) / 2.0) as usize * 900 + b[0] as usize;
                assert!(!near(plain[edge], red, 40) && near(bad[edge], red, 40), "{:x} {:x}", plain[edge], bad[edge]);
                // Below the box: the error in place of the detail, in the danger color.
                let below = [b[0], b[3] + 2.0, b[2], b[3] + 22.0];
                assert!(area(&bad, below).iter().any(|&p| near(p, red, 30)), "no red text");
                assert!(!area(&plain, below).iter().any(|&p| near(p, red, 30)));
            }
        }
    }

    fn toast(action: &str) -> Toast {
        Toast { text: "3 cards archived".into(), icon: None, action: action.into(), hint: "C-/".into(), icon_colors: false }
    }

    #[test]
    fn panel_and_toast_icon_in_the_colors_of_its_image() {
        const GREEN: u32 = 0x16a34a;
        let green = image::load(&green_svg());
        let greens = |px: &[u32], b: [f64; 4]| area(px, b).iter().filter(|&&p| near(p, GREEN, 2)).count();
        for colors in [true, false] {
            let mut s = Scene::default();
            s.chrome.set_panel(Some(Panel { icon: green.clone(), icon_colors: colors, ..send_panel(None) }));
            s.chrome.toast = Some(Toast { icon: green.clone(), icon_colors: colors, ..toast("Undo") });
            let px = render(&mut s, 900, 700);
            let b = s.chrome.panel_map.as_ref().unwrap().0;
            let head = [b[0], b[1], b[0] + PAD + ICON + 4.0, b[1] + TOP + ICON + 4.0];
            let tb = s.chrome.toast_map.unwrap().0;
            let lead = [tb[0], tb[1], tb[0] + TOAST_PAD + TOAST_ICON + 2.0, tb[3]];
            if colors {
                // The 2:1 image fits the square of the icon: 20 x 10 in the panel, 16 x 8 in the toast.
                assert!((180..=200).contains(&greens(&px, head)), "{}", greens(&px, head));
                assert!((112..=128).contains(&greens(&px, lead)), "{}", greens(&px, lead));
            } else {
                // The monochrome icon is in the ink of the title and of the toast text.
                assert_eq!(greens(&px, head), 0);
                assert_eq!(greens(&px, lead), 0);
            }
        }
    }

    /// A banner of an SVG of FILL, 2:1, HEIGHT logical pixels high.
    fn banner(fill: &str, height: f64) -> Banner {
        let svg = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" width="40" height="20"><rect width="40" height="20" fill="{fill}"/></svg>"#);
        Banner { image: image::from_svg(&svg), height }
    }

    #[test]
    fn banner_draws_centered_hits_and_centers_the_header() {
        const GREEN: u32 = 0x16a34a;
        let t = Theme::default();
        let mut s = Scene::default();
        // The icon in its own green does not show with a banner.
        let mut p = Panel { icon: image::load(&green_svg()), icon_colors: true, banner: Some(banner("#16a34a", 100.0)), ..send_panel(None) };
        p.sections.clear();
        p.buttons.clear();
        p.footer.clear();
        s.chrome.set_panel(Some(p));
        let px = render(&mut s, 900, 700);
        let b = s.chrome.panel_map.as_ref().unwrap().0;
        assert_eq!((b[0], b[2] - b[0]), (210.0, 480.0));
        let greens = |px: &[u32], b: [f64; 4]| area(px, b).iter().filter(|&&p| near(p, GREEN, 2)).count();
        // 200 x 100 from TOP, centered on the panel, and no other green.
        let bb = [350.0, b[1] + TOP, 550.0, b[1] + TOP + 100.0];
        assert_eq!(greens(&px, bb), 200 * 100);
        assert_eq!(greens(&px, [0.0, 0.0, 900.0, 700.0]), 200 * 100);
        assert_eq!(s.panel_hit(450.0, b[1] + TOP + 50.0), Some(Some((Part::Banner, 0, 0))));
        assert_eq!(s.panel_hit(345.0, b[1] + TOP + 50.0), Some(Some((Part::Body, 0, 0))));
        // The title and the subtitle start BANNER_GAP below it, centered on the panel.
        let ink = |px: &[u32], y0: f64, y1: f64| {
            let xs: Vec<usize> = (y0 as usize..y1 as usize).flat_map(|y| (b[0] as usize + 2..b[2] as usize - 2).filter(move |&x| !near(px[y * 900 + x], t.fill, 8))).collect();
            (*xs.iter().min().unwrap(), *xs.iter().max().unwrap())
        };
        let head = b[1] + TOP + 100.0 + BANNER_GAP;
        assert!(area(&px, [b[0] + 2.0, bb[3], b[2] - 2.0, head]).iter().all(|&p| near(p, t.fill, 8)));
        let (x0, x1) = ink(&px, head, b[3] - 4.0);
        assert!(((x0 + x1) as f64 / 2.0 - 450.0).abs() <= 2.0, "{x0} {x1}");
        // The banner gets smaller to fit the content width: 440 x 220 for a height of 400.
        s.chrome.panel.as_mut().unwrap().banner = Some(banner("#16a34a", 400.0));
        s.chrome.generation += 1;
        let px = render(&mut s, 900, 700);
        let b = s.chrome.panel_map.as_ref().unwrap().0;
        assert_eq!(greens(&px, [0.0, 0.0, 900.0, 700.0]), 440 * 220);
        assert_eq!(greens(&px, [230.0, b[1] + TOP, 670.0, b[1] + TOP + 220.0]), 440 * 220);
        // A new image in place: same box, its own colors. A banner that cannot be read keeps its place.
        let red = banner("#dc2626", 400.0).image;
        assert!(s.chrome.set_banner(red));
        let px2 = render(&mut s, 900, 700);
        assert_eq!(area(&px2, [230.0, b[1] + TOP, 670.0, b[1] + TOP + 220.0]).iter().filter(|&&p| near(p, 0xdc2626, 2)).count(), 440 * 220);
        assert!(s.chrome.set_banner(None));
        let px3 = render(&mut s, 900, 700);
        let b = s.chrome.panel_map.as_ref().unwrap().0;
        assert!(area(&px3, [b[0] + 14.0, b[1] + 2.0, b[2] - 14.0, b[1] + TOP + 400.0 + BANNER_GAP]).iter().all(|&p| near(p, t.fill, 8)));
        assert_eq!(s.panel_hit(450.0, b[1] + TOP + 50.0), Some(Some((Part::Body, 0, 0))));
        // No banner: set_banner does nothing.
        s.chrome.set_panel(Some(send_panel(None)));
        assert!(!s.chrome.set_banner(banner("#16a34a", 100.0).image));
        assert_eq!(Part::parse("banner"), Some(Part::Banner));
        assert_eq!(Part::Banner.name(), "banner");
    }

    #[test]
    fn banner_changes_leave_no_trace_and_no_rasters() {
        let mut s = Scene::default();
        s.chrome.set_panel(Some(Panel { banner: Some(banner("#16a34a", 80.0)), ..send_panel(None) }));
        partial_equals_full(&mut s, vec![Box::new(|s| assert!(s.chrome.set_banner(banner("#dc2626", 80.0).image)))]);
        // 100 new images: the rasters of each image that goes leave the cache.
        render(&mut s, 900, 700);
        let n = image::cached_rasters();
        for k in 0..100 {
            s.chrome.set_banner(banner(&format!("#{:06x}", k * 997), 80.0).image);
            render(&mut s, 900, 700);
        }
        assert_eq!(image::cached_rasters(), n);
        s.chrome.set_panel(None);
        assert_eq!(image::cached_rasters(), n - 1);
    }

    #[test]
    fn toast_draws_at_the_bottom_center_and_hits() {
        let mut s = Scene::default();
        let plain = render(&mut s, 900, 700);
        s.chrome.toast = Some(toast("Undo"));
        let px = render(&mut s, 900, 700);
        let t = s.theme.clone();
        let (b, action) = s.chrome.toast_map.unwrap();
        let a = action.unwrap();
        // Centered, 24 logical pixels above the bottom, at most 480 wide.
        assert!(((b[0] + b[2]) / 2.0 - 450.0).abs() <= 1.0, "{b:?}");
        assert_eq!((b[3], b[3] - b[1]), (700.0 - TOAST_BOTTOM, TOAST_H));
        assert!(b[2] - b[0] <= TOAST_W && b[2] - b[0] > 150.0, "{b:?}");
        // The inverse surface: the title color at the left inside, and the accent in the action.
        assert!(near(px[(b[1] + 4.0) as usize * 900 + b[0] as usize + 12], t.title, 1));
        assert!(area(&px, a).iter().any(|&p| tint(p) > 60), "no accent");
        // The hits: the action, the rest of the toast, out of it.
        assert_eq!(s.toast_hit((a[0] + a[2]) / 2.0, (a[1] + a[3]) / 2.0), Some(true));
        assert_eq!(s.toast_hit(b[0] + 6.0, b[1] + 6.0), Some(false));
        assert_eq!(s.toast_hit(5.0, 5.0), None);
        // The hover gives the action a fill.
        s.chrome.toast_hover = true;
        let hov = render(&mut s, 900, 700);
        assert_ne!(area(&hov, a), area(&px, a));
        // A long text has an ellipsis: the toast stays 480 wide.
        s.chrome.toast.as_mut().unwrap().text = "A long message ".repeat(20);
        render(&mut s, 900, 700);
        let (b, _) = s.chrome.toast_map.unwrap();
        assert_eq!(b[2] - b[0], TOAST_W);
        // No action: no action box. Half opacity, a rise. Opacity 0: nothing.
        s.chrome.toast = Some(toast(""));
        render(&mut s, 900, 700);
        assert!(s.chrome.toast_map.unwrap().1.is_none());
        s.chrome.toast_alpha = 0.5;
        s.chrome.toast_rise = 8.0;
        render(&mut s, 900, 700);
        assert_eq!(s.chrome.toast_map.unwrap().0[3], 700.0 - TOAST_BOTTOM + 8.0);
        s.chrome.toast_alpha = 0.0;
        assert_eq!(render(&mut s, 900, 700), plain);
        assert_eq!(s.toast_hit(450.0, 660.0), None);
        // A dark theme: a dark surface above the panel fill, light text, a readable accent.
        s.set_theme(Theme { background: 0x1b1c20, fill: 0x25272c, border: 0x3b3e46, title: 0xececef, text: 0xa6abb5, edge: 0x6f7584, selection: 0x6d9bff, font: "Sans 10".into() });
        s.chrome.toast_alpha = 1.0;
        s.chrome.toast_rise = 0.0;
        s.chrome.toast_hover = false;
        s.chrome.toast = Some(toast("Undo"));
        let dark = render(&mut s, 900, 700);
        let (b, a) = s.chrome.toast_map.unwrap();
        let surface = dark[(b[1] + 4.0) as usize * 900 + b[0] as usize + 12] & 0xffffff;
        assert!(near(surface, mix(0x25272c, 0xececef, 0.06), 2), "{surface:x}");
        assert!(luminance(surface) < 0.05);
        let inside = [b[0] + 8.0, b[1] + 6.0, b[2] - 8.0, b[3] - 6.0];
        assert!(area(&dark, inside).iter().any(|&p| contrast(p & 0xffffff, surface) >= 10.0), "no light text");
        let a = a.unwrap();
        assert!(area(&dark, a).iter().any(|&p| contrast(p & 0xffffff, surface) >= 4.5), "accent too dark");
    }

    #[test]
    fn toast_goes_above_the_minimap_on_a_narrow_canvas() {
        let mut s = Scene::default();
        s.set_minimap(true);
        s.chrome.toast = Some(toast("Undo"));
        // A wide canvas: the toast stays at the bottom.
        render(&mut s, 1200, 600);
        assert_eq!(s.chrome.toast_map.unwrap().0[3], 600.0 - TOAST_BOTTOM);
        // A narrow canvas: the toast is above the top of the minimap, and takes its hits there.
        render(&mut s, 560, 600);
        let (b, _) = s.chrome.toast_map.unwrap();
        assert!(b[2] > 560.0 - MINIMAP_MARGIN - MINIMAP_W, "{b:?}");
        assert_eq!(b[3], 600.0 - MINIMAP_MARGIN - MINIMAP_H - TOAST_GAP);
        assert_eq!(s.toast_hit(b[0] + 6.0, b[1] + 6.0), Some(false));
        // Without the minimap, the toast is at the bottom again.
        s.set_minimap(false);
        render(&mut s, 560, 600);
        assert_eq!(s.chrome.toast_map.unwrap().0[3], 600.0 - TOAST_BOTTOM);
    }

    #[test]
    fn toast_frames_are_partial_and_small() {
        let mut s = Scene::default();
        for k in 0..12 {
            let (x, y) = (30.0 + (k % 4) as f64 * 220.0, 30.0 + (k / 4) as f64 * 140.0);
            s.put_node(Node { id: format!("n{k}"), x, y, w: 180.0, h: 90.0, title: format!("Card {k}"), markup: "Body text".into(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() });
        }
        type Step = Box<dyn Fn(&mut Scene)>;
        let changes: Vec<Step> = vec![
            // A centered panel first: then a toast frame must not draw the panel again.
            Box::new(|s| s.chrome.set_panel(Some(send_panel(None)))),
            Box::new(|s| {
                s.chrome.toast = Some(toast("Undo"));
                s.chrome.toast_alpha = 0.2;
                s.chrome.toast_rise = 6.0;
            }),
            Box::new(|s| {
                s.chrome.toast_alpha = 0.7;
                s.chrome.toast_rise = 2.0;
            }),
            Box::new(|s| {
                s.chrome.toast_alpha = 1.0;
                s.chrome.toast_rise = 0.0;
            }),
            Box::new(|s| s.chrome.toast_hover = true),
            Box::new(|s| s.chrome.toast.as_mut().unwrap().text = "A new toast".into()),
            Box::new(|s| s.chrome.toast_alpha = 0.4),
            Box::new(|s| s.chrome.toast = None),
            Box::new(|s| s.chrome.set_panel(None)),
            // Without a panel.
            Box::new(|s| s.chrome.toast = Some(toast("Undo"))),
            Box::new(|s| s.chrome.toast_alpha = 0.5),
        ];
        let d = partial_equals_full(&mut s, changes);
        for k in [1, 2, 3, 4, 5, 6, 7, 9, 10] {
            let boxes = d[k].as_ref().unwrap_or_else(|| panic!("step {k}"));
            let area: i32 = boxes.iter().map(|b| b[2] * b[3]).sum();
            // The toast and its shadow, on the grid of the dirty boxes: far less than the panel.
            assert!(area > 0 && area <= (480 + 2 * 48 + 16) * (40 + 2 * 48 + 16 + 8) * 2, "step {k}: {boxes:?}");
        }
    }

    #[test]
    fn title_pill_places_hits_and_hovers() {
        let mut s = Scene::default();
        let plain = render(&mut s, 800, 400);
        s.chrome.title = Some(BoardTitle { title: "Board of the week".into(), subtitle: "12 cards".into(), icon: None, hover: false });
        let px = render(&mut s, 800, 400);
        let t = s.theme.clone();
        let [x0, y0, x1, y1] = s.chrome.title_map.unwrap();
        assert_eq!((x0, y0, y1 - y0), (8.0, 8.0, 44.0));
        assert!(near(px[30 * 800 + 12], t.fill, 1));
        assert!(s.title_hit(20.0, 20.0) && !s.title_hit(x1 + 2.0, 20.0));
        // The subtitle is dim, after the title: some pixels of the text color at the right.
        assert!((x1 as usize - 60..x1 as usize - 16).any(|x| (20..40).any(|y| near(px[y * 800 + x], t.text, 40))));
        // A hover darkens the fill.
        s.chrome.title.as_mut().unwrap().hover = true;
        let hov = render(&mut s, 800, 400);
        assert!(near(hov[30 * 800 + 12], mix(t.fill, t.title, 0.05), 1));
        // A toolbar at the top left: the pill goes to its right. A toolbar at the top right
        // limits a long title.
        s.toolbar = Some(Toolbar { anchor: (0.0, 0.0), vertical: false, buttons: vec![ToolButton { key: "a".into(), icon: None, tip: String::new(), state: ButtonState::Normal, badge: String::new(), progress: None, color: None, spin: false }] });
        render(&mut s, 800, 400);
        assert_eq!(s.chrome.title_map.unwrap()[0], 8.0 + 44.0 + 8.0);
        s.toolbar.as_mut().unwrap().anchor = (1.0, 0.0);
        s.chrome.title.as_mut().unwrap().title = "A very long title ".repeat(10);
        render(&mut s, 300, 400);
        let [_, _, x1, _] = s.chrome.title_map.unwrap();
        assert!(x1 <= 300.0 - 8.0 - 44.0 - 8.0, "{x1}");
        // Out of the panel scrim: a centered panel covers the pill with its scrim.
        s.chrome.title = None;
        s.toolbar = None;
        assert_eq!(render(&mut s, 800, 400), plain);
    }

    #[test]
    fn empty_hint_draws_centered_and_fades() {
        let mut s = Scene::default();
        let plain = render(&mut s, 800, 600);
        s.chrome.hint = Some(EmptyHint { title: "An empty board".into(), text: "Add a card to start.".into(), keys: vec![("n".into(), "New card".into()), ("C-y".into(), "Paste".into())], alpha: 1.0 });
        let px = render(&mut s, 800, 600);
        let changed: Vec<usize> = (0..px.len()).filter(|&i| px[i] != plain[i]).collect();
        let xs: Vec<usize> = changed.iter().map(|i| i % 800).collect();
        let ys: Vec<usize> = changed.iter().map(|i| i / 800).collect();
        let (x0, x1) = (*xs.iter().min().unwrap(), *xs.iter().max().unwrap());
        let (y0, y1) = (*ys.iter().min().unwrap(), *ys.iter().max().unwrap());
        // Centered in x, a little above the middle in y.
        assert!(((x0 + x1) as i32 / 2 - 400).abs() <= 6, "{x0} {x1}");
        assert!((y0 + y1) / 2 < 300 && y1 > 280, "{y0} {y1}");
        // The title is dark: the title color at some pixel.
        assert!(changed.iter().any(|&i| near(px[i], s.theme.title, 30)));
        // Half opacity: lighter ink. Opacity 0: nothing.
        s.chrome.hint.as_mut().unwrap().alpha = 0.5;
        let half = render(&mut s, 800, 600);
        let dark = |v: &[u32]| changed.iter().map(|&i| 255 - (v[i] & 0xff) as i64).sum::<i64>();
        assert!(dark(&half) < dark(&px) && dark(&half) > 0);
        s.chrome.hint.as_mut().unwrap().alpha = 0.0;
        assert_eq!(render(&mut s, 800, 600), plain);
    }

    #[test]
    fn guide_draws_above_all_and_part_box_finds_the_parts() {
        let (w, h) = (900, 700);
        let view = View { x: -10.0, y: -20.0, zoom: 1.5 };
        let draw = |s: &mut Scene| {
            let mut px = vec![0u32; (w * h) as usize];
            unsafe { s.render(px.as_mut_ptr(), w, h, view) }.unwrap();
            px
        };
        let at = |px: &[u32], x: f64, y: f64| px[y as usize * w as usize + x as usize];
        let mut s = Scene::default();
        s.put_node(Node { id: "n".into(), x: -10.0, y: -20.0, w: 900.0, h: 700.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: Some(0x88cc88), footer: String::new(), title_prefix: String::new() });
        s.toolbar = Some(Toolbar { anchor: (0.0, 0.0), vertical: false, buttons: vec![ToolButton { key: "a".into(), icon: None, tip: String::new(), state: ButtonState::Normal, badge: String::new(), progress: None, color: None, spin: false }] });
        // Before the first frame: no box.
        assert_eq!(s.part_box(Target::Toolbar("a".into())), None);
        s.chrome.set_panel(Some(send_panel(None)));
        s.chrome.toast = Some(toast("Undo"));
        let plain = draw(&mut s);
        let world = |b: [f64; 4]| ((b[0] + b[2]) / 2.0 / view.zoom + view.x, (b[1] + b[3]) / 2.0 / view.zoom + view.y);
        // The toolbar button is in the toolbar, and its center hits it.
        let tb = s.toolbar_box(w as f64, h as f64).unwrap();
        let b = s.part_box(Target::Toolbar("a".into())).unwrap();
        assert!(tb[0] <= b[0] && b[2] <= tb[2] && tb[1] <= b[1] && b[3] <= tb[3], "{tb:?} {b:?}");
        let (x, y) = world(b);
        assert_eq!(s.toolbar_hit(x, y).as_deref(), Some("a"));
        assert_eq!(s.part_box(Target::Toolbar("b".into())), None);
        assert_eq!(s.part_box(Target::Popover("a".into())), None);
        // The panel button: its center hits it.
        let b = s.part_box(Target::Panel((Part::Button, 1, 0))).unwrap();
        let (x, y) = world(b);
        assert_eq!(s.panel_hit(x, y), Some(Some((Part::Button, 1, 0))));
        assert_eq!(s.part_box(Target::Panel((Part::Button, 9, 0))), None);
        // The guide: the pointer on the button with its frame, a ripple, two keys and a subtitle.
        let (cx, cy) = ((b[0] + b[2]) / 2.0, (b[1] + b[3]) / 2.0);
        let guide = Guide { pointer: Some((cx, cy, 0.0)), ripple: Some((cx, cy, 0.3)), frame: Some((b, 1.0)), text: "Send the card".into(), keys: vec!["C-x".into(), "s".into()], key_press: 0.0, bottom: 24.0, progress: None };
        s.guide = Some(guide.clone());
        let px = draw(&mut s);
        // The pointer draws above the panel: white in its arrow, near its tip.
        assert_eq!(at(&px, cx + 3.0, cy + 8.0) & 0xffffff, 0xffffff);
        assert_ne!(at(&plain, cx + 3.0, cy + 8.0) & 0xffffff, 0xffffff);
        // The frame: the selection color just out of the button box.
        let t = s.theme.clone();
        assert!(near(at(&px, cx, b[1] - 6.0), t.selection, 40), "{:x}", at(&px, cx, b[1] - 6.0));
        // The subtitle draws above the toast: the background of the theme at 92 % over it.
        let (x, y) = (450.0, 700.0 - 24.0 - 4.0);
        assert!(near(at(&px, x, y), mix(at(&plain, x, y) & 0xffffff, t.background, 0.92), 3), "{:x} {:x}", at(&px, x, y), at(&plain, x, y));
        // The guide takes no click: the hits stay.
        let (x, y) = world(b);
        assert_eq!(s.panel_hit(x, y), Some(Some((Part::Button, 1, 0))));
        assert_eq!(s.toast_hit(450.0 / view.zoom + view.x, (700.0 - 24.0 - 20.0) / view.zoom + view.y), Some(false));
        // No guide: the frame of the board again.
        s.guide = None;
        assert_eq!(draw(&mut s), plain);
        // The partial frames stay exact as the guide moves, changes and goes.
        s.guide = Some(guide);
        partial_equals_full(&mut s, vec![
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().pointer = Some((300.0, 200.0, 1.0))),
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().ripple = None),
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().text = "Another text, longer than the first one".into()),
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().key_press = 1.0),
            Box::new(|s: &mut Scene| s.guide = None),
        ]);
    }

    #[test]
    fn guide_progress_draws_a_foot_and_a_bar() {
        let (w, h) = (900, 700);
        let mut s = Scene::default();
        s.put_node(Node { id: "n".into(), x: 0.0, y: 0.0, w: 900.0, h: 700.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: Some(0x88cc88), footer: String::new(), title_prefix: String::new() });
        let plain = render(&mut s, w, h);
        let accent = s.theme.selection;
        let guide = Guide { text: "Send the card".into(), bottom: 24.0, ..Guide::default() };
        let progress = |step, paused| Some((step, 40, paused, "Space pause, arrows steps, Escape quit".to_string()));
        let mut draw = |text: &str, p: Option<(i64, i64, bool, String)>| {
            s.guide = Some(Guide { text: text.into(), progress: p, ..guide.clone() });
            render(&mut s, w, h)
        };
        // The first row that the pill changes in the column at the center.
        let top = |px: &[u32]| (0..h).find(|&y| px[(y * w + 450) as usize] != plain[(y * w + 450) as usize]).unwrap();
        let accents = |px: &[u32], ix: &mut dyn Iterator<Item = i32>| ix.filter(|&i| near(px[i as usize], accent, 40)).count();
        let (no_foot, foot, full, pause) = (draw("Send the card", None), draw("Send the card", progress(12, false)), draw("Send the card", progress(40, false)), draw("Send the card", progress(12, true)));
        // The foot and the bar make the pill higher; its bottom stays.
        assert!(top(&foot) + 20 < top(&no_foot), "{} {}", top(&foot), top(&no_foot));
        // The bar: 8 logical pixels above the pill bottom, filled in the accent color on STEP / COUNT.
        let bar = (700 - 24 - 8 - 2) * w;
        let (part, all) = (accents(&foot, &mut (bar..bar + w)), accents(&full, &mut (bar..bar + w)));
        assert!(part > 0 && part * 2 < all, "{part} {all}");
        // In pause, the border of the pill takes the accent color: at the top and the bottom of
        // the column at the center (the bar fill does not reach it at 12 / 40).
        let column = |px: &[u32]| accents(px, &mut (0..h).map(|y| y * w + 450));
        assert_eq!(column(&foot), 0);
        assert!(column(&pause) >= 2, "{}", column(&pause));
        // Without a text, the pill shows the foot and the bar only.
        let bare = draw("", progress(12, false));
        assert!(top(&bare) > top(&foot) && accents(&bare, &mut (bar..bar + w)) == part);
        // The partial frames stay exact as the progress changes and goes.
        s.guide = Some(Guide { progress: progress(12, false), ..guide });
        partial_equals_full(&mut s, vec![
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().progress = Some((13, 40, false, String::new()))),
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().progress = Some((13, 40, true, "Space".into()))),
            Box::new(|s: &mut Scene| s.guide.as_mut().unwrap().progress = None),
        ]);
    }
}
