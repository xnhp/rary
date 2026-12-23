//! Renderer benchmark without Emacs: `make bench-render`.
//! The demo scene follows the same rules as `rary-demo` in rary.el.

use std::time::Instant;

use rary_core::render::{Backdrop, ButtonState, Decor, Edge, EdgeKind, Fill, HudItem, Node, NodeKind, Scene, Shape, Theme, ToolButton, Toolbar, View};

const WORDS: [&str; 24] = [
    "graph", "node", "edge", "canvas", "emacs", "module", "pixel", "frame", "render", "layout",
    "text", "card", "board", "zoom", "pan", "drag", "scene", "buffer", "cairo", "pango", "list",
    "vector", "window", "point",
];
const COLORS: [u32; 6] = [0xdbeafe, 0xdcfce7, 0xfef3c7, 0xfce7f3, 0xede9fe, 0xffedd5];
const W: i32 = 1920;
const H: i32 = 1080;
const FRAMES: usize = 200;
// Middle of the grid: nodes cover x 0..6460, y 0..2960.
const CX: f64 = 3230.0;
const CY: f64 = 1480.0;

fn demo_scene() -> Scene {
    let nodes = (0..500)
        .map(|n| Node {
            id: format!("n{n}"),
            x: (n % 25) as f64 * 260.0,
            y: (n / 25) as f64 * 150.0,
            w: 220.0,
            h: 110.0,
            title: format!("Card {n}"),
            markup: (0..15 + (n * 7) % 26).map(|i| WORDS[(n * 13 + i * 7) % WORDS.len()]).collect::<Vec<_>>().join(" "),
            kind: NodeKind::Card,
            color: Some(COLORS[n % 6]),
            footer: String::new(), title_prefix: String::new(),
        })
        .collect();
    let edge = |(a, b): (usize, usize)| Edge {
        id: format!("e{a}-{b}"),
        from: format!("n{a}"),
        to: format!("n{b}"),
        label: String::new(),
        kind: EdgeKind::Arrow,
    };
    let mut scene = Scene::default();
    scene.set_nodes(nodes).expect("unique IDs");
    scene.set_edges((0..499).map(|n| (n, n + 1)).chain((0..475).step_by(3).map(|n| (n, n + 25))).map(edge).collect());
    scene
}

fn asset(name: &str) -> std::path::PathBuf {
    std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets").join(name)
}

/// 40 tinted SVG sprites with labels on two ground lines, a backdrop and a HUD.
fn sprite_scene() -> Scene {
    let files = ["person.svg", "tree.svg", "phone.svg"].map(asset);
    let mut scene = Scene::default();
    let nodes = (0..40)
        .map(|n| {
            let (w, h) = [(60.0, 130.0), (120.0, 200.0), (70.0, 150.0)][n % 3];
            Node {
                id: format!("s{n}"),
                x: (n % 20) as f64 * 100.0,
                y: if n < 20 { 450.0 } else { 900.0 } - h,
                w,
                h,
                title: format!("{} {n}", WORDS[n % WORDS.len()]),
                markup: String::new(),
                kind: NodeKind::Image,
                color: None,
                footer: String::new(), title_prefix: String::new(),
            }
        })
        .collect();
    scene.set_nodes(nodes).expect("unique IDs");
    for n in 0..40 {
        let ok = scene.set_node_image(&format!("s{n}"), Some(&files[n % 3]), Some(COLORS[n % 6] & 0x7f7f7f), n % 2 == 1);
        assert_eq!(ok, Some(true));
    }
    let band = |rect, top, bottom| Backdrop { rect, top, bottom };
    scene.backdrop = vec![
        band([-1e6, -1e6, 1e6, 450.0], 0x93c5fd, 0xe0f2fe),
        band([-1e6, 450.0, 1e6, 1e6], 0x86b46b, 0x4d7c3a),
        band([1000.0, 0.0, 2000.0, 450.0], 0xa5b4fc, 0xede9fe),
    ];
    scene.hud = vec![HudItem { text: "Mardi 8 octobre".into(), fx: 0.5, py: 16.0, align: 0.5, size: 18.0, color: None, image: None }];
    scene
}

/// The sprite scene with a decor: 4 hills of 80 points (two with parallax), 60 trees
/// (a rectangle and an ellipse), 12 clouds (3 ellipses), a radial shadow below each sprite,
/// and the past in gray.
fn decor_scene() -> Scene {
    let mut scene = sprite_scene();
    let item = |shape, fill, parallax| Decor { front: false, shape, fill, parallax, saturation: false };
    let solid = |shape, c: u32, a: f64| item(shape, Fill::Solid((c, a)), 1.0);
    let mut d = Vec::new();
    for (k, (base, parallax)) in [(380.0, 0.5), (420.0, 0.75), (830.0, 0.75), (870.0, 1.0)].into_iter().enumerate() {
        let mut p: Vec<f64> = (0..78)
            .flat_map(|i| {
                let x = -1000.0 + 4000.0 * i as f64 / 77.0;
                [x, base - 40.0 * (0.6 * (x / 260.0 + k as f64).sin() + 0.4 * (x / 113.0).sin())]
            })
            .collect();
        p.extend([3000.0, base + 200.0, -1000.0, base + 200.0]);
        d.push(item(Shape::Path(p), Fill::Solid((0x8cc084, 0.55)), parallax));
    }
    for n in 0..60 {
        let (x, y) = ((n % 30) as f64 * 70.0 + 20.0, if n < 30 { 440.0 } else { 890.0 });
        d.push(solid(Shape::Rect([x - 2.0, y - 14.0, x + 2.0, y, 1.5]), 0xb07a55, 1.0));
        d.push(solid(Shape::Ellipse([x, y - 22.0, 11.0, 14.0]), 0x4e8b66, 1.0));
    }
    for n in 0..12 {
        let (x, y) = ((n % 6) as f64 * 330.0, if n < 6 { 120.0 } else { 600.0 });
        for (dx, dy, r) in [(-22.0, 0.0, 16.0), (6.0, -10.0, 22.0), (32.0, 2.0, 14.0)] {
            d.push(solid(Shape::Ellipse([x + dx, y + dy, r, r]), 0xfff7ea, 0.8));
        }
    }
    for n in scene.nodes() {
        let (cx, cy, r) = (n.x + n.w / 2.0, n.y + n.h, n.w * 0.6);
        d.push(item(Shape::Ellipse([cx, cy, r, 6.0]), Fill::Radial([cx, cy, r], (0x3a3852, 0.35), (0x3a3852, 0.0)), 1.0));
    }
    d.push(Decor { front: true, saturation: true, ..solid(Shape::Rect([-1e6, -1e6, 900.0, 1e6, 0.0]), 0x808080, 0.45) });
    scene.decor = d;
    scene
}

/// Zoom at frame I of N: smooth ramp 0.15 to 2.0 and back (same formula in rary.el).
fn ramp(i: usize, n: usize) -> f64 {
    let s = 2.0 * i as f64 / (n - 1) as f64;
    let u = if s <= 1.0 { s } else { 2.0 - s };
    let smooth = (1.0 - (std::f64::consts::PI * u).cos()) / 2.0;
    0.15 * (2.0f64 / 0.15).powf(smooth)
}

fn centered(zoom: f64) -> View {
    View { x: CX - W as f64 / 2.0 / zoom, y: CY - H as f64 / 2.0 / zoom, zoom }
}

fn stats(ms: &mut [f64]) -> (f64, f64) {
    ms.sort_by(f64::total_cmp);
    (ms[ms.len() / 2], ms[(ms.len() * 95).div_ceil(100) - 1])
}

unsafe extern "C" {
    /// From the C library of the platform.
    fn clock_gettime(clock: i32, time: *mut [i64; 2]) -> i32;
}

/// CPU time of this thread in ms (Linux: CLOCK_THREAD_CPUTIME_ID). The other loads of the
/// machine change it much less than the wall time.
fn cpu_ms() -> f64 {
    let mut t = [0i64; 2];
    // SAFETY: T is a valid timespec (two 64-bit fields on 64-bit Linux).
    assert_eq!(unsafe { clock_gettime(3, &mut t) }, 0);
    t[0] as f64 * 1e3 + t[1] as f64 / 1e6
}

/// Light (modus-operandi) and dark (modus-vivendi) themes of `rary-theme` under `emacs -Q`.
fn film_theme(dark: bool) -> Theme {
    let font = "DejaVu Sans Mono 11.3".into();
    match dark {
        false => Theme { background: 0xffffff, fill: 0xf7f7f7, border: 0x7a7a7a, title: 0x000000, text: 0x262626, edge: 0x595959, selection: 0x848484, font },
        true => Theme { background: 0x000000, fill: 0x0f0f0f, border: 0x7a7a7a, title: 0xffffff, text: 0xd9d9d9, edge: 0x989898, selection: 0x7b7b7b, font },
    }
}

/// The board in FILE of examples/assets, written by `rary-film-bench--dump` (examples/film-bench.el).
fn read_board(file: &str) -> (Vec<Node>, Vec<Edge>) {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets").join(file);
    let text = std::fs::read_to_string(&path).expect("board file");
    let (mut nodes, mut edges) = (Vec::new(), Vec::new());
    for line in text.lines() {
        let f: Vec<&str> = line.split('\t').collect();
        let num = |i: usize| f[i].parse::<f64>().expect("number");
        match f[0] {
            "N" => nodes.push(Node {
                id: f[1].into(),
                x: num(2),
                y: num(3),
                w: num(4),
                h: num(5),
                color: (num(6) >= 0.0).then(|| num(6) as u32),
                footer: String::new(), title_prefix: String::new(),
                title: f[7].into(),
                markup: f[8].into(),
                kind: NodeKind::Card,
            }),
            _ => edges.push(Edge { id: format!("{}>{}", f[1], f[2]), from: f[1].into(), to: f[2].into(), label: String::new(), kind: EdgeKind::Arrow }),
        }
    }
    (nodes, edges)
}

/// The node positions of each layout step in examples/assets/graph-trace.txt: one line for
/// each step, X Y of each node in the order of graph-start.tsv.
fn read_trace() -> Vec<Vec<(f64, f64)>> {
    let path = std::path::Path::new(env!("CARGO_MANIFEST_DIR")).join("examples/assets/graph-trace.txt");
    let text = std::fs::read_to_string(&path).expect("trace file");
    text.lines()
        .map(|l| {
            let v: Vec<f64> = l.split(' ').map(|x| x.parse().expect("number")).collect();
            v.chunks(2).map(|c| (c[0], c[1])).collect()
        })
        .collect()
}

/// A scene with NODES and EDGES. PART removes a part of the scene for the profile:
/// "full", "no edges", "no text", "no cards" (text nodes: no fill, border and shadow), "empty".
fn film_scene(nodes: &[Node], edges: &[Edge], part: &str, dark: bool) -> Scene {
    let mut scene = Scene::default();
    scene.set_theme(film_theme(dark));
    let nodes = nodes.iter().map(|n| Node {
        title: if part == "no text" { String::new() } else { n.title.clone() },
        markup: if part == "no text" { String::new() } else { n.markup.clone() },
        kind: if part == "no cards" { NodeKind::Text } else { n.kind },
        ..n.clone()
    });
    if part != "empty" {
        scene.set_nodes(nodes.collect()).expect("unique IDs");
    }
    if part != "no edges" && part != "empty" {
        scene.set_edges(edges.to_vec());
    }
    scene
}

/// The view (as `rary--fit-target` with a margin of 60 pixels) that shows the box of NODES.
fn fit(nodes: &[Node], w: f64, h: f64) -> View {
    let x0 = nodes.iter().map(|n| n.x).fold(f64::INFINITY, f64::min);
    let y0 = nodes.iter().map(|n| n.y).fold(f64::INFINITY, f64::min);
    let x1 = nodes.iter().map(|n| n.x + n.w).fold(f64::NEG_INFINITY, f64::max);
    let y1 = nodes.iter().map(|n| n.y + n.h).fold(f64::NEG_INFINITY, f64::max);
    let zoom = ((w - 120.0) / (x1 - x0)).min((h - 120.0) / (y1 - y0)).clamp(0.1, 4.0);
    View { x: (x0 + x1) / 2.0 - w / 2.0 / zoom, y: (y0 + y1) / 2.0 - h / 2.0 / zoom, zoom }
}

/// The view at I of N: from zoom 1.15 on node 40 to the fit view A and back, with the
/// ease of `rary--ease`, the zoom in log space and the center on a line (as film-bench.el).
fn film_view(nodes: &[Node], a: View, i: usize, n: usize, w: f64, h: f64) -> View {
    let s = 2.0 * i as f64 / (n - 1) as f64;
    let v = if s <= 1.0 { s } else { 2.0 - s };
    let u = if v < 0.5 { 4.0 * v * v * v } else { 1.0 - (2.0 - 2.0 * v).powi(3) / 2.0 };
    let c = &nodes[40];
    let (cx0, cy0) = (c.x + c.w / 2.0, c.y + c.h / 2.0);
    let (cx1, cy1) = (a.x + w / 2.0 / a.zoom, a.y + h / 2.0 / a.zoom);
    let zoom = 1.15 * (a.zoom / 1.15).powf(u);
    let (cx, cy) = (cx0 + u * (cx1 - cx0), cy0 + u * (cy1 - cy0));
    View { x: cx - w / 2.0 / zoom, y: cy - h / 2.0 / zoom, zoom }
}

/// Profile of the film cases at 1915 x 988 (the canvas of film-bench.el): the camera move
/// over the settled film graph, and a layout of 150 nodes and 259 edges (the node positions of
/// each step come from graph-trace.txt). Each case in light and dark, and the same
/// frames without a part of the scene: the differences give the cost of each part.
/// The times are CPU times of the thread (`cpu_ms`), the fastest of three passes.
fn film_profile() {
    let (w, h) = (1915, 988);
    let (wf, hf) = (w as f64, h as f64);
    let mut px = vec![0u32; (w * h) as usize];
    let (film, film_edges) = read_board("graph-film.tsv");
    let (start, layout_edges) = read_board("graph-start.tsv");
    let trace = read_trace();
    let film_fit = fit(&film, wf, hf);
    let layout_view = fit(&start, wf, hf);
    let steps = trace.len();
    println!("film cases {w}x{h}: zoom {} nodes {} edges, layout {} nodes {} edges, median CPU ms", film.len(), film_edges.len(), start.len(), layout_edges.len());
    println!("{:<10} {:>9} {:>9} {:>9} {:>9}", "part", "zoom", "zoom dk", "layout", "layout dk");
    // `bench film PART...` measures only these parts.
    let only: Vec<String> = std::env::args().skip(2).collect();
    for part in ["full", "no edges", "no text", "no cards", "empty"] {
        if !only.is_empty() && !only.iter().any(|p| p == part) {
            continue;
        }
        print!("{part:<10}");
        for case in ["zoom", "zoom dk", "layout", "layout dk"] {
            let dark = case.ends_with("dk");
            let zoom = case.starts_with("zoom");
            let mut scene = if zoom { film_scene(&film, &film_edges, part, dark) } else { film_scene(&start, &layout_edges, part, dark) };
            let n = if zoom { FRAMES } else { steps };
            // Three passes, and the fastest time of each frame: the other loads of the
            // machine make some frames slower, never faster.
            let mut best = vec![f64::INFINITY; n];
            for _ in 0..3 {
            let ms: Vec<f64> = (0..=n)
                .map(|i| {
                    let view = if zoom {
                        film_view(&film, film_fit, i, n, wf, hf)
                    } else {
                        for (a, &(x, y)) in start.iter().zip(&trace[i.min(n - 1)]) {
                            scene.move_node(&a.id, x, y);
                        }
                        layout_view
                    };
                    let t = cpu_ms();
                    unsafe { scene.render(px.as_mut_ptr(), w, h, view) }.expect("render");
                    cpu_ms() - t
                })
                .skip(1)
                .collect();
            for (b, m) in best.iter_mut().zip(ms) {
                *b = b.min(m);
            }
            }
            print!(" {:>9.2}", stats(&mut best).0);
        }
        println!();
    }
}

/// Partial frames (`render_partial`) on the demo scene at 1913 x 988 and zoom 1, against
/// full frames of the same changes: a hover lift of one card, a drag of one card, the selection
/// glow of one card, the fade of one card, the focus fade of all other cards (a full frame
/// in the two columns, with the cost of the comparison in the second), and a spinning toolbar
/// button at 20 frames per second. CPU times of the thread, median of 60 frames.
fn partial_profile() {
    let (w, h) = (1913, 988);
    let mut px = vec![0u32; (w * h) as usize];
    let view = View { x: 1300.0, y: 600.0, zoom: 1.0 };
    let id = "n157";
    type Change = fn(&mut Scene, usize);
    let cases: [(&str, Change); 6] = [
        ("hover lift", |s, i| {
            let v = (i % 30) as f64 / 29.0;
            s.set_node_fx("n157", "lift", v).unwrap();
            s.set_node_fx("n157", "port", v).unwrap();
        }),
        ("drag one card", |s, i| {
            s.move_node("n157", 7 as f64 * 260.0 + 2.0 * i as f64, 6.0 * 150.0 + i as f64);
        }),
        ("selection glow", |s, i| s.set_node_fx("n157", "select", (i % 30) as f64 / 29.0).unwrap()),
        ("fade one card", |s, i| s.set_node_fx("n157", "alpha", 1.0 - (i % 30) as f64 / 40.0).unwrap()),
        ("focus fade", |s, i| s.set_focus((i % 30) as f64 / 60.0, ["n157".to_string()].into(), Default::default())),
        ("spin toolbar", |s, i| {
            if s.toolbar.is_none() {
                let b = ToolButton { key: "run".into(), icon: None, tip: String::new(), state: ButtonState::Normal, badge: "2".into(), progress: None, color: Some(0xd97706), spin: true };
                s.toolbar = Some(Toolbar { anchor: (1.0, 0.0), vertical: false, buttons: vec![b] });
            }
            s.time = i as f64 / 20.0;
        }),
    ];
    println!("{w}x{h}, 60 frames per case, CPU ms, median (p95)");
    for (name, change) in cases {
        let mut times = [Vec::new(), Vec::new()];
        for (k, partial) in [false, true].into_iter().enumerate() {
            let mut scene = demo_scene();
            scene.set_selection([id.to_string()].into(), Default::default());
            // The first frame of a view keeps only the view, the second one makes the copy.
            unsafe { scene.render(px.as_mut_ptr(), w, h, view) }.expect("render");
            unsafe { scene.render(px.as_mut_ptr(), w, h, view) }.expect("render");
            for i in 0..60 {
                change(&mut scene, i);
                let t = cpu_ms();
                match partial {
                    true => unsafe { scene.render_partial(px.as_mut_ptr(), w, h, view) },
                    false => unsafe { scene.render(px.as_mut_ptr(), w, h, view) },
                }
                .expect("render");
                times[k].push(cpu_ms() - t);
            }
        }
        let (f, f95) = stats(&mut times[0]);
        let (p, p95) = stats(&mut times[1]);
        println!("{name:<16} full {f:>6.2} ({f95:>5.2})   partial {p:>6.2} ({p95:>5.2})");
    }
}

fn main() {
    if std::env::args().any(|a| a == "partial") {
        partial_profile();
        return;
    }
    if std::env::args().any(|a| a == "layout-frames") {
        layout_frames();
        return;
    }
    if std::env::args().any(|a| a == "layout") {
        layout_profile();
        return;
    }
    if std::env::args().any(|a| a == "film") {
        film_profile();
        return;
    }
    if std::env::args().any(|a| a == "decor") {
        decor_profile();
        return;
    }
    if std::env::args().any(|a| a == "styles") {
        styles_profile();
        return;
    }
    let mut scene = demo_scene();
    let mut px = vec![0u32; (W * H) as usize];
    let mut frame = |scene: &mut Scene, view: View| {
        let t = Instant::now();
        unsafe { scene.render(px.as_mut_ptr(), W, H, view) }.expect("render");
        t.elapsed().as_secs_f64() * 1000.0
    };
    let origin = View { x: 0.0, y: 0.0, zoom: 1.0 };
    let cases = [
        ("a static zoom 1.0", (|_| View { x: 0.0, y: 0.0, zoom: 1.0 }) as fn(usize) -> View),
        ("b pan zoom 1.0", |i| View { x: 8.0 * i as f64, y: 0.0, zoom: 1.0 }),
        ("c zoom ramp 0.15-2.0", |i| centered(ramp(i, FRAMES))),
        ("d static zoom 0.15", |_| centered(0.15)),
        ("e static zoom 0.5", |_| centered(0.5)),
    ];
    println!("{W}x{H}, {FRAMES} frames per case, times in ms");
    println!("{:<22} {:>8} {:>8} {:>6}", "case", "median", "p95", "drawn");
    // Cases f to h again with the minimap on, then with flow edges and a clock at 60 frames per second.
    let extra = [
        ("f pan + minimap", cases[1].1, true, false),
        ("g zoom + minimap", cases[2].1, true, false),
        ("h pan + flow edges", cases[1].1, false, true),
        ("i zoom + flow edges", cases[2].1, false, true),
    ];
    let all = cases.iter().map(|&(n, v)| (n, v, false, false)).chain(extra);
    for (name, view, minimap, flow) in all {
        scene.set_minimap(minimap);
        if flow {
            let edges = scene.edges.iter().map(|e| Edge { kind: EdgeKind::Flow, ..e.clone() }).collect();
            scene.set_edges(edges);
        }
        frame(&mut scene, view(0)); // warm-up
        let mut ms: Vec<f64> = (0..FRAMES)
            .map(|i| {
                scene.time = i as f64 / 60.0;
                frame(&mut scene, view(i))
            })
            .collect();
        let halves = (stats(&mut ms[..FRAMES / 2].to_vec()).0, stats(&mut ms[FRAMES / 2..].to_vec()).0);
        let (med, p95) = stats(&mut ms);
        print!("{name:<22} {med:>8.2} {p95:>8.2} {:>6}", scene.drawn);
        if name.starts_with('c') || name.starts_with('g') || name.starts_with('i') {
            print!("   median zoom in {:.2}, zoom out {:.2}", halves.0, halves.1);
        }
        println!();
    }

    // Image nodes: the view moves 2 pixels at each frame, the sprites come from the raster cache.
    let mut sprites = sprite_scene();
    let pan = |i: usize| View { x: -100.0 + 2.0 * i as f64, y: 0.0, zoom: 1.0 };
    frame(&mut sprites, pan(0)); // warm-up
    let (med, p95) = stats(&mut (0..FRAMES).map(|i| frame(&mut sprites, pan(i))).collect::<Vec<_>>());
    println!("{:<22} {med:>8.2} {p95:>8.2} {:>6}", "j sprites", sprites.drawn);
    // 40 animated nodes of 6 images (the fountain), a fixed view, a clock at 12 frames per
    // second, against the same 40 nodes with the first image only.
    let fountain: Vec<_> = (0..6).map(|k| asset(&format!("fountain-{k}.svg"))).collect();
    let paths: Vec<&std::path::Path> = fountain.iter().map(|f| f.as_path()).collect();
    for (name, animated) in [("l still 40", false), ("l frames 40x6", true)] {
        let mut s = sprite_scene();
        for n in 0..40 {
            let id = format!("s{n}");
            s.set_node_image(&id, Some(paths[0]), None, false);
            if animated {
                assert_eq!(s.set_node_frames(&id, &paths, 6.0, n as f64 * 0.1), Some(true));
            }
        }
        frame(&mut s, pan(50)); // warm-up
        let (med, p95) = stats(
            &mut (0..FRAMES)
                .map(|i| {
                    s.time = i as f64 / 12.0;
                    frame(&mut s, pan(50))
                })
                .collect::<Vec<_>>(),
        );
        println!("{name:<22} {med:>8.2} {p95:>8.2} {:>6}", s.drawn);
    }
    decor_profile();

    scene.set_minimap(false);
    std::fs::create_dir_all("out").expect("out dir");
    for (zoom, view) in [(1.0, origin), (0.5, centered(0.5)), (0.15, centered(0.15))] {
        // The PNG writer needs a surface that Cairo owns: draw into its buffer (stride is W * 4).
        let mut img = cairo::ImageSurface::create(cairo::Format::ARgb32, W, H).expect("surface");
        {
            let mut data = img.data().expect("surface data");
            unsafe { scene.render(data.as_mut_ptr().cast(), W, H, view) }.expect("render");
        }
        let path = format!("out/zoom-{zoom}.png");
        img.write_to_png(&mut std::fs::File::create(&path).expect("png file")).expect("png");
        println!("wrote {path}");
    }
}

/// The cases k (`bench decor` runs only them): the decor scene with a static view, a view
/// that slides as the camera of a running player (6.1 world units to the right and a slow
/// motion in y at each frame), a zoom ramp, and the slide on a canvas of twice the size at
/// the pixel scale 2 (a HiDPI screen). "k no decor" gives the cost of the scene without
/// its decor. The times are CPU times of the thread (`cpu_ms`), the fastest of three passes
/// for each frame: the other loads of the machine make a frame slower, never faster.
fn decor_profile() {
    let slide = |i: usize| View { x: -100.0 + 6.1 * i as f64, y: 30.0 * (i as f64 / 25.0).sin(), zoom: 1.0 };
    let zoom = |i: usize| View { x: -100.0, y: 0.0, zoom: 0.8 + 0.4 * i as f64 / FRAMES as f64 };
    let still = |_| View { x: -100.0, y: 0.0, zoom: 1.0 };
    let cases = [("k no decor", &still as &dyn Fn(usize) -> View, 1), ("k decor", &still, 1), ("k decor pan", &slide, 1), ("k decor zoom", &zoom, 1), ("k decor pan x2", &slide, 2)];
    for (name, view, k) in cases {
        let (w, h) = (W * k, H * k);
        let mut px = vec![0u32; (w * h) as usize];
        let mut best = vec![f64::INFINITY; FRAMES];
        let mut drawn = 0;
        for _ in 0..3 {
            let mut decor = decor_scene();
            decor.pixel_scale = k as f64;
            if name == "k no decor" {
                decor.decor.clear();
            }
            for i in 0..=FRAMES {
                // The frame 0 is the warm-up.
                let v = view(i.saturating_sub(1));
                let t = cpu_ms();
                unsafe { decor.render(px.as_mut_ptr(), w, h, View { zoom: v.zoom * k as f64, ..v }) }.expect("render");
                if i > 0 {
                    best[i - 1] = best[i - 1].min(cpu_ms() - t);
                }
            }
            drawn = decor.drawn;
        }
        let max = best.iter().cloned().fold(0.0, f64::max);
        let (med, p95) = stats(&mut best);
        println!("{name:<22} {med:>8.2} {p95:>8.2} {drawn:>6}   CPU, best of 3, max {max:.2}");
    }
}

/// Step times of the module layout (src/layout.rs) for 150 to 5000 nodes of
/// 200 x 80 in a grid, linked in a chain and from I to I + 40 for each even I.
fn layout_profile() {
    use rary_core::layout::Layout;
    println!("{:>6} {:>8} {:>8} {:>8} {:>10}", "nodes", "median", "max", "mean", "separate");
    for n in [150, 500, 2000, 5000] {
        let boxes: Vec<[f64; 4]> = (0..n).map(|i| [220.0 * (i % 15) as f64, 100.0 * (i / 15) as f64, 200.0, 80.0]).collect();
        let mut links: Vec<(usize, usize)> = (1..n).map(|i| (i - 1, i)).collect();
        links.extend((0..n - 40).step_by(2).map(|i| (i, i + 40)));
        let ids = (0..n).map(|i| format!("n{i}")).collect();
        let mut l = Layout::new(ids, &boxes, vec![true; n], &links, 40.0, 110);
        let mut ms = Vec::new();
        loop {
            let t = Instant::now();
            if !l.step() {
                break;
            }
            ms.push(t.elapsed().as_secs_f64() * 1000.0);
        }
        let t = Instant::now();
        l.separate();
        let sep = t.elapsed().as_secs_f64() * 1000.0;
        let mean = ms.iter().sum::<f64>() / ms.len() as f64;
        let max = ms.iter().cloned().fold(0.0, f64::max);
        ms.sort_by(|a, b| a.partial_cmp(b).unwrap());
        println!("{n:>6} {:>8.2} {:>8.2} {:>8.2} {sep:>10.1}", ms[ms.len() / 2], max, mean);
    }
}

/// Wall ms of the frames of a layout at 1915 x 988 (the edge mask can use several
/// threads), the fastest of three passes, with parts
/// of the scene removed: the traced layout of 150 nodes (graph-trace.txt), and the module
/// layout of 500 cards of 200 x 80 (a chain and links from I to I + 40, as run/fps.el).
/// Medians of the frames 1 to 15 (the start, with long edges) and 60 to 80.
fn layout_frames() {
    use rary_core::layout::Layout;
    let (w, h) = (1915, 988);
    let mut px = vec![0u32; (w * h) as usize];
    let (start, edges) = read_board("graph-start.tsv");
    let trace = read_trace();
    let grid: Vec<Node> = (0..500)
        .map(|i| Node {
            id: format!("n{i}"),
            x: 220.0 * (i % 15) as f64,
            y: 100.0 * (i / 15) as f64,
            w: 200.0,
            h: 80.0,
            title: format!("Node {i}"),
            markup: "A short body line".into(),
            kind: NodeKind::Card,
            color: Some(COLORS[i % 6]),
            footer: String::new(), title_prefix: String::new(),
        })
        .collect();
    let links: Vec<(usize, usize)> = (1..500).map(|i| (i - 1, i)).chain((0..460).step_by(2).map(|i| (i, i + 40))).collect();
    let grid_edges: Vec<Edge> = links
        .iter()
        .map(|&(a, b)| Edge { id: format!("e{a}-{b}"), from: format!("n{a}"), to: format!("n{b}"), label: String::new(), kind: EdgeKind::Arrow })
        .collect();
    let boxes: Vec<[f64; 4]> = grid.iter().map(|n| [n.x, n.y, n.w, n.h]).collect();
    let mut l = Layout::new(grid.iter().map(|n| n.id.clone()).collect(), &boxes, vec![true; 500], &links, 40.0, 110);
    let mut grid_trace = Vec::new();
    while l.step() {
        grid_trace.push((0..500).map(|k| l.corner(k)).collect::<Vec<_>>());
    }
    println!("{:<9} {:<9} {:>8} {:>8}", "board", "part", "1-15", "60-80");
    for (name, nodes, edges, trace) in [("trace150", &start, &edges, &trace), ("grid500", &grid, &grid_edges, &grid_trace)] {
        let view = fit(nodes, w as f64, h as f64);
        for part in ["full", "no edges", "no text"] {
            let mut scene = film_scene(nodes, edges, part, false);
            let mut best = vec![f64::INFINITY; 81];
            for _ in 0..3 {
                for (i, b) in best.iter_mut().enumerate() {
                    for (a, &(x, y)) in nodes.iter().zip(&trace[i]) {
                        scene.move_node(&a.id, x, y);
                    }
                    let t = Instant::now();
                    unsafe { scene.render(px.as_mut_ptr(), w, h, view) }.expect("render");
                    *b = b.min(t.elapsed().as_secs_f64() * 1000.0);
                }
            }
            let med = |r: std::ops::Range<usize>| {
                let mut v = best[r].to_vec();
                v.sort_by(|a, b| a.partial_cmp(b).unwrap());
                v[v.len() / 2]
            };
            println!("{name:<9} {part:<9} {:>8.2} {:>8.2}", med(1..16), med(60..81));
        }
    }
}

/// `bench styles`: the demo scene without styles, then with a style on half of the 500
/// cards (a mix of all slots): a pan, a zoom ramp, a far zoom and the drag of a styled card
/// (partial frames). CPU ms of the thread, median (p95).
fn styles_profile() {
    use rary_core::render::style::{Icon, Mark, Outline, Presence, Silhouette, Style, Surface};
    let icon = |n: &str| rary_core::image::load(std::path::Path::new(&format!("icons/marks/{n}.svg"))).map(Icon);
    let s = |c: u32| Style { color: Some(c), ..Style::default() };
    let mix = [
        Style { silhouette: Some(Silhouette::Note), surface: Some(Surface::Lined), ..s(0xf59e0b) },
        Style { silhouette: Some(Silhouette::BubbleLeft), mark: Some(Mark::Badge), icon: icon("bot"), ..s(0x8b5cf6) },
        Style { silhouette: Some(Silhouette::Letter), ..s(0x3b82f6) },
        Style { silhouette: Some(Silhouette::Ticket), ..s(0x14b8a6) },
        Style { silhouette: Some(Silhouette::Tab), outline: Some(Outline::Double), label: "ref".into(), ..s(0xf97316) },
        Style { mark: Some(Mark::Stamp), icon: icon("check"), presence: Some(Presence::Faded), ..s(0x10b981) },
        Style { mark: Some(Mark::Sticker), icon: icon("lock"), surface: Some(Surface::Hatched), ..s(0xa1a1aa) },
        Style { outline: Some(Outline::Dashed), mark: Some(Mark::Sticker), icon: icon("hourglass"), ..s(0xf59e0b) },
        Style { outline: Some(Outline::Rail), halo: true, mark: Some(Mark::Sticker), icon: icon("exclamation"), ..s(0xf43f5e) },
        Style { outline: Some(Outline::Dashed), mark: Some(Mark::Watermark), icon: icon("lightbulb"), ..s(0x8b5cf6) },
        Style { stack: 7, mark: Some(Mark::Badge), label: "7 cards".into(), presence: Some(Presence::Raised), ..s(0x3b82f6) },
        Style { surface: Some(Surface::Grid), presence: Some(Presence::Struck), ..s(0x3b82f6) },
        Style { surface: Some(Surface::Striped), presence: Some(Presence::Flat), ..s(0xa1a1aa) },
        Style { surface: Some(Surface::Tint), ..s(0x14b8a6) },
    ];
    let mut px = vec![0u32; (W * H) as usize];
    println!("{W}x{H}, {FRAMES} frames per case, CPU ms, median (p95)");
    for styled in [false, true] {
        let mut scene = demo_scene();
        if styled {
            for n in (0..500).step_by(2) {
                scene.set_node_style(&format!("n{n}"), Some(mix[(n / 2) % mix.len()].clone()));
            }
        }
        let cases: [(&str, fn(usize) -> View); 3] = [
            ("pan zoom 1.0", |i| View { x: 8.0 * i as f64, y: 0.0, zoom: 1.0 }),
            ("zoom ramp 0.15-2.0", |i| centered(ramp(i, FRAMES))),
            ("static zoom 0.35", |_| centered(0.35)),
        ];
        println!("{}", if styled { "half of the cards styled" } else { "no style" });
        for (name, view) in cases {
            unsafe { scene.render(px.as_mut_ptr(), W, H, view(0)) }.expect("render");
            let mut ms: Vec<f64> = (0..FRAMES)
                .map(|i| {
                    let t = cpu_ms();
                    unsafe { scene.render(px.as_mut_ptr(), W, H, view(i)) }.expect("render");
                    cpu_ms() - t
                })
                .collect();
            let (med, p95) = stats(&mut ms);
            println!("  {name:<20} {med:>7.2} ({p95:>5.2})");
        }
        // Drag of a styled card (n156 has the halo of the urgent mix) in partial frames.
        let view = View { x: 1300.0, y: 600.0, zoom: 1.0 };
        unsafe { scene.render(px.as_mut_ptr(), W, H, view) }.expect("render");
        unsafe { scene.render(px.as_mut_ptr(), W, H, view) }.expect("render");
        let mut ms: Vec<f64> = (0..FRAMES)
            .map(|i| {
                scene.move_node("n156", 6.0 * 260.0 + 2.0 * i as f64, 6.0 * 150.0 + i as f64);
                let t = cpu_ms();
                unsafe { scene.render_partial(px.as_mut_ptr(), W, H, view) }.expect("render");
                cpu_ms() - t
            })
            .collect();
        let (med, p95) = stats(&mut ms);
        println!("  {:<20} {med:>7.2} ({p95:>5.2})", "drag one card");
    }
}
