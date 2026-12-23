//! Edge routes: the Bezier curve and the rounded orthogonal `step` path, the anchor sides
//! of an edge, the four link ports of a node, the flow pulse and the link preview (the
//! edge in creation). A child module of `render`: it uses its private helpers.

use super::*;

/// Corner radius of a `step` path, and the length of its straight part out of a side,
/// in world units.
pub const STEP_RADIUS: f64 = 10.0;
pub const STEP_OFFSET: f64 = 20.0;
/// Pulse of a `flow` edge in the `pulse` style, in logical pixels: length, distance from
/// one pulse to the next, speed (per second of the board clock) and width. A glow around
/// the pulse cost 1.7 ms for 658 edges at zoom 0.3: there is none.
const PULSE_PX: f64 = 22.0;
const PULSE_PERIOD_PX: f64 = 260.0;
const PULSE_SPEED_PX: f64 = 130.0;
const PULSE_W_PX: f64 = 3.0;
/// Link preview: space between a valid target and its ring, ring width, and the
/// opacity of the dim on a target that cannot take the link.
const RING_GAP_PX: f64 = 3.0;
const RING_PX: f64 = 1.5;
const DIM_ALPHA: f64 = 0.45;
/// Opacity of the ports of a valid target that takes a drop on a port.
const PORTS_ALPHA: f64 = 0.5;
/// Radius of the grab handle at each end of a selected edge, the width of its ring and of
/// the ring in the background color around it, in logical pixels.
pub const END_PX: f64 = 5.5;
const END_RING_PX: f64 = 2.0;
pub const END_HALO_PX: f64 = 1.5;
/// Most segments of a path: 5 straight parts and 4 corners.
const MAX: usize = 9;
/// Control point distance of a quarter circle drawn as one cubic, for a radius of 1.
const KAPPA: f64 = 0.552_284_749_830_793_4;

type P = (f64, f64);

fn add(a: P, b: P) -> P {
    (a.0 + b.0, a.1 + b.1)
}

fn sub(a: P, b: P) -> P {
    (a.0 - b.0, a.1 - b.1)
}

fn mul(a: P, k: f64) -> P {
    (a.0 * k, a.1 * k)
}

fn dot(a: P, b: P) -> f64 {
    a.0 * b.0 + a.1 * b.1
}

fn len(a: P) -> f64 {
    dot(a, a).sqrt()
}

/// A straight segment as a cubic, with its control points at one third and two thirds.
fn line(a: P, b: P) -> [P; 4] {
    let d = sub(b, a);
    [a, add(a, mul(d, 1.0 / 3.0)), add(a, mul(d, 2.0 / 3.0)), b]
}

/// The two halves of cubic C at T (de Casteljau).
pub(super) fn split(c: &[P; 4], t: f64) -> ([P; 4], [P; 4]) {
    let lerp = |a: P, b: P| add(a, mul(sub(b, a), t));
    let (a, b, d) = (lerp(c[0], c[1]), lerp(c[1], c[2]), lerp(c[2], c[3]));
    let (e, f) = (lerp(a, b), lerp(b, d));
    let m = lerp(e, f);
    ([c[0], a, e, m], [m, f, d, c[3]])
}

/// The piece of cubic C from T0 to T1.
fn piece(c: &[P; 4], t0: f64, t1: f64) -> [P; 4] {
    let left = split(c, t1).0;
    if t1 <= 0.0 { [c[0]; 4] } else { split(&left, t0 / t1).1 }
}

/// Length of cubic C, on 16 chords.
fn seg_len(c: &[P; 4]) -> f64 {
    let mut prev = c[0];
    (1..=16).map(|k| {
        let q = bezier(c, k as f64 / 16.0);
        let l = len(sub(q, prev));
        prev = q;
        l
    }).sum()
}

impl Side {
    /// The side named S: "left", "right", "top" or "bottom".
    pub fn parse(s: &str) -> Option<Side> {
        match s {
            "left" => Some(Side::Left),
            "right" => Some(Side::Right),
            "top" => Some(Side::Top),
            "bottom" => Some(Side::Bottom),
            _ => None,
        }
    }

    pub fn name(self) -> &'static str {
        match self {
            Side::Left => "left",
            Side::Right => "right",
            Side::Top => "top",
            Side::Bottom => "bottom",
        }
    }

    fn opposite(self) -> Side {
        match self {
            Side::Left => Side::Right,
            Side::Right => Side::Left,
            Side::Top => Side::Bottom,
            Side::Bottom => Side::Top,
        }
    }

    fn normal(self) -> P {
        match self {
            Side::Left => (-1.0, 0.0),
            Side::Right => (1.0, 0.0),
            Side::Top => (0.0, -1.0),
            Side::Bottom => (0.0, 1.0),
        }
    }
}

/// An edge path: cubic Bezier segments end to end. A curve has one segment.
#[derive(Clone, Copy, Debug)]
pub struct Route {
    segs: [[P; 4]; MAX],
    n: usize,
}

impl Route {
    pub fn curve(c: [P; 4]) -> Route {
        let mut segs = [[(0.0, 0.0); 4]; MAX];
        segs[0] = c;
        Route { segs, n: 1 }
    }

    fn push(&mut self, c: [P; 4]) {
        if self.n < MAX {
            self.segs[self.n] = c;
            self.n += 1;
        }
    }

    pub fn segs(&self) -> &[[P; 4]] {
        &self.segs[..self.n]
    }

    fn last(&self) -> &[P; 4] {
        &self.segs[self.n - 1]
    }

    pub fn start(&self) -> P {
        self.segs[0][0]
    }

    /// The same path from its end to its start.
    pub fn reversed(&self) -> Route {
        let mut r = *self;
        for (i, c) in self.segs().iter().rev().enumerate() {
            r.segs[i] = [c[3], c[2], c[1], c[0]];
        }
        r
    }

    pub fn end(&self) -> P {
        self.last()[3]
    }

    /// The box [X0 Y0 X1 Y1] of the control points: the path is in it.
    pub fn bbox(&self) -> [f64; 4] {
        let mut b = [f64::INFINITY, f64::INFINITY, f64::NEG_INFINITY, f64::NEG_INFINITY];
        for p in self.segs().iter().flatten() {
            b = [b[0].min(p.0), b[1].min(p.1), b[2].max(p.0), b[3].max(p.1)];
        }
        b
    }

    /// The same path without its last CUT world units (measured from the end, as
    /// `cut_end`). A segment shorter than the rest of CUT goes away.
    pub fn cut_end(&self, cut: f64) -> Route {
        if self.n == 1 {
            return Route::curve(cut_end(&self.segs[0], cut));
        }
        let mut p = *self;
        let mut cut = cut;
        while p.n > 1 {
            let l = seg_len(p.last());
            if l > cut {
                p.segs[p.n - 1] = cut_end(p.last(), cut);
                break;
            }
            cut -= l;
            p.n -= 1;
        }
        p
    }

    /// The point at the middle of the length of the path. For a curve, the point at t = 0.5,
    /// as before the step paths.
    pub fn middle(&self) -> P {
        if self.n == 1 {
            return bezier(&self.segs[0], 0.5);
        }
        let lens: Vec<f64> = self.segs().iter().map(seg_len).collect();
        let mut rest = lens.iter().sum::<f64>() / 2.0;
        for (c, l) in self.segs().iter().zip(&lens) {
            if rest <= *l {
                // Straight parts have a uniform speed; a corner is short.
                return bezier(c, if *l > 0.0 { rest / l } else { 0.0 });
            }
            rest -= l;
        }
        self.end()
    }

    /// The first part of the path, a fraction FRAC (0 to 1) of its length. For a curve,
    /// the part up to t = FRAC, as `sub_curve`.
    pub fn part(&self, frac: f64) -> Route {
        if self.n == 1 {
            return Route::curve(sub_curve(&self.segs[0], frac));
        }
        let lens: Vec<f64> = self.segs().iter().map(seg_len).collect();
        let mut rest = lens.iter().sum::<f64>() * frac.clamp(0.0, 1.0);
        let mut p = *self;
        for (i, l) in lens.iter().enumerate() {
            if rest <= *l {
                p.segs[i] = piece(&self.segs[i], 0.0, if *l > 0.0 { rest / l } else { 0.0 });
                p.n = i + 1;
                break;
            }
            rest -= l;
        }
        p
    }

    /// Distance from point Q to the path, or None when Q is farther than TOL from the box.
    pub fn distance(&self, q: P, tol: f64) -> Option<f64> {
        let [x0, y0, x1, y1] = self.bbox();
        if q.0 < x0 - tol || q.0 > x1 + tol || q.1 < y0 - tol || q.1 > y1 + tol {
            return None;
        }
        Some(self.segs().iter().map(|c| curve_distance(q, c)).fold(f64::INFINITY, f64::min))
    }

    /// Adds the path to the Cairo path. With a head of length LEN, the path stops under
    /// the head, as `add_curve`.
    pub fn add(&self, cr: &Context, head: Option<f64>) {
        let q = head.map_or(*self, |len| self.cut_end(len * 0.7));
        cr.move_to(q.segs[0][0].0, q.segs[0][0].1);
        for c in q.segs() {
            cr.curve_to(c[1].0, c[1].1, c[2].0, c[2].1, c[3].0, c[3].1);
        }
    }

    /// Adds the arrow head of length LEN at the end of the path.
    pub fn add_head(&self, cr: &Context, len: f64) {
        add_head(cr, self.last(), len);
    }

    /// Adds the pulses of the path: the parts [D - LEN, D] for D = PHASE + k * PERIOD,
    /// cut to the path. Each part is an exact piece of the path.
    pub fn add_pulses(&self, cr: &Context, phase: f64, period: f64, len: f64) {
        let mut at = 0.0;
        let mut head = phase;
        for c in self.segs() {
            // Lengths along the segment at t = k / 16.
            let mut acc = [0.0; 17];
            let mut prev = c[0];
            for k in 1..=16 {
                let q = bezier(c, k as f64 / 16.0);
                acc[k] = acc[k - 1] + self::len(sub(q, prev));
                prev = q;
            }
            let l = acc[16];
            let t = |d: f64| {
                let d = (d - at).clamp(0.0, l);
                let k = acc.partition_point(|&a| a <= d).clamp(1, 16) - 1;
                (k as f64 + (d - acc[k]) / (acc[k + 1] - acc[k]).max(1e-12)) / 16.0
            };
            // The pulses that touch this segment.
            while head - len < at + l {
                if head > at {
                    let p = piece(c, t(head - len), t(head));
                    cr.move_to(p[0].0, p[0].1);
                    cr.curve_to(p[1].0, p[1].1, p[2].0, p[2].1, p[3].0, p[3].1);
                }
                if head > at + l {
                    break;
                }
                head += period;
            }
            at += l;
        }
    }

    /// Adds the path to the coverage MASK, through the matrix M (world to pixels), with
    /// the line width 2 HW pixels.
    pub fn to_mask(&self, mask: &mut Mask, m: &Matrix, hw: f64) {
        for c in self.segs() {
            mask.curve(&c.map(|(x, y)| m.transform_point(x, y)), hw);
        }
    }
}

/// The sides of an edge that the user chose: the side of the source and the side of the
/// target, None where the geometry chooses (see `ends`).
pub type Pins = (Option<Side>, Option<Side>);

/// The sides of an edge from A to B. PINS are the sides that the user chose: with none, the
/// facing sides of `sides`. With the side of A only, B gets its side that faces the anchor
/// of A, and with the side of B only, A gets its side that faces the anchor of B. Both
/// sides stay as they are.
pub fn ends(a: &Node, b: &Node, pins: Pins) -> (Side, Side) {
    match pins {
        (None, None) => sides(a, b),
        (Some(s), None) => (s, facing(anchor(a, s).0, s, b.x, b.y, b.w, b.h)),
        (None, Some(t)) => (facing(anchor(b, t).0, t, a.x, a.y, a.w, a.h), t),
        (Some(s), Some(t)) => (s, t),
    }
}

/// The side of the box X Y W H that faces the point P0 of side S0: the opposite side of
/// S0 when that side is ahead of P0, else the side across the axis of S0 that faces P0.
fn facing(p0: P, s0: Side, x: f64, y: f64, w: f64, h: f64) -> Side {
    let n0 = s0.normal();
    let back = Node { x, y, w, h, ..Node::empty() };
    if dot(sub(anchor(&back, s0.opposite()).0, p0), n0) > 0.0 {
        s0.opposite()
    } else if n0.0 != 0.0 {
        if y + h / 2.0 >= p0.1 { Side::Top } else { Side::Bottom }
    } else if x + w / 2.0 >= p0.0 {
        Side::Left
    } else {
        Side::Right
    }
}

impl Node {
    /// A node with no ID and no text, for the geometry of a box.
    fn empty() -> Node {
        Node {
            id: String::new(), x: 0.0, y: 0.0, w: 0.0, h: 0.0,
            title: String::new(), markup: String::new(), kind: NodeKind::Card, color: None, footer: String::new(), title_prefix: String::new(),
        }
    }
}

/// The Bezier curve from P0 (side normal N0) to P3 (side normal N3), as `curve`.
fn curve_between(p0: P, n0: P, p3: P, n3: P) -> [P; 4] {
    let d = (dot(sub(p3, p0), n0).abs() / 2.0).max(24.0);
    [p0, add(p0, mul(n0, d)), add(p3, mul(n3, d)), p3]
}

/// The rounded orthogonal path from P0 to P3. It leaves P0 along the side normal N0 and
/// goes into P3 against the side normal N3. The corners have a radius of STEP_RADIUS or
/// less when the parts next to them are short.
pub fn step(p0: P, n0: P, p3: P, n3: P) -> Route {
    let (s, t) = (add(p0, mul(n0, STEP_OFFSET)), add(p3, mul(n3, STEP_OFFSET)));
    let horizontal = |n: P| n.0 != 0.0;
    // The corner points, from P0 to P3.
    let pts: Vec<P> = if horizontal(n0) == horizontal(n3) {
        let h = horizontal(n0);
        // (along, across) to (x, y) on the axis of N0.
        let at = |a: f64, c: f64| if h { (a, c) } else { (c, a) };
        let (a0, c0, a3, c3) = if h { (p0.0, p0.1, p3.0, p3.1) } else { (p0.1, p0.0, p3.1, p3.0) };
        let along = |p: P| if h { p.0 } else { p.1 };
        let sign = if h { n0.0 } else { n0.1 };
        if dot(n0, n3) < 0.0 && (a3 - a0) * sign > 0.0 {
            // Facing sides, P3 ahead: across in the middle.
            let m = (a0 + a3) / 2.0;
            vec![p0, at(m, c0), at(m, c3), p3]
        } else if dot(n0, n3) < 0.0 {
            // Facing sides, P3 behind: out, across in the middle, back, in.
            let m = (c0 + c3) / 2.0;
            vec![p0, s, at(along(s), m), at(along(t), m), t, p3]
        } else {
            // The same side: out to the farther of the two, then in.
            let e = if sign > 0.0 { along(s).max(along(t)) } else { along(s).min(along(t)) };
            vec![p0, at(e, c0), at(e, c3), p3]
        }
    } else {
        let c = if horizontal(n0) { (p3.0, p0.1) } else { (p0.0, p3.1) };
        if dot(sub(c, p0), n0) > 0.0 && dot(sub(c, p3), n3) > 0.0 {
            vec![p0, c, p3]
        } else if horizontal(n0) {
            vec![p0, s, (s.0, t.1), t, p3]
        } else {
            vec![p0, s, (t.0, s.1), t, p3]
        }
    };
    round(&simplify(pts))
}

/// PTS without repeated points and without points on a straight line between their neighbors.
fn simplify(pts: Vec<P>) -> Vec<P> {
    let mut out: Vec<P> = Vec::with_capacity(pts.len());
    for p in pts {
        if out.last().is_some_and(|q| len(sub(p, *q)) < 1e-9) {
            continue;
        }
        if out.len() >= 2 {
            let (a, b) = (out[out.len() - 2], out[out.len() - 1]);
            let (u, v) = (sub(b, a), sub(p, b));
            if (u.0 * v.1 - u.1 * v.0).abs() < 1e-9 * len(u) * len(v) && dot(u, v) > 0.0 {
                out.pop();
            }
        }
        out.push(p);
    }
    out
}

/// The polyline PTS with rounded corners, as a path.
fn round(pts: &[P]) -> Route {
    let n = pts.len();
    if n < 2 {
        let p = pts.first().copied().unwrap_or((0.0, 0.0));
        return Route::curve([p; 4]);
    }
    let mut path = Route { segs: [[(0.0, 0.0); 4]; MAX], n: 0 };
    let mut at = pts[0];
    for i in 1..n - 1 {
        let (a, b) = (sub(pts[i], pts[i - 1]), sub(pts[i + 1], pts[i]));
        let (la, lb) = (len(a), len(b));
        // The first and the last part have one corner, the others two.
        let ka = if i == 1 { 1.0 } else { 0.5 };
        let kb = if i + 1 == n - 1 { 1.0 } else { 0.5 };
        let r = STEP_RADIUS.min(la * ka).min(lb * kb);
        let (ua, ub) = (mul(a, 1.0 / la), mul(b, 1.0 / lb));
        let (p1, p2) = (sub(pts[i], mul(ua, r)), add(pts[i], mul(ub, r)));
        if len(sub(p1, at)) > 1e-9 {
            path.push(line(at, p1));
        }
        if r > 0.0 {
            path.push([p1, add(p1, mul(ua, r * KAPPA)), sub(p2, mul(ub, r * KAPPA)), p2]);
        }
        at = p2;
    }
    if len(sub(pts[n - 1], at)) > 1e-9 || path.n == 0 {
        path.push(line(at, pts[n - 1]));
    }
    path
}

/// The path of an edge of KIND from A to B. PINS are the sides that the user chose (see
/// `ends`).
pub fn edge_path(a: &Node, b: &Node, kind: EdgeKind, pins: Pins) -> Route {
    if kind != EdgeKind::Step && pins == (None, None) {
        return Route::curve(curve(a, b));
    }
    let (sa, sb) = ends(a, b, pins);
    let ((p0, n0), (p3, n3)) = (anchor(a, sa), anchor(b, sb));
    if kind == EdgeKind::Step { step(p0, n0, p3, n3) } else { Route::curve(curve_between(p0, n0, p3, n3)) }
}

/// The centers of the four link ports of the box X Y W H: right, left, top, bottom.
pub fn ports(x: f64, y: f64, w: f64, h: f64) -> [P; 4] {
    [(x + w, y + h / 2.0), (x, y + h / 2.0), (x + w / 2.0, y), (x + w / 2.0, y + h)]
}

/// True when the point Q is at R or less from a port of the box X Y W H.
pub fn port_at(x: f64, y: f64, w: f64, h: f64, q: P, r: f64) -> bool {
    ports(x, y, w, h).iter().any(|p| len(sub(q, *p)) <= r)
}

/// Draws the four ports of the box X Y W H: discs of radius R with a ring in the
/// background color BG, in the color C, with the opacity ALPHA.
pub fn draw_ports(cr: &Context, [x, y, w, h]: [f64; 4], r: f64, ring: f64, bg: u32, c: u32, alpha: f64) -> Result<(), cairo::Error> {
    for (sub, color) in [(-ring, bg), (0.0, c)] {
        rgba(cr, color, alpha);
        for p in ports(x, y, w, h) {
            cr.new_sub_path();
            cr.arc(p.0, p.1, r - sub, 0.0, std::f64::consts::TAU);
        }
        cr.fill()?;
    }
    Ok(())
}

/// The edge in creation, and the node under it.
#[derive(Clone, Debug, PartialEq)]
pub struct Link {
    /// The start point and its side.
    pub from: P,
    pub side0: Side,
    /// The end point, and the side of the target that it goes into. None for a free end:
    /// the path uses the side of a point box there that faces the start.
    pub to: P,
    pub side1: Option<Side>,
    pub kind: EdgeKind,
    /// The node near the end, true when it can take the link, and the progress (0 to 1)
    /// of its ring and anchor dot (valid) or of its dim (not valid).
    pub target: Option<String>,
    pub valid: bool,
    pub amount: f64,
    /// True when a valid target shows its ports: a drop on one ends the edge there.
    pub ports: bool,
    /// True when the arrow head is at the start: the end is the source of the edge (the
    /// drag of the source end of an edge).
    pub reverse: bool,
}

impl Link {
    /// The path of the preview, as the path of an edge of its kind.
    pub fn path(&self) -> Route {
        let n0 = self.side0.normal();
        let s1 = self.side1.unwrap_or_else(|| facing(self.from, self.side0, self.to.0, self.to.1, 0.0, 0.0));
        let n3 = s1.normal();
        if self.kind == EdgeKind::Step {
            return step(self.from, n0, self.to, n3);
        }
        let mut c = curve_between(self.from, n0, self.to, n3);
        if self.side1.is_none() {
            // A free end points at the pointer, as the old overlay line.
            c[2] = self.to;
        }
        Route::curve(c)
    }
}

impl Scene {
    /// Draws the link preview above the nodes, in world coordinates. PX is world units
    /// per logical pixel.
    pub(super) fn draw_link(&mut self, cr: &Context, view: View, px: f64) -> Result<(), cairo::Error> {
        let Some(link) = self.link.clone() else { return Ok(()) };
        let t = self.theme.clone();
        let k = link.amount.clamp(0.0, 1.0);
        let target = link.target.as_deref().and_then(|id| self.node(id)).map(|n| (n.x, n.y, n.w, n.h, n.kind));
        if let Some((x, y, w, h, kind)) = target {
            let z = view.zoom;
            let r = (RADIUS * z).min(w.min(h) * z / 2.0).floor() / z;
            if link.valid && k > 0.0 {
                // A soft glow and a thin ring, then the dot of the anchor.
                let to_px = |v: f64, o: f64| ((v - o) * z).round();
                let b = [to_px(x, view.x), to_px(y, view.y), to_px(x + w, view.x), to_px(y + h, view.y)];
                let world = cr.matrix();
                cr.identity_matrix();
                let frame = self.frame;
                self.halo((r * z).round(), 1)?.draw(cr, b, frame, k)?;
                cr.set_matrix(world);
                let g = RING_GAP_PX * px;
                rounded(cr, x - g, y - g, w + 2.0 * g, h + 2.0 * g, r + g);
                rgba(cr, t.selection, k);
                cr.set_line_width(RING_PX * px);
                cr.stroke()?;
                if link.ports && matches!(kind, NodeKind::Card | NodeKind::Text | NodeKind::Frame) {
                    draw_ports(cr, [x, y, w, h], PORT_PX * px, 1.5 * px, t.background, t.selection, PORTS_ALPHA * k)?;
                }
                if let Some(s) = link.side1 {
                    let back = Node { x, y, w, h, ..Node::empty() };
                    let (p, _) = anchor(&back, s);
                    let dot = PORT_PX * px * (0.4 + 0.6 * k);
                    rgb(cr, t.background);
                    cr.arc(p.0, p.1, dot + 1.5 * px, 0.0, std::f64::consts::TAU);
                    cr.fill()?;
                    rgb(cr, t.selection);
                    cr.arc(p.0, p.1, dot, 0.0, std::f64::consts::TAU);
                    cr.fill()?;
                }
            } else if !link.valid {
                rounded(cr, x, y, w, h, r);
                rgba(cr, t.background, DIM_ALPHA * k);
                cr.fill()?;
            }
        }
        let path = if link.reverse { link.path().reversed() } else { link.path() };
        let chord = len(sub(path.end(), path.start()));
        if chord < 0.5 * px {
            return Ok(());
        }
        // The head gets smaller on a short line, so that a line that goes back to its
        // port ends as a point.
        let head = (HEAD_PX * px).min(chord / 2.0);
        let head = (link.kind != EdgeKind::Line).then_some(head);
        let color = if link.valid || link.target.is_none() { t.selection } else { mix(t.selection, t.edge, k) };
        rgb(cr, color);
        path.add(cr, head);
        cr.set_line_width(EDGE_PX * px);
        cr.set_line_cap(cairo::LineCap::Round);
        cr.stroke()?;
        cr.set_line_cap(cairo::LineCap::Butt);
        if let Some(len) = head {
            path.add_head(cr, len);
            cr.fill()?;
        }
        Ok(())
    }

    /// The ends of each selected edge that draws, with its ID: the start and the end of its
    /// path, where its grab handles are. PX is world units per logical pixel (the lift of a
    /// node moves the end of its edges).
    pub(super) fn edge_handles(&self, px: f64) -> Vec<(&str, P, P)> {
        if self.selected_edges.is_empty() {
            return Vec::new();
        }
        self.edges
            .iter()
            .filter(|e| self.selected_edges.contains(&e.id))
            .filter_map(|e| {
                let (a, b) = (&self.slots[*self.index.get(&e.from)?], &self.slots[*self.index.get(&e.to)?]);
                let fx = self.edge_fx.get(&e.id).copied().unwrap_or_default();
                if (a.alpha * a.fx.alpha).min(b.alpha * b.fx.alpha) * fx.alpha <= 0.0 {
                    return None;
                }
                let pins = self.edge_sides.get(&e.id).copied().unwrap_or_default();
                let p = edge_path(&lifted(&a.node, a.fx, px), &lifted(&b.node, b.fx, px), e.kind, pins);
                Some((e.id.as_str(), p.start(), p.end()))
            })
            .collect()
    }

    /// Draws the grab handles of the selected edges, above the nodes: a ring in the
    /// selection color on the background color, at each end. PX is world units per logical
    /// pixel.
    pub(super) fn draw_edge_handles(&self, cr: &Context, px: f64) -> Result<(), cairo::Error> {
        let t = &self.theme;
        for (_, p, q) in self.edge_handles(px) {
            for c in [p, q] {
                for (r, color) in [(END_PX + END_HALO_PX, t.background), (END_PX, t.selection), (END_PX - END_RING_PX, t.background)] {
                    rgb(cr, color);
                    cr.arc(c.0, c.1, r * px, 0.0, std::f64::consts::TAU);
                    cr.fill()?;
                }
            }
        }
        Ok(())
    }

    /// The label box [X Y W H] of edge E with its path P, when the labels show. The hit
    /// test uses it.
    pub(super) fn label_box(&self, e: &Edge, p: &Route) -> Option<[f64; 4]> {
        let px = self.pixel_scale / self.zoom;
        if e.label.is_empty() || self.font_px() / px < self.text_min_px {
            return None;
        }
        let l = self.labels.get(&e.label)?;
        let r = l.extents().1;
        let (lw, lh) = (units(r.width()), units(r.height()));
        let (mx, my) = p.middle();
        Some([mx - lw / 2.0 - 6.0, my - lh / 2.0 - 2.0, lw + 12.0, lh + 4.0])
    }
}

/// Strokes the `flow` edges of G in the `pulse` style: a solid track in COLOR (the
/// coverage MASK), then short pulses in PULSE that go from the source to the target with
/// the board clock TIME. PX is world units per logical pixel.
pub(super) fn pulse_group(cr: &Context, mask: &mut Mask, g: &[&Visible], color: u32, pulse: u32, alpha: f64, px: f64, time: f64) -> Result<(), cairo::Error> {
    let sel = g[0].sel;
    let head = HEAD_PX * px * if sel { 1.15 } else { 1.0 };
    let width = (if sel { EDGE_SEL_PX } else { EDGE_PX }) * px;
    let m = cr.matrix();
    for v in g {
        v.p.cut_end(head * 0.7).to_mask(mask, &m, width * m.xx() / 2.0);
    }
    let f = |c: u32, s: u32| ((c >> s) & 0xff) as f64 / 255.0;
    mask.paint(cr, (f(color, 16), f(color, 8), f(color, 0), alpha * 0.3))?;
    for v in g {
        v.p.add_head(cr, head);
    }
    rgba(cr, color, alpha);
    cr.fill()?;
    // Only the short pulses go to Cairo: a dash pattern on the full paths costs much more.
    let phase = (time * PULSE_SPEED_PX * px).rem_euclid(PULSE_PERIOD_PX * px);
    for v in g {
        v.p.cut_end(head * 0.7).add_pulses(cr, phase, PULSE_PERIOD_PX * px, PULSE_PX * px);
    }
    cr.set_line_cap(cairo::LineCap::Round);
    rgba(cr, pulse, alpha);
    cr.set_line_width(PULSE_W_PX * px);
    cr.stroke()?;
    cr.set_line_cap(cairo::LineCap::Butt);
    Ok(())
}

/// The anchor point of side S of node N.
pub fn anchor_of(n: &Node, s: Side) -> P {
    anchor(n, s).0
}

#[cfg(test)]
mod tests {
    use super::*;

    fn node(id: &str, x: f64, y: f64) -> Node {
        Node { id: id.into(), x, y, w: 100.0, h: 50.0, title: "T".into(), ..Node::empty() }
    }

    fn edge(id: &str, from: &str, to: &str, kind: EdgeKind) -> Edge {
        Edge { id: id.into(), from: from.into(), to: to.into(), label: String::new(), kind }
    }

    fn render(s: &mut Scene, w: i32, h: i32, view: View) -> Vec<u32> {
        let mut px = vec![0u32; (w * h) as usize];
        unsafe { s.render(px.as_mut_ptr(), w, h, view) }.unwrap();
        px
    }

    fn near(a: P, b: P) -> bool {
        len(sub(a, b)) < 1e-6
    }

    fn unit(a: P) -> P {
        mul(a, 1.0 / len(a))
    }

    /// The path is continuous and smooth, each part is straight on an axis or a corner of
    /// a radius of STEP_RADIUS or less. Return the corner radii.
    fn check_step(p: &Route) -> Vec<f64> {
        let mut radii = Vec::new();
        for w in p.segs().windows(2) {
            assert!(near(w[0][3], w[1][0]), "continuous");
            assert!(near(unit(sub(w[0][3], w[0][2])), unit(sub(w[1][1], w[1][0]))), "smooth");
        }
        for c in p.segs() {
            let d = sub(c[3], c[0]);
            if d.0.abs() < 1e-9 || d.1.abs() < 1e-9 {
                assert!(near(c[1], add(c[0], mul(d, 1.0 / 3.0))), "a straight part is a line");
            } else {
                assert!((d.0.abs() - d.1.abs()).abs() < 1e-9, "a corner is a quarter circle");
                assert!(d.0.abs() <= STEP_RADIUS + 1e-9);
                radii.push(d.0.abs());
            }
        }
        radii
    }

    #[test]
    fn step_paths_leave_and_enter_perpendicular() {
        let a = node("a", 0.0, 0.0);
        // B at the right, the left, below and above A.
        for (b, sa, sb) in [
            (node("b", 300.0, 120.0), Side::Right, Side::Left),
            (node("b", -300.0, -120.0), Side::Left, Side::Right),
            (node("b", 60.0, 250.0), Side::Bottom, Side::Top),
            (node("b", -60.0, -250.0), Side::Top, Side::Bottom),
        ] {
            assert_eq!(ends(&a, &b, (None, None)), (sa, sb));
            let p = edge_path(&a, &b, EdgeKind::Step, (None, None));
            assert!(near(p.start(), anchor(&a, sa).0) && near(p.end(), anchor(&b, sb).0));
            let first = p.segs()[0];
            let last = p.segs()[p.segs().len() - 1];
            assert!(near(unit(sub(first[1], first[0])), sa.normal()), "out of A along its normal");
            assert!(near(unit(sub(last[3], last[2])), mul(sb.normal(), -1.0)), "into B against its normal");
            let radii = check_step(&p);
            assert_eq!(radii.len(), 2, "two rounded corners");
            assert!(radii.iter().all(|r| (r - STEP_RADIUS).abs() < 1e-9));
        }
        // On one line: a straight path with no corner.
        let p = edge_path(&a, &node("b", 300.0, 0.0), EdgeKind::Step, (None, None));
        assert_eq!(p.segs().len(), 1);
        // A short side step makes smaller corners.
        let radii = check_step(&edge_path(&a, &node("b", 300.0, 8.0), EdgeKind::Step, (None, None)));
        assert!(radii.iter().all(|r| (r - 4.0).abs() < 1e-9), "{radii:?}");
    }

    #[test]
    fn step_with_a_chosen_source_side() {
        let (a, b) = (node("a", 0.0, 0.0), node("b", 300.0, 0.0));
        // From the top of A to B at the right: up, right, down into the left side of B.
        assert_eq!(ends(&a, &b, (Some(Side::Top), None)), (Side::Top, Side::Left));
        let p = edge_path(&a, &b, EdgeKind::Step, (Some(Side::Top), None));
        check_step(&p);
        assert!(near(p.start(), (50.0, 0.0)) && near(p.end(), (300.0, 25.0)));
        let [_, y0, _, _] = p.bbox();
        assert!((y0 + STEP_OFFSET).abs() < 1e-9, "it goes up first");
        // From the right side to B at the right: the facing side, as with no choice.
        assert_eq!(ends(&a, &b, (Some(Side::Right), None)), (Side::Right, Side::Left));
        // A curve from a chosen side leaves along its normal.
        let c = edge_path(&a, &b, EdgeKind::Arrow, (Some(Side::Bottom), None));
        let s = c.segs()[0];
        assert!(near(s[0], (50.0, 50.0)) && s[1].0 == 50.0 && s[1].1 > 50.0);
        // The same sides: the old curve, point for point.
        let old = curve(&a, &b);
        assert_eq!(edge_path(&a, &b, EdgeKind::Arrow, (None, None)).segs(), &[old]);
    }

    #[test]
    fn chosen_target_side_and_both_sides() {
        let (a, b, c) = (node("a", 0.0, 0.0), node("b", 300.0, 0.0), node("c", 0.0, 200.0));
        // Into the top of B at the right: A leaves by its side that faces the top anchor.
        assert_eq!(ends(&a, &b, (None, Some(Side::Top))), (Side::Right, Side::Top));
        // Into the left side of B: the facing sides, as with no choice.
        assert_eq!(ends(&a, &b, (None, Some(Side::Left))), (Side::Right, Side::Left));
        // Into the bottom of C below A: A leaves by a side across, toward the anchor.
        assert_eq!(ends(&a, &c, (None, Some(Side::Bottom))), (Side::Left, Side::Bottom));
        // A curve into a chosen side comes in against its normal.
        let p = edge_path(&a, &b, EdgeKind::Arrow, (None, Some(Side::Top)));
        let s = p.segs()[0];
        assert!(near(s[0], (100.0, 25.0)) && near(s[3], (350.0, 0.0)));
        assert!(s[2].0 == 350.0 && s[2].1 < 0.0);
        // Both sides stay as they are, also when they face away.
        assert_eq!(ends(&a, &b, (Some(Side::Top), Some(Side::Bottom))), (Side::Top, Side::Bottom));
        assert_eq!(ends(&a, &b, (Some(Side::Left), Some(Side::Right))), (Side::Left, Side::Right));
        let p = edge_path(&a, &b, EdgeKind::Step, (Some(Side::Top), Some(Side::Bottom)));
        check_step(&p);
        assert!(near(p.start(), (50.0, 0.0)) && near(p.end(), (350.0, 50.0)));
        let [_, y0, _, y1] = p.bbox();
        assert!((y0 + STEP_OFFSET).abs() < 1e-9 && (y1 - 50.0 - STEP_OFFSET).abs() < 1e-9, "up out of A, up into B");
    }

    #[test]
    fn step_hit_and_label_follow_the_path() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 300.0, 200.0));
        s.put_edge(edge("e", "a", "b", EdgeKind::Step));
        // The step crosses at x = 200, from y = 25 to y = 225.
        assert_eq!(s.hit(200.0, 125.0, 3.0), Some(("edge", "e".into(), "")));
        // The point at the middle of a Bezier curve between the same anchors is not on the step.
        let mid = bezier(&curve(s.node("a").unwrap(), s.node("b").unwrap()), 0.3);
        assert_eq!(s.hit(mid.0, mid.1, 3.0), None);
        let p = edge_path(s.node("a").unwrap(), s.node("b").unwrap(), EdgeKind::Step, (None, None));
        let m = p.middle();
        assert!(p.distance(m, 1.0).unwrap() < 0.01, "the label point is on the path");
        assert!(near(m, (200.0, 125.0)), "{m:?}");
        // The drawn path has pixels on the vertical part and an arrow head at B.
        let px = render(&mut s, 420, 280, View { x: 0.0, y: 0.0, zoom: 1.0 });
        let at = |x: usize, y: usize| px[y * 420 + x];
        assert_ne!(at(200, 125), 0xfff6f7f9);
        assert_ne!(at(296, 225), 0xfff6f7f9);
        // A label on the step: its box is hit, also away from the line.
        s.put_edge(Edge { label: "a long label".into(), ..edge("e", "a", "b", EdgeKind::Step) });
        render(&mut s, 420, 280, View { x: 0.0, y: 0.0, zoom: 1.0 });
        let [lx, ly, lw, _] = s.label_box(&s.edges[0], &p).unwrap();
        assert!(lx < 170.0 && lx + lw > 230.0 && ly < 125.0);
        assert_eq!(s.hit(lx + 3.0, 125.0, 1.0), Some(("edge", "e".into(), "")));
        assert_eq!(EdgeKind::parse("step"), EdgeKind::Step);
        // The drawn length of lot v1 follows the step path: half of it ends at its middle.
        let half = p.part(0.5);
        assert!(near(half.start(), p.start()));
        assert!(len(sub(half.end(), m)) < 0.5, "{:?} {m:?}", half.end());
        assert!(near(p.part(1.0).end(), p.end()));
        check_step(&half);
    }

    #[test]
    fn four_ports_on_a_selected_node() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        let ids = |v: &[&str]| v.iter().map(|s| s.to_string()).collect();
        s.set_selection(ids(&["a"]), HashSet::new());
        render(&mut s, 200, 100, View { x: -20.0, y: -20.0, zoom: 1.0 });
        for (x, y) in [(100.0, 25.0), (0.0, 25.0), (50.0, 0.0), (50.0, 50.0)] {
            assert_eq!(s.hit(x + 1.0, y - 1.0, 0.0), Some(("node", "a".into(), "port")), "{x} {y}");
        }
        assert_eq!(s.hit(25.0, 25.0, 0.0), Some(("node", "a".into(), "body")));
        assert_eq!(s.hit(100.0, 50.0, 0.0), Some(("node", "a".into(), "resize")));
        // A port that is not selected is not hit.
        s.set_selection(HashSet::new(), HashSet::new());
        assert_eq!(s.hit(0.0, 25.0, 0.0), Some(("node", "a".into(), "body")));
        assert_eq!(s.hit(-4.0, 25.0, 0.0), None);
    }

    #[test]
    fn grab_handles_at_the_ends_of_a_selected_edge() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 300.0, 0.0));
        s.put_edge(edge("e", "a", "b", EdgeKind::Arrow));
        let ids = |v: &[&str]| v.iter().map(|s| s.to_string()).collect();
        let view = View { x: -20.0, y: -20.0, zoom: 1.0 };
        let at = |px: &[u32], x: f64, y: f64| px[(y + 20.0) as usize * 460 + (x + 20.0) as usize];
        render(&mut s, 460, 100, view);
        // An edge that is not selected has no handle.
        assert_eq!(s.hit(99.0, 25.0, 0.0), Some(("node", "a".into(), "body")));
        s.set_selection(HashSet::new(), ids(&["e"]));
        let sel = render(&mut s, 460, 100, view);
        // The handles are above the nodes, the rest of the edge as before.
        assert_eq!(s.hit(99.0, 25.0, 0.0), Some(("edge", "e".into(), "from")));
        assert_eq!(s.hit(303.0, 27.0, 0.0), Some(("edge", "e".into(), "to")));
        assert_eq!(s.hit(200.0, 25.0, 0.0), Some(("edge", "e".into(), "")));
        assert_eq!(s.hit(310.0, 25.0, 0.0), Some(("node", "b".into(), "body")));
        // A ring in the selection color, the background color in its middle.
        assert_eq!(at(&sel, 104.0, 25.0), 0xff2563eb);
        assert_eq!(at(&sel, 100.0, 25.0), at(&sel, 200.0, 45.0));
        // The handle follows a chosen side.
        s.edge_sides.insert("e".into(), (None, Some(Side::Top)));
        assert_eq!(s.hit(350.0, 1.0, 0.0), Some(("edge", "e".into(), "to")));
        // An edge that does not draw has no handle.
        s.set_edge_fx("e", "alpha", 0.0).unwrap();
        assert_eq!(s.hit(99.0, 25.0, 0.0), Some(("node", "a".into(), "body")));
        assert_eq!(s.hit(350.0, 1.0, 0.0), Some(("node", "b".into(), "body")));
    }

    #[test]
    fn pulse_moves_with_the_clock_only() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 400.0, 0.0));
        s.put_edge(edge("e", "a", "b", EdgeKind::Flow));
        let view = View { x: 0.0, y: 0.0, zoom: 1.0 };
        let dashes = render(&mut s, 520, 60, view);
        s.flow_pulse = true;
        let first = render(&mut s, 520, 60, view);
        assert_ne!(first, dashes, "the pulse is not the dashes");
        assert_eq!(render(&mut s, 520, 60, view), first, "no clock change: the same frame");
        s.time = 0.1;
        let later = render(&mut s, 520, 60, view);
        assert_ne!(later, first, "the pulse moves");
        // The pulse is in the selection color, and it moves from A to B.
        let sel = |px: &[u32]| (200..400).filter(|&x| px[25 * 520 + x] == 0xff2563eb).collect::<Vec<_>>();
        let (a, b) = (sel(&first), sel(&later));
        assert!(!a.is_empty() && !b.is_empty());
        // 0.1 s at 130 pixels per second: 13 pixels toward B, the same length.
        assert!((b[0] as i64 - a[0] as i64 - 13).abs() <= 1 && (b.len() as i64 - a.len() as i64).abs() <= 1, "{a:?} {b:?}");
        s.time = 0.0;
        assert_eq!(render(&mut s, 520, 60, view), first);
    }

    #[test]
    fn link_preview_ring_dot_and_dim() {
        let mut s = Scene::default();
        s.put_node(node("a", 0.0, 0.0));
        s.put_node(node("b", 300.0, 0.0));
        let view = View { x: -20.0, y: -20.0, zoom: 1.0 };
        let plain = render(&mut s, 460, 100, view);
        let at = |px: &[u32], x: f64, y: f64| px[(y + 20.0) as usize * 460 + (x + 20.0) as usize];
        let mut link = Link {
            from: (100.0, 25.0), side0: Side::Right, to: (300.0, 25.0), side1: Some(Side::Left),
            kind: EdgeKind::Arrow, target: Some("b".into()), valid: true, amount: 1.0, ports: false, reverse: false,
        };
        s.link = Some(link.clone());
        let valid = render(&mut s, 460, 100, view);
        // The line, the ring outside B, the anchor dot on its left side.
        let blue = |c: u32| (c & 0xff) > 0xd0 && (c >> 16 & 0xff) < 0x60;
        assert!(blue(at(&valid, 200.0, 25.0)));
        assert_ne!(at(&valid, 350.0, -3.0), at(&plain, 350.0, -3.0), "ring");
        assert_eq!(at(&valid, 300.0, 22.0), 0xff2563eb, "dot");
        // With the ports: a pale disc on the top of B, the dot stays.
        s.link = Some(Link { ports: true, ..link.clone() });
        let ports = render(&mut s, 460, 100, view);
        assert_eq!(at(&valid, 350.0, 2.0), at(&plain, 350.0, 2.0));
        assert_ne!(at(&ports, 350.0, 2.0), at(&plain, 350.0, 2.0), "port");
        assert_ne!(at(&ports, 350.0, 2.0), 0xff2563eb, "half opacity");
        assert_eq!(at(&ports, 300.0, 22.0), 0xff2563eb, "dot");
        // Not valid: no ring, no dot, a dim on B, and a muted line.
        link.valid = false;
        link.side1 = None;
        link.to = (320.0, 25.0);
        s.link = Some(link.clone());
        let dim = render(&mut s, 460, 100, view);
        assert_eq!(at(&dim, 350.0, -3.0), at(&plain, 350.0, -3.0));
        assert_ne!(at(&dim, 350.0, 40.0), at(&plain, 350.0, 40.0));
        assert!(!blue(at(&dim, 200.0, 25.0)) && at(&dim, 200.0, 25.0) != at(&plain, 200.0, 25.0));
        // Reversed: the same line with the head at the start.
        s.link = Some(Link { reverse: true, ..link.clone() });
        assert_ne!(render(&mut s, 460, 100, view), dim);
        let p = Link { reverse: true, ..link.clone() }.path();
        let r = p.reversed();
        assert!(near(r.start(), p.end()) && near(r.end(), p.start()));
        let st = step((0.0, 0.0), (1.0, 0.0), (200.0, 80.0), (-1.0, 0.0));
        assert!(st.segs().len() > 1 && st.reversed().reversed().segs() == st.segs());
        assert!(near(st.reversed().segs()[0][0], (200.0, 80.0)));
        // A line that went back to its port draws nothing.
        s.link = Some(Link { to: (100.0, 25.0), target: None, ..link });
        assert_eq!(render(&mut s, 460, 100, view), plain);
        s.link = None;
        assert_eq!(render(&mut s, 460, 100, view), plain);
    }
}
