//! Gallery of the look: `cargo run --release --example gallery`.
//! Writes out/gallery.png (light theme), out/gallery-flow.png (light theme, the flow dashes
//! at a later clock value) and out/gallery-small.png (zoom 0.35:
//! placeholder bars instead of text), and the same views in dark themes: out/gallery-dark.png,
//! out/gallery-dark-small.png and out/gallery-vivendi.png (the theme of `rary-theme` for
//! modus-vivendi). All have the minimap on. The bottom left cards have the colors of `rary-colors`.

use rary_core::render::{Edge, EdgeKind, Node, NodeKind, Scene, Theme, View};

const W: i32 = 1600;
const H: i32 = 960;

const MARKUP: &str = "<b>bold</b> <i>italic</i> <u>underline</u> <s>strike</s> <tt>mono</tt>
<span size=\"larger\">larger</span> <span foreground=\"#dc2626\">red</span> <span background=\"#fef08a\">marked</span>
a\tb\tc (tabs)
<tt>| key | value |
|-----|-------|
| a   | 1     |</tt>";

const WIDE: &str = "<tt>| name  | kind  | width | note        |
|-------|-------|-------|-------------|
| alpha | card  | 220   | wraps here  |</tt>";

fn node(id: &str, x: f64, y: f64, w: f64, h: f64, title: &str, markup: &str) -> Node {
    Node {
        id: id.into(), x, y, w, h, title: title.into(), markup: markup.into(),
        kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new(),
    }
}

fn edge(id: &str, from: &str, to: &str, label: &str, kind: EdgeKind) -> Edge {
    Edge { id: id.into(), from: from.into(), to: to.into(), label: label.into(), kind }
}

fn scene() -> Scene {
    let mut s = Scene::default();
    let nodes = vec![
        Node { kind: NodeKind::Frame, color: Some(0x2563eb), ..node("frame", 40.0, 60.0, 560.0, 380.0, "Frame with a color", "") },
        Node { kind: NodeKind::Frame, ..node("frame2", 660.0, 520.0, 680.0, 330.0, "Frame", "") },
        node("plain", 70.0, 90.0, 220.0, 110.0, "Default card", "Body text below the title. It wraps at word boundaries and ends with an ellipsis when it is too long for the card."),
        Node { color: Some(0xdbeafe), ..node("blue", 350.0, 90.0, 220.0, 110.0, "Light fill", "A light color: the theme text in a light theme, dark text in a dark theme.") },
        Node { color: Some(0x1e3a8a), ..node("navy", 70.0, 290.0, 220.0, 110.0, "Dark fill", "A dark color: light text in a light theme.") },
        Node { color: Some(0xdcfce7), ..node("sel", 350.0, 290.0, 220.0, 110.0, "Selected", "Selection border, port on the right side, resize handle at the corner.") },
        node("markup", 680.0, 60.0, 300.0, 200.0, "Markup", MARKUP),
        node("wide", 1040.0, 60.0, 300.0, 120.0, "Wide table", WIDE),
        node("clip", 1040.0, 230.0, 300.0, 40.0, "Short card: no room for the body", "hidden line one\nhidden line two"),
        Node { kind: NodeKind::Text, ..node("text", 1040.0, 300.0, 300.0, 80.0, "Text node", "No fill and no border. <i>Only text.</i>") },
        node("a", 700.0, 560.0, 160.0, 70.0, "A", "Source"),
        node("b", 1000.0, 560.0, 160.0, 70.0, "B", "Right of A"),
        node("c", 700.0, 760.0, 160.0, 70.0, "C", "Below A"),
        node("d", 1160.0, 760.0, 160.0, 70.0, "D", "Diagonal"),
        Node { color: Some(0xfef3c7), ..node("fade", 1000.0, 660.0, 140.0, 60.0, "Fading in", "Opacity 0.4") },
    ];
    // The colors of `rary-colors` in rary.el.
    let palette = [("Blue", 0xdbeafe), ("Green", 0xdcfce7), ("Yellow", 0xfef3c7), ("Pink", 0xfce7f3), ("Purple", 0xede9fe), ("Orange", 0xffedd5), ("Red", 0xfee2e2), ("Gray", 0xe5e7eb)];
    let nodes = nodes.into_iter().chain(palette.iter().enumerate().map(|(i, &(name, c))| Node {
        color: Some(c),
        ..node(name, 50.0 + (i % 4) as f64 * 140.0, 500.0 + (i / 4) as f64 * 90.0, 125.0, 70.0, name, "Body text")
    }));
    s.set_nodes(nodes.collect()).expect("unique IDs");
    s.set_edges(vec![
        edge("ab", "a", "b", "arrow", EdgeKind::Arrow),
        edge("ac", "a", "c", "dashed", EdgeKind::Dashed),
        edge("cd", "c", "d", "a line edge with a long label: the label wraps at word boundaries, the box grows with the text, and the lines stay centered", EdgeKind::Line),
        edge("bd", "b", "d", "selected", EdgeKind::Arrow),
        edge("ps", "plain", "blue", "", EdgeKind::Arrow),
        edge("nv", "navy", "plain", "up", EdgeKind::Arrow),
        edge("sm", "sel", "markup", "to markup", EdgeKind::Dashed),
        edge("wc", "wide", "clip", "", EdgeKind::Flow),
        edge("cb", "c", "fade", "flow", EdgeKind::Flow),
    ]);
    s.set_node_opacity("fade", 0.4);
    s.set_minimap(true);
    s.set_selection(["sel".to_string()].into(), ["bd".to_string()].into());
    s.overlay_rect = Some([1180.0, 420.0, 140.0, 70.0]);
    s.overlay_line = Some([570.0, 345.0, 640.0, 470.0]);
    s
}

fn write(scene: &mut Scene, view: View, path: &str) {
    let mut img = cairo::ImageSurface::create(cairo::Format::ARgb32, W, H).expect("surface");
    {
        let mut data = img.data().expect("surface data");
        unsafe { scene.render(data.as_mut_ptr().cast(), W, H, view) }.expect("render");
    }
    img.write_to_png(&mut std::fs::File::create(path).expect("png file")).expect("png");
    println!("wrote {path}");
}

fn main() {
    std::fs::create_dir_all("out").expect("out dir");
    let mut s = scene();
    let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
    write(&mut s, view, "out/gallery.png");
    s.time = 0.15;
    write(&mut s, view, "out/gallery-flow.png");
    s.time = 0.0;
    write(&mut s, View { zoom: 0.35, ..view }, "out/gallery-small.png");
    s.set_theme(Theme {
        background: 0x09090b,
        fill: 0x18181b,
        border: 0x3f3f46,
        title: 0xfafafa,
        text: 0xa1a1aa,
        edge: 0x71717a,
        selection: 0x3b82f6,
        font: "Sans 10".into(),
    });
    write(&mut s, view, "out/gallery-dark.png");
    write(&mut s, View { zoom: 0.35, ..view }, "out/gallery-dark-small.png");
    s.set_theme(Theme { background: 0x000000, fill: 0x0f0f0f, border: 0x7a7a7a, title: 0xffffff, text: 0xd9d9d9, edge: 0x989898, selection: 0x7b7b7b, font: "Sans 10".into() });
    write(&mut s, view, "out/gallery-vivendi.png");
}
