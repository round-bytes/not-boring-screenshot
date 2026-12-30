//! Arrows, lines, rectangles, ellipses and pencil strokes.

use tiny_skia::{
    FillRule, LineCap, LineJoin, Paint, Path, PathBuilder, PixmapMut, Stroke, Transform,
};

use super::composite::with_shadow;
use super::{Frame, RenderOptions};
use crate::document::{Annotation, ArrowStyle, Color, Shape, metrics};
use crate::geometry::{Point, Rect, curve_points};

/// Corner radius of rectangles, in points.
const RECT_CORNER_RADIUS: f32 = 2.0;

pub(crate) fn paint(color: Color) -> Paint<'static> {
    let mut paint = Paint::default();
    paint.set_color_rgba8(color.r, color.g, color.b, color.a);
    paint.anti_alias = true;
    paint
}

pub(crate) fn round_stroke(width: f32) -> Stroke {
    Stroke {
        width,
        line_cap: LineCap::Round,
        line_join: LineJoin::Round,
        ..Stroke::default()
    }
}

/// Draws one vector annotation, with its shadow when the options say so.
/// `bounds` is its geometric bounds in image pixels.
pub(crate) fn draw_vector(
    out: &mut PixmapMut,
    frame: &Frame,
    a: &Annotation,
    bounds: Rect,
    options: RenderOptions,
) {
    let scale = frame.scale;
    let shadow = options.object_shadow;
    let style = a.style;
    let stroke_px = metrics::stroke_px(&style, scale);
    let paint = paint(style.color);
    let stroke = round_stroke(stroke_px);

    let device = frame.device_rect(bounds);
    match &a.shape {
        Shape::Arrow { from, to, via } => match style.arrow_style {
            ArrowStyle::Tapered | ArrowStyle::Fancy => {
                let arrow = metrics::tapered_arrow_px(&style, scale);
                let Some((body, join)) = tapered_arrow(*from, *to, arrow) else {
                    return;
                };
                with_shadow(out, frame, device, shadow, |layer, t| {
                    layer.fill_path(&body, &paint, FillRule::Winding, t, None);
                    if join > 0.0 {
                        layer.stroke_path(&body, &paint, &round_stroke(join), t, None);
                    }
                });
            }
            ArrowStyle::Curved | ArrowStyle::Double => {
                let (line, barb) = metrics::open_arrow_px(&style, scale);
                let points = match via {
                    Some(via) => curve_points(*from, *via, *to),
                    None => vec![*from, *to],
                };
                let double = style.arrow_style == ArrowStyle::Double;
                let Some(path) = open_arrow(&points, barb, double) else {
                    return;
                };
                with_shadow(out, frame, device, shadow, |layer, t| {
                    layer.stroke_path(&path, &paint, &round_stroke(line), t, None);
                });
            }
            ArrowStyle::Straight => {
                let (head_len, head_w) = metrics::arrow_head_px(&style, scale);
                let Some((shaft, head)) = arrow_paths(*from, *to, head_len, head_w) else {
                    return;
                };
                with_shadow(out, frame, device, shadow, |layer, t| {
                    if let Some(shaft) = &shaft {
                        layer.stroke_path(shaft, &paint, &stroke, t, None);
                    }
                    layer.fill_path(&head, &paint, FillRule::Winding, t, None);
                });
            }
        },
        Shape::Line { from, to } => {
            let Some(path) = line_path(*from, *to) else {
                return;
            };
            with_shadow(out, frame, device, shadow, |layer, t| {
                layer.stroke_path(&path, &paint, &stroke, t, None)
            });
        }
        Shape::Rectangle { rect } => {
            let Some(path) = rounded_rect(rect.normalised(), RECT_CORNER_RADIUS * scale) else {
                return;
            };
            fill_or_stroke(
                out,
                frame,
                device,
                &path,
                &paint,
                &stroke,
                style.filled,
                shadow,
            );
        }
        Shape::Ellipse { rect } => {
            let r = rect.normalised();
            let Some(oval) = tiny_skia::Rect::from_xywh(r.x, r.y, r.w, r.h) else {
                return;
            };
            let Some(path) = PathBuilder::from_oval(oval) else {
                return;
            };
            fill_or_stroke(
                out,
                frame,
                device,
                &path,
                &paint,
                &stroke,
                style.filled,
                shadow,
            );
        }
        Shape::Pencil { points } => {
            let path = if options.smooth_pencil {
                catmull_rom(points)
            } else {
                polyline(points)
            };
            let Some(path) = path else { return };
            with_shadow(out, frame, device, shadow, |layer, t| {
                layer.stroke_path(&path, &paint, &stroke, t, None)
            });
        }
        _ => {}
    }
}

#[allow(clippy::too_many_arguments)]
fn fill_or_stroke(
    out: &mut PixmapMut,
    frame: &Frame,
    device: Rect,
    path: &Path,
    paint: &Paint,
    stroke: &Stroke,
    filled: bool,
    shadow: bool,
) {
    with_shadow(out, frame, device, shadow, |layer, t: Transform| {
        if filled {
            layer.fill_path(path, paint, FillRule::Winding, t, None);
        } else {
            layer.stroke_path(path, paint, stroke, t, None);
        }
    });
}

fn finite(p: Point) -> bool {
    p.x.is_finite() && p.y.is_finite()
}

fn line_path(from: Point, to: Point) -> Option<Path> {
    if !finite(from) || !finite(to) {
        return None;
    }
    let mut pb = PathBuilder::new();
    pb.move_to(from.x, from.y);
    pb.line_to(to.x, to.y);
    pb.finish()
}

/// The shaft (None when the arrow is shorter than its head) and the head: a
/// filled isosceles triangle with its tip at `to`.
pub(crate) fn arrow_paths(
    from: Point,
    to: Point,
    head_len: f32,
    head_w: f32,
) -> Option<(Option<Path>, Path)> {
    if !finite(from) || !finite(to) {
        return None;
    }
    let len = from.distance(to);
    if !(len > 0.0) {
        return None;
    }
    let (ux, uy) = ((to.x - from.x) / len, (to.y - from.y) / len);
    let base = Point::new(to.x - ux * head_len, to.y - uy * head_len);
    let (nx, ny) = (-uy * head_w / 2.0, ux * head_w / 2.0);
    let mut pb = PathBuilder::new();
    pb.move_to(to.x, to.y);
    pb.line_to(base.x + nx, base.y + ny);
    pb.line_to(base.x - nx, base.y - ny);
    pb.close();
    let head = pb.finish()?;
    let shaft = if len > head_len {
        line_path(from, base)
    } else {
        None
    };
    Some((shaft, head))
}

/// A standard or fancy arrow as one closed outline, and the stroke that
/// rounds its corners. A short arrow keeps its proportions by shrinking.
fn tapered_arrow(from: Point, to: Point, arrow: metrics::TaperedArrow) -> Option<(Path, f32)> {
    if !finite(from) || !finite(to) {
        return None;
    }
    let len = from.distance(to);
    if !(len > 0.0) {
        return None;
    }
    let k = (len / (1.5 * arrow.head_length)).min(1.0);
    let (ux, uy) = ((to.x - from.x) / len, (to.y - from.y) / len);
    // A point `back` behind the tip and `out` to the side.
    let at = |back: f32, out: f32| {
        Point::new(
            to.x - (ux * back + uy * out) * k,
            to.y - (uy * back - ux * out) * k,
        )
    };
    let (barb, shaft) = (arrow.head_width / 2.0, arrow.shaft / 2.0);
    let mut pb = PathBuilder::new();
    pb.move_to(from.x, from.y);
    for p in [
        at(arrow.notch, shaft),
        at(arrow.head_length, barb),
        to,
        at(arrow.head_length, -barb),
        at(arrow.notch, -shaft),
    ] {
        pb.line_to(p.x, p.y);
    }
    pb.close();
    Some((pb.finish()?, arrow.join * k))
}

/// The line `points` with an open head at its end, or one at each end:
/// two barbs that go `barb` back and out from the tip. A short arrow's head
/// shrinks to half its length.
fn open_arrow(points: &[Point], barb: f32, double: bool) -> Option<Path> {
    if points.len() < 2 || !points.iter().all(|p| finite(*p)) {
        return None;
    }
    let length: f32 = points.windows(2).map(|w| w[0].distance(w[1])).sum();
    if !(length > 0.0) {
        return None;
    }
    let barb = barb.min(length / 2.0);
    let mut pb = PathBuilder::new();
    pb.move_to(points[0].x, points[0].y);
    for p in &points[1..] {
        pb.line_to(p.x, p.y);
    }
    let mut head = |tip: Point, behind: Point| {
        let len = tip.distance(behind);
        let (ux, uy) = ((tip.x - behind.x) / len, (tip.y - behind.y) / len);
        let end = |side: f32| {
            Point::new(
                tip.x - (ux + uy * side) * barb,
                tip.y - (uy - ux * side) * barb,
            )
        };
        let (a, b) = (end(1.0), end(-1.0));
        pb.move_to(a.x, a.y);
        pb.line_to(tip.x, tip.y);
        pb.line_to(b.x, b.y);
    };
    // Each head points the way the line runs over the head's own length.
    let behind = |mut line: Box<dyn Iterator<Item = &Point>>| {
        let tip = *line.next()?;
        let mut last = tip;
        for p in line {
            last = *p;
            if tip.distance(last) >= barb {
                break;
            }
        }
        (last != tip).then_some((tip, last))
    };
    if let Some((tip, back)) = behind(Box::new(points.iter().rev())) {
        head(tip, back);
    }
    if double && let Some((tip, back)) = behind(Box::new(points.iter())) {
        head(tip, back);
    }
    pb.finish()
}

pub(crate) fn rounded_rect(r: Rect, radius: f32) -> Option<Path> {
    if !r.is_finite() || !(r.w > 0.0) || !(r.h > 0.0) {
        return None;
    }
    let rad = radius.min(r.w / 2.0).min(r.h / 2.0).max(0.0);
    if rad == 0.0 {
        return Some(PathBuilder::from_rect(tiny_skia::Rect::from_xywh(
            r.x, r.y, r.w, r.h,
        )?));
    }
    // Cubic approximation of a quarter circle.
    let k = rad * 0.552_284_8;
    let (x0, y0, x1, y1) = (r.x, r.y, r.right(), r.bottom());
    let mut pb = PathBuilder::new();
    pb.move_to(x0 + rad, y0);
    pb.line_to(x1 - rad, y0);
    pb.cubic_to(x1 - rad + k, y0, x1, y0 + rad - k, x1, y0 + rad);
    pb.line_to(x1, y1 - rad);
    pb.cubic_to(x1, y1 - rad + k, x1 - rad + k, y1, x1 - rad, y1);
    pb.line_to(x0 + rad, y1);
    pb.cubic_to(x0 + rad - k, y1, x0, y1 - rad + k, x0, y1 - rad);
    pb.line_to(x0, y0 + rad);
    pb.cubic_to(x0, y0 + rad - k, x0 + rad - k, y0, x0 + rad, y0);
    pb.close();
    pb.finish()
}

/// A rectangle whose corners (top left, top right, bottom right, bottom left)
/// are square or rounded the way the system rounds: the curve starts further
/// out than a circle's and tightens evenly, by 1.53 times the radius. Where a
/// side is too short for that, the curve nears a quarter circle.
pub(crate) fn smooth_rect(r: Rect, radius: f32, rounded: [bool; 4]) -> Option<Path> {
    const REACH: f32 = 1.528_665;
    // Half of a corner, as (along the edge, away from it) in radii; the
    // other half mirrors it. The circle's is its arc cut at the same places.
    const SMOOTH: [(f32, f32); 5] = [
        (REACH, 0.0),
        (1.088_493, 0.0),
        (0.868_407, 0.0),
        (0.631_494, 0.074_911),
        (0.372_824, 0.169_06),
    ];
    const CIRCLE: [(f32, f32); 5] = [
        (1.0, 0.0),
        (0.870_2, 0.0),
        (0.740_2, 0.025_6),
        (0.620_3, 0.074_911),
        (0.372_8, 0.176_5),
    ];
    let half = r.w.min(r.h) / 2.0;
    let rad = radius.min(half);
    if !(rad > 0.0) || !rounded.contains(&true) {
        return rounded_rect(r, 0.0);
    }
    let t = ((half / rad - 1.0) / (REACH - 1.0)).clamp(0.0, 1.0);
    let p: [(f32, f32); 5] = std::array::from_fn(|i| {
        let mix = |a: f32, b: f32| (a + (b - a) * t) * rad;
        (mix(CIRCLE[i].0, SMOOTH[i].0), mix(CIRCLE[i].1, SMOOTH[i].1))
    });
    let (x0, y0, x1, y1) = (r.x, r.y, r.right(), r.bottom());
    // Each corner, the way in along its edge and the way out, clockwise.
    let corners = [
        ((x0, y0), (0.0, 1.0), (1.0, 0.0)),
        ((x1, y0), (-1.0, 0.0), (0.0, 1.0)),
        ((x1, y1), (0.0, -1.0), (-1.0, 0.0)),
        ((x0, y1), (1.0, 0.0), (0.0, -1.0)),
    ];
    let mut pb = PathBuilder::new();
    for (i, ((cx, cy), a, b)) in corners.into_iter().enumerate() {
        // `u` along the way in, `v` along the way out.
        let at = |u: f32, v: f32| (cx + a.0 * u + b.0 * v, cy + a.1 * u + b.1 * v);
        let (sx, sy) = if rounded[i] {
            at(p[0].0, 0.0)
        } else {
            (cx, cy)
        };
        if i == 0 {
            pb.move_to(sx, sy);
        } else {
            pb.line_to(sx, sy);
        }
        if !rounded[i] {
            continue;
        }
        for [c1, c2, end] in [
            [at(p[1].0, p[1].1), at(p[2].0, p[2].1), at(p[3].0, p[3].1)],
            [at(p[4].0, p[4].1), at(p[4].1, p[4].0), at(p[3].1, p[3].0)],
            [at(p[2].1, p[2].0), at(p[1].1, p[1].0), at(p[0].1, p[0].0)],
        ] {
            pb.cubic_to(c1.0, c1.1, c2.0, c2.1, end.0, end.1);
        }
    }
    pb.close();
    pb.finish()
}

/// Straight segments through every point, as drawn.
pub(crate) fn polyline(points: &[Point]) -> Option<Path> {
    if points.len() < 2 || !points.iter().all(|p| finite(*p)) {
        return None;
    }
    let mut pb = PathBuilder::new();
    pb.move_to(points[0].x, points[0].y);
    for p in &points[1..] {
        pb.line_to(p.x, p.y);
    }
    pb.finish()
}

/// A Catmull-Rom spline through every point, as cubic Béziers. The end
/// points are repeated so the curve starts and ends on them.
pub(crate) fn catmull_rom(points: &[Point]) -> Option<Path> {
    if points.len() < 2 || !points.iter().all(|p| finite(*p)) {
        return None;
    }
    let mut pb = PathBuilder::new();
    pb.move_to(points[0].x, points[0].y);
    let n = points.len();
    for i in 0..n - 1 {
        let p0 = points[i.saturating_sub(1)];
        let p1 = points[i];
        let p2 = points[i + 1];
        let p3 = points[(i + 2).min(n - 1)];
        let c1 = Point::new(p1.x + (p2.x - p0.x) / 6.0, p1.y + (p2.y - p0.y) / 6.0);
        let c2 = Point::new(p2.x - (p3.x - p1.x) / 6.0, p2.y - (p3.y - p1.y) / 6.0);
        pb.cubic_to(c1.x, c1.y, c2.x, c2.y, p2.x, p2.y);
    }
    pb.finish()
}
