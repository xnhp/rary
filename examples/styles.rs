//! Gallery of the card styles: `cargo run --release --example styles`.
//! Writes out/styles.png and out/styles-dark.png (zoom 1, pixel scale 2), and
//! out/styles-far.png and out/styles-dark-far.png (zoom 0.35): the 10 presets of the Toko
//! tag styles, 3 combinations, and the other values of each slot.

use rary_core::render::style::{Icon, Mark, Outline, Presence, Silhouette, Style, Surface};
use rary_core::render::{Node, NodeKind, Scene, Theme, View};

const W: i32 = 2 * 1360;
const H: i32 = 2 * 820;

fn icon(name: &str) -> Option<Icon> {
    rary_core::image::load(std::path::Path::new(&format!("icons/marks/{name}.svg"))).map(Icon)
}

/// The cards: title, body, style.
fn cards() -> Vec<(&'static str, &'static str, Style)> {
    let (amber, violet, blue, teal, orange, emerald, zinc, rose) = (0xf59e0b, 0x8b5cf6, 0x3b82f6, 0x14b8a6, 0xf97316, 0x10b981, 0xa1a1aa, 0xf43f5e);
    let s = |c: u32| Style { color: Some(c), ..Style::default() };
    vec![
        ("note", "Session cookie is httpOnly. The refresh token rotates on each use.", Style { silhouette: Some(Silhouette::Note), surface: Some(Surface::Lined), ..s(amber) }),
        ("reply", "Plan in 3 steps. Add the column, backfill in batches, add the constraint.", Style { silhouette: Some(Silhouette::BubbleLeft), ..s(violet) }),
        ("mail", "Hi Rova, the release moves to Friday. I send the notes on Thursday.", Style { silhouette: Some(Silhouette::Letter), ..s(blue) }),
        ("todo", "Rotate the keys in the vault. Update the CI secrets.", Style { silhouette: Some(Silhouette::Ticket), ..s(teal) }),
        ("ref", "API error codes: 4001 invalid token, 4003 locked account.", Style { silhouette: Some(Silhouette::Tab), outline: Some(Outline::Double), label: "ref".into(), ..s(orange) }),
        ("done", "Check token expiry, the refresh path and the error codes.", Style { mark: Some(Mark::Stamp), icon: icon("check"), presence: Some(Presence::Faded), ..s(emerald) }),
        ("blocked", "Waits for the S3 bucket policy from ops.", Style { mark: Some(Mark::Sticker), icon: icon("lock"), surface: Some(Surface::Hatched), ..s(zinc) }),
        ("waiting", "Ask which empty state they want for the library.", Style { outline: Some(Outline::Dashed), mark: Some(Mark::Sticker), icon: icon("hourglass"), ..s(amber) }),
        ("urgent", "Users on Safari 17 loop on /login after the cookie change.", Style { outline: Some(Outline::Rail), halo: true, mark: Some(Mark::Sticker), icon: icon("exclamation"), ..s(rose) }),
        ("idea", "Show what changed between two versions of a card.", Style { outline: Some(Outline::Dashed), mark: Some(Mark::Watermark), icon: icon("lightbulb"), ..s(violet) }),
        ("reply + urgent", "Bubble from reply, rail, halo and sticker from urgent.", Style { silhouette: Some(Silhouette::BubbleRight), outline: Some(Outline::Rail), halo: true, mark: Some(Mark::Sticker), icon: icon("exclamation"), ..s(rose) }),
        ("agent reply", "Bubble and a bot badge: the default of the agent-reply tag.", Style { silhouette: Some(Silhouette::BubbleLeft), mark: Some(Mark::Badge), icon: icon("bot"), ..s(violet) }),
        ("stack", "Seven cards of a conversation, folded in one stack.", Style { stack: 7, mark: Some(Mark::Badge), label: "7 cards".into(), presence: Some(Presence::Raised), ..s(blue) }),
        ("tint", "A light wash of the color.", Style { surface: Some(Surface::Tint), ..s(teal) }),
        ("grid", "Fine squares under the text.", Style { surface: Some(Surface::Grid), ..s(blue) }),
        ("striped", "The stripes of a template.", Style { surface: Some(Surface::Striped), ..s(zinc) }),
        ("struck", "The title has a line through it.", Style { presence: Some(Presence::Struck), ..s(zinc) }),
        ("flat", "No shadow.", Style { presence: Some(Presence::Flat), mark: Some(Mark::Badge), icon: icon("star"), ..s(amber) }),
        ("stamp", "A round stamp with a flag.", Style { mark: Some(Mark::Stamp), icon: icon("flag"), ..s(rose) }),
        ("question", "A sticker with a question mark.", Style { mark: Some(Mark::Sticker), icon: icon("question"), ..s(blue) }),
        ("pin", "A watermark pin.", Style { mark: Some(Mark::Watermark), icon: icon("pin"), surface: Some(Surface::Tint), ..s(orange) }),
    ]
}

fn scene() -> Scene {
    let mut s = Scene::default();
    let cards = cards();
    let nodes = cards
        .iter()
        .enumerate()
        .map(|(i, (title, body, _))| Node {
            id: format!("c{i}"),
            x: 40.0 + (i % 5) as f64 * 264.0,
            y: 50.0 + (i / 5) as f64 * 160.0,
            w: 220.0,
            h: 96.0,
            title: title.to_string(),
            markup: body.to_string(),
            kind: NodeKind::Card,
            color: None,
            footer: String::new(), title_prefix: String::new(),
        })
        .collect();
    s.set_nodes(nodes).expect("unique IDs");
    for (i, (_, _, st)) in cards.into_iter().enumerate() {
        s.set_node_style(&format!("c{i}"), Some(st));
    }
    s.pixel_scale = 2.0;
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
    let near = View { x: 0.0, y: 0.0, zoom: 2.0 };
    let far = View { zoom: 0.7, ..near };
    write(&mut s, near, "out/styles.png");
    write(&mut s, far, "out/styles-far.png");
    // The dark look of rary.el (`rary--dark-theme`).
    s.set_theme(Theme { background: 0x1b1c20, fill: 0x25272c, border: 0x3b3e46, title: 0xececef, text: 0xa6abb5, edge: 0x6f7584, selection: 0x6d9bff, font: "Sans 10".into() });
    write(&mut s, near, "out/styles-dark.png");
    write(&mut s, far, "out/styles-dark-far.png");
}
