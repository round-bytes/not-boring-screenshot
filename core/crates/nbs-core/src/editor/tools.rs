//! Drawing tools: what a drag from `start` to `current` makes.

use super::{RedactionStyle, Tool};
use crate::document::{ArrowStyle, Shape, SpotlightForm, Style};
use crate::geometry::{Point, Rect};

/// `target` moved onto the nearest 45° ray from `anchor`, by projection.
pub(crate) fn snap_45(anchor: Point, target: Point) -> Point {
    let (dx, dy) = (target.x - anchor.x, target.y - anchor.y);
    if dx == 0.0 && dy == 0.0 {
        return target;
    }
    let step = std::f32::consts::FRAC_PI_4;
    let angle = (dy.atan2(dx) / step).round() * step;
    let (ux, uy) = (angle.cos(), angle.sin());
    let len = dx * ux + dy * uy;
    // Snap tiny trigonometric noise so axis-aligned results are exact.
    let clean = |v: f32| if v.abs() < 1e-4 { 0.0 } else { v };
    Point::new(anchor.x + clean(len * ux), anchor.y + clean(len * uy))
}

/// The rect from `start` to `current`; with `square` the smaller side wins.
pub(crate) fn drag_rect(start: Point, current: Point, square: bool) -> Rect {
    if !square {
        return Rect::from_points(start, current);
    }
    let (dx, dy) = (current.x - start.x, current.y - start.y);
    let side = dx.abs().min(dy.abs());
    Rect::from_points(
        start,
        Point::new(start.x + side.copysign(dx), start.y + side.copysign(dy)),
    )
}

/// Locks a move to its dominant axis.
pub(crate) fn lock_axis(dx: f32, dy: f32) -> (f32, f32) {
    if dx.abs() >= dy.abs() {
        (dx, 0.0)
    } else {
        (0.0, dy)
    }
}

/// The shape a drag tool starts with at `at`, before the pointer moves; the
/// Redaction tool makes the shape of `redaction`, a seeded one takes `seed`,
/// and the Spotlight tool uses `spotlight`'s form and strength. None for
/// tools that do not drag out a shape. Pencil and
/// highlighter strokes are built point by point and not handled here.
pub(crate) fn new_draft(
    tool: Tool,
    redaction: RedactionStyle,
    spotlight: (SpotlightForm, f32),
    at: Point,
    seed: u64,
) -> Option<Shape> {
    let rect = Rect::new(at.x, at.y, 0.0, 0.0);
    Some(match tool {
        Tool::Arrow => Shape::Arrow {
            from: at,
            to: at,
            via: None,
        },
        Tool::Line => Shape::Line { from: at, to: at },
        Tool::Rectangle | Tool::FilledRectangle => Shape::Rectangle { rect },
        Tool::Ellipse => Shape::Ellipse { rect },
        Tool::Redaction => redaction_shape(redaction, rect, seed),
        Tool::Spotlight => Shape::Spotlight {
            rect,
            form: spotlight.0,
            strength: spotlight.1,
        },
        _ => return None,
    })
}

/// The redaction of `style` over `rect`; `seed` is used by a pixelate and a
/// secure blur.
pub(crate) fn redaction_shape(style: RedactionStyle, rect: Rect, seed: u64) -> Shape {
    match style {
        RedactionStyle::Pixelate => Shape::Pixelate { rect, seed },
        RedactionStyle::Blur => Shape::Blur { rect, seed: None },
        RedactionStyle::SecureBlur => Shape::Blur {
            rect,
            seed: Some(seed),
        },
        RedactionStyle::BlackOut => Shape::BlackOut { rect },
    }
}

/// An arrow with its head at the other end; any other shape unchanged.
pub(crate) fn reversed(shape: Shape) -> Shape {
    match shape {
        Shape::Arrow { from, to, via } => Shape::Arrow {
            from: to,
            to: from,
            via,
        },
        other => other,
    }
}

/// Gives an arrow in a style that bends its middle point, straight at first,
/// and takes it from an arrow in any other style.
pub(crate) fn sync_bend(shape: &mut Shape, style: &Style) {
    if let Shape::Arrow { from, to, via } = shape {
        if !matches!(style.arrow_style, ArrowStyle::Curved | ArrowStyle::Double) {
            *via = None;
        } else if via.is_none() {
            *via = Some(Point::new((from.x + to.x) / 2.0, (from.y + to.y) / 2.0));
        }
    }
}

/// A highlighter stroke from `start` to `current`, fitted to the lines of
/// text it runs along: as wide as the stroke and as high as those lines,
/// with a tenth of a line to spare above and below. None when it did not
/// start on a line.
pub(crate) fn snap_to_lines(lines: &[Rect], start: Point, current: Point) -> Option<Rect> {
    let first = lines.iter().find(|l| {
        start.y >= l.y
            && start.y <= l.bottom()
            && start.x >= l.x - l.h
            && start.x <= l.right() + l.h
    })?;
    let (left, right) = (start.x.min(current.x), start.x.max(current.x));
    let (top, bottom) = (start.y.min(current.y), start.y.max(current.y));
    let (mut y0, mut y1) = (first.y, first.bottom());
    // A further line counts once the stroke reaches past its middle.
    for line in lines.iter().filter(|l| l.x < right && l.right() > left) {
        let middle = line.y + line.h / 2.0;
        if middle >= top && middle <= bottom {
            (y0, y1) = (y0.min(line.y), y1.max(line.bottom()));
        }
    }
    let spare = first.h * 0.1;
    Some(Rect::new(
        left,
        y0 - spare,
        right - left,
        y1 - y0 + 2.0 * spare,
    ))
}

/// `draft` dragged from `start` to `current`: the same kind of shape, with
/// its seed kept. With `shift` lines snap to 45° and rectangles and ellipses
/// are square. None for shapes that are not dragged out.
pub(crate) fn drag_shape(
    draft: &Shape,
    start: Point,
    current: Point,
    shift: bool,
) -> Option<Shape> {
    let line_end = if shift {
        snap_45(start, current)
    } else {
        current
    };
    let rect = drag_rect(start, current, false);
    let square = drag_rect(start, current, shift);
    Some(match draft {
        Shape::Arrow { .. } => Shape::Arrow {
            from: start,
            to: line_end,
            via: None,
        },
        Shape::Line { .. } => Shape::Line {
            from: start,
            to: line_end,
        },
        Shape::Rectangle { .. } => Shape::Rectangle { rect: square },
        Shape::Ellipse { .. } => Shape::Ellipse { rect: square },
        Shape::Highlighter { .. } => Shape::Highlighter { rect },
        Shape::Blur { seed, .. } => Shape::Blur { rect, seed: *seed },
        Shape::Pixelate { seed, .. } => Shape::Pixelate { rect, seed: *seed },
        Shape::BlackOut { .. } => Shape::BlackOut { rect },
        Shape::Spotlight { form, strength, .. } => Shape::Spotlight {
            rect: square,
            form: *form,
            strength: *strength,
        },
        Shape::Pencil { .. }
        | Shape::Marker { .. }
        | Shape::Text { .. }
        | Shape::Counter { .. }
        | Shape::Image { .. } => {
            return None;
        }
    })
}
