//! Turning and flipping: the oriented capture's pixels, and the same
//! mapping for every coordinate on it, so each annotation stays over the
//! content it was drawn on.
//!
//! The oriented capture is the decoded one turned `quarter_turns` times
//! anticlockwise, then flipped left to right when `flipped`.

use crate::document::Shape;
use crate::geometry::{Point, Rect, Size};

/// One change of orientation, applied to the image as it is now.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Turn {
    /// A quarter turn anticlockwise.
    Left,
    /// Left to right.
    FlipH,
    /// Top to bottom.
    FlipV,
}

/// The orientation after `turn`, from `(quarter_turns, flipped)`.
pub(crate) fn compose(quarter_turns: u8, flipped: bool, turn: Turn) -> (u8, bool) {
    let t = quarter_turns % 4;
    match turn {
        // A turn after a flip is a flip after the opposite turn.
        Turn::Left => ((t + if flipped { 3 } else { 1 }) % 4, flipped),
        Turn::FlipH => (t, !flipped),
        // Top to bottom is left to right after a half turn.
        Turn::FlipV => ((t + 2) % 4, !flipped),
    }
}

/// The changes that take `(quarter_turns, flipped)` back to the decoded
/// orientation, in order.
pub(crate) fn undoing(quarter_turns: u8, flipped: bool) -> Vec<Turn> {
    let mut turns = Vec::new();
    if flipped {
        turns.push(Turn::FlipH);
    }
    for _ in 0..(4 - quarter_turns % 4) % 4 {
        turns.push(Turn::Left);
    }
    turns
}

/// The image's size after `turn`.
pub(crate) fn turned_size(turn: Turn, size: Size) -> Size {
    match turn {
        Turn::Left => Size::new(size.h, size.w),
        Turn::FlipH | Turn::FlipV => size,
    }
}

/// Where a point on a `size` image goes.
pub(crate) fn point(turn: Turn, size: Size, p: Point) -> Point {
    match turn {
        Turn::Left => Point::new(p.y, size.w - p.x),
        Turn::FlipH => Point::new(size.w - p.x, p.y),
        Turn::FlipV => Point::new(p.x, size.h - p.y),
    }
}

/// Where a rectangle goes, normalised.
pub(crate) fn rect(turn: Turn, size: Size, r: Rect) -> Rect {
    let r = r.normalised();
    let a = point(turn, size, Point::new(r.x, r.y));
    let b = point(turn, size, Point::new(r.right(), r.bottom()));
    Rect::from_points(a, b)
}

/// Moves a shape with the image. Text and counters keep reading upright:
/// a text's box moves so its centre, `text_center`, lands where the content
/// under it went.
pub(crate) fn shape(turn: Turn, size: Size, s: &mut Shape, text_center: Option<Point>) {
    let pt = |p: &mut Point| *p = point(turn, size, *p);
    match s {
        Shape::Arrow { from, to, via } => {
            pt(from);
            pt(to);
            via.iter_mut().for_each(pt);
        }
        Shape::Line { from, to } => {
            pt(from);
            pt(to);
        }
        Shape::Pencil { points } | Shape::Marker { points } => points.iter_mut().for_each(pt),
        Shape::Counter { center, .. } => pt(center),
        Shape::Text { origin, .. } => {
            let c = text_center.unwrap_or(*origin);
            let to = point(turn, size, c);
            *origin = Point::new(origin.x + to.x - c.x, origin.y + to.y - c.y);
        }
        Shape::Rectangle { rect: r }
        | Shape::Ellipse { rect: r }
        | Shape::Highlighter { rect: r }
        | Shape::Blur { rect: r, .. }
        | Shape::Pixelate { rect: r, .. }
        | Shape::BlackOut { rect: r }
        | Shape::Spotlight { rect: r, .. } => *r = rect(turn, size, *r),
        // An image turns with everything else, pixels and all.
        Shape::Image {
            rect: r,
            quarter_turns,
            flipped,
            ..
        } => {
            *r = rect(turn, size, *r);
            (*quarter_turns, *flipped) = compose(*quarter_turns, *flipped, turn);
        }
    }
}

/// The decoded capture, `w` x `h` RGBA8, in the orientation
/// `(quarter_turns, flipped)`, and its size.
pub(crate) fn pixels(
    raw: &[u8],
    w: u32,
    h: u32,
    quarter_turns: u8,
    flipped: bool,
) -> (Vec<u8>, u32, u32) {
    let t = quarter_turns % 4;
    let (ow, oh) = if t % 2 == 1 { (h, w) } else { (w, h) };
    let (w, h) = (w as usize, h as usize);
    let mut out = vec![0u8; raw.len()];
    let ow_us = ow as usize;
    for j in 0..h {
        for i in 0..w {
            let (mut x, y) = match t {
                0 => (i, j),
                1 => (j, w - 1 - i),
                2 => (w - 1 - i, h - 1 - j),
                _ => (h - 1 - j, i),
            };
            if flipped {
                x = ow_us - 1 - x;
            }
            let (s, d) = ((j * w + i) * 4, (y * ow_us + x) * 4);
            out[d..d + 4].copy_from_slice(&raw[s..s + 4]);
        }
    }
    (out, ow, oh)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pixels_follow_the_point_mapping() {
        // 3 x 2, each pixel its index.
        let raw: Vec<u8> = (0..6u8).flat_map(|i| [i, 0, 0, 255]).collect();
        for (t, f) in [
            (0, false),
            (1, false),
            (2, false),
            (3, false),
            (0, true),
            (1, true),
            (2, true),
            (3, true),
        ] {
            let (out, ow, _) = pixels(&raw, 3, 2, t, f);
            // Walk the turns as points, from the decoded orientation.
            let mut steps = vec![Turn::Left; t as usize];
            if f {
                steps.push(Turn::FlipH);
            }
            for j in 0..2 {
                for i in 0..3 {
                    let (mut q, mut size) = (
                        Point::new(i as f32 + 0.5, j as f32 + 0.5),
                        Size::new(3., 2.),
                    );
                    for s in &steps {
                        q = point(*s, size, q);
                        size = turned_size(*s, size);
                    }
                    let at = (q.y as usize * ow as usize + q.x as usize) * 4;
                    assert_eq!(out[at], (j * 3 + i) as u8, "({t}, {f}) pixel ({i}, {j})");
                }
            }
        }
    }

    #[test]
    fn undoing_returns_to_the_decoded_orientation() {
        for t in 0..4 {
            for f in [false, true] {
                let back = undoing(t, f)
                    .into_iter()
                    .fold((t, f), |(t, f), turn| compose(t, f, turn));
                assert_eq!(back, (0, false), "({t}, {f})");
            }
        }
    }
}
