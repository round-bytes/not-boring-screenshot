//! Points, sizes and rectangles in image pixels, top-left origin.

use serde::{Deserialize, Serialize};

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct Point {
    pub x: f32,
    pub y: f32,
}

impl Point {
    pub const fn new(x: f32, y: f32) -> Self {
        Self { x, y }
    }

    pub fn distance(self, other: Point) -> f32 {
        (self.x - other.x).hypot(self.y - other.y)
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct Size {
    pub w: f32,
    pub h: f32,
}

impl Size {
    pub const fn new(w: f32, h: f32) -> Self {
        Self { w, h }
    }
}

/// A rectangle. `w` and `h` may be negative while a shape is being dragged;
/// `normalised` turns it into the same area with a non-negative size.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize, Default)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

impl Rect {
    pub const fn new(x: f32, y: f32, w: f32, h: f32) -> Self {
        Self { x, y, w, h }
    }

    /// The rectangle spanned by two corners, in any order.
    pub fn from_points(a: Point, b: Point) -> Self {
        Rect::new(a.x, a.y, b.x - a.x, b.y - a.y).normalised()
    }

    pub fn normalised(self) -> Self {
        let (x, w) = if self.w < 0.0 {
            (self.x + self.w, -self.w)
        } else {
            (self.x, self.w)
        };
        let (y, h) = if self.h < 0.0 {
            (self.y + self.h, -self.h)
        } else {
            (self.y, self.h)
        };
        Rect { x, y, w, h }
    }

    pub fn right(self) -> f32 {
        self.x + self.w
    }

    pub fn bottom(self) -> f32 {
        self.y + self.h
    }

    pub fn center(self) -> Point {
        Point::new(self.x + self.w / 2.0, self.y + self.h / 2.0)
    }

    /// Edges included. Works on a normalised copy.
    pub fn contains(self, p: Point) -> bool {
        let r = self.normalised();
        p.x >= r.x && p.x <= r.right() && p.y >= r.y && p.y <= r.bottom()
    }

    /// The overlap of two rectangles, or None when they do not overlap with
    /// a positive area.
    pub fn intersect(self, other: Rect) -> Option<Rect> {
        let a = self.normalised();
        let b = other.normalised();
        let x0 = a.x.max(b.x);
        let y0 = a.y.max(b.y);
        let x1 = a.right().min(b.right());
        let y1 = a.bottom().min(b.bottom());
        if x1 > x0 && y1 > y0 {
            Some(Rect::new(x0, y0, x1 - x0, y1 - y0))
        } else {
            None
        }
    }

    /// Moves every edge inwards by `d` (outwards when negative).
    pub fn inset(self, d: f32) -> Rect {
        let r = self.normalised();
        Rect::new(r.x + d, r.y + d, r.w - 2.0 * d, r.h - 2.0 * d)
    }

    /// The smallest rectangle containing both.
    pub fn union(self, other: Rect) -> Rect {
        let a = self.normalised();
        let b = other.normalised();
        let x0 = a.x.min(b.x);
        let y0 = a.y.min(b.y);
        let x1 = a.right().max(b.right());
        let y1 = a.bottom().max(b.bottom());
        Rect::new(x0, y0, x1 - x0, y1 - y0)
    }

    /// The bounding box of a set of points; None when empty.
    pub fn bounding(points: &[Point]) -> Option<Rect> {
        let first = points.first()?;
        let (mut x0, mut y0, mut x1, mut y1) = (first.x, first.y, first.x, first.y);
        for p in &points[1..] {
            x0 = x0.min(p.x);
            y0 = y0.min(p.y);
            x1 = x1.max(p.x);
            y1 = y1.max(p.y);
        }
        Some(Rect::new(x0, y0, x1 - x0, y1 - y0))
    }

    pub fn translated(self, dx: f32, dy: f32) -> Rect {
        Rect::new(self.x + dx, self.y + dy, self.w, self.h)
    }

    pub fn is_finite(self) -> bool {
        self.x.is_finite() && self.y.is_finite() && self.w.is_finite() && self.h.is_finite()
    }
}

/// Points along a curved arrow: the quadratic Bézier from `from` to `to`
/// that passes through `via` halfway.
pub fn curve_points(from: Point, via: Point, to: Point) -> Vec<Point> {
    let control = Point::new(
        2.0 * via.x - (from.x + to.x) / 2.0,
        2.0 * via.y - (from.y + to.y) / 2.0,
    );
    let length = from.distance(control) + control.distance(to);
    let steps = if length.is_finite() {
        ((length / 6.0) as usize).clamp(24, 128)
    } else {
        24
    };
    (0..=steps)
        .map(|i| {
            let t = i as f32 / steps as f32;
            let (a, b, c) = ((1.0 - t) * (1.0 - t), 2.0 * t * (1.0 - t), t * t);
            Point::new(
                a * from.x + b * control.x + c * to.x,
                a * from.y + b * control.y + c * to.y,
            )
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn rect_normalised_handles_negative_size() {
        assert_eq!(
            Rect {
                x: 10.,
                y: 10.,
                w: -4.,
                h: -6.
            }
            .normalised(),
            Rect {
                x: 6.,
                y: 4.,
                w: 4.,
                h: 6.
            }
        );
    }

    #[test]
    fn rect_contains_intersect_and_inset() {
        let r = Rect::new(0., 0., 10., 10.);
        assert!(r.contains(Point::new(10., 5.)));
        assert!(!r.contains(Point::new(10.1, 5.)));
        assert_eq!(
            r.intersect(Rect::new(5., 5., 10., 10.)),
            Some(Rect::new(5., 5., 5., 5.))
        );
        assert_eq!(r.intersect(Rect::new(10., 0., 5., 5.)), None);
        assert_eq!(r.inset(2.), Rect::new(2., 2., 6., 6.));
        assert_eq!(r.inset(-1.), Rect::new(-1., -1., 12., 12.));
    }
}
