//! Tests of the card styles (`style`): each slot draws at its place, the far zoom rule, and a
//! card without a style draws as before. The checks look for a hue at a known place, not for
//! exact pixels: the fonts differ between machines.

use super::style::*;
use super::*;

const W: i32 = 320;
const H: i32 = 220;
/// The card box.
const X0: f64 = 60.0;
const Y0: f64 = 60.0;
const X1: f64 = 260.0;
const Y1: f64 = 160.0;
const RED: u32 = 0xe11d48;

fn icon(name: &str) -> Option<Icon> {
    image::load(&Path::new(env!("CARGO_MANIFEST_DIR")).join(format!("icons/marks/{name}.svg"))).map(Icon)
}

fn scene() -> Scene {
    let mut s = Scene { pattern: Pattern::None, ..Scene::default() };
    let n = Node {
        id: "a".into(), x: X0, y: Y0, w: X1 - X0, h: Y1 - Y0, title: "Title".into(),
        markup: "Body text on two lines, which wraps in the card box.".into(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new(),
    };
    s.set_nodes(vec![n]).unwrap();
    s
}

fn render(s: &mut Scene, zoom: f64) -> Vec<u32> {
    let mut px = vec![0u32; (W * H) as usize];
    unsafe { s.render(px.as_mut_ptr(), W, H, View { x: 0.0, y: 0.0, zoom }) }.unwrap();
    px
}

/// The frame of the card with STYLE (red) at ZOOM.
fn styled(style: Style, zoom: f64) -> Vec<u32> {
    let mut s = scene();
    assert!(s.set_node_style("a", Some(Style { color: Some(RED), ..style })));
    render(&mut s, zoom)
}

fn at(px: &[u32], x: f64, y: f64) -> u32 {
    px[y as usize * W as usize + x as usize] & 0xffffff
}

/// Red minus green of P: the red hue of the style color.
fn red(p: u32) -> i32 {
    ((p >> 16) & 0xff) as i32 - ((p >> 8) & 0xff) as i32
}

/// True when the pixel at X Y has a clear red hue.
fn reddish(px: &[u32], x: f64, y: f64) -> bool {
    red(at(px, x, y)) >= 20
}

#[test]
fn no_style_draws_as_before() {
    let mut s = scene();
    let plain = render(&mut s, 1.0);
    let far = render(&mut s, 0.35);
    s.set_node_style("a", Some(Style { halo: true, mark: Some(Mark::Sticker), color: Some(RED), ..Style::default() }));
    assert_ne!(render(&mut s, 1.0), plain);
    // No style again: the same pixels, at both zooms.
    s.set_node_style("a", None);
    assert_eq!(render(&mut s, 1.0), plain);
    assert_eq!(render(&mut s, 0.35), far);
    assert!(!s.set_node_style("nope", None));
    // `put_node` and `set_nodes` keep the style of an ID that stays.
    s.set_node_style("a", Some(Style { outline: Some(Outline::Rail), color: Some(RED), ..Style::default() }));
    let rail = render(&mut s, 1.0);
    let n = s.node("a").unwrap().clone();
    s.put_node(n.clone());
    assert_eq!(render(&mut s, 1.0), rail);
    s.set_nodes(vec![n]).unwrap();
    assert_eq!(render(&mut s, 1.0), rail);
}

#[test]
fn each_silhouette_draws_its_shape() {
    let plain = render(&mut scene(), 1.0);
    let (bg, fill) = (at(&plain, 5.0, 5.0), at(&plain, X0 + 100.0, Y1 - 4.0));
    let sil = |v: Silhouette| styled(Style { silhouette: Some(v), ..Style::default() }, 1.0);
    // Note: the corner is cut, the fold has the color.
    let note = sil(Silhouette::Note);
    assert_eq!(at(&note, X1 - 2.0, Y1 - 2.0), bg);
    assert!(reddish(&note, X1 - 14.0, Y1 - 10.0));
    assert!(!reddish(&note, X1 - 30.0, Y1 - 10.0));
    // Bubbles: the tail below the card, on its side.
    let left = sil(Silhouette::BubbleLeft);
    assert_eq!(at(&left, X0 + 9.0, Y1 + 3.0), fill);
    assert_eq!(at(&left, X1 - 9.0, Y1 + 3.0), at(&plain, X1 - 9.0, Y1 + 3.0));
    let right = sil(Silhouette::BubbleRight);
    assert_eq!(at(&right, X1 - 10.0, Y1 + 3.0), fill);
    // Letter: the flap line goes down from the top corners to the middle.
    let letter = sil(Silhouette::Letter);
    assert!(red(at(&letter, X0 + 50.0, Y0 + 2.0)) > 4, "{:x}", at(&letter, X0 + 50.0, Y0 + 2.0));
    assert_eq!(at(&letter, X0 + 50.0, Y0 + 7.0), fill);
    // Ticket: a notch in the middle of each side shows the board.
    let ticket = sil(Silhouette::Ticket);
    let ym = (Y0 + Y1) / 2.0;
    assert_eq!(at(&ticket, X0 + 3.0, ym), bg);
    assert_eq!(at(&ticket, X1 - 3.0, ym), bg);
    assert_eq!(at(&ticket, X0 + 3.0, Y1 - 10.0), fill);
    // Tab: above the top left corner, with a band in the color.
    let tab = sil(Silhouette::Tab);
    assert_eq!(at(&tab, X0 + 10.0, Y0 - 6.0), fill);
    assert!(reddish(&tab, X0 + 10.0, Y0 - 16.0));
    assert_eq!(at(&tab, X0 + 60.0, Y0 - 6.0), at(&plain, X0 + 60.0, Y0 - 6.0));
}

#[test]
fn each_outline_halo_and_stack_draws() {
    let plain = render(&mut scene(), 1.0);
    let ym = (Y0 + Y1) / 2.0;
    let out = |v: Outline| styled(Style { outline: Some(v), ..Style::default() }, 1.0);
    let rail = out(Outline::Rail);
    assert!(reddish(&rail, X0 + 1.0, ym) && reddish(&rail, X0 + 2.0, ym));
    assert!(!reddish(&rail, X1 - 1.0, ym));
    // Dashed: some pixels of the top side have the color, some do not.
    let dashed = out(Outline::Dashed);
    let top: Vec<bool> = (0..60).map(|k| red(at(&dashed, X0 + 20.0 + k as f64, Y0)) > 10).collect();
    assert!(top.iter().any(|&b| b) && top.iter().any(|&b| !b), "{top:?}");
    // Double: two lines with the fill between them.
    let double = out(Outline::Double);
    assert!(red(at(&double, X0, ym)) > 10 && red(at(&double, X0 + 2.0, ym)) > 10);
    assert_eq!(at(&double, X0 + 1.0, ym), at(&plain, X0 + 50.0, ym + 30.0));
    // Halo: a red glow out of the box, gone in a faded card.
    let halo = styled(Style { halo: true, ..Style::default() }, 1.0);
    assert!(red(at(&halo, X0 - 4.0, ym)) > 6);
    assert!(red(at(&halo, X0 - 12.0, ym)) > 0);
    assert_eq!(at(&halo, X0 - 40.0, ym), at(&plain, X0 - 40.0, ym));
    let faded = styled(Style { halo: true, presence: Some(Presence::Faded), ..Style::default() }, 1.0);
    assert_eq!(at(&faded, X0 - 10.0, ym), at(&plain, X0 - 10.0, ym));
    assert_ne!(at(&halo, X0 - 10.0, ym), at(&plain, X0 - 10.0, ym));
    // Stack: two sheets down and right of the card.
    let stack = styled(Style { stack: 3, ..Style::default() }, 1.0);
    assert_ne!(at(&stack, X1 + 6.0, Y1 + 6.0), at(&plain, X1 + 6.0, Y1 + 6.0));
    assert_ne!(at(&stack, X1 + 2.0, ym), at(&plain, X1 + 2.0, ym));
    assert_eq!(styled(Style { stack: 1, ..Style::default() }, 1.0), styled(Style::default(), 1.0));
}

#[test]
fn each_mark_draws_at_its_place() {
    let plain = render(&mut scene(), 1.0);
    let mark = |m: Mark, icon_name: &str| styled(Style { mark: Some(m), icon: icon(icon_name), ..Style::default() }, 1.0);
    // Sticker: a red disc over the top right corner with a white icon.
    let sticker = mark(Mark::Sticker, "lock");
    assert!(reddish(&sticker, X1 - 3.0 - 8.0, Y0 + 3.0));
    assert!(reddish(&sticker, X1 + 4.0, Y0 - 2.0), "half out of the card");
    assert!((0..6).any(|k| at(&sticker, X1 - 3.0, Y0 + k as f64) > 0xe0e0e0), "white icon");
    // Stamp: red ink at the top right, over the text, not at the left.
    let stamp = mark(Mark::Stamp, "check");
    let inked = |px: &[u32], x0: f64, x1: f64| (Y0 as i32..Y0 as i32 + 60).any(|y| (x0 as i32..x1 as i32).any(|x| red(at(px, x as f64, y as f64)) > 20));
    assert!(inked(&stamp, X1 - 60.0, X1));
    assert!(!inked(&stamp, X0, X0 + 100.0));
    // Badge: a pill on the top side at the left, with a label in place of the icon.
    let badge = styled(Style { mark: Some(Mark::Badge), label: "7 cards".into(), ..Style::default() }, 1.0);
    assert!(reddish(&badge, X0 + 12.0, Y0 - 2.0));
    assert!(reddish(&badge, X0 + 12.0, Y0 + 2.0));
    assert!(!reddish(&badge, X1 - 20.0, Y0 + 2.0));
    // Watermark: a pale icon in the bottom right part, not in the top left part.
    let wm = mark(Mark::Watermark, "star");
    let changed = |x0: f64, y0: f64, x1: f64, y1: f64| (y0 as i32..y1 as i32).any(|y| (x0 as i32..x1 as i32).any(|x| at(&wm, x as f64, y as f64) != at(&plain, x as f64, y as f64)));
    assert!(changed(X1 - 70.0, Y1 - 60.0, X1 - 10.0, Y1 - 10.0));
    assert!(!changed(X0 + 2.0, Y1 - 30.0, X0 + 40.0, Y1 - 4.0));
    // A mark without an icon draws its shape.
    let empty = styled(Style { mark: Some(Mark::Sticker), ..Style::default() }, 1.0);
    assert!(reddish(&empty, X1 - 3.0, Y0 + 3.0));
}

#[test]
fn each_surface_and_presence_draws() {
    let plain = render(&mut scene(), 1.0);
    let surf = |v: Surface| styled(Style { surface: Some(v), ..Style::default() }, 1.0);
    // A point of the fill in the bottom part, under no text.
    let (fx, fy) = (X0 + 150.0, Y1 - 8.0);
    let tint = surf(Surface::Tint);
    assert!(red(at(&tint, fx, fy)) > 6, "{:x}", at(&tint, fx, fy));
    // The textures: some reddish pixels in the bottom band of the card.
    let band = |px: &[u32]| (Y1 as i32 - 40..Y1 as i32 - 2).any(|y| (X0 as i32 + 4..X1 as i32 - 4).any(|x| red(at(px, x as f64, y as f64)) > 8));
    for v in [Surface::Lined, Surface::Grid, Surface::Hatched] {
        assert!(band(&surf(v)), "{v:?}");
    }
    assert!(!band(&plain));
    let striped = surf(Surface::Striped);
    assert_ne!(at(&striped, fx, fy), at(&plain, fx, fy));
    // Faded: the card is lighter, toward the board.
    let faded = styled(Style { presence: Some(Presence::Faded), ..Style::default() }, 1.0);
    let border = at(&plain, X0, (Y0 + Y1) / 2.0);
    assert!(at(&faded, X0, (Y0 + Y1) / 2.0) & 0xff > border & 0xff);
    // Struck: the title row changes.
    let struck = styled(Style { presence: Some(Presence::Struck), ..Style::default() }, 1.0);
    let row = |px: &[u32]| (Y0 as i32 + 10..Y0 as i32 + 28).map(|y| at(px, X0 + 14.0, y as f64)).collect::<Vec<_>>();
    assert_ne!(row(&struck), row(&plain));
    // Raised: a stronger shadow below the card. Flat: no shadow.
    let shade = |px: &[u32]| at(px, (X0 + X1) / 2.0, Y1 + 3.0) & 0xff;
    let raised = styled(Style { presence: Some(Presence::Raised), ..Style::default() }, 1.0);
    let flat = styled(Style { presence: Some(Presence::Flat), ..Style::default() }, 1.0);
    assert!(shade(&raised) < shade(&plain));
    assert!(shade(&flat) > shade(&plain));
    assert_eq!(at(&flat, (X0 + X1) / 2.0, Y1 + 3.0), at(&plain, 5.0, 5.0));
}

#[test]
fn far_zoom_keeps_the_shape_and_the_mark() {
    let z = 0.35;
    let plain = render(&mut scene(), z);
    let p = |v: f64| v * z;
    let ym = p((Y0 + Y1) / 2.0);
    // No halo, no texture, no watermark.
    let halo = styled(Style { halo: true, ..Style::default() }, z);
    assert_eq!(halo, plain);
    for v in [Surface::Lined, Surface::Grid, Surface::Hatched] {
        assert_eq!(styled(Style { surface: Some(v), ..Style::default() }, z), plain, "{v:?}");
    }
    assert_eq!(styled(Style { mark: Some(Mark::Watermark), icon: icon("star"), ..Style::default() }, z), plain);
    // The tint, the outline and the silhouette stay.
    assert!(red(at(&styled(Style { surface: Some(Surface::Tint), ..Style::default() }, z), p(X0 + 40.0), ym)) > 4);
    assert!(reddish(&styled(Style { outline: Some(Outline::Rail), ..Style::default() }, z), p(X0) + 0.5, ym));
    // The sticker keeps its size on the screen: about 22 pixels wide, 8.4 at the scale of the card.
    let sticker = styled(Style { mark: Some(Mark::Sticker), ..Style::default() }, z);
    let cy = p(Y0) + 1.0;
    let red_cols: Vec<i32> = (0..W).filter(|&x| reddish(&sticker, x as f64, cy)).collect();
    let width = red_cols.last().unwrap() - red_cols.first().unwrap() + 1;
    assert!((16..=22).contains(&width), "{width}");
    // The near sticker is 24 wide less its ring: about 20 pixels at zoom 1.
    let near = styled(Style { mark: Some(Mark::Sticker), ..Style::default() }, 1.0);
    let n: Vec<i32> = (0..W).filter(|&x| reddish(&near, x as f64, Y0 + 3.0)).collect();
    assert!((17..=21).contains(&(n.last().unwrap() - n.first().unwrap() + 1)));
}
