//! Image nodes, backdrop and HUD: `cargo run --release --example sprites`.
//! Writes out/sprites.png (light theme) and out/sprites-dark.png: a sky, two day bands,
//! the ground, tinted sprites with labels, a mirrored sprite, a selected sprite, a
//! placeholder for a missing file, and a date at the top.

use std::path::{Path, PathBuf};

use rary_core::render::{Backdrop, HudItem, Node, NodeKind, Scene, Theme, View};

const W: i32 = 1600;
const H: i32 = 600;
/// World y of the ground line.
const GROUND: f64 = 440.0;

fn asset(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets").join(name)
}

fn sprite(id: &str, x: f64, w: f64, h: f64, title: &str) -> Node {
    Node {
        id: id.into(), x, y: GROUND - h, w, h, title: title.into(), markup: String::new(),
        kind: NodeKind::Image, color: None, footer: String::new(), title_prefix: String::new(),
    }
}

fn band(x0: f64, y0: f64, x1: f64, y1: f64, top: u32, bottom: u32) -> Backdrop {
    Backdrop { rect: [x0, y0, x1, y1], top, bottom }
}

fn scene(dark: bool) -> Scene {
    let mut s = Scene::default();
    if dark {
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
    }
    // Sky, two day bands, the ground: "infinite" bands cut to the view.
    let c = |light: u32, night: u32| if dark { night } else { light };
    s.backdrop = vec![
        band(-1e6, -1e6, 1e6, 0.0, c(0x93c5fd, 0x0b1120), c(0x93c5fd, 0x0b1120)),
        band(-1e6, 0.0, 800.0, GROUND, c(0x93c5fd, 0x0b1120), c(0xe0f2fe, 0x1e293b)),
        band(800.0, 0.0, 1e6, GROUND, c(0xa5b4fc, 0x111827), c(0xede9fe, 0x27213f)),
        band(-1e6, GROUND, 1e6, 1e6, c(0x86b46b, 0x1f3a24), c(0x4d7c3a, 0x0f1f12)),
    ];
    s.set_nodes(vec![
        sprite("zoe", 160.0, 60.0, 130.0, "Zoé"),
        sprite("rado", 330.0, 60.0, 130.0, "Rado"),
        sprite("tree", 560.0, 120.0, 200.0, "Sport"),
        sprite("phone", 960.0, 70.0, 150.0, ""),
        sprite("lost", 1200.0, 80.0, 120.0, ""),
        sprite("far", 1400.0, 40.0, 86.0, ""),
    ])
    .expect("unique IDs");
    let person = asset("person.svg");
    for (id, file, tint, flip) in [
        ("zoe", &person, Some(c(0x1d4ed8, 0x60a5fa)), false),
        ("rado", &person, Some(c(0xc2410c, 0xfb923c)), true),
        ("tree", &asset("tree.svg"), Some(c(0x166534, 0x4ade80)), false),
        ("phone", &asset("phone.svg"), Some(c(0xb91c1c, 0xf87171)), false),
        ("lost", &asset("missing.svg"), None, false),
        ("far", &person, None, false),
    ] {
        let ok = s.set_node_image(id, Some(file), tint, flip).expect("known ID");
        assert_eq!(ok, id != "lost", "{id}");
    }
    s.set_node_opacity("far", 0.5);
    s.set_selection(["phone".to_string()].into(), Default::default());
    s.hud = vec![HudItem { text: "Mardi 8 octobre".into(), fx: 0.5, py: 16.0, align: 0.5, size: 18.0, color: None, image: None }];
    s
}

fn write(scene: &mut Scene, path: &str) {
    let mut img = cairo::ImageSurface::create(cairo::Format::ARgb32, W, H).expect("surface");
    {
        let mut data = img.data().expect("surface data");
        unsafe { scene.render(data.as_mut_ptr().cast(), W, H, View { x: 0.0, y: 0.0, zoom: 1.0 }) }.expect("render");
    }
    img.write_to_png(&mut std::fs::File::create(path).expect("png file")).expect("png");
    println!("wrote {path}");
}

fn main() {
    std::fs::create_dir_all("out").expect("out dir");
    write(&mut scene(false), "out/sprites.png");
    write(&mut scene(true), "out/sprites-dark.png");
}
