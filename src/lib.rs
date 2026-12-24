//! Emacs glue for `rary-core`: the functions of docs/module-api.md.

pub mod elk;
pub mod image;
pub mod inline;
pub mod keys;
pub mod layout;
pub mod pixbuf;
pub mod render;
pub mod stroke;
pub mod tone;

use std::cell::{Cell, RefCell};
use std::collections::{HashMap, HashSet};
use std::time::Instant;

use emacs::{defun, Env, Error, IntoLisp, Result, Value, Vector};
use render::route::Link;
use render::panel;
use render::{Backdrop, ButtonState, Decor, Edge, EdgeKind, Fill, HudItem, ImageLabel, Ink, Node, NodeKind, Popover, Scene, Shape, Side, Theme, ToolButton, Toolbar, View};

emacs::plugin_is_GPL_compatible!();

// The `emacs-32-experimental` feature makes the init fail with a Lisp error when
// the env of the running Emacs is smaller than `struct emacs_env_32`.
#[emacs::module(name = "rary-core")]
fn init(_: &Env) -> Result<()> {
    Ok(())
}

// Pango objects are not `Send`, so the scenes are thread-local. Emacs calls modules on its main thread.
thread_local! {
    static BOARDS: RefCell<HashMap<i64, Scene>> = RefCell::new(HashMap::new());
    static NEXT: Cell<i64> = const { Cell::new(1) };
}

/// Call F with the scene of BOARD. F must not call Lisp.
fn with_board<T>(board: i64, f: impl FnOnce(&mut Scene) -> Result<T>) -> Result<T> {
    BOARDS.with(|b| match b.borrow_mut().get_mut(&board) {
        Some(s) => f(s),
        None => Err(Error::msg(format!("Unknown board {board}"))),
    })
}

fn unknown(what: &str, id: &str) -> Error {
    Error::msg(format!("Unknown {what} ID: {id}"))
}

/// Integer or float to f64.
fn num(v: Value<'_>) -> Result<f64> {
    v.into_rust::<f64>().or_else(|_| v.into_rust::<i64>().map(|i| i as f64))
}

fn sized<'e>(v: Vector<'e>, len: usize, what: &str) -> Result<Vector<'e>> {
    if v.len() == len {
        Ok(v)
    } else {
        Err(Error::msg(format!("{what} vector has length {}, not {len}", v.len())))
    }
}

fn id(v: Value<'_>) -> Result<String> {
    let s: String = v.into_rust()?;
    if s.is_empty() {
        return Err(Error::msg("Empty ID"));
    }
    Ok(s)
}

fn color(v: Value<'_>) -> Result<u32> {
    Ok(v.into_rust::<i64>()? as u32 & 0xffffff)
}

/// [ID X Y W H TITLE MARKUP KIND COLOR], [ID X Y W H TITLE MARKUP KIND COLOR FOOTER] or
/// [ID X Y W H TITLE MARKUP KIND COLOR FOOTER TITLE-PREFIX]
fn node(v: Vector<'_>) -> Result<Node> {
    let v = if v.len() == 10 || v.len() == 11 { v } else { sized(v, 9, "Node")? };
    Ok(Node {
        id: id(v.get(0)?)?,
        x: num(v.get(1)?)?,
        y: num(v.get(2)?)?,
        w: num(v.get(3)?)?,
        h: num(v.get(4)?)?,
        title: v.get(5)?,
        markup: v.get(6)?,
        kind: NodeKind::parse(&v.get::<String>(7)?),
        color: v.get::<Option<Value>>(8)?.map(color).transpose()?,
        footer: if v.len() >= 10 { v.get(9)? } else { String::new() },
        title_prefix: if v.len() == 11 { v.get(10)? } else { String::new() },
    })
}

/// [ID FROM-ID TO-ID LABEL KIND]
fn edge(v: Vector<'_>) -> Result<Edge> {
    let v = sized(v, 5, "Edge")?;
    Ok(Edge {
        id: id(v.get(0)?)?,
        from: v.get(1)?,
        to: v.get(2)?,
        label: v.get(3)?,
        kind: EdgeKind::parse(&v.get::<String>(4)?),
    })
}

/// [X0 Y0 X1 Y1 TOP BOTTOM]
fn backdrop(v: Vector<'_>) -> Result<Backdrop> {
    let v = sized(v, 6, "Backdrop")?;
    let rect = [num(v.get(0)?)?, num(v.get(1)?)?, num(v.get(2)?)?, num(v.get(3)?)?];
    if !rect.iter().all(|c| c.is_finite()) {
        return Err(Error::msg(format!("Bad backdrop rectangle {rect:?}")));
    }
    Ok(Backdrop { rect, top: color(v.get(4)?)?, bottom: color(v.get(5)?)? })
}

/// [TEXT FX PY ALIGN SIZE COLOR] or [TEXT FX PY ALIGN SIZE COLOR IMAGE]. With IMAGE, a file
/// name, the item is that image in a square of SIZE logical pixels, and TEXT does not show;
/// a file that cannot be read shows nothing.
fn hud_item(v: Vector<'_>) -> Result<HudItem> {
    let v = if v.len() == 7 { v } else { sized(v, 6, "HUD item")? };
    let align = match v.get::<String>(3)?.as_str() {
        "left" => 0.0,
        "center" => 0.5,
        "right" => 1.0,
        a => return Err(Error::msg(format!("Bad HUD align {a}"))),
    };
    let (fx, py, size) = (num(v.get(1)?)?, num(v.get(2)?)?, num(v.get(4)?)?);
    if !((0.0..=1.0).contains(&fx) && py.is_finite() && size > 0.0 && size <= 1000.0) {
        return Err(Error::msg(format!("Bad HUD item: FX {fx}, PY {py}, SIZE {size}")));
    }
    let color = v.get::<Option<Value>>(5)?.map(color).transpose()?;
    let file = if v.len() == 7 { v.get::<Option<String>>(6)? } else { None };
    let image = file.as_ref().and_then(|f| image::load(std::path::Path::new(f))).map(render::style::Icon);
    let text = if file.is_some() { String::new() } else { v.get(0)? };
    Ok(HudItem { text, fx, py, align, size, color, image })
}

/// COLOR and ALPHA (0 to 1) of a decor fill.
fn ink(c: Value<'_>, a: Value<'_>) -> Result<Ink> {
    let a = num(a)?;
    if !(0.0..=1.0).contains(&a) {
        return Err(Error::msg(format!("Bad decor alpha {a}")));
    }
    Ok((color(c)?, a))
}

/// The numbers of V from index FROM, all finite.
fn finite(v: Vector<'_>, from: usize, what: &str) -> Result<Vec<f64>> {
    let c = (from..v.len()).map(|i| num(v.get(i)?)).collect::<Result<Vec<_>>>()?;
    if !c.iter().all(|x| x.is_finite()) {
        return Err(Error::msg(format!("Bad {what} {c:?}")));
    }
    Ok(c)
}

/// [COLOR ALPHA], ["linear" X0 Y0 X1 Y1 COLOR0 ALPHA0 COLOR1 ALPHA1] or
/// ["radial" CX CY R COLOR0 ALPHA0 COLOR1 ALPHA1].
fn fill(v: Vector<'_>) -> Result<Fill> {
    let kind = v.get::<Value>(0)?.into_rust::<String>().ok();
    let (n, at) = match kind.as_deref() {
        None => return Ok(Fill::Solid(ink(sized(v, 2, "Decor fill")?.get(0)?, v.get(1)?)?)),
        Some("linear") => (4, 5),
        Some("radial") => (3, 4),
        Some(k) => return Err(Error::msg(format!("Bad decor gradient {k}"))),
    };
    let v = sized(v, at + 4, "Decor gradient")?;
    let p = finite(v, 1, "decor gradient")?;
    let (i0, i1) = (ink(v.get(at)?, v.get(at + 1)?)?, ink(v.get(at + 2)?, v.get(at + 3)?)?);
    match n {
        4 => Ok(Fill::Linear([p[0], p[1], p[2], p[3]], i0, i1)),
        _ if p[2] > 0.0 => Ok(Fill::Radial([p[0], p[1], p[2]], i0, i1)),
        _ => Err(Error::msg(format!("Bad decor gradient radius {}", p[2]))),
    }
}

/// [LAYER KIND COORDS FILL PARALLAX OP]
fn decor(v: Vector<'_>) -> Result<Decor> {
    let v = sized(v, 6, "Decor")?;
    let front = match v.get::<String>(0)?.as_str() {
        "back" => false,
        "front" => true,
        l => return Err(Error::msg(format!("Bad decor layer {l}"))),
    };
    let kind: String = v.get(1)?;
    let c = finite(v.get(2)?, 0, &format!("decor {kind} coordinates"))?;
    let ok = match (kind.as_str(), c.len()) {
        ("rect" | "line", 5) => c[4] >= 0.0,
        ("ellipse", 4) => c[2] >= 0.0 && c[3] >= 0.0,
        ("path", n) => n >= 6 && n % 2 == 0,
        ("rect" | "line" | "ellipse", _) => false,
        (k, _) => return Err(Error::msg(format!("Bad decor kind {k}"))),
    };
    if !ok {
        return Err(Error::msg(format!("Bad decor {kind} coordinates {c:?}")));
    }
    let shape = match kind.as_str() {
        "rect" => Shape::Rect([c[0], c[1], c[2], c[3], c[4]]),
        "line" => Shape::Line([c[0], c[1], c[2], c[3], c[4]]),
        "ellipse" => Shape::Ellipse([c[0], c[1], c[2], c[3]]),
        _ => Shape::Path(c),
    };
    let parallax = num(v.get(4)?)?;
    if !(0.0..=1.0).contains(&parallax) {
        return Err(Error::msg(format!("Bad decor parallax {parallax}")));
    }
    let saturation = match v.get::<String>(5)?.as_str() {
        "over" => false,
        "saturation" => true,
        o => return Err(Error::msg(format!("Bad decor operator {o}"))),
    };
    Ok(Decor { front, shape, fill: fill(v.get(3)?)?, parallax, saturation })
}

/// [NODE-ID TITLE SUBTITLE ACCENT BUTTONS], BUTTONS a vector of [KEY ICON-FILE] or
/// [KEY ICON-FILE TIP].
fn popover(v: Vector<'_>) -> Result<Popover> {
    let v = sized(v, 5, "Popover")?;
    let b: Vector = v.get(4)?;
    let buttons = (0..b.len())
        .map(|i| {
            let b: Vector = b.get(i)?;
            let tip = match b.len() {
                2 => String::new(),
                _ => sized(b, 3, "Popover button")?.get(2)?,
            };
            Ok((id(b.get(0)?)?, image::load(std::path::Path::new(&b.get::<String>(1)?)), tip))
        })
        .collect::<Result<Vec<_>>>()?;
    Ok(Popover { node: id(v.get(0)?)?, title: v.get(1)?, subtitle: v.get(2)?, accent: color(v.get(3)?)?, buttons })
}

/// [KEY ICON-FILE TIP STATE BADGE PROGRESS COLOR SPIN], COLOR and SPIN optional, and false
/// when ICON-FILE is a file that cannot be read.
fn tool_button(v: Vector<'_>) -> Result<(ToolButton, bool)> {
    let n = v.len();
    let v = if (7..=8).contains(&n) { v } else { sized(v, 6, "Toolbar button")? };
    let state = match v.get::<String>(3)?.as_str() {
        "normal" => ButtonState::Normal,
        "on" => ButtonState::On,
        "off" => ButtonState::Off,
        st => return Err(Error::msg(format!("Bad toolbar button state {st}"))),
    };
    let progress = v.get::<Option<Value>>(5)?.map(num).transpose()?;
    if progress.is_some_and(|p| !(0.0..=1.0).contains(&p)) {
        return Err(Error::msg(format!("Bad toolbar button progress {progress:?}")));
    }
    let file = v.get::<Option<String>>(1)?;
    let icon = file.as_ref().and_then(|f| image::load(std::path::Path::new(f)));
    let ok = file.is_none() || icon.is_some();
    let color = if n > 6 { v.get::<Option<Value>>(6)?.map(color).transpose()? } else { None };
    let spin = n > 7 && v.get::<Value>(7)?.is_not_nil();
    Ok((ToolButton { key: v.get(0)?, icon, tip: v.get(2)?, state, badge: v.get(4)?, progress, color, spin }, ok))
}

/// [PLACE BUTTONS], and false when an icon file cannot be read.
fn toolbar(v: Vector<'_>) -> Result<(Toolbar, bool)> {
    let v = sized(v, 2, "Toolbar")?;
    let place: String = v.get(0)?;
    let (anchor, vertical) = Toolbar::place(&place).ok_or_else(|| Error::msg(format!("Bad toolbar place {place}")))?;
    let b: Vector = v.get(1)?;
    let buttons = (0..b.len()).map(|i| tool_button(b.get(i)?)).collect::<Result<Vec<_>>>()?;
    let ok = buttons.iter().all(|b| b.1);
    Ok((Toolbar { anchor, vertical, buttons: buttons.into_iter().map(|b| b.0).collect() }, ok))
}

/// The icon of the file name V (a string or nil), and false when the file cannot be read.
fn icon(v: Value<'_>) -> Result<(Option<std::rc::Rc<image::Image>>, bool)> {
    let file = v.into_rust::<Option<String>>()?;
    let icon = file.as_ref().and_then(|f| image::load(std::path::Path::new(f)));
    Ok((icon.clone(), file.is_none() || icon.is_some()))
}

/// The image of the file name V for a tile or a row thumbnail: None for nil, Some(None) when
/// the file cannot be read (an empty box shows). And false when the file cannot be read.
fn picture(v: Value<'_>) -> Result<(Option<Option<std::rc::Rc<image::Image>>>, bool)> {
    let file = v.into_rust::<Option<String>>()?;
    let image = file.as_ref().map(|f| image::load(std::path::Path::new(f)));
    let read = image.as_ref().is_none_or(|i| i.is_some());
    Ok((image, read))
}

/// The index V (nil or an integer below LEN).
fn index(v: Value<'_>, len: usize, what: &str) -> Result<Option<usize>> {
    match v.into_rust::<Option<i64>>()? {
        None => Ok(None),
        Some(i) if i >= 0 && (i as usize) < len => Ok(Some(i as usize)),
        Some(i) => Err(Error::msg(format!("Bad {what} index {i}"))),
    }
}

/// An item of a panel section (see `rary-core-set-panel`), and false when an icon file
/// cannot be read.
fn panel_item(v: Vector<'_>) -> Result<(panel::Item, bool)> {
    let kind: String = v.get(0)?;
    let mut ok = true;
    let item = match kind.as_str() {
        "choice" => {
            // RADIO, the fifth element, is optional: t by default.
            let v = if v.len() == 5 { v } else { sized(v, 4, "Choice item")? };
            let r: Vector = v.get(1)?;
            let rows = (0..r.len())
                .map(|i| {
                    // IMAGE, the seventh element, is optional.
                    let r: Vector = r.get(i)?;
                    let r = if r.len() == 7 { r } else { sized(r, 6, "Choice row")? };
                    let (icon, read) = icon(r.get(2)?)?;
                    let (image, read_image) = if r.len() == 7 { picture(r.get(6)?)? } else { (None, true) };
                    ok &= read && read_image;
                    Ok(panel::Row {
                        title: r.get(0)?,
                        detail: r.get(1)?,
                        icon,
                        color: r.get::<Option<Value>>(5)?.map(color).transpose()?,
                        image,
                        badge: r.get(3)?,
                        disabled: r.get::<Value>(4)?.is_not_nil(),
                    })
                })
                .collect::<Result<Vec<_>>>()?;
            if rows.is_empty() {
                return Err(Error::msg("A choice item needs rows"));
            }
            let selected = index(v.get(2)?, rows.len(), "choice row")?;
            let scroll = v.get::<i64>(3)?.max(0) as usize;
            let radio = v.len() < 5 || v.get::<Value>(4)?.is_not_nil();
            panel::Item::Choice { rows, selected, scroll, radio }
        }
        "chips" => {
            let v = sized(v, 3, "Chips item")?;
            let o: Vector = v.get(1)?;
            let options = (0..o.len())
                .map(|i| {
                    // ICON and NODE, the fourth and fifth elements, and IMAGE, the sixth, are optional.
                    let o: Vector = o.get(i)?;
                    let o = if o.len() == 5 || o.len() == 6 { o } else { sized(o, 3, "Chip")? };
                    let (icon, read) = if o.len() >= 5 { icon(o.get(3)?)? } else { (None, true) };
                    let node = match o.len() {
                        5 | 6 => o.get::<Option<Vector>>(4)?.map(sample).transpose()?,
                        _ => None,
                    };
                    let (image, read_image) = if o.len() == 6 { picture(o.get(5)?)? } else { (None, true) };
                    ok &= read && read_image && node.as_ref().is_none_or(|n| n.1);
                    Ok(panel::Chip {
                        label: o.get(0)?,
                        disabled: o.get::<Value>(1)?.is_not_nil(),
                        color: o.get::<Option<Value>>(2)?.map(color).transpose()?,
                        icon,
                        node: node.map(|n| n.0),
                        image,
                    })
                })
                .collect::<Result<Vec<_>>>()?;
            if options.is_empty() {
                return Err(Error::msg("A chips item needs options"));
            }
            let selected = index(v.get(2)?, options.len(), "chip")?;
            panel::Item::Chips { options, selected }
        }
        "toggle" => {
            let v = sized(v, 4, "Toggle item")?;
            panel::Item::Toggle { label: v.get(1)?, detail: v.get(2)?, on: v.get::<Value>(3)?.is_not_nil() }
        }
        "text" => {
            let v = sized(v, 3, "Text item")?;
            let face = match v.get::<String>(2)?.as_str() {
                "dim" => panel::Face::Dim,
                "normal" => panel::Face::Normal,
                "code" => panel::Face::Code,
                f => return Err(Error::msg(format!("Bad text face {f}"))),
            };
            panel::Item::Text { text: v.get(1)?, face }
        }
        "keys" => {
            let v = sized(v, 2, "Keys item")?;
            let r: Vector = v.get(1)?;
            let rows = (0..r.len())
                .map(|i| {
                    let r = sized(r.get(i)?, 2, "Key row")?;
                    Ok((r.get(0)?, r.get(1)?))
                })
                .collect::<Result<Vec<_>>>()?;
            panel::Item::Keys { rows }
        }
        "field" => {
            let v = sized(v, 7, "Field item")?;
            let caret = v.get::<Option<i64>>(5)?;
            if caret.is_some_and(|c| c < 0) {
                return Err(Error::msg(format!("Bad field caret {caret:?}")));
            }
            panel::Item::Field { label: v.get(1)?, value: v.get(2)?, placeholder: v.get(3)?, detail: v.get(4)?, caret: caret.map(|c| c as usize), error: v.get(6)? }
        }
        "preview" => {
            let v = sized(v, 3, "Preview item")?;
            let (sample, read) = sample(v.get(1)?)?;
            ok &= read;
            let height = num(v.get(2)?)?;
            if !(20.0..=2000.0).contains(&height) {
                return Err(Error::msg(format!("Bad preview height {height}")));
            }
            panel::Item::Preview { sample, height }
        }
        "buttons" => {
            let v = sized(v, 2, "Buttons item")?;
            let b: Vector = v.get(1)?;
            let buttons = (0..b.len())
                .map(|i| {
                    let b = sized(b.get(i)?, 4, "Item button")?;
                    let (icon, read) = icon(b.get(2)?)?;
                    ok &= read;
                    Ok(panel::ItemButton { label: b.get(0)?, hint: b.get(1)?, icon, disabled: b.get::<Value>(3)?.is_not_nil() })
                })
                .collect::<Result<Vec<_>>>()?;
            if buttons.is_empty() {
                return Err(Error::msg("A buttons item needs buttons"));
            }
            panel::Item::Buttons { buttons }
        }
        "calendar" => {
            let v = sized(v, 4, "Calendar item")?;
            let names = sized(v.get(2)?, 7, "Calendar day names")?;
            let names = (0..7).map(|i| names.get(i)).collect::<Result<Vec<String>>>()?;
            let days = sized(v.get(3)?, 42, "Calendar days")?;
            let days = (0..42)
                .map(|i| {
                    let d = sized(days.get(i)?, 5, "Calendar day")?;
                    let flag = |k| Ok::<bool, Error>(d.get::<Value>(k)?.is_not_nil());
                    Ok(panel::Day { label: d.get(0)?, out: flag(1)?, selected: flag(2)?, today: flag(3)?, mark: flag(4)? })
                })
                .collect::<Result<Vec<_>>>()?;
            panel::Item::Calendar { title: v.get(1)?, names, days }
        }
        k => return Err(Error::msg(format!("Bad panel item kind {k}"))),
    };
    Ok((item, ok))
}

/// [TITLE SUBTITLE ICON WIDTH ANCHOR SECTIONS BUTTONS FOOTER FOCUS] (see
/// `rary-core-set-panel`), and false when an icon file or the banner SVG cannot be read.
fn panel(v: Vector<'_>) -> Result<(panel::Panel, bool)> {
    // COLUMNS, the tenth element, COLORS, the eleventh, and BANNER, the twelfth, are optional.
    let v = if (10..=12).contains(&v.len()) { v } else { sized(v, 9, "Panel")? };
    let columns = match v.len() {
        10.. => match v.get::<Option<Vector>>(9)? {
            Some(c) => (0..c.len()).map(|i| num(c.get(i)?)).collect::<Result<Vec<_>>>()?,
            None => Vec::new(),
        },
        _ => Vec::new(),
    };
    if columns.iter().any(|c| !(60.0..=2000.0).contains(c)) {
        return Err(Error::msg(format!("Bad panel columns {columns:?}")));
    }
    let (icon, mut ok) = icon(v.get(2)?)?;
    let banner = match v.len() {
        12 => v.get::<Option<Vector>>(11)?.map(banner).transpose()?,
        _ => None,
    };
    ok &= banner.as_ref().is_none_or(|b| b.image.is_some());
    let width = num(v.get(3)?)?;
    if !(120.0..=2000.0).contains(&width) {
        return Err(Error::msg(format!("Bad panel width {width}")));
    }
    let anchor = v.get::<Option<Value>>(4)?.map(id).transpose()?;
    let sv: Vector = v.get(5)?;
    let mut sections = Vec::with_capacity(sv.len());
    for i in 0..sv.len() {
        // COLUMN, the third element, is optional: 0 by default.
        let sec: Vector = sv.get(i)?;
        let sec = if sec.len() == 3 { sec } else { sized(sec, 2, "Panel section")? };
        let column = if sec.len() == 3 { sec.get::<i64>(2)? } else { 0 };
        let iv: Vector = sec.get(1)?;
        let mut items = Vec::with_capacity(iv.len());
        for k in 0..iv.len() {
            let (item, read) = panel_item(iv.get(k)?)?;
            ok &= read;
            items.push(item);
        }
        sections.push(panel::Section { label: sec.get::<Option<String>>(0)?.unwrap_or_default(), items, column: column.max(0) as usize });
    }
    let bv: Vector = v.get(6)?;
    let buttons = (0..bv.len())
        .map(|i| {
            let b = sized(bv.get(i)?, 3, "Panel button")?;
            Ok(panel::PanelButton { label: b.get(0)?, hint: b.get::<Option<String>>(1)?.unwrap_or_default(), primary: b.get::<Value>(2)?.is_not_nil() })
        })
        .collect::<Result<Vec<_>>>()?;
    let count = sections.iter().map(|s| s.items.len()).sum();
    let focus = index(v.get(8)?, count, "focus item")?;
    let p = panel::Panel {
        banner,
        title: v.get(0)?,
        subtitle: v.get::<Option<String>>(1)?.unwrap_or_default(),
        icon,
        width,
        columns,
        anchor,
        sections,
        buttons,
        footer: v.get::<Option<String>>(7)?.unwrap_or_default(),
        focus,
        icon_colors: v.len() >= 11 && v.get::<Value>(10)?.is_not_nil(),
    };
    Ok((p, ok))
}

/// The panel banner [SVG HEIGHT]: the text of an SVG document and a height of 16 to 400.
fn banner(v: Vector<'_>) -> Result<panel::Banner> {
    let v = sized(v, 2, "Panel banner")?;
    let height = num(v.get(1)?)?;
    if !(16.0..=400.0).contains(&height) {
        return Err(Error::msg(format!("Bad panel banner height {height}")));
    }
    Ok(panel::Banner { image: image::from_svg(&v.get::<String>(0)?), height })
}

fn ids(v: Vector<'_>) -> Result<HashSet<String>> {
    (0..v.len()).map(|i| v.get::<String>(i)).collect()
}

fn rect(v: Option<Vector<'_>>) -> Result<Option<[f64; 4]>> {
    v.map(|v| {
        let v = sized(v, 4, "Overlay")?;
        Ok([num(v.get(0)?)?, num(v.get(1)?)?, num(v.get(2)?)?, num(v.get(3)?)?])
    })
    .transpose()
}

/// The card style of STYLE, nil or [SILHOUETTE OUTLINE HALO MARK ICON LABEL SURFACE PRESENCE
/// STACK COLOR], and false when the ICON file cannot be read.
fn node_style(style: Option<Vector<'_>>) -> Result<(Option<render::style::Style>, bool)> {
    use render::style::{pick, Icon, Style, MARKS, OUTLINES, PRESENCES, SILHOUETTES, SURFACES};
    let Some(v) = style else { return Ok((None, true)) };
    let v = sized(v, 10, "Style")?;
    let name = |i: usize| v.get::<Option<String>>(i);
    let bad = |e: String| Error::msg(e);
    let mut read = true;
    let icon = match name(4)? {
        Some(f) => {
            let img = image::load(std::path::Path::new(&f));
            read = img.is_some();
            img.map(Icon)
        }
        None => None,
    };
    let stack = match v.get::<Option<i64>>(8)? {
        Some(n) if n >= 2 => n.min(1_000_000) as u32,
        Some(n) if n >= 0 => 0,
        Some(n) => return Err(Error::msg(format!("Bad stack: {n}"))),
        None => 0,
    };
    let st = Style {
        silhouette: pick(name(0)?.as_deref(), &SILHOUETTES, "silhouette").map_err(bad)?,
        outline: pick(name(1)?.as_deref(), &OUTLINES, "outline").map_err(bad)?,
        halo: v.get::<Value>(2)?.is_not_nil(),
        mark: pick(name(3)?.as_deref(), &MARKS, "mark").map_err(bad)?,
        icon,
        label: name(5)?.unwrap_or_default(),
        surface: pick(name(6)?.as_deref(), &SURFACES, "surface").map_err(bad)?,
        presence: pick(name(7)?.as_deref(), &PRESENCES, "presence").map_err(bad)?,
        stack,
        color: v.get::<Option<Value>>(9)?.map(color).transpose()?,
    };
    Ok((Some(st), read))
}

/// A card sample of a panel, [NODE STYLE] or [NODE STYLE THEME PATTERN] (see `node`,
/// `node_style` and `theme`; nil THEME or PATTERN is the one of the board), and false when an
/// icon file cannot be read.
fn sample(v: Vector<'_>) -> Result<(panel::Sample, bool)> {
    let v = if v.len() == 4 { v } else { sized(v, 2, "Sample")? };
    let node = node(v.get(0)?)?;
    if !(node.w > 0.0 && node.h > 0.0) {
        return Err(Error::msg(format!("Bad sample size {} {}", node.w, node.h)));
    }
    let (style, read) = node_style(v.get(1)?)?;
    let (theme, pattern) = if v.len() == 4 {
        let pattern = v
            .get::<Option<String>>(3)?
            .map(|p| render::Pattern::parse(&p).ok_or_else(|| Error::msg(format!("Bad pattern {p}"))))
            .transpose()?;
        (v.get::<Option<Vector>>(2)?.map(theme).transpose()?, pattern)
    } else {
        (None, None)
    };
    Ok((panel::Sample { node, style, theme, pattern }, read))
}

/// Return a new board handle.
#[defun]
fn board_create() -> Result<i64> {
    let board = NEXT.with(|n| n.replace(n.get() + 1));
    BOARDS.with(|b| b.borrow_mut().insert(board, Scene::default()));
    Ok(board)
}

/// Free the scene of BOARD.
#[defun]
fn board_free(board: i64) -> Result<()> {
    match BOARDS.with(|b| b.borrow_mut().remove(&board)) {
        Some(_) => Ok(()),
        None => Err(Error::msg(format!("Unknown board {board}"))),
    }
}

/// Replace all nodes of BOARD with NODES, in z-order. Return the count.
#[defun]
fn set_nodes(board: i64, nodes: Vector<'_>) -> Result<usize> {
    let out = (0..nodes.len()).map(|i| node(nodes.get(i)?)).collect::<Result<Vec<_>>>()?;
    let count = out.len();
    with_board(board, |s| s.set_nodes(out).map_err(|id| Error::msg(format!("Duplicate node ID: {id}"))))?;
    Ok(count)
}

/// Replace all edges of BOARD with EDGES. Return the count.
#[defun]
fn set_edges(board: i64, edges: Vector<'_>) -> Result<usize> {
    let out = (0..edges.len()).map(|i| edge(edges.get(i)?)).collect::<Result<Vec<_>>>()?;
    let count = out.len();
    with_board(board, |s| {
        s.edge_sides.clear();
        Ok(s.set_edges(out))
    })?;
    Ok(count)
}

/// Add NODE on top, or replace the node with the same ID in its place.
#[defun]
fn put_node(board: i64, node: Vector<'_>) -> Result<()> {
    let n = self::node(node)?;
    with_board(board, |s| Ok(s.put_node(n)))
}

/// Add each node of NODES on top, or replace the node with the same ID in its place.
/// Return the count.
#[defun]
fn put_nodes(board: i64, nodes: Vector<'_>) -> Result<usize> {
    let out = (0..nodes.len()).map(|i| node(nodes.get(i)?)).collect::<Result<Vec<_>>>()?;
    let count = out.len();
    with_board(board, |s| {
        for n in out {
            s.put_node(n);
        }
        Ok(count)
    })
}

/// Remove the nodes of the vector of IDs IDS. Their edges stay. An unknown ID is an error,
/// and no node is removed then. Return the count.
#[defun]
fn remove_nodes(board: i64, ids: Vector<'_>) -> Result<usize> {
    let ids = self::ids(ids)?;
    with_board(board, |s| match ids.iter().find(|id| s.node(id).is_none()) {
        Some(id) => Err(unknown("node", id)),
        None => Ok(s.remove_nodes(&ids)),
    })
}

/// Remove node ID. Its edges stay.
#[defun]
fn remove_node(board: i64, id: String) -> Result<()> {
    with_board(board, |s| if s.remove_node(&id) { Ok(()) } else { Err(unknown("node", &id)) })
}

/// Set the position of node ID to X, Y.
#[defun]
fn move_node(board: i64, id: String, x: Value<'_>, y: Value<'_>) -> Result<()> {
    let (x, y) = (num(x)?, num(y)?);
    with_board(board, |s| if s.move_node(&id, x, y) { Ok(()) } else { Err(unknown("node", &id)) })
}

/// Set the box X Y W H of node ID: `put-node` without the other fields.
#[defun]
fn set_node_box(board: i64, id: String, x: Value<'_>, y: Value<'_>, w: Value<'_>, h: Value<'_>) -> Result<()> {
    let b = [num(x)?, num(y)?, num(w)?, num(h)?];
    with_board(board, |s| if s.set_node_box(&id, b) { Ok(()) } else { Err(unknown("node", &id)) })
}

/// Move node ID to the top of the z-order.
#[defun]
fn raise_node(board: i64, id: String) -> Result<()> {
    with_board(board, |s| if s.raise_node(&id) { Ok(()) } else { Err(unknown("node", &id)) })
}

/// Add EDGE, or replace the edge with the same ID.
#[defun]
fn put_edge(board: i64, edge: Vector<'_>) -> Result<()> {
    let e = self::edge(edge)?;
    with_board(board, |s| Ok(s.put_edge(e)))
}

/// Remove edge ID.
#[defun]
fn remove_edge(board: i64, id: String) -> Result<()> {
    with_board(board, |s| if s.remove_edge(&id) { Ok(()) } else { Err(unknown("edge", &id)) })
}

/// Replace the selection with the vectors of IDs NODE-IDS and EDGE-IDS.
#[defun]
fn set_selection(board: i64, node_ids: Vector<'_>, edge_ids: Vector<'_>) -> Result<()> {
    let (n, e) = (ids(node_ids)?, ids(edge_ids)?);
    with_board(board, |s| Ok(s.set_selection(n, e)))
}

/// Set the overlay: RECT [X Y W H] or nil, LINE [X0 Y0 X1 Y1] or nil.
#[defun]
fn set_overlay(board: i64, rect: Option<Vector<'_>>, line: Option<Vector<'_>>) -> Result<()> {
    let (r, l) = (self::rect(rect)?, self::rect(line)?);
    with_board(board, |s| {
        s.overlay_rect = r;
        s.overlay_line = l;
        Ok(())
    })
}

/// A theme [BACKGROUND NODE-FILL NODE-BORDER TITLE TEXT EDGE SELECTION FONT].
fn theme(v: Vector<'_>) -> Result<Theme> {
    let v = sized(v, 8, "Theme")?;
    Ok(Theme {
        background: color(v.get(0)?)?,
        fill: color(v.get(1)?)?,
        border: color(v.get(2)?)?,
        title: color(v.get(3)?)?,
        text: color(v.get(4)?)?,
        edge: color(v.get(5)?)?,
        selection: color(v.get(6)?)?,
        font: v.get(7)?,
    })
}

/// Set THEME [BACKGROUND NODE-FILL NODE-BORDER TITLE TEXT EDGE SELECTION FONT].
#[defun]
fn set_theme(board: i64, theme: Vector<'_>) -> Result<()> {
    let t = self::theme(theme)?;
    with_board(board, |s| Ok(s.set_theme(t)))
}

/// Set the screen pixels per logical pixel of BOARD: the scale factor of the frame.
#[defun]
fn set_pixel_scale(board: i64, scale: Value<'_>) -> Result<()> {
    let scale = num(scale)?;
    if !(scale.is_finite() && (0.5..=8.0).contains(&scale)) {
        return Err(Error::msg(format!("Bad pixel scale {scale}")));
    }
    with_board(board, |s| {
        s.pixel_scale = scale;
        Ok(())
    })
}

/// Show the card colors as they are in a dark theme when FLAG is non-nil.
#[defun]
fn set_exact_colors(board: i64, flag: Value<'_>) -> Result<()> {
    let on = flag.is_not_nil();
    with_board(board, |s| {
        s.exact_colors = on;
        Ok(())
    })
}

/// Draw BOARD into CANVAS. Return the draw time in milliseconds.
#[defun]
fn render(board: i64, canvas: Value<'_>, width: i64, height: i64, view_x: Value<'_>, view_y: Value<'_>, zoom: Value<'_>) -> Result<f64> {
    draw(board, canvas, width, height, view_x, view_y, zoom, false)
}

/// Write the world box X, Y, W, H of BOARD to the file PATH without the UI, in FORMAT
/// "png" (SCALE pixels per world unit) or "svg" (one unit per world unit). Return the size
/// of the image as (WIDTH . HEIGHT).
#[defun]
#[allow(clippy::too_many_arguments)]
fn export<'e>(env: &'e Env, board: i64, path: String, format: String, x: Value<'e>, y: Value<'e>, w: Value<'e>, h: Value<'e>, scale: Value<'e>) -> Result<Value<'e>> {
    let format = match format.as_str() {
        "png" => render::Export::Png,
        "svg" => render::Export::Svg,
        f => return Err(Error::msg(format!("Unknown export format {f}, need png or svg"))),
    };
    let rect = [num(x)?, num(y)?, num(w)?, num(h)?];
    let scale = num(scale)?;
    let (pw, ph) = with_board(board, |s| s.export(std::path::Path::new(&path), format, rect, scale).map_err(Error::msg))?;
    env.cons(pw as i64, ph as i64)
}

/// Draw into CANVAS only the parts of BOARD that changed since the last draw into CANVAS.
/// Return the draw time in milliseconds.
#[defun]
fn render_partial(board: i64, canvas: Value<'_>, width: i64, height: i64, view_x: Value<'_>, view_y: Value<'_>, zoom: Value<'_>) -> Result<f64> {
    draw(board, canvas, width, height, view_x, view_y, zoom, true)
}

/// Paint the dirty region of each frame of BOARD in a translucent color when FLAG is non-nil.
#[defun]
fn set_dirty_overlay(board: i64, flag: Value<'_>) -> Result<()> {
    let on = flag.is_not_nil();
    with_board(board, |s| {
        s.show_dirty = on;
        Ok(())
    })
}

/// Return the dirty boxes of the last frame of BOARD as a list of [X Y W H] in pixels,
/// or nil when it was a full frame (and when the partial frame changed nothing).
#[defun]
fn dirty<'e>(env: &'e Env, board: i64) -> Result<Value<'e>> {
    let boxes = with_board(board, |s| Ok(s.dirty.clone()))?;
    match boxes {
        None => env.intern("nil"),
        Some(b) => {
            let v: Vec<Value<'e>> = b.iter().map(|r| env.vector((r[0], r[1], r[2], r[3]))).collect::<Result<_>>()?;
            env.list(&v)
        }
    }
}

#[allow(clippy::too_many_arguments)]
fn draw(board: i64, canvas: Value<'_>, width: i64, height: i64, view_x: Value<'_>, view_y: Value<'_>, zoom: Value<'_>, partial: bool) -> Result<f64> {
    if !(1..=16384).contains(&width) || !(1..=16384).contains(&height) {
        return Err(Error::msg(format!("Bad canvas size {width}x{height}")));
    }
    let view = View { x: num(view_x)?, y: num(view_y)?, zoom: num(zoom)? };
    if !(view.zoom.is_finite() && view.zoom > 0.0) {
        return Err(Error::msg(format!("Bad zoom {}", view.zoom)));
    }
    with_board(board, |_| Ok(()))?;
    // Get the pointer each call: a resize of the canvas frees the old buffer.
    // A signal from `canvas_data` (NULL pointer) comes back as Err here.
    let (ptr, w, h) = canvas.with_canvas_data(|d| (d.buffer.as_mut_ptr(), d.width, d.height))?;
    if (w as i64, h as i64) != (width, height) {
        return Err(Error::msg(format!("Canvas is {w}x{h}, not {width}x{height}")));
    }
    let start = Instant::now();
    // SAFETY: the buffer has w * h pixels. No Lisp code runs until this call returns,
    // so Emacs does not resize or free the buffer.
    with_board(board, |s| match partial {
        true => unsafe { s.render_partial(ptr, w as i32, h as i32, view) },
        false => unsafe { s.render(ptr, w as i32, h as i32, view) },
    }.map_err(Error::from))?;
    Ok(start.elapsed().as_secs_f64() * 1000.0)
}

/// Return [TYPE ID PART] for the top element at world X, Y, or nil. The toast is on top
/// (["toast" PART], PART "action" on its button, else ""), then the panel
/// (["panel" PART N I], PART "outside" out of it), then the toolbar (["toolbar" KEY]), the
/// board title (["title"]), the action bar (["actions" NODE-ID KEY]) and the popover.
#[defun]
fn hit<'e>(env: &'e Env, board: i64, x: Value<'e>, y: Value<'e>, tolerance: Value<'e>) -> Result<Option<Value<'e>>> {
    let (x, y, tol) = (num(x)?, num(y)?, num(tolerance)?);
    if let Some(action) = with_board(board, |s| Ok(s.toast_hit(x, y)))? {
        return env.vector(("toast", if action { "action" } else { "" })).map(Some);
    }
    if let Some(spot) = with_board(board, |s| Ok(s.panel_hit(x, y)))? {
        let (part, n, i) = spot.map_or(("outside", 0, 0), |(p, n, i)| (p.name(), n, i));
        return env.vector(("panel", part, n as i64, i as i64)).map(Some);
    }
    if let Some(key) = with_board(board, |s| Ok(s.toolbar_hit(x, y)))? {
        return env.vector(("toolbar", key)).map(Some);
    }
    if with_board(board, |s| Ok(s.title_hit(x, y)))? {
        return env.vector(("title",)).map(Some);
    }
    if let Some((id, key)) = with_board(board, |s| Ok(s.actions_hit(x, y)))? {
        return env.vector(("actions", id, key)).map(Some);
    }
    let found = with_board(board, |s| {
        Ok(match s.popover_hit(x, y) {
            Some((id, key)) => Some(("popover", id, key)),
            None => s.hit(x, y, tol).map(|(t, id, part)| (t, id, part.to_string())),
        })
    })?;
    found.map(|(t, id, part)| env.vector((t, id, part))).transpose()
}

/// Return the height in world units that node ID needs for all its text.
#[defun]
fn text_height(board: i64, id: String) -> Result<f64> {
    with_board(board, |s| s.text_height(&id).ok_or_else(|| unknown("node", &id)))
}

/// Return the character index in the body of node ID at world X, Y, or nil.
#[defun]
fn text_index_at(board: i64, id: String, x: Value<'_>, y: Value<'_>) -> Result<Option<usize>> {
    let (x, y) = (num(x)?, num(y)?);
    with_board(board, |s| s.text_index_at(&id, x, y).ok_or_else(|| unknown("node", &id)))
}

/// Set the board clock to SECONDS. It sets the phase of the dashes of `flow` edges.
#[defun]
fn set_time(board: i64, seconds: Value<'_>) -> Result<()> {
    let t = num(seconds)?;
    if !t.is_finite() {
        return Err(Error::msg(format!("Bad time {t}")));
    }
    with_board(board, |s| {
        s.time = t;
        Ok(())
    })
}

/// Draw the minimap in each frame when FLAG is non-nil.
#[defun]
fn set_minimap(board: i64, flag: Value<'_>) -> Result<()> {
    let on = flag.is_not_nil();
    with_board(board, |s| Ok(s.set_minimap(on)))
}

/// Return the world point [X Y] that the minimap of the last frame shows at pixel PX, PY, or nil.
#[defun]
fn minimap_hit<'e>(env: &'e Env, board: i64, px: Value<'e>, py: Value<'e>) -> Result<Option<Value<'e>>> {
    let (px, py) = (num(px)?, num(py)?);
    let found = with_board(board, |s| Ok(s.minimap_hit(px, py)))?;
    found.map(|(x, y)| env.vector((x, y))).transpose()
}

/// Set the opacity of node ID to ALPHA, 0.0 to 1.0.
#[defun]
fn set_node_opacity(board: i64, id: String, alpha: Value<'_>) -> Result<()> {
    let a = num(alpha)?;
    if !(0.0..=1.0).contains(&a) {
        return Err(Error::msg(format!("Bad opacity {a}")));
    }
    with_board(board, |s| if s.set_node_opacity(&id, a) { Ok(()) } else { Err(unknown("node", &id)) })
}

/// Return the bounding box [X Y W H] of all nodes, or nil for an empty board.
#[defun]
fn bounds<'e>(env: &'e Env, board: i64) -> Result<Option<Value<'e>>> {
    let b = with_board(board, |s| Ok(s.bounds()))?;
    b.map(|[x, y, w, h]| env.vector((x, y, w, h))).transpose()
}

/// Set the image of node ID: FILE (`.svg` or `.png`) or nil, TINT color or nil, FLIP non-nil
/// for a mirror. Return t when the file is read.
#[defun]
fn set_node_image(board: i64, id: String, file: Option<String>, tint: Option<Value<'_>>, flip: Value<'_>) -> Result<bool> {
    let tint = tint.map(color).transpose()?;
    let flip = flip.is_not_nil();
    with_board(board, |s| {
        s.set_node_image(&id, file.as_deref().map(std::path::Path::new), tint, flip).ok_or_else(|| unknown("node", &id))
    })
}

/// Set the images of the animated node ID: FILES, a vector of file names (`.svg` or `.png`),
/// at FPS images per second (more than 0, at most 30), with the clock offset PHASE in
/// seconds. An empty vector removes the animation. Return t when all files are read.
#[defun]
fn set_node_frames(board: i64, id: String, files: Vector<'_>, fps: Value<'_>, phase: Value<'_>) -> Result<bool> {
    let files = (0..files.len()).map(|i| files.get::<String>(i)).collect::<Result<Vec<_>>>()?;
    let (fps, phase) = (num(fps)?, num(phase)?);
    if !(fps > 0.0 && fps <= 30.0 && phase.is_finite()) {
        return Err(Error::msg(format!("Bad frames: FPS {fps}, PHASE {phase}")));
    }
    let paths: Vec<_> = files.iter().map(std::path::Path::new).collect();
    with_board(board, |s| s.set_node_frames(&id, &paths, fps, phase).ok_or_else(|| unknown("node", &id)))
}

/// Return t when the last render drew a node of kind `image` with two or more frames.
#[defun]
fn animated_visible_p(board: i64) -> Result<bool> {
    with_board(board, |s| Ok(s.animated))
}

/// Replace the backdrop with RECTS, a vector of [X0 Y0 X1 Y1 TOP BOTTOM]. Return the count.
#[defun]
fn set_backdrop(board: i64, rects: Vector<'_>) -> Result<usize> {
    let out = (0..rects.len()).map(|i| backdrop(rects.get(i)?)).collect::<Result<Vec<_>>>()?;
    let count = out.len();
    with_board(board, |s| {
        s.backdrop = out;
        Ok(count)
    })
}

/// Replace the HUD with ITEMS, a vector of [TEXT FX PY ALIGN SIZE COLOR]. Return the count.
#[defun]
fn set_hud(board: i64, items: Vector<'_>) -> Result<usize> {
    let out = (0..items.len()).map(|i| hud_item(items.get(i)?)).collect::<Result<Vec<_>>>()?;
    let count = out.len();
    with_board(board, |s| {
        s.hud = out;
        Ok(count)
    })
}

/// Replace the decor with ITEMS, a vector of [LAYER KIND COORDS FILL PARALLAX OP]. Return the count.
#[defun]
fn set_decor(board: i64, items: Vector<'_>) -> Result<usize> {
    let out = (0..items.len()).map(|i| decor(items.get(i)?)).collect::<Result<Vec<_>>>()?;
    let count = out.len();
    with_board(board, |s| {
        s.decor = out;
        Ok(count)
    })
}

/// Set the popover [NODE-ID TITLE SUBTITLE ACCENT BUTTONS], or remove it with nil.
/// BUTTONS is a vector of [KEY ICON-FILE] or [KEY ICON-FILE TIP]. Return nil when an icon
/// file cannot be read, else t.
#[defun]
fn set_popover(board: i64, popover: Option<Vector<'_>>) -> Result<bool> {
    let p = popover.map(self::popover).transpose()?;
    let ok = p.as_ref().is_none_or(|p| p.buttons.iter().all(|b| b.1.is_some()));
    with_board(board, |s| {
        s.popover = p;
        Ok(ok)
    })
}

/// Set the toolbar [PLACE BUTTONS], or remove it with nil. BUTTONS is a vector of
/// [KEY ICON-FILE TIP STATE BADGE PROGRESS]. Return nil when an icon file cannot be read, else t.
#[defun]
fn set_toolbar(board: i64, toolbar: Option<Vector<'_>>) -> Result<bool> {
    let tb = toolbar.map(self::toolbar).transpose()?;
    let ok = tb.as_ref().is_none_or(|t| t.1);
    with_board(board, |s| {
        s.toolbar = tb.map(|t| t.0);
        Ok(ok)
    })
}

/// Set the panel [TITLE SUBTITLE ICON WIDTH ANCHOR SECTIONS BUTTONS FOOTER FOCUS], or remove
/// it with nil. See docs/module-api.md, "Panel". Return nil when an icon file cannot be read,
/// else t.
#[defun]
fn set_panel(board: i64, panel: Option<Vector<'_>>) -> Result<bool> {
    let p = panel.map(self::panel).transpose()?;
    let ok = p.as_ref().is_none_or(|p| p.1);
    with_board(board, |s| {
        s.chrome.set_panel(p.map(|p| p.0));
        Ok(ok)
    })
}

/// Set the text SVG of an SVG document as the image of the panel banner. The banner keeps its
/// height, and only the banner changes: call it at each image of an animation. An error when
/// the panel has no banner. Return nil when SVG cannot be read (the banner does not draw),
/// else t.
#[defun]
fn set_panel_banner(board: i64, svg: String) -> Result<bool> {
    let img = image::from_svg(&svg);
    let ok = img.is_some();
    with_board(board, |s| match s.chrome.set_banner(img) {
        true => Ok(ok),
        false => Err(Error::msg("The panel has no banner")),
    })
}

/// [PART N I], a part of the panel as `hit` gives it.
fn spot(v: Vector<'_>, what: &str) -> Result<panel::Spot> {
    let v = sized(v, 3, what)?;
    let name: String = v.get(0)?;
    let part = panel::Part::parse(&name).ok_or_else(|| Error::msg(format!("Bad panel part {name}")))?;
    let (n, i) = (v.get::<i64>(1)?, v.get::<i64>(2)?);
    if n < 0 || i < 0 {
        return Err(Error::msg(format!("Bad {what} {n} {i}")));
    }
    Ok((part, n as usize, i as usize))
}

/// Set the part of the panel under the pointer: [PART N I] as `hit` gives it, or nil.
#[defun]
fn set_panel_hover(board: i64, hover: Option<Vector<'_>>) -> Result<()> {
    let spot = hover.map(|v| spot(v, "Panel hover")).transpose()?;
    with_board(board, |s| {
        s.chrome.hover = spot;
        Ok(())
    })
}

/// Set the opacity ALPHA (0 to 1) of the panel and the scrim, and the RISE of the panel in
/// logical pixels (it draws RISE pixels below its place).
#[defun]
fn set_panel_fade(board: i64, alpha: Value<'_>, rise: Value<'_>) -> Result<()> {
    let (a, r) = (num(alpha)?, num(rise)?);
    if !((0.0..=1.0).contains(&a) && r.is_finite() && r.abs() <= 100.0) {
        return Err(Error::msg(format!("Bad panel fade {a} {r}")));
    }
    with_board(board, |s| {
        s.chrome.alpha = a;
        s.chrome.rise = r;
        Ok(())
    })
}

/// Set the SCROLL of the panel body in logical pixels (0 or more; the draw clamps it to the
/// content) and the opacity BAR (0 to 1) of its scroll bar.
#[defun]
fn set_panel_scroll(board: i64, scroll: Value<'_>, bar: Value<'_>) -> Result<()> {
    let (y, b) = (num(scroll)?, num(bar)?);
    if !((0.0..=1.0e6).contains(&y) && (0.0..=1.0).contains(&b)) {
        return Err(Error::msg(format!("Bad panel scroll {y} {b}")));
    }
    with_board(board, |s| {
        s.chrome.scroll = y;
        s.chrome.bar = b;
        Ok(())
    })
}

/// Return [VIEW CONTENT FOCUS-TOP FOCUS-BOTTOM] of the panel body in logical pixels: the
/// height in view on the canvas of the last frame, the content height and the span of the
/// focused item from the content top (nil and nil without a focus). Nil without a panel or
/// before the first frame.
#[defun]
fn panel_body(env: &Env, board: i64) -> Result<Option<Value<'_>>> {
    let Some((view, content, focus)) = with_board(board, |s| Ok(s.panel_body()))? else { return Ok(None) };
    let (a, b) = focus.unzip();
    env.vector((view, content, a, b)).map(Some)
}

/// Set the toast [TEXT ICON ACTION HINT] or [TEXT ICON ACTION HINT COLORS], or remove it with
/// nil. ICON is a file name or nil, ACTION and HINT are strings or nil, COLORS non-nil draws
/// the icon in the colors of its image. Return nil when the icon file cannot be read, else t.
#[defun]
fn set_toast(board: i64, toast: Option<Vector<'_>>) -> Result<bool> {
    let t = toast
        .map(|v| {
            let v = if v.len() == 5 { v } else { sized(v, 4, "Toast")? };
            let (icon, ok) = icon(v.get(1)?)?;
            let icon_colors = v.len() == 5 && v.get::<Value>(4)?.is_not_nil();
            let t = render::panel::Toast { text: v.get(0)?, icon, action: v.get::<Option<String>>(2)?.unwrap_or_default(), hint: v.get::<Option<String>>(3)?.unwrap_or_default(), icon_colors };
            Ok::<_, Error>((t, ok))
        })
        .transpose()?;
    let ok = t.as_ref().is_none_or(|t| t.1);
    with_board(board, |s| {
        s.chrome.toast = t.map(|t| t.0);
        Ok(ok)
    })
}

/// Set the look of the toast: HOVER non-nil when the pointer is on its action, its opacity
/// ALPHA (0 to 1) and its RISE in logical pixels (it draws RISE pixels below its place).
#[defun]
fn set_toast_look(board: i64, hover: Value<'_>, alpha: Value<'_>, rise: Value<'_>) -> Result<()> {
    let (a, r) = (num(alpha)?, num(rise)?);
    if !((0.0..=1.0).contains(&a) && r.is_finite() && r.abs() <= 100.0) {
        return Err(Error::msg(format!("Bad toast look {a} {r}")));
    }
    with_board(board, |s| {
        s.chrome.toast_hover = hover.is_not_nil();
        s.chrome.toast_alpha = a;
        s.chrome.toast_rise = r;
        Ok(())
    })
}

/// Set the board title pill [TITLE SUBTITLE ICON HOVER], or remove it with nil. Return nil
/// when the icon file cannot be read, else t.
#[defun]
fn set_board_title(board: i64, title: Option<Vector<'_>>) -> Result<bool> {
    let t = title
        .map(|v| {
            let v = sized(v, 4, "Board title")?;
            let (icon, ok) = icon(v.get(2)?)?;
            let t = render::panel::BoardTitle { title: v.get(0)?, subtitle: v.get::<Option<String>>(1)?.unwrap_or_default(), icon, hover: v.get::<Value>(3)?.is_not_nil() };
            Ok::<_, Error>((t, ok))
        })
        .transpose()?;
    let ok = t.as_ref().is_none_or(|t| t.1);
    with_board(board, |s| {
        s.chrome.title = t.map(|t| t.0);
        Ok(ok)
    })
}

/// Set the empty hint [TITLE TEXT KEYS ALPHA], KEYS a vector of [KEY LABEL], or remove it
/// with nil.
#[defun]
fn set_empty_hint(board: i64, hint: Option<Vector<'_>>) -> Result<()> {
    let h = hint
        .map(|v| {
            let v = sized(v, 4, "Empty hint")?;
            let kv: Vector = v.get(2)?;
            let keys = (0..kv.len())
                .map(|i| {
                    let k = sized(kv.get(i)?, 2, "Empty hint key")?;
                    Ok((k.get(0)?, k.get(1)?))
                })
                .collect::<Result<Vec<_>>>()?;
            let alpha = num(v.get(3)?)?;
            if !(0.0..=1.0).contains(&alpha) {
                return Err(Error::msg(format!("Bad empty hint alpha {alpha}")));
            }
            Ok(render::panel::EmptyHint { title: v.get(0)?, text: v.get(1)?, keys, alpha })
        })
        .transpose()?;
    with_board(board, |s| {
        s.chrome.hint = h;
        Ok(())
    })
}

/// Set the key of the popover button under the pointer, or nil for none.
#[defun]
fn set_popover_hover(board: i64, key: Option<String>) -> Result<()> {
    with_board(board, |s| {
        s.popover_hover = key;
        Ok(())
    })
}

/// Set the key of the toolbar button under the pointer, or nil for none.
#[defun]
fn set_toolbar_hover(board: i64, key: Option<String>) -> Result<()> {
    with_board(board, |s| {
        s.toolbar_hover = key;
        Ok(())
    })
}

/// Set the look of the labels of image nodes: STYLE [MODE COLOR OUTLINE SIZE] or
/// [MODE COLOR OUTLINE SIZE SCREEN]. MODE is "pill" or "text". COLOR and OUTLINE are colors
/// or nil, SIZE is points or nil. SCREEN non-nil: the size is on the screen, not zoomed.
#[defun]
fn set_image_label_style(board: i64, style: Vector<'_>) -> Result<()> {
    let v = if style.len() == 5 { style } else { sized(style, 4, "Image label style")? };
    let text = match v.get::<String>(0)?.as_str() {
        "pill" => false,
        "text" => true,
        m => return Err(Error::msg(format!("Bad image label mode {m}"))),
    };
    let size = v.get::<Option<Value>>(3)?.map(num).transpose()?;
    if size.is_some_and(|s| !(s > 0.0 && s <= 1000.0)) {
        return Err(Error::msg(format!("Bad image label size {size:?}")));
    }
    let label = ImageLabel {
        text,
        color: v.get::<Option<Value>>(1)?.map(color).transpose()?,
        outline: v.get::<Option<Value>>(2)?.map(color).transpose()?,
        size,
        screen: v.len() == 5 && v.get::<Value>(4)?.is_not_nil(),
    };
    with_board(board, |s| {
        s.set_image_label(label);
        Ok(())
    })
}

/// Set the look of the captions: STYLE [SCREEN]. SCREEN non-nil: the text sizes of the markup
/// are on the screen, not zoomed.
#[defun]
fn set_caption_style(board: i64, style: Vector<'_>) -> Result<()> {
    let screen = sized(style, 1, "Caption style")?.get::<Value>(0)?.is_not_nil();
    with_board(board, |s| {
        s.caption_screen = screen;
        Ok(())
    })
}

/// Set the outline of the HUD texts: OUTLINE a color or nil (no outline), WIDTH logical pixels
/// (0 to 100) or nil for 3.
#[defun]
fn set_hud_style(board: i64, outline: Option<Value<'_>>, width: Option<Value<'_>>) -> Result<()> {
    let outline = outline.map(color).transpose()?;
    let width = width.map(num).transpose()?.unwrap_or(render::HUD_OUTLINE_PX);
    if !(0.0..=100.0).contains(&width) {
        return Err(Error::msg(format!("Bad HUD outline width {width}")));
    }
    with_board(board, |s| {
        s.hud_style = Some((outline, width));
        Ok(())
    })
}

/// Set the size in logical pixels (0 to 100) under which text shows as placeholder bars.
#[defun]
fn set_text_min_px(board: i64, px: Value<'_>) -> Result<()> {
    let px = num(px)?;
    if !(0.0..=100.0).contains(&px) {
        return Err(Error::msg(format!("Bad text size {px}")));
    }
    with_board(board, |s| {
        s.text_min_px = px;
        Ok(())
    })
}

// ponytail: the layout of a board freed during its run stays here (a few
// vectors); remove it in `board_free` if boards often die in a layout.
thread_local! {
    static LAYOUTS: RefCell<HashMap<i64, layout::Layout>> = RefCell::new(HashMap::new());
}

/// Start the force layout of BOARD. NODES is a vector of [ID X Y W H FREE],
/// LINKS a flat vector of node index pairs [I0 J0 I1 J1 ...], PARAMS [GAP STEPS].
/// A started layout of BOARD stops. Return the node count.
#[defun]
fn layout_start(board: i64, nodes: Vector<'_>, links: Vector<'_>, params: Vector<'_>) -> Result<usize> {
    with_board(board, |_| Ok(()))?;
    let n = nodes.len();
    let (mut ids, mut boxes, mut free) = (Vec::with_capacity(n), Vec::with_capacity(n), Vec::with_capacity(n));
    for k in 0..n {
        let v = sized(nodes.get(k)?, 6, "Layout node")?;
        ids.push(id(v.get(0)?)?);
        let b = [num(v.get(1)?)?, num(v.get(2)?)?, num(v.get(3)?)?, num(v.get(4)?)?];
        if !b.iter().all(|c| c.is_finite()) {
            return Err(Error::msg(format!("Bad layout node box {b:?}")));
        }
        boxes.push(b);
        free.push(v.get::<Value>(5)?.is_not_nil());
    }
    if links.len() % 2 == 1 {
        return Err(Error::msg("Layout links vector has an odd length"));
    }
    let pairs = (0..links.len() / 2)
        .map(|k| {
            let (i, j) = (links.get::<i64>(2 * k)?, links.get::<i64>(2 * k + 1)?);
            if i < 0 || j < 0 || i as usize >= n || j as usize >= n || i == j {
                return Err(Error::msg(format!("Bad layout link {i} {j}")));
            }
            Ok((i as usize, j as usize))
        })
        .collect::<Result<Vec<_>>>()?;
    let params = sized(params, 2, "Layout params")?;
    let (gap, steps) = (num(params.get(0)?)?, params.get::<i64>(1)?);
    if !(0.0..=10000.0).contains(&gap) || !(1..=100000).contains(&steps) {
        return Err(Error::msg(format!("Bad layout params: gap {gap}, steps {steps}")));
    }
    let l = layout::Layout::new(ids, &boxes, free, &pairs, gap, steps as u32);
    LAYOUTS.with(|m| m.borrow_mut().insert(board, l));
    Ok(n)
}

/// Move the free nodes of layout L in the scene of BOARD to POS and return
/// POS as a vector [X0 Y0 X1 Y1 ...] of all nodes. With ROUND, the vector has
/// the nearest integers: a step makes no float objects, so less garbage.
fn layout_put<'e>(env: &'e Env, board: i64, l: &layout::Layout, pos: &[(f64, f64)], round: bool) -> Result<Vector<'e>> {
    with_board(board, |s| {
        for (k, &(x, y)) in pos.iter().enumerate() {
            if l.free[k] {
                // A node that the scene does not have yet (bulk mode) is skipped.
                s.move_node(&l.ids[k], x, y);
            }
        }
        Ok(())
    })?;
    let v = env.make_vector(2 * pos.len(), ())?;
    for (k, &(x, y)) in pos.iter().enumerate() {
        if round {
            v.set(2 * k, x.round_ties_even() as i64)?;
            v.set(2 * k + 1, y.round_ties_even() as i64)?;
        } else {
            v.set(2 * k, x)?;
            v.set(2 * k + 1, y)?;
        }
    }
    Ok(v)
}

/// Run up to N steps of the layout of BOARD and move its free nodes in the
/// scene. Return the top left corners [X0 Y0 X1 Y1 ...] of all nodes, rounded
/// to integers (the scene keeps the exact positions), or nil when all steps
/// already ran.
#[defun]
fn layout_step<'e>(env: &'e Env, board: i64, n: i64) -> Result<Option<Vector<'e>>> {
    LAYOUTS.with(|m| {
        let mut m = m.borrow_mut();
        let l = m.get_mut(&board).ok_or_else(|| Error::msg(format!("No layout on board {board}")))?;
        let mut ran = false;
        for _ in 0..n.max(0) {
            if !l.step() {
                break;
            }
            ran = true;
        }
        if !ran {
            return Ok(None);
        }
        let pos: Vec<_> = (0..l.ids.len()).map(|k| l.corner(k)).collect();
        Ok(Some(layout_put(env, board, l, &pos, true)?))
    })
}

/// Stop the layout of BOARD. With END non-nil, run its remaining steps and
/// push apart the boxes that overlap. Move the free nodes in the scene and
/// return the top left corners [X0 Y0 X1 Y1 ...] of all nodes, or nil when
/// BOARD has no layout.
#[defun]
fn layout_stop<'e>(env: &'e Env, board: i64, end: Value<'e>) -> Result<Option<Vector<'e>>> {
    let Some(mut l) = LAYOUTS.with(|m| m.borrow_mut().remove(&board)) else { return Ok(None) };
    let pos = if end.is_not_nil() {
        while l.step() {}
        l.separate()
    } else {
        (0..l.ids.len()).map(|k| l.corner(k)).collect()
    };
    Ok(Some(layout_put(env, board, &l, &pos, false)?))
}

/// Set the visual effect PROP of node ID to VALUE. See docs/module-api.md.
#[defun]
fn set_node_fx(board: i64, id: String, prop: String, value: Value<'_>) -> Result<()> {
    let v = num(value)?;
    with_board(board, |s| s.set_node_fx(&id, &prop, v).map_err(Error::msg))
}

/// Set the visual effect PROP of edge ID to VALUE. See docs/module-api.md.
#[defun]
fn set_edge_fx(board: i64, id: String, prop: String, value: Value<'_>) -> Result<()> {
    let v = num(value)?;
    with_board(board, |s| s.set_edge_fx(&id, &prop, v).map_err(Error::msg))
}

/// Fade the nodes and edges that are not in NODE-IDS and EDGE-IDS by DIM (0 turns it off).
#[defun]
fn set_focus(board: i64, dim: Value<'_>, node_ids: Vector<'_>, edge_ids: Vector<'_>) -> Result<()> {
    let d = num(dim)?;
    if !(0.0..=1.0).contains(&d) {
        return Err(Error::msg(format!("Bad focus dim {d}")));
    }
    let (n, e) = (ids(node_ids)?, ids(edge_ids)?);
    with_board(board, |s| Ok(s.set_focus(d, n, e)))
}

/// Highlight the body characters START to END of node ID, or nothing when START is nil.
#[defun]
fn set_node_highlight(board: i64, id: String, start: Option<i64>, end: Option<i64>) -> Result<()> {
    let range = match (start, end) {
        (Some(a), Some(b)) if 0 <= a && a <= b => Some((a as usize, b as usize)),
        (None, _) => None,
        _ => return Err(Error::msg(format!("Bad highlight range {start:?} {end:?}"))),
    };
    with_board(board, |s| if s.set_highlight(&id, range) { Ok(()) } else { Err(unknown("node", &id)) })
}

/// Keep a copy of the pixels of CANVAS (the last frame). The next renders paint it over the
/// new frame with the opacity of `set-crossfade`, 1.0 at the start.
#[defun]
fn crossfade_start(board: i64, canvas: Value<'_>) -> Result<()> {
    with_board(board, |_| Ok(()))?;
    let (px, w, h) = canvas.with_canvas_data(|d| (d.buffer.to_vec(), d.width, d.height))?;
    with_board(board, |s| s.crossfade_start(&px, w as i32, h as i32).map_err(Error::from))
}

/// Set the opacity of the crossfade copy, 0.0 to 1.0. 0.0 drops the copy.
#[defun]
fn set_crossfade(board: i64, alpha: Value<'_>) -> Result<()> {
    let a = num(alpha)?;
    if !(0.0..=1.0).contains(&a) {
        return Err(Error::msg(format!("Bad crossfade opacity {a}")));
    }
    with_board(board, |s| Ok(s.set_crossfade(a)))
}

/// Set the veil of a screen transition, [COLOR ALPHA RADIUS CX CY], or remove it with nil.
/// See docs/module-api.md, "Transition veil".
#[defun]
fn set_veil(board: i64, veil: Option<Vector<'_>>) -> Result<()> {
    let veil = veil
        .map(|v| {
            let v = sized(v, 5, "Veil")?;
            let alpha = num(v.get(1)?)?;
            let radius = v.get::<Option<Value>>(2)?.map(num).transpose()?;
            if !(0.0..=1.0).contains(&alpha) || radius.is_some_and(|r| !(0.0..=1.0).contains(&r)) {
                return Err(Error::msg(format!("Bad veil opacity {alpha} or radius {radius:?}")));
            }
            let (cx, cy) = (v.get::<Option<Value>>(3)?.map(num).transpose()?, v.get::<Option<Value>>(4)?.map(num).transpose()?);
            Ok(render::Veil { color: color(v.get(0)?)?, alpha, radius, center: cx.zip(cy) })
        })
        .transpose()?;
    with_board(board, |s| {
        s.veil = veil;
        Ok(())
    })
}

/// Set the guide [POINTER RIPPLE FRAME TEXT KEYS PRESS BOTTOM PROGRESS], or remove it with nil.
/// See docs/module-api.md, "Guide".
#[defun]
fn set_guide(board: i64, guide: Option<Vector<'_>>) -> Result<()> {
    let guide = guide
        .map(|v| {
            let v = sized(v, 8, "Guide")?;
            let nums = |i: usize, len: usize, what: &str| -> Result<Option<Vec<f64>>> {
                v.get::<Option<Vector>>(i)?
                    .map(|x| {
                        let x = sized(x, len, what)?;
                        (0..len).map(|k| num(x.get(k)?)).collect::<Result<Vec<_>>>()
                    })
                    .transpose()
            };
            let (pointer, ripple, frame) = (nums(0, 3, "Guide pointer")?, nums(1, 3, "Guide ripple")?, nums(2, 5, "Guide frame")?);
            let keys: Vector = v.get(4)?;
            let keys = (0..keys.len()).map(|i| keys.get::<String>(i)).collect::<Result<Vec<_>>>()?;
            let (key_press, bottom) = (num(v.get(5)?)?, num(v.get(6)?)?);
            let finite = pointer.iter().chain(&ripple).chain(&frame).flatten().chain([&key_press, &bottom]).all(|x| x.is_finite());
            let parts = [pointer.as_ref().map(|p| p[2]), ripple.as_ref().map(|r| r[2]), frame.as_ref().map(|f| f[4]), Some(key_press)];
            if !finite || !parts.into_iter().flatten().all(|a| (0.0..=1.0).contains(&a)) {
                return Err(Error::msg(format!("Bad guide numbers {pointer:?} {ripple:?} {frame:?} {key_press} {bottom}")));
            }
            let progress = v
                .get::<Option<Vector>>(7)?
                .map(|p| {
                    let p = sized(p, 4, "Guide progress")?;
                    let (step, count): (i64, i64) = (p.get(0)?, p.get(1)?);
                    if !(1 <= step && step <= count) {
                        return Err(Error::msg(format!("Bad guide progress {step} / {count}, need 1 <= STEP <= COUNT")));
                    }
                    Ok((step, count, p.get::<Value>(2)?.is_not_nil(), p.get::<Option<String>>(3)?.unwrap_or_default()))
                })
                .transpose()?;
            Ok(render::Guide {
                pointer: pointer.map(|p| (p[0], p[1], p[2])),
                ripple: ripple.map(|r| (r[0], r[1], r[2])),
                frame: frame.map(|f| ([f[0], f[1], f[2], f[3]], f[4])),
                text: v.get::<Option<String>>(3)?.unwrap_or_default(),
                keys,
                key_press,
                bottom,
                progress,
            })
        })
        .transpose()?;
    with_board(board, |s| {
        s.guide = guide;
        Ok(())
    })
}

/// Return the canvas box [X0 Y0 X1 Y1] of a part of the last frame, or nil when the last
/// frame did not draw it. See docs/module-api.md, "Part box".
#[defun]
fn part_box<'e>(env: &'e Env, board: i64, part: String, key: Value<'e>) -> Result<Option<Value<'e>>> {
    let target = match part.as_str() {
        "toolbar" => render::Target::Toolbar(key.into_rust()?),
        "popover" => render::Target::Popover(key.into_rust()?),
        "panel" => render::Target::Panel(spot(key.into_rust()?, "Panel part")?),
        _ => return Err(Error::msg(format!("Bad part {part}, need toolbar, popover or panel"))),
    };
    let b = with_board(board, |s| Ok(s.part_box(target)))?;
    b.map(|[x0, y0, x1, y1]| env.vector((x0, y0, x1, y1))).transpose()
}

/// Follow the keys held down (see docs/module-api.md, "Keys"). Return t when it works, else nil.
#[defun]
fn key_tracking_start() -> Result<bool> {
    Ok(keys::start())
}

/// Stop to follow the keys and empty the set of keys held down.
#[defun]
fn key_tracking_stop() -> Result<()> {
    keys::stop();
    Ok(())
}

/// The names of the keys held down now, a list of strings.
#[defun]
fn keys_down(env: &Env) -> Result<Value<'_>> {
    let names = keys::down().into_iter().map(|k| k.into_lisp(env)).collect::<Result<Vec<_>>>()?;
    env.list(&names)
}

/// A side name or nil: "left", "right", "top" or "bottom".
fn side(v: Value<'_>) -> Result<Option<Side>> {
    match v.into_rust::<Option<String>>()? {
        None => Ok(None),
        Some(s) => Side::parse(&s).map(Some).ok_or_else(|| Error::msg(format!("Bad side {s}"))),
    }
}

/// The sides of an edge from SIDES: a side name or nil for the source side alone, or a
/// vector [FROM-SIDE TO-SIDE] of side names or nils.
fn pins(v: Value<'_>) -> Result<render::route::Pins> {
    if v.env.call("vectorp", (v,))?.is_not_nil() {
        let p = sized(v.into_rust()?, 2, "Sides")?;
        Ok((side(p.get(0)?)?, side(p.get(1)?)?))
    } else {
        Ok((side(v)?, None))
    }
}

/// Set the sides of edge ID: SIDES is the source side ("left", "right", "top", "bottom",
/// or nil for the facing sides), or a vector [FROM-SIDE TO-SIDE] with the target side
/// too. `set-edges` sets all edges back to nil.
#[defun]
fn set_edge_side(board: i64, id: String, sides: Value<'_>) -> Result<()> {
    let pins = self::pins(sides)?;
    with_board(board, |s| {
        if !s.edges.iter().any(|e| e.id == id) {
            return Err(unknown("edge", &id));
        }
        match pins {
            (None, None) => s.edge_sides.remove(&id),
            p => s.edge_sides.insert(id, p),
        };
        Ok(())
    })
}

/// Return [X0 Y0 SIDE0 X1 Y1 SIDE1]: the anchors and sides of an edge from node FROM to
/// node TO, with SIDES as in `set_edge_side`.
#[defun]
fn edge_ends<'e>(env: &'e Env, board: i64, from: String, to: String, sides: Value<'e>) -> Result<Value<'e>> {
    let pins = self::pins(sides)?;
    let (a, b, sa, sb) = with_board(board, |s| {
        let a = s.node(&from).ok_or_else(|| unknown("node", &from))?;
        let b = s.node(&to).ok_or_else(|| unknown("node", &to))?;
        let (sa, sb) = render::route::ends(a, b, pins);
        Ok((render::route::anchor_of(a, sa), render::route::anchor_of(b, sb), sa, sb))
    })?;
    env.vector((a.0, a.1, sa.name(), b.0, b.1, sb.name()))
}

/// Set the edge in creation LINK [X0 Y0 SIDE0 X1 Y1 SIDE1 KIND TARGET VALID AMOUNT PORTS
/// REVERSE] (PORTS and REVERSE optional), or remove it with nil.
#[defun]
fn set_link(board: i64, link: Option<Vector<'_>>) -> Result<()> {
    let l = link
        .map(|v| {
            if !(10..=12).contains(&v.len()) {
                return Err(Error::msg(format!("Link vector has length {}, not 10 to 12", v.len())));
            }
            let p = [num(v.get(0)?)?, num(v.get(1)?)?, num(v.get(3)?)?, num(v.get(4)?)?, num(v.get(9)?)?];
            if !p.iter().all(|c| c.is_finite()) {
                return Err(Error::msg(format!("Bad link numbers {p:?}")));
            }
            Ok(Link {
                from: (p[0], p[1]),
                side0: side(v.get(2)?)?.ok_or_else(|| Error::msg("Link without a start side"))?,
                to: (p[2], p[3]),
                side1: side(v.get(5)?)?,
                kind: EdgeKind::parse(&v.get::<String>(6)?),
                target: v.get::<Option<String>>(7)?,
                valid: v.get::<Value>(8)?.is_not_nil(),
                amount: p[4].clamp(0.0, 1.0),
                ports: v.len() > 10 && v.get::<Value>(10)?.is_not_nil(),
                reverse: v.len() > 11 && v.get::<Value>(11)?.is_not_nil(),
            })
        })
        .transpose()?;
    with_board(board, |s| {
        s.link = l;
        Ok(())
    })
}

/// Set the look of the `flow` edges: STYLE "dashes" (default) or "pulse".
#[defun]
fn set_flow_style(board: i64, style: String) -> Result<()> {
    let pulse = match style.as_str() {
        "dashes" => false,
        "pulse" => true,
        s => return Err(Error::msg(format!("Bad flow style {s}"))),
    };
    with_board(board, |s| {
        s.flow_pulse = pulse;
        Ok(())
    })
}

/// Set the background pattern: PATTERN "dots" (default), "grid", "cross", "lines" or "none".
#[defun]
fn set_pattern(board: i64, pattern: String) -> Result<()> {
    let p = render::Pattern::parse(&pattern).ok_or_else(|| Error::msg(format!("Bad pattern {pattern}")))?;
    with_board(board, |s| {
        s.pattern = p;
        Ok(())
    })
}

/// Set the color of edge ID, or nil for the theme edge color. `put-edge` keeps it,
/// `remove-edge` removes it and `set-edges` sets all edges back to nil.
#[defun]
fn set_edge_color(board: i64, id: String, color: Value<'_>) -> Result<()> {
    let c = color.is_not_nil().then(|| self::color(color)).transpose()?;
    with_board(board, |s| {
        if !s.edges.iter().any(|e| e.id == id) {
            return Err(unknown("edge", &id));
        }
        match c {
            Some(c) => s.edge_colors.insert(id, c),
            None => s.edge_colors.remove(&id),
        };
        Ok(())
    })
}

/// Set the action bar [NODE-ID BUTTONS] above the top right corner of node NODE-ID, or remove
/// it with nil. BUTTONS is a vector of [KEY ICON-FILE TIP STATE BADGE PROGRESS], as for
/// `set_toolbar`. The new bar has the opacity 0: `set_action_bar_state` shows it. Return nil
/// when an icon file cannot be read, else t.
#[defun]
fn set_action_bar(board: i64, bar: Option<Vector<'_>>) -> Result<bool> {
    let ab = bar
        .map(|v| -> Result<_> {
            let v = sized(v, 2, "Action bar")?;
            let b: Vector = v.get(1)?;
            let buttons = (0..b.len()).map(|i| tool_button(b.get(i)?)).collect::<Result<Vec<_>>>()?;
            let ok = buttons.iter().all(|b| b.1);
            let bar = Toolbar { anchor: (1.0, 1.0), vertical: false, buttons: buttons.into_iter().map(|b| b.0).collect() };
            Ok((render::ActionBar { node: id(v.get(0)?)?, bar, hover: None, alpha: 0.0 }, ok))
        })
        .transpose()?;
    let ok = ab.as_ref().is_none_or(|a| a.1);
    with_board(board, |s| {
        s.actions = ab.map(|a| a.0);
        Ok(ok)
    })
}

/// Set the button KEY under the pointer (or nil) and the opacity ALPHA (0 to 1) of the
/// action bar. Do nothing when there is no action bar.
#[defun]
fn set_action_bar_state(board: i64, key: Option<String>, alpha: Value<'_>) -> Result<()> {
    let alpha = num(alpha)?;
    if !alpha.is_finite() {
        return Err(Error::msg(format!("Bad action bar opacity {alpha}")));
    }
    with_board(board, |s| {
        if let Some(a) = s.actions.as_mut() {
            a.hover = key;
            a.alpha = alpha.clamp(0.0, 1.0);
        }
        Ok(())
    })
}

/// Return [W H], the size of the image file FILE in image units (SVG user units or PNG
/// pixels), or nil when the file cannot be read as an SVG or PNG image.
#[defun]
fn image_size<'e>(env: &'e Env, file: String) -> Result<Option<Value<'e>>> {
    image::size(std::path::Path::new(&file)).map(|(w, h)| env.vector((w, h))).transpose()
}

/// Set the card style of node ID: STYLE is nil (no style) or
/// [SILHOUETTE OUTLINE HALO MARK ICON LABEL SURFACE PRESENCE STACK COLOR]. See
/// docs/module-api.md. Return nil when the ICON file cannot be read, else t.
#[defun]
fn set_node_style(board: i64, id: String, style: Option<Vector<'_>>) -> Result<bool> {
    let (st, read) = node_style(style)?;
    with_board(board, |s| if s.set_node_style(&id, st) { Ok(read) } else { Err(unknown("node", &id)) })
}
