//! Images in the body text of a node.
//!
//! The body markup can have `<img src="FILE" width="W" alt="TEXT"/>` elements (or
//! `remote="HOST"` in place of `src`). Each element becomes one U+FFFC character of the
//! layout text with a Pango shape: a box of the full layout width, as tall as the image
//! with its margins and its caption. The text after it goes below it, and the character
//! indices of the text stay those of the plain text. The draw puts the image in its box.
//! This module does not use the `emacs` crate.

use std::path::Path;
use std::rc::Rc;

use cairo::Context;

use crate::image::{self, Image};
use crate::render::text_origin;

/// Space above and below the image in its line, in world units.
const MARGIN: f64 = 6.0;
/// Space between the image and its caption, in world units.
const CAPTION_GAP: f64 = 4.0;
/// Corner radius of the image, in world units.
const RADIUS: f64 = 4.0;
/// Height of the box of an image that does not show, in world units.
const PLACEHOLDER_H: f64 = 64.0;
/// Size of the caption and of the placeholder note, as a part of the body font size.
const SMALL: f64 = 0.85;
/// The character of an image in the layout text.
const OBJECT: char = '\u{FFFC}';

/// An `<img/>` element of the markup.
#[derive(Debug, PartialEq)]
struct Spec {
    src: Option<String>,
    remote: Option<String>,
    width: Option<f64>,
    alt: String,
}

/// An image of a body layout.
pub struct Inline {
    /// Byte index of its character in the layout text.
    byte: i32,
    /// None draws the placeholder.
    image: Option<Rc<Image>>,
    /// Size of the image or of the placeholder, in layout units (world units).
    w: f64,
    h: f64,
    caption: Option<pango::Layout>,
    /// The text of the placeholder.
    label: Option<pango::Layout>,
}

fn units(v: i32) -> f64 {
    v as f64 / pango::SCALE as f64
}

fn unescape(s: &str) -> String {
    s.replace("&lt;", "<").replace("&gt;", ">").replace("&quot;", "\"").replace("&apos;", "'").replace("&amp;", "&")
}

/// The value of the attribute NAME in the attributes ATTRS of an element. A value has no
/// `"` (it is `&quot;`), so a search for ` NAME="` cannot match in a value.
fn attr(attrs: &str, name: &str) -> Option<String> {
    let s = format!(" {attrs}");
    let key = format!(" {name}=\"");
    let i = s.find(&key)? + key.len();
    let j = s[i..].find('"')?;
    Some(unescape(&s[i..i + j]))
}

/// MARKUP with each `<img .../>` element replaced by U+FFFC, and the elements in order.
/// A U+FFFC of the text becomes U+FFFD, so that each U+FFFC is an image. None when
/// MARKUP has no element: the caller uses MARKUP as it is.
fn parse(markup: &str) -> Option<(String, Vec<Spec>)> {
    if !markup.contains("<img ") {
        return None;
    }
    let (mut out, mut specs, mut rest) = (String::with_capacity(markup.len()), Vec::new(), markup);
    while let Some(i) = rest.find("<img ") {
        let Some(j) = rest[i..].find("/>") else { break };
        out.push_str(&rest[..i].replace(OBJECT, "\u{FFFD}"));
        let a = &rest[i + 5..i + j];
        specs.push(Spec {
            src: attr(a, "src"),
            remote: attr(a, "remote"),
            width: attr(a, "width").and_then(|w| w.parse().ok()).filter(|w: &f64| *w >= 1.0),
            alt: attr(a, "alt").unwrap_or_default(),
        });
        out.push(OBJECT);
        rest = &rest[i + j + 2..];
    }
    out.push_str(&rest.replace(OBJECT, "\u{FFFD}"));
    Some((out, specs))
}

/// A layout of the text of LAYOUT for a caption or a placeholder: SMALL of its font size,
/// centered in WIDTH.
fn small_layout(layout: &pango::Layout, width: f64) -> pango::Layout {
    let l = pango::Layout::new(&layout.context());
    let mut font = layout.font_description().unwrap_or_default();
    font.set_size((font.size() as f64 * SMALL) as i32);
    l.set_font_description(Some(&font));
    l.set_width((width.max(1.0) * pango::SCALE as f64) as i32);
    l.set_alignment(pango::Alignment::Center);
    l
}

/// Set MARKUP in LAYOUT when it has `<img/>` elements, and return its images. None when
/// MARKUP has no element or is not valid: the caller sets MARKUP as before.
pub fn set_markup(layout: &pango::Layout, markup: &str) -> Option<Vec<Inline>> {
    let (markup, specs) = parse(markup)?;
    pango::parse_markup(&markup, '\0').ok()?;
    layout.set_markup(&markup);
    let width = units(layout.width());
    let attrs = layout.attributes().and_then(|l| l.copy()).unwrap_or_default();
    let mut images = Vec::new();
    let text = layout.text();
    for ((byte, _), spec) in text.match_indices(OBJECT).zip(specs) {
        let image = spec.src.as_deref().and_then(|p| image::load(Path::new(p)));
        let (w, h) = match &image {
            Some(img) => {
                let (iw, ih) = img.size();
                let w = spec.width.unwrap_or(iw).min(width);
                (w, w * ih / iw)
            }
            None => (spec.width.unwrap_or(width).min(width), PLACEHOLDER_H),
        };
        let caption = (!spec.alt.is_empty()).then(|| {
            let l = small_layout(layout, width);
            l.set_wrap(pango::WrapMode::WordChar);
            l.set_text(&spec.alt);
            l
        });
        let label = image.is_none().then(|| {
            let name = match (&spec.remote, &spec.src) {
                (Some(host), _) => host.clone(),
                (None, Some(src)) => Path::new(src).file_name().map_or(src.clone(), |f| f.to_string_lossy().into()),
                (None, None) => "Image".into(),
            };
            let note = match (&spec.remote, &spec.src) {
                (Some(_), _) => "Remote image",
                (None, Some(src)) if Path::new(src).exists() => "Cannot read the image",
                _ => "Image not found",
            };
            let l = small_layout(layout, w - 16.0);
            l.set_ellipsize(pango::EllipsizeMode::Middle);
            l.set_markup(&format!("{}\n<span size=\"smaller\">{note}</span>", pango::glib::markup_escape_text(&name)));
            l
        });
        let cap_h = caption.as_ref().map_or(0.0, |c| CAPTION_GAP + units(c.size().1));
        let total = ((MARGIN + h + cap_h + MARGIN) * pango::SCALE as f64).ceil() as i32;
        let r = pango::Rectangle::new(0, -total, layout.width(), total);
        let mut a = pango::AttrShape::new(&r, &r);
        a.set_start_index(byte as u32);
        a.set_end_index((byte + OBJECT.len_utf8()) as u32);
        attrs.insert(a);
        images.push(Inline { byte: byte as i32, image, w, h, caption, label });
    }
    layout.set_attributes(Some(&attrs));
    Some(images)
}

/// The box [X Y W H] of IMAGE in LAYOUT, in layout units.
fn image_box(layout: &pango::Layout, image: &Inline) -> [f64; 4] {
    let p = layout.index_to_pos(image.byte);
    [units(p.x()) + (units(p.width()) - image.w) / 2.0, units(p.y()) + MARGIN, image.w, image.h]
}

/// Replace the placeholder bars of the lines of IMAGES in BARS by the boxes of the images.
/// The bars are those of `line_bars` for LAYOUT drawn at X, TOP.
pub fn bars(layout: &pango::Layout, images: &[Inline], x: f64, top: f64, bars: &mut Vec<[f64; 4]>) {
    for image in images {
        let p = layout.index_to_pos(image.byte);
        let (y0, y1) = (top + units(p.y()), top + units(p.y() + p.height()));
        bars.retain(|b| b[1] < y0 || b[1] >= y1);
        let [bx, by, bw, bh] = image_box(layout, image);
        bars.push([x + bx, top + by, bw, bh]);
    }
}

/// A path of a rectangle with round corners of radius R.
fn rounded(cr: &Context, [x, y, w, h]: [f64; 4], r: f64) {
    let r = r.min(w / 2.0).min(h / 2.0);
    let d = std::f64::consts::FRAC_PI_2;
    cr.new_sub_path();
    cr.arc(x + w - r, y + r, r, -d, 0.0);
    cr.arc(x + w - r, y + h - r, r, 0.0, d);
    cr.arc(x + r, y + h - r, r, d, 2.0 * d);
    cr.arc(x + r, y + r, r, 2.0 * d, 3.0 * d);
    cr.close_path();
}

fn rgba(cr: &Context, c: u32, a: f64) {
    let f = |s: u32| ((c >> s) & 0xff) as f64 / 255.0;
    cr.set_source_rgba(f(16), f(8), f(0), a);
}

/// Draws IMAGES of the body LAYOUT. The layout draws at the pixel point (OX, OY) with ZT
/// pixels per layout unit. INK is the text color, ALPHA the opacity of the images. CR has
/// the identity matrix; this function keeps it.
pub fn draw(cr: &Context, images: &[Inline], layout: &pango::Layout, (ox, oy): (f64, f64), zt: f64, ink: u32, alpha: f64) -> Result<(), cairo::Error> {
    for image in images {
        let [bx, by, bw, bh] = image_box(layout, image);
        // Whole pixels: the raster of the image copies one to one, with sharp edges.
        let (x0, y0) = ((ox + bx * zt).round(), (oy + by * zt).round());
        let b = [x0, y0, (bw * zt).round().max(1.0), (bh * zt).round().max(1.0)];
        let r = (RADIUS * zt).round();
        match &image.image {
            Some(img) => {
                cr.save()?;
                rounded(cr, b, r);
                cr.clip();
                image::draw_box(cr, img, b, alpha)?;
                cr.restore()?;
            }
            None => {
                rounded(cr, [b[0] + 0.5, b[1] + 0.5, b[2] - 1.0, b[3] - 1.0], r);
                rgba(cr, ink, 0.05 * alpha);
                cr.fill_preserve()?;
                rgba(cr, ink, 0.22 * alpha);
                cr.set_line_width(1.0);
                cr.stroke()?;
                if let Some(l) = &image.label {
                    let lh = units(l.size().1);
                    text_origin(cr, zt, x0 + 8.0 * zt, y0 + (b[3] - lh * zt) / 2.0);
                    rgba(cr, ink, 0.6 * alpha);
                    pangocairo::functions::show_layout(cr, l);
                    cr.identity_matrix();
                }
            }
        }
        if let Some(c) = &image.caption {
            let p = layout.index_to_pos(image.byte);
            text_origin(cr, zt, ox + units(p.x()) * zt, oy + (by + bh + CAPTION_GAP) * zt);
            rgba(cr, ink, 0.7 * alpha);
            pangocairo::functions::show_layout(cr, c);
            cr.identity_matrix();
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::{Backdrop, Node, NodeKind, Scene, View};
    use cairo::{Format, ImageSurface};
    use pango::prelude::*;

    const BG: u32 = 0xffffff;
    const GREEN: u32 = 0xff00ff00;

    /// A PNG file of W x H green pixels in the temporary directory.
    fn png(name: &str, w: i32, h: i32) -> String {
        let img = ImageSurface::create(Format::ARgb32, w, h).unwrap();
        {
            let c = Context::new(&img).unwrap();
            c.set_source_rgb(0.0, 1.0, 0.0);
            c.paint().unwrap();
        }
        let p = std::env::temp_dir().join(format!("rary-inline-{}-{name}.png", std::process::id()));
        img.write_to_png(&mut std::fs::File::create(&p).unwrap()).unwrap();
        p.to_string_lossy().into()
    }

    /// A card "a" at 0, 0 of 220 x H with no title and the body MARKUP, on a white backdrop.
    fn scene(markup: &str, h: f64) -> Scene {
        let mut s = Scene::default();
        let n = Node {
            id: "a".into(), x: 0.0, y: 0.0, w: 220.0, h, title: String::new(), markup: markup.into(),
            kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new(),
        };
        s.set_nodes(vec![n]).unwrap();
        s.backdrop = vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: BG, bottom: BG }];
        s
    }

    fn render(s: &mut Scene, w: i32, h: i32, zoom: f64) -> Vec<u32> {
        let mut px = vec![0u32; (w * h) as usize];
        unsafe { s.render(px.as_mut_ptr(), w, h, View { x: 0.0, y: 0.0, zoom }) }.unwrap();
        px
    }

    #[test]
    fn image_in_the_text_flow() {
        let file = png("flow", 100, 50);
        let plain = scene("Top\nBottom", 100.0).text_height("a").unwrap();
        let markup = format!("Top\n<img src=\"{file}\"/>\nBottom");
        let mut s = scene(&markup, 100.0);
        let h = s.text_height("a").unwrap();
        // The image line: 50 high with a margin of 6 above and below.
        assert!((h - plain - 62.0).abs() < 1.5, "{h} {plain}");
        // Fit the height: the image and the last line show.
        let mut s = scene(&markup, h);
        let px = render(&mut s, 240, h.ceil() as i32 + 10, 1.0);
        // 100 x 50 centered in the inner width 200 (x 60 to 160), below the first line.
        let top = (0..h as usize).find(|&y| px[y * 240 + 110] == GREEN).expect("image drawn");
        assert_eq!(px[(top + 49) * 240 + 110], GREEN);
        assert_ne!(px[(top + 50) * 240 + 110], GREEN);
        assert_eq!(px[(top + 25) * 240 + 60], GREEN);
        assert_ne!(px[(top + 25) * 240 + 59], GREEN);
        assert_eq!(px[(top + 25) * 240 + 159], GREEN);
        assert_ne!(px[(top + 25) * 240 + 160], GREEN);
        // The character indices: T is 0, the image is 4, B of Bottom is 6, below the image.
        assert_eq!(s.text_index_at("a", 11.0, 12.0), Some(Some(0)));
        assert_eq!(s.text_index_at("a", 110.0, top as f64 + 25.0), Some(Some(4)));
        let bottom = h - PAD_BOTTOM;
        assert_eq!(s.text_index_at("a", 11.0, bottom), Some(Some(6)));
        // A narrow card scales the image down to its inner width, with its proportions.
        let mut s = scene(&markup, 300.0);
        let n = Node { w: 70.0, ..s.node("a").unwrap().clone() };
        s.put_node(n);
        let narrow = s.text_height("a").unwrap();
        assert!((h - narrow - 25.0).abs() < 1.5, "{narrow}");
    }

    /// A point in the last line of a body that fits: 4 units above the bottom padding.
    const PAD_BOTTOM: f64 = 14.0;

    #[test]
    fn width_and_caption() {
        let file = png("caption", 100, 50);
        let wide = scene(&format!("<img src=\"{file}\" width=\"60\"/>"), 100.0).text_height("a").unwrap();
        let cap = scene(&format!("<img src=\"{file}\" width=\"60\" alt=\"A caption\"/>"), 100.0).text_height("a").unwrap();
        // Width 60: height 30 and the margins.
        assert!((wide - (20.0 + 42.0)).abs() < 1.5, "{wide}");
        assert!(cap > wide + 8.0, "{cap} {wide}");
        // A width larger than the inner width stays in the card.
        let big = scene(&format!("<img src=\"{file}\" width=\"900\"/>"), 100.0).text_height("a").unwrap();
        assert!((big - (20.0 + 112.0)).abs() < 1.5, "{big}");
    }

    #[test]
    fn missing_and_remote_images_show_a_placeholder() {
        for el in ["<img src=\"/no/such/rary.png\"/>", "<img remote=\"example.com\"/>"] {
            let mut s = scene(el, 200.0);
            let h = s.text_height("a").unwrap();
            assert!((h - (20.0 + PLACEHOLDER_H + 12.0)).abs() < 1.5, "{h}");
            let px = render(&mut s, 240, 200, 1.0);
            // The box has a border and a text in its middle, and no green.
            let row = |y: usize| (12..208).filter(|&x| px[y * 240 + x] != px[100 * 240 + 5]).count();
            assert!(row(17) > 150, "border {}", row(17));
            assert!(row(48) > 10, "label {}", row(48));
            assert!(!px.contains(&GREEN));
        }
    }

    #[test]
    fn no_element_keeps_the_markup_path() {
        let l = pango::Layout::new(&pangocairo::FontMap::new().create_context());
        for m in ["", "plain", "a <b>b</b>", "&lt;img src=&quot;/x.png&quot;/&gt;", "<img src=\"x\""] {
            assert!(set_markup(&l, m).is_none(), "{m}");
        }
        // Escaped text shows as text and draws no image.
        let mut s = scene("&lt;img src=&quot;/x.png&quot;/&gt;", 60.0);
        assert!(s.text_height("a").unwrap() < 40.0);
    }

    #[test]
    fn zoom_draws_sharp_whole_pixels_and_bars() {
        let file = png("zoom", 100, 50);
        let markup = format!("<img src=\"{file}\"/>");
        let mut s = scene(&markup, 100.0);
        // At zoom 2 the image is about 200 x 100 pixels, with no soft edge.
        let px = render(&mut s, 480, 220, 2.0);
        let greens = px.iter().filter(|&&p| p == GREEN).count();
        let edge = px.iter().filter(|&&p| p != GREEN && (p >> 8 & 0xff) > 0xf0 && (p >> 16 & 0xff) < 0xf0).count();
        assert!(greens > 180 * 90, "{greens}");
        // Only the anti-aliased round corners (radius 8 pixels) mix with the fill.
        assert!(edge < 80, "soft pixels {edge}");
        // At a very small zoom the image is a plain box with the placeholder bars.
        let px = render(&mut s, 60, 40, 0.2);
        assert!(!px.contains(&GREEN));
        assert!(px.iter().filter(|&&p| p != px[39 * 60 + 59]).count() > 20);
    }

    #[test]
    fn file_cache_is_bounded() {
        for i in 0..140 {
            let f = png(&format!("bound-{i}"), 2, 2);
            assert!(image::load(Path::new(&f)).is_some());
        }
        assert!(image::cached_files() <= 128, "{}", image::cached_files());
    }

    #[test]
    fn parse_elements() {
        assert_eq!(parse("a <b>b</b>"), None);
        let (m, s) = parse("x<img src=\"/a/b &amp; c.png\" width=\"120\" alt=\"A &quot;cap&quot;\"/>y\u{FFFC}").unwrap();
        assert_eq!(m, "x\u{FFFC}y\u{FFFD}");
        assert_eq!(
            s,
            vec![Spec { src: Some("/a/b & c.png".into()), remote: None, width: Some(120.0), alt: "A \"cap\"".into() }]
        );
        let (m, s) = parse("<img remote=\"example.com\"/><img src=\"/x.svg\" width=\"0\"/>").unwrap();
        assert_eq!(m, "\u{FFFC}\u{FFFC}");
        assert_eq!(s[0].remote.as_deref(), Some("example.com"));
        assert_eq!((s[1].src.as_deref(), s[1].width), (Some("/x.svg"), None));
        // An element with no end stays as it is.
        assert_eq!(parse("<img src=\"a\"").unwrap().0, "<img src=\"a\"");
    }
}
