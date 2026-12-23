//! Decor, ground halo, popover and toolbar: `cargo run --release --example scene`.
//! Writes out/scene.png (light theme) and out/scene-dark.png: a sky with gradients and a
//! sun, clouds, three hills (two with parallax), trees, the ground, a shadow below each
//! sprite, a "now" line, the past in gray, a selected sprite with its halo, sprite labels
//! in the text look, hour captions on the ground, a popover with three buttons, and a
//! toolbar at the bottom with 9 buttons (one "on", one "off", a badge, a progress ring and
//! a separator). out/scene-tip.png is the light scene with the tip of a hovered button.
//! A fountain (6 images) and a flag (4 images) are animated nodes: out/frames.png shows
//! them at the board times 0, 0.25, 0.5 and 0.75 s.

use std::path::{Path, PathBuf};

use rary_core::image;
use rary_core::render::{Backdrop, ButtonState, Decor, Fill, HudItem, ImageLabel, Ink, Node, NodeKind, Popover, Scene, Shape, Theme, ToolButton, Toolbar, View};

const W: i32 = 1600;
const H: i32 = 1000;
/// World y of the ground, world x of "now" (14:20), and of 7 h, and world units per hour.
const GROUND: f64 = 800.0;
const NOW: f64 = 941.0;
const SEVEN: f64 = 120.0;
const HOUR: f64 = 112.0;

fn asset(name: &str) -> PathBuf {
    Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets").join(name)
}

fn item(front: bool, shape: Shape, fill: Fill, parallax: f64) -> Decor {
    Decor { front, shape, fill, parallax, saturation: false }
}

fn back(shape: Shape, ink: Ink) -> Decor {
    item(false, shape, Fill::Solid(ink), 1.0)
}

/// A hill of 80 points from x -800 to 2400: a ridge around BASE, closed below the ground.
fn hill(base: f64, amp: f64, seed: f64) -> Shape {
    let mut p = Vec::with_capacity(160);
    for i in 0..78 {
        let x = -800.0 + 3200.0 * i as f64 / 77.0;
        let y = base - amp * (0.6 * (x / 260.0 + seed).sin() + 0.4 * (x / 113.0 + 2.0 * seed).sin());
        p.extend([x, y]);
    }
    p.extend([2400.0, GROUND + 200.0, -800.0, GROUND + 200.0]);
    Shape::Path(p)
}

/// A tree that stands at (X, Y), scale K: a trunk and a crown.
fn tree(x: f64, y: f64, k: f64, wood: u32, leaf: u32, alpha: f64, parallax: f64) -> [Decor; 2] {
    let solid = |shape, c| item(false, shape, Fill::Solid((c, alpha)), parallax);
    [
        solid(Shape::Rect([x - 1.8 * k, y - 14.0 * k, x + 1.8 * k, y + k, 1.5 * k]), wood),
        solid(Shape::Ellipse([x, y - 22.0 * k, 11.0 * k, 14.0 * k]), leaf),
    ]
}

/// A cloud at (X, Y), scale K: three discs on a rounded base.
fn cloud(x: f64, y: f64, k: f64, c: u32) -> [Decor; 4] {
    let ink = (c, 0.8);
    [
        back(Shape::Ellipse([x - 22.0 * k, y, 16.0 * k, 16.0 * k]), ink),
        back(Shape::Ellipse([x + 6.0 * k, y - 10.0 * k, 22.0 * k, 22.0 * k]), ink),
        back(Shape::Ellipse([x + 32.0 * k, y + 2.0 * k, 14.0 * k, 14.0 * k]), ink),
        back(Shape::Rect([x - 44.0 * k, y, x + 50.0 * k, y + 18.0 * k, 9.0 * k]), ink),
    ]
}

fn sprite(id: &str, x: f64, w: f64, h: f64, title: &str) -> Node {
    Node { id: id.into(), x, y: GROUND - h, w, h, title: title.into(), markup: String::new(), kind: NodeKind::Image, color: None, footer: String::new(), title_prefix: String::new() }
}

fn scene(dark: bool) -> Scene {
    let c = |light: u32, night: u32| if dark { night } else { light };
    let (cream, sky, peach) = (c(0xfff7ea, 0x1b2238), c(0xb9ddee, 0x0f1729), c(0xf7cba8, 0x2a2440));
    let (leaf, forest, wood, ink) = (c(0x8cc084, 0x2f4f3a), c(0x4e8b66, 0x1f3a2b), c(0xb07a55, 0x4a3426), c(0x3a3852, 0x05060a));
    let mut s = Scene::default();
    s.set_theme(Theme {
        background: cream,
        fill: c(0xffffff, 0x1c1f2e),
        border: c(0xd9d3c7, 0x3a3f55),
        title: c(0x3a3852, 0xf1efe9),
        text: c(0x6b6880, 0xa7a9bd),
        edge: c(0x9a94a8, 0x5c6078),
        selection: 0xf3b847,
        font: "Sans 10".into(),
    });
    s.backdrop = vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: sky, bottom: sky }];
    let mut d = vec![
        // Peach at the two sides of the sky, cream near the horizon.
        item(false, Shape::Rect([-1e6, -1e6, 1e6, GROUND, 0.0]), Fill::Linear([0.0, 0.0, 480.0, 0.0], (peach, 1.0), (peach, 0.0)), 1.0),
        item(false, Shape::Rect([-1e6, -1e6, 1e6, GROUND, 0.0]), Fill::Linear([1600.0, 0.0, 1080.0, 0.0], (peach, 1.0), (peach, 0.0)), 1.0),
        item(false, Shape::Rect([-1e6, 0.0, 1e6, GROUND, 0.0]), Fill::Linear([0.0, 0.0, 0.0, GROUND], (cream, 0.0), (cream, 0.8)), 1.0),
    ];
    for (x, y, k) in [(300.0, 230.0, 1.0), (640.0, 150.0, 0.7), (1240.0, 200.0, 0.9), (1500.0, 300.0, 0.6), (90.0, 380.0, 0.55)] {
        d.extend(cloud(x, y, k, cream));
    }
    // Far hills move at half the speed of the world, the middle hills at three quarters.
    d.push(item(false, hill(600.0, 60.0, 0.0), Fill::Solid((c(0x6b86b8, 0x26304d), if dark { 1.0 } else { 0.22 })), 0.5));
    d.push(item(false, hill(705.0, 30.0, 2.0), Fill::Solid((leaf, if dark { 0.7 } else { 0.55 })), 0.75));
    for x in [176.0, 388.0, 836.0, 1288.0, 1456.0, 1544.0] {
        d.extend(tree(x, 722.0, 0.7, wood, forest, 0.55, 0.75));
    }
    d.push(item(false, hill(772.0, 12.0, 4.0), Fill::Solid((leaf, 1.0)), 1.0));
    for (x, k) in [(64.0, 0.9), (196.0, 1.0), (874.0, 1.05), (1164.0, 0.85), (1344.0, 1.0), (1512.0, 0.9)] {
        d.extend(tree(x, 790.0, k, wood, forest, 1.0, 1.0));
    }
    // The ground, a strip of grass, and the dirt that gets darker.
    d.push(back(Shape::Rect([-1e6, GROUND, 1e6, 1e6, 0.0]), (wood, 1.0)));
    d.push(item(false, Shape::Rect([-1e6, GROUND, 1e6, 1e6, 0.0]), Fill::Linear([0.0, GROUND, 0.0, H as f64], (ink, 0.12), (ink, 0.5)), 1.0));
    d.push(back(Shape::Rect([-1e6, GROUND - 2.0, 1e6, GROUND + 5.0, 0.0]), (leaf, 1.0)));
    let mut nodes = vec![
        sprite("rado", 280.0, 40.0, 84.0, "Appeler Rado"),
        sprite("phone", 325.0, 36.0, 72.0, ""),
        sprite("zoe", 545.0, 44.0, 92.0, "Migration base de données"),
        sprite("lunch", 700.0, 70.0, 116.0, "Déjeuner"),
        sprite("dentist", 990.0, 50.0, 104.0, "Dentiste"),
        sprite("report", 1220.0, 44.0, 92.0, "Rapport mensuel"),
        sprite("fountain", 1054.0, 88.0, 110.0, "Fontaine"),
        sprite("flag", 1148.0, 60.0, 90.0, ""),
    ];
    // The hours on the ground: captions, centered on their x.
    for h in 7..=20 {
        let x = SEVEN + HOUR * (h - 7) as f64;
        nodes.push(Node {
            id: format!("h{h}"), x: x - 30.0, y: GROUND + 44.0, w: 60.0, h: 16.0, title: String::new(),
            markup: format!("{h} h"), kind: NodeKind::Caption, color: Some(c(0xf3e6d6, 0xa7a9bd)), footer: String::new(), title_prefix: String::new(),
        });
    }
    // A soft shadow below each sprite.
    for n in nodes.iter().filter(|n| n.kind == NodeKind::Image) {
        let (cx, rx) = (n.x + n.w / 2.0, n.w * 0.6);
        d.push(item(false, Shape::Ellipse([cx, GROUND, rx, 6.0]), Fill::Radial([cx, GROUND, rx], (ink, 0.35), (ink, 0.0)), 1.0));
    }
    // The past in gray, and the "now" line.
    d.push(Decor { saturation: true, ..item(true, Shape::Rect([-1e6, -1e6, NOW, 1e6, 0.0]), Fill::Solid((0x808080, 0.45)), 1.0) });
    d.push(item(true, Shape::Line([NOW, 170.0, NOW, GROUND, 1.5]), Fill::Solid((c(ink, 0x9aa0b8), 0.4)), 1.0));
    // The sun on "now", in the front layer: the gray of the past does not reach it.
    d.push(item(true, Shape::Ellipse([NOW, 150.0, 90.0, 90.0]), Fill::Radial([NOW, 150.0, 90.0], (0xf3b847, 0.45), (0xf3b847, 0.0)), 1.0));
    d.push(item(true, Shape::Ellipse([NOW, 150.0, 17.0, 17.0]), Fill::Solid((c(0xf3b847, 0xe9d8a6), 1.0)), 1.0));
    s.decor = d;
    s.set_nodes(nodes).expect("unique IDs");
    // Light semibold labels on the ground, with no pill.
    s.set_image_label(ImageLabel { text: true, color: Some(c(0xfff7ea, 0xf1efe9)), outline: Some(c(0x6b4a33, 0x2a2018)), size: Some(10.0), screen: false });
    let person = asset("person.svg");
    for (id, file, tint, flip) in [
        ("rado", &person, c(0x6b86b8, 0x8ea6d6), false),
        ("phone", &asset("phone.svg"), c(0x6b86b8, 0x8ea6d6), false),
        ("zoe", &person, 0xe8705e, true),
        ("lunch", &asset("tree.svg"), forest, false),
        ("dentist", &person, c(0x6b86b8, 0x8ea6d6), false),
        ("report", &person, c(0x4e8b66, 0x7cc49a), true),
    ] {
        assert_eq!(s.set_node_image(id, Some(file), Some(tint), flip), Some(true), "{id}");
    }
    // The animated nodes: 6 images per second for the fountain, 4 for the flag.
    for (id, n, fps) in [("fountain", 6, 6.0), ("flag", 4, 4.0)] {
        let files: Vec<_> = (0..n).map(|k| asset(&format!("{id}-{k}.svg"))).collect();
        let paths: Vec<&Path> = files.iter().map(|f| f.as_path()).collect();
        assert_eq!(s.set_node_frames(id, &paths, fps, 0.0), Some(true), "{id}");
    }
    s.set_selection(["dentist".to_string()].into(), Default::default());
    let buttons = [("done", "check.svg"), ("later", "clock.svg"), ("open", "external.svg")]
        .map(|(k, f)| (k.to_string(), Some(image::load(&asset(f)).expect("icon")), String::new()))
        .into();
    s.popover = Some(Popover {
        node: "zoe".into(),
        title: "Migration base de données".into(),
        subtitle: "10:00-12:00".into(),
        accent: 0xe8705e,
        buttons,
    });
    s.hud = vec![HudItem { text: "Dimanche 29 novembre".into(), fx: 0.5, py: 28.0, align: 0.5, size: 14.0, color: None, image: None }];
    s.toolbar = Some(toolbar());
    s
}

/// The toolbar of a day: KEY, icon file, tip, state, badge and progress of each button.
fn toolbar() -> Toolbar {
    use ButtonState::{Normal, Off, On};
    let buttons = [
        ("today", "home.svg", "Aujourd'hui (t)", Normal, "", None),
        ("calendar", "calendar.svg", "Calendrier (j)", On, "", None),
        ("search", "search.svg", "Rechercher (s)", Normal, "", None),
        ("", "", "", Normal, "", None),
        ("add", "plus.svg", "Nouvelle tâche (n)", Normal, "", None),
        ("done", "check.svg", "Terminer (d), 3 sur 5", Normal, "", Some(0.6)),
        ("later", "clock.svg", "Reporter (r)", Normal, "", None),
        ("bell", "bell.svg", "Rappels", Normal, "3", None),
        ("theme", "sun.svg", "Thème (y)", Normal, "", None),
        ("open", "external.svg", "Ouvrir dans Org (o)", Off, "", None),
    ]
    .into_iter()
    .map(|(key, icon, tip, state, badge, progress)| ToolButton {
        key: key.into(),
        icon: (!icon.is_empty()).then(|| image::load(&asset(icon)).expect("icon")),
        tip: tip.into(),
        state,
        badge: badge.into(),
        progress,
        color: None,
        spin: false,
    })
    .collect();
    let (anchor, vertical) = Toolbar::place("bottom").expect("place");
    Toolbar { anchor, vertical, buttons }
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

/// The fountain and the flag at 4 board times, side by side, at zoom 2, with no HUD,
/// popover or toolbar.
fn frames(scene: &mut Scene, path: &str) {
    (scene.hud, scene.popover, scene.toolbar) = (Vec::new(), None, None);
    let (w, h) = (400, 300);
    let strip = cairo::ImageSurface::create(cairo::Format::ARgb32, 4 * w, h).expect("surface");
    let cr = cairo::Context::new(&strip).expect("context");
    for k in 0..4 {
        let mut img = cairo::ImageSurface::create(cairo::Format::ARgb32, w, h).expect("surface");
        scene.time = k as f64 * 0.25;
        {
            let mut data = img.data().expect("surface data");
            let view = View { x: 1034.0, y: GROUND - 125.0, zoom: 2.0 };
            unsafe { scene.render(data.as_mut_ptr().cast(), w, h, view) }.expect("render");
        }
        assert!(scene.animated);
        cr.set_source_surface(&img, (k * w) as f64, 0.0).expect("source");
        cr.paint().expect("paint");
    }
    drop(cr);
    strip.write_to_png(&mut std::fs::File::create(path).expect("png file")).expect("png");
    println!("wrote {path}");
}

fn main() {
    std::fs::create_dir_all("out").expect("out dir");
    frames(&mut scene(false), "out/frames.png");
    write(&mut scene(false), "out/scene.png");
    write(&mut scene(true), "out/scene-dark.png");
    let mut tip = scene(false);
    tip.toolbar_hover = Some("calendar".into());
    write(&mut tip, "out/scene-tip.png");
}
