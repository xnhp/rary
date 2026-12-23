//! Node images: a cache of the SVG and PNG files for the process, and the draw of one image.
//! This module does not use the `emacs` crate.

use std::cell::RefCell;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::time::SystemTime;

use cairo::{Context, Format, ImageSurface, Matrix, SurfacePattern};
use resvg::{tiny_skia, usvg};

enum Data {
    Svg(usvg::Tree),
    Png(ImageSurface),
}

/// A file that was read and parsed.
pub struct Image {
    /// Unique for each load. The rasters of a file that changed have a new key.
    id: u64,
    data: Data,
    /// Size in image units: SVG user units or PNG pixels.
    w: f64,
    h: f64,
}

/// The image of a node.
#[derive(Clone)]
pub struct NodeImage {
    pub image: Rc<Image>,
    /// Fill color of the alpha of the image, None for the colors of the image.
    pub tint: Option<u32>,
    /// Horizontal mirror.
    pub flip: bool,
}

/// The images of an animated node, from the board clock.
pub struct Frames {
    /// Not empty.
    pub images: Vec<Rc<Image>>,
    /// Images per second, more than 0.
    pub fps: f64,
    /// Offset of the clock in seconds.
    pub phase: f64,
}

impl Frames {
    /// The image at the board time TIME: floor((TIME + phase) x fps) mod the count.
    pub fn at(&self, time: f64) -> &Rc<Image> {
        let k = (((time + self.phase) * self.fps).floor() as i64).rem_euclid(self.images.len() as i64);
        &self.images[k as usize]
    }
}

#[derive(Default)]
struct Cache {
    /// Files by path, with the modification time of the load.
    files: HashMap<PathBuf, (SystemTime, Rc<Image>)>,
    /// SVG rasters by (image ID, width, height) in pixels.
    rasters: HashMap<(u64, i32, i32), ImageSurface>,
    /// Pixels in `rasters`.
    pixels: i64,
    /// PNG pixels in `files`.
    file_pixels: i64,
    next: u64,
}

// Cairo surfaces are not `Send`. Emacs calls modules on its main thread, so one cache for the thread is one for the process.
thread_local! {
    static CACHE: RefCell<Cache> = RefCell::new(Cache::default());
}

/// Largest side of an SVG raster in pixels. A larger image scales its raster up.
const RASTER_MAX_PX: f64 = 2048.0;
// ponytail: the raster cache is cleared when it has more than 1024 rasters or 16 M pixels
// (64 MB). An animated node uses one raster for each of its images, so the images of all
// the visible animated nodes must stay under these limits, else each frame rasterizes
// again. Keep the rasters of the last frames (like the halos) if a zoom on many sprites gets slow.
const RASTERS_MAX: usize = 1024;
const RASTER_PIXELS_MAX: i64 = 16 << 20;
// ponytail: the file cache is cleared when it has more than 128 files or 32 M PNG pixels
// (128 MB). The nodes keep the images that they show; a clear only reads files again.
const FILES_MAX: usize = 128;
const FILE_PIXELS_MAX: i64 = 32 << 20;

/// The image of the file at PATH (`.svg`, `.png`, else a format of gdk-pixbuf), or None when it cannot be read or parsed.
/// The cache gives the same image to two calls, and reads the file again when its
/// modification time changes.
pub fn load(path: &Path) -> Option<Rc<Image>> {
    let mtime = std::fs::metadata(path).and_then(|m| m.modified()).ok()?;
    CACHE.with(|c| {
        let mut c = c.borrow_mut();
        if let Some((t, img)) = c.files.get(path) {
            if *t == mtime {
                return Some(img.clone());
            }
        }
        c.files.remove(path);
        let (data, w, h) = parse(path)?;
        if !(w > 0.0 && h > 0.0) {
            return None;
        }
        let pixels = if matches!(data, Data::Png(_)) { (w * h) as i64 } else { 0 };
        if c.files.len() >= FILES_MAX || c.file_pixels + pixels > FILE_PIXELS_MAX {
            c.files.clear();
            c.file_pixels = 0;
        }
        c.file_pixels += pixels;
        c.next += 1;
        let img = Rc::new(Image { id: c.next, data, w, h });
        c.files.insert(path.to_path_buf(), (mtime, img.clone()));
        Some(img)
    })
}

/// The image of the SVG document TEXT, or None when it cannot be parsed. It is not in the
/// file cache: each call gives a new image. Call `forget` when it no longer draws.
pub fn from_svg(text: &str) -> Option<Rc<Image>> {
    let tree = usvg::Tree::from_str(text, &usvg::Options::default()).ok()?;
    let (w, h) = (tree.size().width() as f64, tree.size().height() as f64);
    let id = CACHE.with(|c| {
        let mut c = c.borrow_mut();
        c.next += 1;
        c.next
    });
    Some(Rc::new(Image { id, data: Data::Svg(tree), w, h }))
}

/// Removes the rasters of IMG from the cache, for an image that no longer draws.
pub fn forget(img: &Image) {
    CACHE.with(|c| {
        let Cache { rasters, pixels, .. } = &mut *c.borrow_mut();
        rasters.retain(|k, s| {
            let keep = k.0 != img.id;
            if !keep {
                *pixels -= (k.1 as i64).abs() * s.height() as i64;
            }
            keep
        });
    });
}

/// The size of the image of the file at PATH in image units (SVG user units or PNG pixels),
/// or None when it cannot be read or parsed. It uses the cache of `load`.
pub fn size(path: &Path) -> Option<(f64, f64)> {
    load(path).map(|i| (i.w, i.h))
}

fn parse(path: &Path) -> Option<(Data, f64, f64)> {
    if path.extension().is_some_and(|e| e.eq_ignore_ascii_case("svg")) {
        let tree = usvg::Tree::from_data(&std::fs::read(path).ok()?, &usvg::Options::default()).ok()?;
        let size = tree.size();
        Some((Data::Svg(tree), size.width() as f64, size.height() as f64))
    } else if path.extension().is_some_and(|e| !e.eq_ignore_ascii_case("png")) {
        // JPEG, GIF and the other formats of gdk-pixbuf: the surface is used as a PNG.
        let s = crate::pixbuf::load(path)?;
        let (w, h) = (s.width() as f64, s.height() as f64);
        Some((Data::Png(s), w, h))
    } else {
        let s = ImageSurface::create_from_png(&mut std::fs::File::open(path).ok()?).ok()?;
        let (w, h) = (s.width() as f64, s.height() as f64);
        Some((Data::Png(s), w, h))
    }
}

impl Image {
    /// Size in image units: SVG user units or PNG pixels.
    pub fn size(&self) -> (f64, f64) {
        (self.w, self.h)
    }

    /// The key of this load: unique in the process.
    pub fn id(&self) -> u64 {
        self.id
    }
}

/// Raster of IMG of W x H pixels, from the cache.
fn raster(img: &Image, w: i32, h: i32) -> Result<ImageSurface, cairo::Error> {
    let key = (img.id, w, h);
    if let Some(s) = CACHE.with(|c| c.borrow().rasters.get(&key).cloned()) {
        return Ok(s);
    }
    let tree = match &img.data {
        Data::Svg(tree) => tree,
        Data::Png(src) if src.width() == w && src.height() == h => return Ok(src.clone()),
        Data::Png(src) => {
            let s = ImageSurface::create(Format::ARgb32, w, h)?;
            let c = Context::new(&s)?;
            c.scale(w as f64 / img.w, h as f64 / img.h);
            c.set_source_surface(src, 0.0, 0.0)?;
            c.source().set_filter(cairo::Filter::Good);
            // Pad: the edge pixels do not mix with the transparent outside.
            c.source().set_extend(cairo::Extend::Pad);
            c.paint()?;
            drop(c);
            return Ok(keep(key, s));
        }
    };
    let mut pm = tiny_skia::Pixmap::new(w as u32, h as u32).ok_or(cairo::Error::InvalidSize)?;
    let t = tiny_skia::Transform::from_scale(w as f32 / img.w as f32, h as f32 / img.h as f32);
    resvg::render(tree, t, &mut pm.as_mut());
    let mut s = ImageSurface::create(Format::ARgb32, w, h)?;
    let stride = s.stride() as usize;
    {
        let mut d = s.data().map_err(|_| cairo::Error::SurfaceTypeMismatch)?;
        // resvg gives premultiplied RGBA bytes. Cairo ARGB32 is a premultiplied native-endian u32.
        for (y, row) in pm.data().chunks_exact(w as usize * 4).enumerate() {
            for (x, p) in row.chunks_exact(4).enumerate() {
                let v = u32::from_be_bytes([p[3], p[0], p[1], p[2]]);
                d[y * stride + x * 4..][..4].copy_from_slice(&v.to_ne_bytes());
            }
        }
    }
    Ok(keep(key, s))
}

/// Put the raster S in the cache with KEY (image ID, width, height), and return it.
fn keep(key: (u64, i32, i32), s: ImageSurface) -> ImageSurface {
    CACHE.with(|c| {
        let mut c = c.borrow_mut();
        if c.rasters.len() >= RASTERS_MAX || c.pixels > RASTER_PIXELS_MAX {
            c.rasters.clear();
            c.pixels = 0;
        }
        c.pixels += (key.1 as i64).abs() * s.height() as i64;
        c.rasters.insert(key, s.clone());
    });
    s
}

/// Draws IMG on the box [X Y W H] in whole pixels with the opacity ALPHA, from a raster
/// of the box size in the cache: the pixels copy one to one. CR has the identity matrix
/// and the clip of the caller.
pub fn draw_box(cr: &Context, img: &Image, [x, y, w, h]: [f64; 4], alpha: f64) -> Result<(), cairo::Error> {
    let f = (RASTER_MAX_PX / w.max(h)).min(1.0);
    let s = raster(img, (w * f).round().max(1.0) as i32, (h * f).round().max(1.0) as i32)?;
    cr.save()?;
    cr.translate(x, y);
    cr.scale(w / s.width() as f64, h / s.height() as f64);
    cr.set_source_surface(&s, 0.0, 0.0)?;
    cr.paint_with_alpha(alpha)?;
    cr.restore()
}

/// Paints the alpha of IMG in the color C with the opacity A (None: the source of CR) on the
/// box [X Y W H] in user units of CR (a raster of PX x PX pixels). BOLD over 0 thickens the lines: the raster
/// also paints moved by BOLD units in four directions. For the marks of the card styles.
pub fn draw_mask(cr: &Context, img: &Image, [x, y, w, h]: [f64; 4], px: i32, ink: Option<(u32, f64)>, bold: f64) -> Result<(), cairo::Error> {
    let s = raster(img, px.max(1), px.max(1))?;
    cr.save()?;
    if let Some((c, a)) = ink {
        let f = |s: u32| ((c >> s) & 0xff) as f64 / 255.0;
        cr.set_source_rgba(f(16), f(8), f(0), a);
    }
    cr.translate(x, y);
    cr.scale(w / s.width() as f64, h / s.height() as f64);
    let b = bold * s.width() as f64 / w;
    if b > 0.0 {
        // One mask of the five copies, so that the opacity stays even. The raster cache
        // keeps it with a negative width.
        let key = (img.id, -s.width(), (b * 1000.0).round() as i32);
        let m = match CACHE.with(|c| c.borrow().rasters.get(&key).cloned()) {
            Some(m) => m,
            None => {
                let m = ImageSurface::create(Format::ARgb32, s.width(), s.height())?;
                let mc = Context::new(&m)?;
                for (dx, dy) in [(0.0, 0.0), (-b, 0.0), (b, 0.0), (0.0, -b), (0.0, b)] {
                    mc.set_source_surface(&s, dx, dy)?;
                    mc.paint()?;
                }
                drop(mc);
                keep(key, m)
            }
        };
        cr.mask_surface(&m, 0.0, 0.0)?;
    } else {
        cr.mask_surface(&s, 0.0, 0.0)?;
    }
    cr.restore()
}

#[cfg(test)]
pub(crate) fn cached_rasters() -> usize {
    CACHE.with(|c| c.borrow().rasters.len())
}

#[cfg(test)]
pub(crate) fn cached_files() -> usize {
    CACHE.with(|c| c.borrow().files.len())
}

/// Draws the image of N in the box [X Y W H] in pixels. CR has the identity matrix.
/// The image keeps its proportions, is centered on x and is on the bottom of the box.
pub fn draw(cr: &Context, n: &NodeImage, [bx, by, bw, bh]: [f64; 4]) -> Result<(), cairo::Error> {
    let img = &n.image;
    let k = (bw / img.w).min(bh / img.h);
    let (mut x0, mut y0, mut tw, mut th) = (bx + (bw - img.w * k) / 2.0, by + bh - img.h * k, img.w * k, img.h * k);
    if tw < 0.5 || th < 0.5 {
        return Ok(());
    }
    let surface = match &img.data {
        Data::Png(s) => s.clone(),
        Data::Svg(_) => {
            // Whole pixels, so that the raster copies one to one.
            (tw, th) = (tw.round(), th.round());
            (x0, y0) = ((bx + (bw - tw) / 2.0).round(), (by + bh).round() - th);
            let f = (RASTER_MAX_PX / tw.max(th)).min(1.0);
            raster(img, (tw * f).round().max(1.0) as i32, (th * f).round().max(1.0) as i32)?
        }
    };
    let (kx, ky) = (surface.width() as f64 / tw, surface.height() as f64 / th);
    let p = SurfacePattern::create(&surface);
    p.set_filter(cairo::Filter::Good);
    // The pattern matrix goes from the canvas to the image.
    p.set_matrix(match n.flip {
        true => Matrix::new(-kx, 0.0, 0.0, ky, (x0 + tw) * kx, -y0 * ky),
        false => Matrix::new(kx, 0.0, 0.0, ky, -x0 * kx, -y0 * ky),
    });
    match n.tint {
        Some(c) => {
            let f = |s: u32| ((c >> s) & 0xff) as f64 / 255.0;
            cr.set_source_rgb(f(16), f(8), f(0));
            cr.mask(&p)
        }
        None => {
            cr.set_source(&p)?;
            cr.rectangle(x0, y0, tw, th);
            cr.fill()
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::render::{Backdrop, Node, NodeKind, Scene, View};

    const BG: u32 = 0xffffff;

    /// A file in the temporary directory, unique for the test process.
    fn file(name: &str, data: &[u8]) -> PathBuf {
        let p = std::env::temp_dir().join(format!("rary-test-{}-{name}", std::process::id()));
        std::fs::write(&p, data).unwrap();
        p
    }

    fn svg(name: &str, w: u32, h: u32, body: &str) -> PathBuf {
        let s = format!(r#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 {w} {h}">{body}</svg>"#);
        file(name, s.as_bytes())
    }

    /// A scene with one image node "a" at X Y W H on a plain white backdrop (no grid).
    fn scene(x: f64, y: f64, w: f64, h: f64) -> Scene {
        let mut s = Scene::default();
        let n = Node {
            id: "a".into(), x, y, w, h, title: String::new(), markup: "ignored".into(),
            kind: NodeKind::Image, color: None, footer: String::new(), title_prefix: String::new(),
        };
        s.set_nodes(vec![n]).unwrap();
        s.backdrop = vec![Backdrop { rect: [-1e6, -1e6, 1e6, 1e6], top: BG, bottom: BG }];
        s
    }

    fn render(s: &mut Scene, w: i32, h: i32) -> Vec<u32> {
        let mut px = vec![0u32; (w * h) as usize];
        unsafe { s.render(px.as_mut_ptr(), w, h, View { x: 0.0, y: 0.0, zoom: 1.0 }) }.unwrap();
        px
    }

    #[test]
    fn tinted_svg() {
        let path = svg("tint.svg", 10, 20, r#"<rect width="10" height="20"/>"#);
        let mut s = scene(0.0, 0.0, 100.0, 100.0);
        assert_eq!(s.set_node_image("a", Some(&path), Some(0x2563eb), false), Some(true));
        assert_eq!(s.set_node_image("zz", Some(&path), None, false), None);
        // The image is 50 x 100, centered: x 25 to 75.
        let px = render(&mut s, 120, 100);
        assert_eq!(px[50 * 120 + 50], 0xff2563eb);
        assert_eq!(px[50 * 120 + 26], 0xff2563eb);
        assert_eq!(px[50 * 120 + 24], 0xff000000 | BG);
        // The cache gives the same image. set_nodes keeps the image of an ID that stays.
        assert!(Rc::ptr_eq(&load(&path).unwrap(), &load(&path).unwrap()));
        let n = s.node("a").unwrap().clone();
        s.set_nodes(vec![n.clone()]).unwrap();
        assert_eq!(render(&mut s, 120, 100), px);
        assert_eq!(s.text_height("a"), Some(100.0));
        // Without a tint: the colors of the image (black).
        s.set_node_image("a", Some(&path), None, false);
        assert_eq!(render(&mut s, 120, 100)[50 * 120 + 50], 0xff000000);
        // remove_node drops the image: a new node with the same ID has none.
        s.remove_node("a");
        s.put_node(n);
        assert_ne!(render(&mut s, 120, 100)[50 * 120 + 50], 0xff000000);
    }

    #[test]
    fn image_is_on_the_bottom_of_the_box() {
        // A wide image (100 x 50) in a 100 x 100 box at (10, 10): y 60 to 110.
        let path = svg("bottom.svg", 20, 10, r#"<rect width="20" height="10"/>"#);
        let mut s = scene(10.0, 10.0, 100.0, 100.0);
        assert_eq!(s.set_node_image("a", Some(&path), Some(0xff0000), false), Some(true));
        let px = render(&mut s, 120, 120);
        assert_eq!(px[109 * 120 + 60], 0xffff0000, "the last row of the box");
        assert_eq!(px[110 * 120 + 60], 0xff000000 | BG);
        assert_eq!(px[59 * 120 + 60], 0xff000000 | BG);
    }

    #[test]
    fn flip_mirrors_the_image() {
        // A triangle in the left part: its anti-aliased side shows a bad mirror.
        let path = svg("flip.svg", 20, 20, r#"<path d="M0 0L9 3L2 20Z"/>"#);
        let mut s = scene(0.0, 0.0, 100.0, 100.0);
        s.set_node_image("a", Some(&path), None, false);
        let plain = render(&mut s, 100, 100);
        s.set_node_image("a", Some(&path), None, true);
        let flipped = render(&mut s, 100, 100);
        assert_ne!(plain, flipped);
        for y in 0..100 {
            for x in 0..100 {
                assert_eq!(flipped[y * 100 + x], plain[y * 100 + 99 - x], "{x} {y}");
            }
        }
    }

    #[test]
    fn missing_file_draws_a_placeholder() {
        let mut s = scene(10.0, 10.0, 80.0, 80.0);
        let empty = {
            let mut e = scene(10.0, 10.0, 80.0, 80.0);
            e.remove_node("a");
            render(&mut e, 100, 100)
        };
        assert_eq!(s.set_node_image("a", Some(Path::new("/nonexistent/rary.svg")), None, false), Some(false));
        let bad = file("bad.svg", b"<svg not closed");
        assert_eq!(s.set_node_image("a", Some(&bad), None, false), Some(false));
        let px = render(&mut s, 100, 100);
        let changed = |x0: usize, x1: usize, y0: usize, y1: usize| {
            (y0..y1).flat_map(|y| (x0..x1).map(move |x| y * 100 + x)).filter(|&i| px[i] != empty[i]).count()
        };
        // The dashed border, and the "?" in the middle.
        assert!(changed(0, 100, 8, 14) > 20);
        assert!(changed(35, 65, 35, 65) > 20);
        // No file: the same placeholder.
        assert_eq!(s.set_node_image("a", None, None, false), Some(false));
        assert_eq!(render(&mut s, 100, 100), px);
    }

    #[test]
    fn png_file() {
        let img = ImageSurface::create(Format::ARgb32, 4, 2).unwrap();
        {
            let c = Context::new(&img).unwrap();
            c.set_source_rgb(0.0, 1.0, 0.0);
            c.paint().unwrap();
        }
        let path = std::env::temp_dir().join(format!("rary-test-{}-image.png", std::process::id()));
        img.write_to_png(&mut std::fs::File::create(&path).unwrap()).unwrap();
        let mut s = scene(0.0, 0.0, 100.0, 100.0);
        assert_eq!(s.set_node_image("a", Some(&path), None, false), Some(true));
        // 100 x 50 at the bottom.
        let px = render(&mut s, 100, 100);
        assert_eq!(px[75 * 100 + 50], 0xff00ff00);
        assert_eq!(px[25 * 100 + 50], 0xff000000 | BG);
        // A tint fills the alpha.
        s.set_node_image("a", Some(&path), Some(0x123456), false);
        assert_eq!(render(&mut s, 100, 100)[75 * 100 + 50], 0xff123456);
    }

    #[test]
    fn selected_image_has_a_ground_halo_and_no_tools() {
        // The image is 30 x 60, centered in the box 40 x 60 at (40, 20): x 45 to 75.
        let path = svg("selected.svg", 10, 20, r#"<rect width="10" height="20"/>"#);
        let mut s = scene(40.0, 20.0, 40.0, 60.0);
        s.set_node_image("a", Some(&path), Some(0x000000), false);
        let plain = render(&mut s, 120, 120);
        s.set_selection(["a".to_string()].into(), Default::default());
        let px = render(&mut s, 120, 120);
        // No port and no resize handle: the hit test gives the body there.
        assert_eq!(s.hit(80.0, 50.0, 1.0), Some(("node", "a".into(), "body")));
        assert_eq!(s.hit(79.0, 79.0, 1.0), Some(("node", "a".into(), "body")));
        // No border and no glow on the sides of the box.
        for y in [21, 50, 70] {
            for x in [37, 40, 41, 79] {
                assert_eq!(px[y * 120 + x], 0xff000000 | BG, "{x} {y}");
            }
        }
        // The halo: blue below the bottom of the node, faint at its ends.
        let blue = |p: u32| (p & 0xff) > ((p >> 16) & 0xff) + 20;
        assert!(blue(px[83 * 120 + 60]), "{:x}", px[83 * 120 + 60]);
        assert!(blue(px[81 * 120 + 40]), "{:x}", px[81 * 120 + 40]);
        assert_eq!(px[81 * 120 + 30], 0xff000000 | BG);
        assert_eq!(px[50 * 120 + 60], plain[50 * 120 + 60], "the image is above the halo");
    }

    #[test]
    fn frames_follow_the_clock() {
        // Three images: red, green, blue.
        let files: Vec<_> = ["f0", "f1", "f2"]
            .iter()
            .zip(["red", "lime", "blue"])
            .map(|(n, c)| svg(&format!("{n}.svg"), 10, 10, &format!(r#"<rect width="10" height="10" fill="{c}"/>"#)))
            .collect();
        let paths: Vec<&Path> = files.iter().map(|p| p.as_path()).collect();
        let mut s = scene(0.0, 0.0, 100.0, 100.0);
        assert_eq!(s.set_node_frames("zz", &paths, 4.0, 0.0), None);
        assert_eq!(s.set_node_frames("a", &paths, 4.0, 0.0), Some(true));
        let at = |s: &mut Scene, t: f64| {
            s.time = t;
            render(s, 100, 100)[50 * 100 + 50]
        };
        let (r, g, b) = (0xffff0000, 0xff00ff00, 0xff0000ff);
        // floor((time + phase) x fps) mod 3.
        assert_eq!([at(&mut s, 0.0), at(&mut s, 0.26), at(&mut s, 0.5), at(&mut s, 0.75), at(&mut s, 1.0)], [r, g, b, r, g]);
        assert_eq!(at(&mut s, -0.1), b, "a time before 0");
        assert!(s.animated);
        // The phase moves the clock: two nodes do not show the same image.
        s.set_node_frames("a", &paths, 4.0, 0.25);
        assert_eq!(at(&mut s, 0.0), g);
        s.set_node_frames("a", &paths, 2.0, 0.0);
        assert_eq!([at(&mut s, 0.49), at(&mut s, 0.5)], [r, g]);
        // The tint and the flip of the node image apply to the frames.
        s.set_node_image("a", Some(&files[0]), Some(0x123456), false);
        assert_eq!(at(&mut s, 0.6), 0xff123456);
        // put_node and set_nodes keep the frames, remove_node drops them.
        s.set_node_image("a", Some(&files[0]), None, false);
        let n = s.node("a").unwrap().clone();
        s.put_node(n.clone());
        s.set_nodes(vec![n.clone()]).unwrap();
        assert_eq!(at(&mut s, 0.6), g);
        // No file: the image of set_node_image again.
        assert_eq!(s.set_node_frames("a", &[], 2.0, 0.0), Some(true));
        assert_eq!(at(&mut s, 0.6), r);
        assert!(!s.animated);
        // A file that cannot be read is not in the animation.
        let bad = [files[1].as_path(), Path::new("/no/such/frame.svg")];
        assert_eq!(s.set_node_frames("a", &bad, 2.0, 0.0), Some(false));
        assert_eq!(at(&mut s, 0.6), g);
        assert!(!s.animated, "one image is not an animation");
        s.set_node_frames("a", &paths, 2.0, 0.0);
        s.remove_node("a");
        s.put_node(n);
        assert_ne!(at(&mut s, 0.6), g);
    }

    #[test]
    fn animated_is_true_only_for_a_drawn_animated_node() {
        let files = [svg("v0.svg", 10, 10, "<rect width='10' height='10'/>"), svg("v1.svg", 10, 10, "<circle r='5' cx='5' cy='5'/>")];
        let paths: Vec<&Path> = files.iter().map(|p| p.as_path()).collect();
        let mut s = scene(0.0, 0.0, 50.0, 50.0);
        let mut px = vec![0u32; 100 * 100];
        let mut draw = |s: &mut Scene, x: f64| {
            unsafe { s.render(px.as_mut_ptr(), 100, 100, View { x, y: 0.0, zoom: 1.0 }) }.unwrap();
            s.animated
        };
        assert!(!draw(&mut s, 0.0), "no frames");
        s.set_node_frames("a", &paths, 6.0, 0.0);
        assert!(draw(&mut s, 0.0));
        assert!(!draw(&mut s, 5000.0), "out of the view");
        assert!(draw(&mut s, 0.0));
        // A node of another kind does not draw its image.
        let n = Node { kind: NodeKind::Card, ..s.node("a").unwrap().clone() };
        s.put_node(n);
        assert!(!draw(&mut s, 0.0));
    }

    #[test]
    fn size_of_svg_png_and_bad_files() {
        assert_eq!(size(&svg("size.svg", 40, 30, "<rect width='40' height='30'/>")), Some((40.0, 30.0)));
        let path = std::env::temp_dir().join(format!("rary-test-{}-size.png", std::process::id()));
        ImageSurface::create(Format::ARgb32, 7, 5).unwrap().write_to_png(&mut std::fs::File::create(&path).unwrap()).unwrap();
        assert_eq!(size(&path), Some((7.0, 5.0)));
        assert_eq!(size(&file("size.jpg", b"not a png")), None);
        assert_eq!(size(Path::new("/no/such/file.png")), None);
    }
}
