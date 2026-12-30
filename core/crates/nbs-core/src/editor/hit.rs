//! Hit-testing annotations. Stroked shapes are hit on their stroke; filled
//! shapes, rect-based effects, text and counters anywhere inside.

use crate::document::{Annotation, Shape, metrics};
use crate::geometry::{Point, Rect, curve_points};

/// True when `p` hits `a`. `bounds` is its measured bounds; `tolerance` is
/// in image pixels.
pub(crate) fn hits(a: &Annotation, bounds: Rect, p: Point, scale: f32, tolerance: f32) -> bool {
    let half = metrics::stroke_px(&a.style, scale) / 2.0;
    let reach = half + tolerance;
    match &a.shape {
        Shape::Line { from, to } => segment_distance(p, *from, *to) <= reach,
        Shape::Arrow { from, to, via } => {
            let reach = metrics::arrow_reach_px(&a.style, scale) + tolerance;
            match via {
                Some(via) => curve_points(*from, *via, *to)
                    .windows(2)
                    .any(|w| segment_distance(p, w[0], w[1]) <= reach),
                None => segment_distance(p, *from, *to) <= reach,
            }
        }
        Shape::Pencil { points } => along(points, p, reach),
        Shape::Marker { points } => {
            let half = metrics::marker_px(&a.style, scale) / 2.0;
            along(points, p, half + tolerance)
        }
        Shape::Rectangle { rect } => {
            let r = rect.normalised();
            if a.style.filled {
                r.inset(-tolerance).contains(p)
            } else {
                r.inset(-reach).contains(p) && !inner(r, reach).is_some_and(|i| i.contains(p))
            }
        }
        Shape::Ellipse { rect } => {
            let r = rect.normalised();
            let c = r.center();
            let (rx, ry) = (r.w / 2.0, r.h / 2.0);
            if a.style.filled {
                let (ax, ay) = (rx + tolerance, ry + tolerance);
                let (dx, dy) = ((p.x - c.x) / ax, (p.y - c.y) / ay);
                dx * dx + dy * dy <= 1.0
            } else {
                ellipse_distance(p, c, rx, ry) <= reach
            }
        }
        Shape::Highlighter { .. }
        | Shape::Blur { .. }
        | Shape::Pixelate { .. }
        | Shape::BlackOut { .. }
        | Shape::Spotlight { .. }
        | Shape::Image { .. }
        | Shape::Text { .. } => bounds.inset(-tolerance).contains(p),
        Shape::Counter { center, .. } => {
            // A circle, or a capsule for a long label.
            let r = bounds.h / 2.0;
            let half_length = (bounds.w / 2.0 - r).max(0.0);
            let ends = (
                Point::new(center.x - half_length, center.y),
                Point::new(center.x + half_length, center.y),
            );
            segment_distance(p, ends.0, ends.1) <= r + tolerance
        }
    }
}

/// Whether `p` is within `reach` of a freehand stroke.
fn along(points: &[Point], p: Point, reach: f32) -> bool {
    match points {
        [] => false,
        [only] => only.distance(p) <= reach,
        _ => points
            .windows(2)
            .any(|w| segment_distance(p, w[0], w[1]) <= reach),
    }
}

/// The rectangle strictly inside a stroke band, if any is left.
fn inner(r: Rect, d: f32) -> Option<Rect> {
    let i = r.inset(d);
    (i.w > 0.0 && i.h > 0.0).then_some(i)
}

pub(crate) fn segment_distance(p: Point, a: Point, b: Point) -> f32 {
    let (vx, vy) = (b.x - a.x, b.y - a.y);
    let len2 = vx * vx + vy * vy;
    if len2 <= f32::EPSILON {
        return p.distance(a);
    }
    let t = (((p.x - a.x) * vx + (p.y - a.y) * vy) / len2).clamp(0.0, 1.0);
    p.distance(Point::new(a.x + t * vx, a.y + t * vy))
}

/// An approximation of the distance from `p` to an ellipse's outline: the
/// radial error scaled by the radius along that direction.
fn ellipse_distance(p: Point, c: Point, rx: f32, ry: f32) -> f32 {
    let (dx, dy) = (p.x - c.x, p.y - c.y);
    if rx <= f32::EPSILON || ry <= f32::EPSILON {
        return segment_distance(
            p,
            Point::new(c.x - rx, c.y - ry),
            Point::new(c.x + rx, c.y + ry),
        );
    }
    let d = dx.hypot(dy);
    if d <= f32::EPSILON {
        return rx.min(ry);
    }
    let k = ((dx / rx).powi(2) + (dy / ry).powi(2)).sqrt();
    // The outline point along the ray from the centre through p.
    let along = d / k;
    (d - along).abs()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::document::Style;

    fn ann(shape: Shape, filled: bool) -> Annotation {
        Annotation {
            id: 1,
            shape,
            style: Style {
                filled,
                ..Style::default()
            },
        }
    }

    #[test]
    fn ellipse_outline_is_hit_and_its_centre_is_not() {
        let a = ann(
            Shape::Ellipse {
                rect: Rect::new(0., 0., 200., 100.),
            },
            false,
        );
        let b = Rect::new(0., 0., 200., 100.);
        assert!(hits(&a, b, Point::new(200., 50.), 1.0, 6.0));
        assert!(hits(&a, b, Point::new(100., 2.), 1.0, 6.0));
        assert!(!hits(&a, b, Point::new(100., 50.), 1.0, 6.0));
        let f = ann(
            Shape::Ellipse {
                rect: Rect::new(0., 0., 200., 100.),
            },
            true,
        );
        assert!(hits(&f, b, Point::new(100., 50.), 1.0, 6.0));
        assert!(!hits(&f, b, Point::new(5., 5.), 1.0, 6.0));
    }

    #[test]
    fn pencil_is_hit_along_its_segments() {
        let a = ann(
            Shape::Pencil {
                points: vec![
                    Point::new(0., 0.),
                    Point::new(100., 0.),
                    Point::new(100., 100.),
                ],
            },
            false,
        );
        let b = Rect::new(0., 0., 100., 100.);
        assert!(hits(&a, b, Point::new(50., 4.), 1.0, 6.0));
        assert!(hits(&a, b, Point::new(96., 60.), 1.0, 6.0));
        assert!(!hits(&a, b, Point::new(40., 60.), 1.0, 6.0));
    }
}
