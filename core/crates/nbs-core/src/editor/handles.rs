//! Selection handles and what dragging one does.

use super::CursorKind;
use super::tools::snap_45;
use crate::document::Shape;
use crate::geometry::{Point, Rect};

/// Half the side of a handle's hit area, in view points.
pub(crate) const HANDLE_HIT_POINTS: f32 = 6.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Handle {
    TopLeft,
    Top,
    TopRight,
    Right,
    BottomRight,
    Bottom,
    BottomLeft,
    Left,
    /// The `from` end of a line or arrow.
    Start,
    /// The `to` end of a line or arrow.
    End,
    /// The middle of a curved arrow.
    Bend,
}

impl Handle {
    pub(crate) fn cursor(self) -> CursorKind {
        match self {
            Handle::TopLeft | Handle::BottomRight => CursorKind::ResizeNwse,
            Handle::TopRight | Handle::BottomLeft => CursorKind::ResizeNesw,
            Handle::Top | Handle::Bottom => CursorKind::ResizeNs,
            Handle::Left | Handle::Right => CursorKind::ResizeEw,
            Handle::Start | Handle::End => CursorKind::Crosshair,
            Handle::Bend => CursorKind::Move,
        }
    }
}

/// The four corners of a rectangle.
pub(crate) fn corner_handles(r: Rect) -> Vec<(Handle, Point)> {
    let r = r.normalised();
    vec![
        (Handle::TopLeft, Point::new(r.x, r.y)),
        (Handle::TopRight, Point::new(r.right(), r.y)),
        (Handle::BottomRight, Point::new(r.right(), r.bottom())),
        (Handle::BottomLeft, Point::new(r.x, r.bottom())),
    ]
}

/// The handles drawn on a selected shape: the four corners of a rect-based
/// shape, the two ends of a line or arrow, none for pencil, counter and
/// text. The edges between the corners resize too, without a handle.
pub(crate) fn shape_handles(shape: &Shape) -> Vec<(Handle, Point)> {
    match shape {
        Shape::Arrow { from, to, via } => [(Handle::Start, *from), (Handle::End, *to)]
            .into_iter()
            .chain(via.map(|via| (Handle::Bend, via)))
            .collect(),
        Shape::Line { from, to } => vec![(Handle::Start, *from), (Handle::End, *to)],
        _ => shape.rect().map(corner_handles).unwrap_or_default(),
    }
}

/// What resizes `shape` at `p`: a drawn handle, else, for a rect-based
/// shape, the edge within reach. The reach is `HANDLE_HIT_POINTS` outside an
/// edge and at most a quarter of the side inside, so a small shape keeps a
/// middle to move it by.
pub(crate) fn shape_handle_at(shape: &Shape, p: Point, zoom: f32) -> Option<Handle> {
    if let Some(handle) = handle_at(&shape_handles(shape), p, zoom) {
        return Some(handle);
    }
    if matches!(shape, Shape::Arrow { .. } | Shape::Line { .. }) {
        return None;
    }
    edge_at(shape.rect()?.normalised(), p, zoom)
}

pub(crate) fn edge_at(r: Rect, p: Point, zoom: f32) -> Option<Handle> {
    let reach = HANDLE_HIT_POINTS / zoom;
    let inside_x = reach.min(r.w / 4.0);
    let inside_y = reach.min(r.h / 4.0);
    let along_x = p.x >= r.x && p.x <= r.right();
    let along_y = p.y >= r.y && p.y <= r.bottom();
    // Signed distance into the shape from each edge.
    let candidates = [
        (Handle::Top, p.y - r.y, along_x, inside_y),
        (Handle::Bottom, r.bottom() - p.y, along_x, inside_y),
        (Handle::Left, p.x - r.x, along_y, inside_x),
        (Handle::Right, r.right() - p.x, along_y, inside_x),
    ];
    candidates
        .into_iter()
        .filter(|&(_, d, along, inside)| along && d >= -reach && d <= inside)
        .min_by(|a, b| a.1.abs().total_cmp(&b.1.abs()))
        .map(|(h, ..)| h)
}

/// The handle under `p`, if any. Later handles win on overlap only when
/// nearer.
pub(crate) fn handle_at(handles: &[(Handle, Point)], p: Point, zoom: f32) -> Option<Handle> {
    let reach = HANDLE_HIT_POINTS / zoom;
    handles
        .iter()
        .filter(|(_, h)| (h.x - p.x).abs() <= reach && (h.y - p.y).abs() <= reach)
        .min_by(|a, b| a.1.distance(p).total_cmp(&b.1.distance(p)))
        .map(|(h, _)| *h)
}

/// `original` with `handle` dragged by `delta`. With `keep_aspect` a corner
/// keeps the width-to-height ratio and an edge scales the other side about
/// the centre.
pub(crate) fn resize_rect(original: Rect, handle: Handle, delta: Point, keep_aspect: bool) -> Rect {
    let o = original.normalised();
    let ratio = (keep_aspect && o.w > 0.0 && o.h > 0.0).then(|| o.w / o.h);
    resize_rect_to(original, handle, delta, ratio)
}

/// `original` with `handle` dragged by `delta`, keeping width / height at
/// `ratio` when there is one: a corner is anchored at the opposite corner
/// and the larger change wins; an edge scales the other side about the
/// centre.
pub(crate) fn resize_rect_to(
    original: Rect,
    handle: Handle,
    delta: Point,
    ratio: Option<f32>,
) -> Rect {
    let o = original.normalised();
    let (mut x0, mut y0, mut x1, mut y1) = (o.x, o.y, o.right(), o.bottom());
    let (left, right, top, bottom) = match handle {
        Handle::TopLeft => (true, false, true, false),
        Handle::Top => (false, false, true, false),
        Handle::TopRight => (false, true, true, false),
        Handle::Right => (false, true, false, false),
        Handle::BottomRight => (false, true, false, true),
        Handle::Bottom => (false, false, false, true),
        Handle::BottomLeft => (true, false, false, true),
        Handle::Left => (true, false, false, false),
        Handle::Start | Handle::End | Handle::Bend => return o,
    };
    if left {
        x0 += delta.x;
    }
    if right {
        x1 += delta.x;
    }
    if top {
        y0 += delta.y;
    }
    if bottom {
        y1 += delta.y;
    }
    let mut r = Rect::from_points(Point::new(x0, y0), Point::new(x1, y1));
    if let Some(ratio) = ratio.filter(|r| r.is_finite() && *r > 0.0) {
        let horizontal = left || right;
        let vertical = top || bottom;
        if horizontal && vertical {
            // Anchor at the opposite corner; the larger change wins.
            let anchor = Point::new(
                if left { o.right() } else { o.x },
                if top { o.bottom() } else { o.y },
            );
            let corner = Point::new(if left { x0 } else { x1 }, if top { y0 } else { y1 });
            let (mut w, mut h) = ((corner.x - anchor.x).abs(), (corner.y - anchor.y).abs());
            if w / ratio > h {
                h = w / ratio
            } else {
                w = h * ratio
            }
            let sx = if corner.x < anchor.x { -1.0 } else { 1.0 };
            let sy = if corner.y < anchor.y { -1.0 } else { 1.0 };
            r = Rect::from_points(anchor, Point::new(anchor.x + sx * w, anchor.y + sy * h));
        } else if horizontal {
            let h = r.w / ratio;
            r = Rect::new(r.x, o.center().y - h / 2.0, r.w, h);
        } else {
            let w = r.h * ratio;
            r = Rect::new(o.center().x - w / 2.0, r.y, w, r.h);
        }
    }
    r
}

/// `original` with `handle` dragged by `delta`; None for shapes without
/// handles.
pub(crate) fn resize_shape(
    original: &Shape,
    handle: Handle,
    delta: Point,
    shift: bool,
) -> Option<Shape> {
    let mut shape = original.clone();
    match &mut shape {
        Shape::Arrow { from, to, via } => {
            let (moving, fixed) = match handle {
                Handle::Start => (from, *to),
                Handle::End => (to, *from),
                Handle::Bend => {
                    let via = via.as_mut()?;
                    *via = Point::new(via.x + delta.x, via.y + delta.y);
                    return Some(shape);
                }
                _ => return None,
            };
            let target = Point::new(moving.x + delta.x, moving.y + delta.y);
            let target = if shift {
                snap_45(fixed, target)
            } else {
                target
            };
            // The bend keeps its offset from the middle of the two ends.
            if let Some(via) = via {
                *via = Point::new(
                    via.x + (target.x - moving.x) / 2.0,
                    via.y + (target.y - moving.y) / 2.0,
                );
            }
            *moving = target;
        }
        Shape::Line { from, to } => {
            let (moving, fixed) = match handle {
                Handle::Start => (from, *to),
                Handle::End => (to, *from),
                _ => return None,
            };
            let target = Point::new(moving.x + delta.x, moving.y + delta.y);
            *moving = if shift {
                snap_45(fixed, target)
            } else {
                target
            };
        }
        Shape::Rectangle { rect }
        | Shape::Ellipse { rect }
        | Shape::Highlighter { rect }
        | Shape::Blur { rect, .. }
        | Shape::Pixelate { rect, .. }
        | Shape::BlackOut { rect }
        | Shape::Spotlight { rect, .. } => *rect = resize_rect(*rect, handle, delta, shift),
        // An image keeps its ratio whatever the modifiers.
        Shape::Image { rect, .. } => {
            let o = rect.normalised();
            let ratio = (o.w > 0.0 && o.h > 0.0).then(|| o.w / o.h);
            *rect = resize_rect_to(*rect, handle, delta, ratio);
        }
        Shape::Pencil { .. }
        | Shape::Marker { .. }
        | Shape::Text { .. }
        | Shape::Counter { .. } => return None,
    }
    Some(shape)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shift_corner_resize_keeps_the_aspect_ratio() {
        let r = resize_rect(
            Rect::new(0., 0., 100., 50.),
            Handle::BottomRight,
            Point::new(100., 10.),
            true,
        );
        assert_eq!(r, Rect::new(0., 0., 200., 100.));
        let r = resize_rect(
            Rect::new(0., 0., 100., 50.),
            Handle::Right,
            Point::new(100., 0.),
            true,
        );
        assert_eq!(r, Rect::new(0., -25., 200., 100.));
    }

    #[test]
    fn dragging_a_corner_past_its_anchor_flips_the_rect() {
        let r = resize_rect(
            Rect::new(10., 10., 100., 50.),
            Handle::BottomRight,
            Point::new(-150., 0.),
            false,
        );
        assert_eq!(r, Rect::new(-40., 10., 50., 50.));
    }
}
