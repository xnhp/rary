//! Tests of the board look: the background patterns, the edge colors and the light and dark
//! palettes of rary.el.

use super::*;
use std::time::Instant;

fn card(id: &str, x: f64, y: f64) -> Node {
    Node { id: id.into(), x, y, w: 100.0, h: 61.0, title: String::new(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new() }
}

fn edge(id: &str, from: &str, to: &str, kind: EdgeKind) -> Edge {
    Edge { id: id.into(), from: from.into(), to: to.into(), label: String::new(), kind }
}

fn render(s: &mut Scene, w: i32, h: i32, view: View) -> Vec<u32> {
    let mut px = vec![0u32; (w * h) as usize];
    unsafe { s.render(px.as_mut_ptr(), w, h, view) }.unwrap();
    px
}

const VIEW: View = View { x: 0.0, y: 0.0, zoom: 1.0 };

/// The light and dark looks of rary.el: `rary--light-theme` and `rary--dark-theme`.
fn looks() -> [Theme; 2] {
    let t = |c: [u32; 7]| Theme {
        background: c[0], fill: c[1], border: c[2], title: c[3], text: c[4], edge: c[5], selection: c[6], font: "Sans 10".into(),
    };
    [
        t([0xf5f6f8, 0xffffff, 0xd6dae1, 0x16181d, 0x4a5160, 0x868e9c, 0x2f6fed]),
        t([0x1b1c20, 0x25272c, 0x3b3e46, 0xececef, 0xa6abb5, 0x6f7584, 0x6d9bff]),
    ]
}

#[test]
fn each_pattern_has_its_shape() {
    let mut s = Scene::default();
    let bg = 0xff000000 | s.theme.background;
    let at = |px: &[u32], x: usize, y: usize| px[y * 120 + x];
    // Dots: the default, on the points every 24 world units.
    let dots = render(&mut s, 120, 120, VIEW);
    assert_ne!(at(&dots, 24, 24), bg);
    assert_eq!(at(&dots, 24, 12), bg);
    assert_eq!(at(&dots, 27, 24), bg);
    // Cross: arms of 3 pixels on the two axes, no fill between the arms.
    s.pattern = Pattern::Cross;
    let cross = render(&mut s, 120, 120, VIEW);
    for (x, y) in [(24, 24), (21, 24), (27, 24), (24, 21), (24, 27)] {
        assert_ne!(at(&cross, x, y), bg, "{x} {y}");
    }
    for (x, y) in [(28, 24), (24, 28), (26, 26), (24, 12)] {
        assert_eq!(at(&cross, x, y), bg, "{x} {y}");
    }
    // Grid: thin lines on the two axes. A crossing has the color of one line.
    s.pattern = Pattern::Grid;
    let grid = render(&mut s, 120, 120, VIEW);
    let line = at(&grid, 24, 10);
    assert_ne!(line, bg);
    assert_eq!(at(&grid, 10, 24), line);
    assert_eq!(at(&grid, 24, 24), line);
    assert_eq!(at(&grid, 25, 10), bg, "1 pixel wide");
    assert_eq!(at(&grid, 12, 12), bg);
    // The lines are softer than the dots.
    assert!(contrast(line, bg) < contrast(at(&dots, 24, 24), bg));
    // Lines: the horizontal lines only.
    s.pattern = Pattern::Lines;
    let lines = render(&mut s, 120, 120, VIEW);
    assert_eq!(at(&lines, 10, 24), line);
    assert_eq!(at(&lines, 24, 10), bg);
    // None: the plain background.
    s.pattern = Pattern::None;
    assert!(render(&mut s, 120, 120, VIEW).iter().all(|&p| p == bg));
    // Back to the dots: the same frame as before.
    s.pattern = Pattern::Dots;
    assert_eq!(render(&mut s, 120, 120, VIEW), dots);
    assert_eq!(Pattern::parse("grid"), Some(Pattern::Grid));
    assert_eq!(Pattern::parse("stripes"), None);
}

#[test]
fn patterns_scale_and_fade_with_the_zoom() {
    for p in [Pattern::Dots, Pattern::Grid, Pattern::Cross, Pattern::Lines] {
        let mut s = Scene { pattern: p, ..Scene::default() };
        let bg = 0xff000000 | s.theme.background;
        // Count the pixels that are not the background, and the strongest one.
        let ink = |px: &[u32]| (px.iter().filter(|&&c| c != bg).count(), px.iter().map(|&c| contrast(c, bg)).fold(1.0, f64::max));
        let (n1, k1) = ink(&render(&mut s, 240, 240, VIEW));
        // At zoom 2 the spacing is 48 pixels: fewer marks on the canvas.
        let (n2, _) = ink(&render(&mut s, 240, 240, View { zoom: 2.0, ..VIEW }));
        assert!(n2 < n1, "{p:?}: {n2} {n1}");
        // At zoom 0.2 the spacing doubles (24 * 0.2 is under 12 pixels) and the marks fade.
        let (n3, k3) = ink(&render(&mut s, 240, 240, View { zoom: 0.2, ..VIEW }));
        assert!(n3 > 0 && k3 < k1, "{p:?}: {k3} {k1}");
    }
}

#[test]
fn patterns_cost_almost_nothing() {
    // A full HD canvas with no node: the pattern is the whole frame.
    let (w, h) = (1920, 1080);
    let mut px = vec![0u32; w * h];
    let patterns = [Pattern::None, Pattern::Dots, Pattern::Grid, Pattern::Cross, Pattern::Lines];
    let mut best = [f64::MAX; 5];
    // The best of 9 rounds of 10 frames.  Each round measures every pattern,
    // so a test that runs in parallel slows all patterns, not one.
    for _ in 0..9 {
        for (k, &p) in patterns.iter().enumerate() {
            let mut s = Scene { pattern: p, ..Scene::default() };
            let t0 = Instant::now();
            for i in 0..10 {
                let view = View { x: i as f64 * 7.3, y: i as f64 * 3.1, zoom: 0.5 + i as f64 * 0.12 };
                unsafe { s.render(px.as_mut_ptr(), w as i32, h as i32, view) }.unwrap();
            }
            best[k] = best[k].min(t0.elapsed().as_secs_f64() * 1000.0 / 10.0);
        }
    }
    let cost: Vec<_> = patterns.into_iter().zip(best).collect();
    eprintln!("pattern cost in ms for each 1920x1080 frame: {cost:?}");
    let none = cost[0].1;
    for &(p, ms) in &cost[1..] {
        // The cost of the plain paint, plus at most 1.5 ms (a loaded CI machine included).
        assert!(ms < none + 1.5, "{p:?}: {ms} ms, plain {none} ms");
    }
}

#[test]
fn edge_color_draws_the_line_the_head_and_the_label() {
    let mut s = Scene::default();
    s.put_node(card("a", 0.0, 0.0));
    s.put_node(card("b", 300.0, 0.0));
    s.put_edge(Edge { label: "go".into(), ..edge("e", "a", "b", EdgeKind::Arrow) });
    let t = s.theme.clone();
    let plain = render(&mut s, 420, 60, VIEW);
    // The edge goes from x 100 to x 300 at y 30; the label is in the middle.
    let at = |px: &[u32], x: usize, y: usize| px[y * 420 + x] & 0xffffff;
    assert_eq!(at(&plain, 130, 30), t.edge);
    s.edge_colors.insert("e".into(), 0xfee2e2);
    let red = render(&mut s, 420, 60, VIEW);
    let tone = tone::edge(0xfee2e2, t.background);
    assert_ne!(tone, 0xfee2e2);
    assert_eq!(at(&red, 130, 30), tone);
    // The arrow head (left of the target at x 300).
    assert_eq!(at(&red, 293, 30), tone);
    // The label pill border has the tone of the edge.
    // The top side of the pill, above the text in the middle of the edge.
    // The text height depends on the installed fonts, and the border pixel
    // can be partly covered: look for the hue of the tone, not an exact value.
    let pill = (4..30).map(|y| at(&red, 200, y)).collect::<Vec<_>>();
    let reddish = |p: u32| ((p >> 16) & 0xff) as i32 - ((p >> 8) & 0xff) as i32 >= 20;
    assert!(pill.iter().any(|&p| reddish(p)), "{pill:x?}");
    assert!(!(4..30).map(|y| at(&plain, 200, y)).any(reddish));
    // Exact colors: the color as it is.
    s.exact_colors = true;
    assert_eq!(at(&render(&mut s, 420, 60, VIEW), 130, 30), 0xfee2e2);
    s.exact_colors = false;
    // The selection wins.
    s.selected_edges.insert("e".into());
    assert_eq!(at(&render(&mut s, 420, 60, VIEW), 130, 30), t.selection);
    s.selected_edges.clear();
    // `put_edge` keeps the color, `set_edges` and `remove_edge` drop it.
    s.put_edge(Edge { label: "go".into(), ..edge("e", "a", "b", EdgeKind::Arrow) });
    assert_eq!(render(&mut s, 420, 60, VIEW), red);
    s.set_edges(vec![Edge { label: "go".into(), ..edge("e", "a", "b", EdgeKind::Arrow) }]);
    assert_eq!(render(&mut s, 420, 60, VIEW), plain);
    s.edge_colors.insert("e".into(), 0xfee2e2);
    assert!(s.remove_edge("e"));
    assert!(s.edge_colors.is_empty());
}

#[test]
fn colored_and_plain_edges_draw_in_their_own_colors() {
    // Two edges in one frame: each draws in its color, in the dashes and the pulses too.
    let mut s = Scene::default();
    for (i, n) in ["a", "b", "c", "d"].iter().enumerate() {
        s.put_node(card(n, if i % 2 == 0 { 0.0 } else { 300.0 }, if i < 2 { 0.0 } else { 100.0 }));
    }
    for kind in [EdgeKind::Arrow, EdgeKind::Dashed, EdgeKind::Flow] {
        for pulse in [false, true] {
            s.flow_pulse = pulse;
            s.set_edges(vec![edge("e1", "a", "b", kind), edge("e2", "c", "d", kind)]);
            s.edge_colors.insert("e2".into(), 0x2563eb);
            let px = render(&mut s, 420, 170, VIEW);
            let row = |y: usize| (110..300).map(|x| px[y * 420 + x] & 0xffffff).collect::<HashSet<_>>();
            assert!(row(130).contains(&0x2563eb), "{kind:?} {pulse}");
            assert!(!row(30).contains(&0x2563eb), "{kind:?} {pulse}");
        }
    }
}

#[test]
fn light_and_dark_looks_have_contrast() {
    for t in looks() {
        let dark = tone::dark(t.background);
        for (name, c) in [("title", t.title), ("text", t.text)] {
            assert!(contrast(c, t.fill) >= 4.5 && contrast(c, t.background) >= 4.5, "{name} {c:06x}");
        }
        assert!(contrast(t.edge, t.background) >= 3.0, "edge {:06x}", t.edge);
        assert!(contrast(t.selection, t.background) >= 3.0, "selection {:06x}", t.selection);
        // The cards stand out from the board, and their border shows.
        assert!(contrast(t.fill, t.background) > 1.05 && contrast(t.border, t.fill) > 1.3);
        // Each color of `rary-colors` keeps readable text on its card, and each edge tone
        // has contrast.
        for c in [0xdbeafe, 0xdcfce7, 0xfef3c7, 0xfce7f3, 0xede9fe, 0xffedd5, 0xfee2e2, 0xe5e7eb] {
            let fill = if dark { tone::dark_card(c, t.fill) } else { c };
            let (title, body) = text_colors(&t, fill);
            assert!(contrast(title, fill) >= 4.5 && contrast(body, fill) >= 4.5, "{c:06x} {fill:06x} {} {}", contrast(title, fill), contrast(body, fill));
            assert!(contrast(tone::edge(c, t.background), t.background) >= 2.95, "{c:06x}");
        }
    }
}
