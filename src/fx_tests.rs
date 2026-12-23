//! Tests of the visual effects (see `Fx`, `EdgeFx`, the focus and the crossfade).

use super::*;
use std::hash::{DefaultHasher, Hash, Hasher};

fn card(id: &str, x: f64, y: f64, w: f64, h: f64) -> Node {
    Node {
        id: id.into(), x, y, w, h, title: format!("Card {id}"),
        markup: "Body <b>text</b> that wraps at word boundaries in the card.".into(),
        kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new(),
    }
}

fn edge(id: &str, from: &str, to: &str, label: &str, kind: EdgeKind) -> Edge {
    Edge { id: id.into(), from: from.into(), to: to.into(), label: label.into(), kind }
}

/// A scene with each node kind, colors, a selection and each edge kind with labels.
fn gallery() -> Scene {
    let mut s = Scene::default();
    s.set_nodes(vec![
        Node { kind: NodeKind::Frame, color: Some(0x2563eb), title: "Frame".into(), markup: String::new(), ..card("f", 20.0, 40.0, 420.0, 300.0) },
        card("a", 40.0, 60.0, 180.0, 90.0),
        Node { color: Some(0xdcfce7), ..card("b", 300.0, 80.0, 160.0, 100.0) },
        Node { color: Some(0xfee2e2), ..card("c", 80.0, 220.0, 200.0, 80.0) },
        Node { kind: NodeKind::Text, ..card("d", 500.0, 240.0, 160.0, 70.0) },
        card("e", 520.0, 40.0, 140.0, 120.0),
        Node { kind: NodeKind::Caption, markup: "Caption".into(), ..card("g", 500.0, 340.0, 160.0, 30.0) },
    ])
    .unwrap();
    s.set_edges(vec![
        edge("e1", "a", "b", "next", EdgeKind::Arrow),
        edge("e2", "b", "e", "", EdgeKind::Line),
        edge("e3", "a", "c", "a long label that wraps on two lines", EdgeKind::Dashed),
        edge("e4", "c", "d", "", EdgeKind::Flow),
        edge("e5", "e", "d", "", EdgeKind::Arrow),
    ]);
    s.set_selection(["b".to_string()].into(), ["e5".to_string()].into());
    s.time = 0.3;
    s
}

fn draw(s: &mut Scene, zoom: f64) -> Vec<u32> {
    let (w, h) = (720, 420);
    let mut px = vec![0u32; (w * h) as usize];
    unsafe { s.render(px.as_mut_ptr(), w, h, View { x: 0.0, y: 0.0, zoom }) }.unwrap();
    px
}

fn hash(px: &[u32]) -> u64 {
    let mut h = DefaultHasher::new();
    px.hash(&mut h);
    h.finish()
}

/// Prints the hash of the default gallery at three zooms, light and dark. A run on the code
/// before the effects gave the same numbers (see the report of lot V1).
#[test]
fn default_gallery_hash() {
    let mut s = gallery();
    let light = [draw(&mut s, 1.0), draw(&mut s, 0.4), draw(&mut s, 1.7)].map(|p| hash(&p));
    s.set_theme(Theme { background: 0x1e1e2e, fill: 0x2a2a3c, border: 0x45475a, title: 0xcdd6f4, text: 0xbac2de, edge: 0x7f849c, selection: 0x89b4fa, font: "Sans 10".into() });
    let dark = [draw(&mut s, 1.0), draw(&mut s, 0.4), draw(&mut s, 1.7)].map(|p| hash(&p));
    println!("gallery hashes light {light:x?} dark {dark:x?}");
}

/// All effects set to their defaults draw the same pixels as no effects.
#[test]
fn default_effects_draw_the_same_pixels() {
    let mut s = gallery();
    let before = [draw(&mut s, 1.0), draw(&mut s, 0.4)];
    let ids: Vec<String> = s.nodes().map(|n| n.id.clone()).collect();
    for id in &ids {
        for (prop, v) in [("scale", 1.0), ("alpha", 1.0), ("lift", 0.0), ("ring", 0.0), ("port", 0.0), ("grow", 0.0), ("select", 1.0), ("ghost", 0.0)] {
            s.set_node_fx(id, prop, v).unwrap();
        }
    }
    for e in ["e1", "e2", "e3", "e4", "e5"] {
        for (prop, v) in [("width", 1.0), ("mix", 0.0), ("length", 1.0), ("alpha", 1.0)] {
            s.set_edge_fx(e, prop, v).unwrap();
        }
    }
    assert!(s.edge_fx.is_empty());
    s.set_focus(0.0, HashSet::new(), HashSet::new());
    s.set_crossfade(0.0);
    assert_eq!([draw(&mut s, 1.0), draw(&mut s, 0.4)], before);
}

#[test]
fn bad_effect_values_are_errors() {
    let mut s = gallery();
    assert!(s.set_node_fx("zz", "scale", 1.0).is_err());
    assert!(s.set_node_fx("a", "size", 1.0).is_err());
    assert!(s.set_node_fx("a", "lift", 1.5).is_err());
    assert!(s.set_node_fx("a", "scale", -0.1).is_err());
    assert!(s.set_edge_fx("zz", "width", 1.0).is_err());
    assert!(s.set_edge_fx("e1", "width", 0.1).is_err());
    assert!(s.set_edge_fx("e1", "bend", 0.1).is_err());
    assert_eq!(s.slots[s.index["a"]].fx, Fx::default());
}

fn one(n: Node) -> Scene {
    let mut s = Scene::default();
    s.set_nodes(vec![n]).unwrap();
    s
}

fn shot(s: &mut Scene) -> Vec<u32> {
    let mut px = vec![0u32; 300 * 200];
    unsafe { s.render(px.as_mut_ptr(), 300, 200, View { x: 0.0, y: 0.0, zoom: 1.0 }) }.unwrap();
    px
}

/// The box [X0 Y0 X1 Y1] of the pixels with color C (within TOL per channel).
fn extent(px: &[u32], c: u32, tol: i32) -> [usize; 4] {
    let mut b = [usize::MAX, usize::MAX, 0, 0];
    for (i, &p) in px.iter().enumerate() {
        let ch = |v: u32, s: u32| ((v >> s) & 0xff) as i32;
        if [16, 8, 0].iter().all(|&s| (ch(p, s) - ch(c, s)).abs() <= tol) {
            let (x, y) = (i % 300, i / 300);
            b = [b[0].min(x), b[1].min(y), b[2].max(x), b[3].max(y)];
        }
    }
    b
}

#[test]
fn scale_around_the_center_and_alpha_factor() {
    let blue = Node { color: Some(0x0000ff), title: String::new(), markup: String::new(), ..card("a", 50.0, 50.0, 200.0, 100.0) };
    let mut s = one(blue.clone());
    let full = extent(&shot(&mut s), 0x0000ff, 0);
    s.set_node_fx("a", "scale", 0.5).unwrap();
    let half = extent(&shot(&mut s), 0x0000ff, 0);
    let (cw, ch) = ((full[2] - full[0]) as f64, (full[3] - full[1]) as f64);
    let (hw, hh) = ((half[2] - half[0]) as f64, (half[3] - half[1]) as f64);
    assert!((hw - cw / 2.0).abs() <= 3.0 && (hh - ch / 2.0).abs() <= 3.0, "{full:?} {half:?}");
    assert!(((half[0] + half[2]) as f64 / 2.0 - 150.0).abs() <= 1.5, "{half:?}");
    assert!(((half[1] + half[3]) as f64 / 2.0 - 100.0).abs() <= 1.5, "{half:?}");
    // The alpha factor multiplies the opacity.
    let mut a = one(blue.clone());
    a.set_node_opacity("a", 0.5);
    let mut b = one(blue);
    b.set_node_fx("a", "alpha", 0.5).unwrap();
    assert_eq!(shot(&mut a), shot(&mut b));
}

#[test]
fn lift_moves_the_card_up_and_grows_its_shadow() {
    let n = Node { color: Some(0x0000ff), title: String::new(), markup: String::new(), ..card("a", 50.0, 50.0, 200.0, 100.0) };
    let mut s = one(n);
    let rest = shot(&mut s);
    s.set_node_fx("a", "lift", 1.0).unwrap();
    let up = shot(&mut s);
    let (r, u) = (extent(&rest, 0x0000ff, 0), extent(&up, 0x0000ff, 0));
    assert_eq!(r[1] - u[1], 2, "{r:?} {u:?}");
    // Below the card the shadow is darker.
    let below = |px: &[u32]| px[(u[3] + 6) * 300 + 150] & 0xff;
    assert!(below(&up) < below(&rest), "{:x} {:x}", below(&up), below(&rest));
}

#[test]
fn ring_port_hint_grow_and_select() {
    let t = Theme::default();
    let n = Node { title: String::new(), markup: String::new(), ..card("a", 50.0, 50.0, 200.0, 100.0) };
    let mut s = one(n);
    let rest = shot(&mut s);
    // The ring is 3 px out of the box, in the selection tone.
    s.set_node_fx("a", "ring", 1.0).unwrap();
    let ring = shot(&mut s);
    let at = |px: &[u32], x: usize, y: usize| px[y * 300 + x] & 0xffffff;
    assert_ne!(at(&ring, 150, 46), at(&rest, 150, 46));
    assert!(at(&ring, 150, 46) & 0xff > at(&ring, 150, 46) >> 16 & 0xff, "{:x}", at(&ring, 150, 46));
    s.set_node_fx("a", "ring", 0.0).unwrap();
    // A port hint at full opacity is a port: it draws and it is hit.
    assert_eq!(s.hit(250.0, 100.0, 1.0), Some(("node", "a".into(), "body")));
    s.set_node_fx("a", "port", 1.0).unwrap();
    let port = shot(&mut s);
    assert_eq!(at(&port, 250, 100), t.selection);
    assert_eq!(s.hit(253.0, 100.0, 1.0), Some(("node", "a".into(), "port")));
    // A grown port is larger.
    assert_ne!(at(&port, 255, 100), t.selection);
    s.set_node_fx("a", "grow", 1.0).unwrap();
    assert_eq!(at(&shot(&mut s), 255, 100), t.selection);
    s.set_node_fx("a", "port", 0.3).unwrap();
    s.set_node_fx("a", "grow", 0.0).unwrap();
    assert_eq!(s.hit(253.0, 100.0, 1.0), None);
    // The selection look grows in: no glow at 0, the full look at 1.
    s.set_node_fx("a", "port", 0.0).unwrap();
    s.set_selection(["a".to_string()].into(), HashSet::new());
    let full = shot(&mut s);
    s.set_node_fx("a", "select", 0.0).unwrap();
    let none = shot(&mut s);
    assert_ne!(at(&full, 150, 47), at(&rest, 150, 47));
    assert_eq!(at(&none, 150, 47), at(&rest, 150, 47));
    s.set_node_fx("a", "select", 0.5).unwrap();
    let half = shot(&mut s);
    assert_ne!(at(&half, 150, 47), at(&none, 150, 47));
    assert_ne!(at(&half, 150, 47), at(&full, 150, 47));
}

#[test]
fn ghost_has_no_hit_and_no_bounds() {
    let mut s = Scene::default();
    s.set_nodes(vec![card("a", 0.0, 0.0, 100.0, 50.0), card("g", 500.0, 0.0, 100.0, 50.0)]).unwrap();
    s.set_node_fx("g", "ghost", 1.0).unwrap();
    assert_eq!(s.hit(550.0, 25.0, 1.0), None);
    assert_eq!(s.bounds(), Some([0.0, 0.0, 100.0, 50.0]));
    let mut px = vec![0u32; 700 * 100];
    unsafe { s.render(px.as_mut_ptr(), 700, 100, View { x: 0.0, y: 0.0, zoom: 1.0 }) }.unwrap();
    assert_eq!(s.drawn, 2);
}

/// Two cards and one edge from A to B; the count of pixels near the edge color.
fn edge_scene() -> Scene {
    let mut s = Scene::default();
    let n = |id: &str, x: f64| Node { title: String::new(), markup: String::new(), ..card(id, x, 70.0, 40.0, 60.0) };
    s.set_nodes(vec![n("a", 10.0), n("b", 250.0)]).unwrap();
    s.set_edges(vec![edge("e", "a", "b", "", EdgeKind::Arrow)]);
    s
}

/// The count of pixels near the color C (TOL per channel) in the columns X0..X1, rows 0..150.
fn count_near(px: &[u32], c: u32, tol: i32, x0: usize, x1: usize) -> usize {
    px[..150 * 300].iter().enumerate().filter(|(i, &p)| (x0..x1).contains(&(i % 300)) && near(p, c, tol)).count()
}

fn near(p: u32, c: u32, tol: i32) -> bool {
    let ch = |v: u32, s: u32| ((v >> s) & 0xff) as i32;
    [16, 8, 0].iter().all(|&s| (ch(p, s) - ch(c, s)).abs() <= tol)
}

#[test]
fn edge_width_mix_and_length() {
    let t = Theme::default();
    let mut s = edge_scene();
    let rest = shot(&mut s);
    let ink = count_near(&rest, t.edge, 40, 60, 240);
    assert!(ink > 100, "{ink}");
    s.set_edge_fx("e", "width", 2.0).unwrap();
    let wide = count_near(&shot(&mut s), t.edge, 40, 60, 240);
    assert!(wide as f64 > 1.5 * ink as f64, "{ink} {wide}");
    s.set_edge_fx("e", "width", 1.0).unwrap();
    s.set_edge_fx("e", "mix", 1.0).unwrap();
    let mixed = shot(&mut s);
    assert_eq!(count_near(&mixed, t.edge, 10, 60, 240), 0);
    assert!(count_near(&mixed, t.selection, 40, 60, 240) > 100);
    s.set_edge_fx("e", "mix", 0.0).unwrap();
    // Half drawn: ink at the start, none near the target, no head.
    s.set_edge_fx("e", "length", 0.5).unwrap();
    let half = shot(&mut s);
    assert!(count_near(&half, t.edge, 40, 60, 140) > 40);
    assert_eq!(count_near(&half, t.edge, 40, 160, 250), 0);
    s.set_edge_fx("e", "length", 0.0).unwrap();
    assert_eq!(count_near(&shot(&mut s), t.edge, 40, 60, 240), 0);
    s.set_edge_fx("e", "length", 1.0).unwrap();
    s.set_edge_fx("e", "alpha", 0.0).unwrap();
    assert_eq!(count_near(&shot(&mut s), t.edge, 40, 60, 240), 0);
    s.set_edge_fx("e", "alpha", 0.5).unwrap();
    assert!(count_near(&shot(&mut s), mix(t.edge, t.background, 0.5), 12, 60, 240) > 100);
    // remove_edge drops the effects.
    s.remove_edge("e");
    assert!(s.edge_fx.is_empty());
}

#[test]
fn focus_fades_the_other_elements() {
    let t = Theme::default();
    let mut s = edge_scene();
    s.put_node(Node { color: Some(0x0000ff), title: String::new(), markup: String::new(), ..card("c", 120.0, 155.0, 60.0, 40.0) });
    let rest = shot(&mut s);
    s.set_focus(0.45, ["a".to_string(), "b".to_string()].into(), ["e".to_string()].into());
    let f = shot(&mut s);
    let at = |px: &[u32], x: usize, y: usize| px[y * 300 + x] & 0xffffff;
    assert_eq!(at(&f, 150, 175), mix(0x0000ff, t.background, 0.45));
    assert_eq!(at(&f, 30, 100), at(&rest, 30, 100));
    assert_eq!(count_near(&f, t.edge, 40, 60, 240), count_near(&rest, t.edge, 40, 60, 240));
    // The edge out of focus fades too.
    s.set_focus(0.45, ["a".to_string(), "b".to_string()].into(), HashSet::new());
    let faded = shot(&mut s);
    assert_eq!(count_near(&faded, t.edge, 10, 60, 240), 0);
    assert!(count_near(&faded, mix(t.edge, t.background, 0.45), 30, 60, 240) > 100);
}

#[test]
fn highlight_tints_the_link_characters() {
    let n = Node { title: String::new(), markup: "<span foreground=\"#0000ff\">link</span> and text".into(), ..card("a", 20.0, 20.0, 260.0, 100.0) };
    let mut s = one(n);
    let rest = shot(&mut s);
    assert!(s.set_highlight("a", Some((0, 4))));
    let lit = shot(&mut s);
    // The background of the link takes 14 % of its blue: the tint is lighter than the text.
    let tint = mix(Theme::default().fill, 0x0000ff, HIGHLIGHT_ALPHA);
    let n_tint = |px: &[u32]| px.iter().filter(|&&p| near(p, tint, 3)).count();
    assert!(n_tint(&lit) > 100 + n_tint(&rest), "{} {}", n_tint(&lit), n_tint(&rest));
    assert!(s.set_highlight("a", None));
    assert_eq!(shot(&mut s), rest);
    assert!(!s.set_highlight("zz", None));
}

#[test]
fn crossfade_paints_the_copy_over_the_new_frame() {
    let mut s = one(Node { color: Some(0x0000ff), title: String::new(), markup: String::new(), ..card("a", 0.0, 0.0, 300.0, 200.0) });
    let old = vec![0xffff0000u32; 300 * 200];
    s.crossfade_start(&old, 300, 200).unwrap();
    assert_eq!(shot(&mut s)[100 * 300 + 150], 0xffff0000);
    s.set_crossfade(0.5);
    let p = shot(&mut s)[100 * 300 + 150];
    assert!(near(p, mix(0x0000ff, 0xff0000, 0.5), 1), "{p:x}");
    s.set_crossfade(0.0);
    assert!(s.crossfade.is_none());
    assert_eq!(shot(&mut s)[100 * 300 + 150], 0xff0000ff);
}

#[test]
fn drop_target_border_and_fill() {
    let t = Theme::default();
    let n = Node { kind: NodeKind::Frame, title: String::new(), markup: String::new(), ..card("a", 50.0, 50.0, 200.0, 100.0) };
    let mut s = one(n);
    let rest = shot(&mut s);
    s.set_node_fx("a", "drop", 1.0).unwrap();
    let drop = shot(&mut s);
    let at = |px: &[u32], x: usize, y: usize| px[y * 300 + x] & 0xffffff;
    // The border of 2 pixels is the selection color, the inside has a light tint.
    assert_eq!(at(&drop, 150, 50), t.selection);
    assert_eq!(at(&drop, 150, 51), t.selection);
    assert_ne!(at(&drop, 150, 100), at(&rest, 150, 100));
    assert!(s.set_node_fx("a", "drop", 1.5).is_err());
    s.set_node_fx("a", "drop", 0.0).unwrap();
    assert_eq!(shot(&mut s), rest);
}
