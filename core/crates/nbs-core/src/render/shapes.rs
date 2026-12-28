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
        Shape::Arrow { from, to, via } => {
            let (head_len, head_w) = metrics::arrow_head_px(&style, scale);
            match style.arrow_style {
                ArrowStyle::Tapered | ArrowStyle::Curved => {
                    let body = match via {
                        Some(via) => curved_arrow(
                            &curve_points(*from, *via, *to),
                            stroke_px,
                            head_len,
                            head_w,
                        ),
                        None => tapered_arrow(*from, *to, stroke_px, head_len, head_w),
                    };
                    let Some(body) = body else { return };
                    let joins = round_stroke(metrics::TAPER_JOIN * stroke_px);
                    with_shadow(out, frame, device, shadow, |layer, t| {
                        layer.fill_path(&body, &paint, FillRule::Winding, t, None);
                        layer.stroke_path(&body, &paint, &joins, t, None);
                    });
                }
                ArrowStyle::Straight => {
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
                ArrowStyle::Double => {
                    let Some((shaft, heads)) = double_arrow_paths(*from, *to, head_len, head_w)
                    else {
                        return;
                    };
                    with_shadow(out, frame, device, shadow, |layer, t| {
                        if let Some(shaft) = &shaft {
                            layer.stroke_path(shaft, &paint, &stroke, t, None);
                        }
                        for head in &heads {
                            layer.fill_path(head, &paint, FillRule::Winding, t, None);
                        }
                    });
                }
            }
        }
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

/// A filled triangle with its tip at `tip`, pointing along the unit
/// vector `u`.
fn head_path(tip: Point, u: (f32, f32), head_len: f32, head_w: f32) -> Option<Path> {
    let base = Point::new(tip.x - u.0 * head_len, tip.y - u.1 * head_len);
    let (nx, ny) = (-u.1 * head_w / 2.0, u.0 * head_w / 2.0);
    let mut pb = PathBuilder::new();
    pb.move_to(tip.x, tip.y);
    pb.line_to(base.x + nx, base.y + ny);
    pb.line_to(base.x - nx, base.y - ny);
    pb.close();
    pb.finish()
}

/// `Straight` with a head at both ends. When the arrow is shorter than
/// both heads, they shrink to meet in the middle.
fn double_arrow_paths(
    from: Point,
    to: Point,
    head_len: f32,
    head_w: f32,
) -> Option<(Option<Path>, [Path; 2])> {
    if !finite(from) || !finite(to) {
        return None;
    }
    let len = from.distance(to);
    if !(len > 0.0) {
        return None;
    }
    let k = (len / (2.0 * head_len)).min(1.0);
    let (head_len, head_w) = (head_len * k, head_w * k);
    let u = ((to.x - from.x) / len, (to.y - from.y) / len);
    let end = head_path(to, u, head_len, head_w)?;
    let start = head_path(from, (-u.0, -u.1), head_len, head_w)?;
    let shaft = if len > 2.0 * head_len {
        line_path(
            Point::new(from.x + u.0 * head_len, from.y + u.1 * head_len),
            Point::new(to.x - u.0 * head_len, to.y - u.1 * head_len),
        )
    } else {
        None
    };
    Some((shaft, [start, end]))
}

/// The tapered arrow as one closed outline: a shaft `TAPER_TAIL` of the
/// stroke wide at the tail, widening to the full stroke at the head's base,
/// then the head. A short arrow keeps its proportions by shrinking the
/// head.
pub(crate) fn tapered_arrow(
    from: Point,
    to: Point,
    stroke_px: f32,
    head_len: f32,
    head_w: f32,
) -> Option<Path> {
    if !finite(from) || !finite(to) {
        return None;
    }
    let len = from.distance(to);
    if !(len > 0.0) {
        return None;
    }
    let k = (len / (1.5 * head_len)).min(1.0);
    let (head_len, head_w) = (head_len * k, head_w * k);
    let shaft_w = stroke_px.min(head_w * 0.6);
    let tail_w = shaft_w * metrics::TAPER_TAIL;
    let (ux, uy) = ((to.x - from.x) / len, (to.y - from.y) / len);
    let (nx, ny) = (-uy, ux);
    let base = Point::new(to.x - ux * head_len, to.y - uy * head_len);
    let at = |p: Point, half: f32| (p.x + nx * half, p.y + ny * half);
    let mut pb = PathBuilder::new();
    let points = [
        at(from, tail_w / 2.0),
        at(base, shaft_w / 2.0),
        at(base, head_w / 2.0),
        (to.x, to.y),
        at(base, -head_w / 2.0),
        at(base, -shaft_w / 2.0),
        at(from, -tail_w / 2.0),
    ];
    pb.move_to(points[0].0, points[0].1);
    for (x, y) in &points[1..] {
        pb.line_to(*x, *y);
    }
    pb.close();
    pb.finish()
}

/// The tapered arrow along `path`: the same widths as `tapered_arrow`, with
/// the head turned along the end of the curve.
fn curved_arrow(path: &[Point], stroke_px: f32, head_len: f32, head_w: f32) -> Option<Path> {
    if path.len() < 2 || !path.iter().all(|p| finite(*p)) {
        return None;
    }
    let length: f32 = path.windows(2).map(|w| w[0].distance(w[1])).sum();
    if !(length > 0.0) {
        return None;
    }
    let k = (length / (1.5 * head_len)).min(1.0);
    let (head_len, head_w) = (head_len * k, head_w * k);
    let shaft_w = stroke_px.min(head_w * 0.6);
    let tail_w = shaft_w * metrics::TAPER_TAIL;
    let tip = path[path.len() - 1];

    // The shaft: every point short of the head, and the one where it begins.
    let shaft_length = (length - head_len).max(0.0);
    let mut shaft = vec![(path[0], 0.0)];
    let mut walked = 0.0;
    for w in path.windows(2) {
        let step = w[0].distance(w[1]);
        if walked + step >= shaft_length {
            let t = if step > 0.0 {
                (shaft_length - walked) / step
            } else {
                0.0
            };
            shaft.push((
                Point::new(
                    w[0].x + (w[1].x - w[0].x) * t,
                    w[0].y + (w[1].y - w[0].y) * t,
                ),
                shaft_length,
            ));
            break;
        }
        walked += step;
        shaft.push((w[1], walked));
    }
    let base = shaft[shaft.len() - 1].0;
    let normal = |a: Point, b: Point| {
        let len = a.distance(b);
        if len > 0.0 {
            (-(b.y - a.y) / len, (b.x - a.x) / len)
        } else {
            (0.0, 0.0)
        }
    };
    let head_normal = normal(base, tip);
    let (mut left, mut right) = (Vec::new(), Vec::new());
    for (i, &(p, at)) in shaft.iter().enumerate() {
        let (nx, ny) = if i + 1 == shaft.len() {
            head_normal
        } else {
            normal(shaft[i.saturating_sub(1)].0, shaft[i + 1].0)
        };
        let along = if shaft_length > 0.0 {
            at / shaft_length
        } else {
            1.0
        };
        let half = (tail_w + (shaft_w - tail_w) * along) / 2.0;
        left.push((p.x + nx * half, p.y + ny * half));
        right.push((p.x - nx * half, p.y - ny * half));
    }
    let (hx, hy) = (head_normal.0 * head_w / 2.0, head_normal.1 * head_w / 2.0);
    let outline = left
        .into_iter()
        .chain([
            (base.x + hx, base.y + hy),
            (tip.x, tip.y),
            (base.x - hx, base.y - hy),
        ])
        .chain(right.into_iter().rev());
    let mut pb = PathBuilder::new();
    for (i, (x, y)) in outline.enumerate() {
        if i == 0 {
            pb.move_to(x, y)
        } else {
            pb.line_to(x, y)
        }
    }
    pb.close();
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
