//! The crop frame: the shape it keeps, its size, and what dragging it does.
//! Everything is in image pixels, and every frame returned lies on whole
//! pixels inside the bounds it is given (the crop limit, which reaches past
//! the image).

use super::handles::{HANDLE_HIT_POINTS, Handle, edge_at, resize_rect_to};
use super::snap::{Guides, snap, snap_shift};
use crate::geometry::{Point, Rect, Size};
use crate::render::chrome::BRACKET_ARM_POINTS as BRACKET_POINTS;

/// The shape the crop frame keeps.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub enum CropAspect {
    #[default]
    Freeform,
    /// The image's own width to height.
    Original,
    /// `w` to `h`, each 1...`MAX_RATIO_TERM`.
    Ratio { w: u32, h: u32 },
}

/// The largest term of a ratio. Anything larger, or zero, is refused.
pub const MAX_RATIO_TERM: u32 = 10_000;

impl CropAspect {
    /// False for a ratio with a term of zero or over `MAX_RATIO_TERM`.
    pub fn is_valid(self) -> bool {
        match self {
            CropAspect::Ratio { w, h } => {
                (1..=MAX_RATIO_TERM).contains(&w) && (1..=MAX_RATIO_TERM).contains(&h)
            }
            _ => true,
        }
    }

    /// Width over height; None for Freeform or an invalid ratio.
    pub(crate) fn ratio(self, image: Size) -> Option<f32> {
        match self {
            CropAspect::Freeform => None,
            CropAspect::Original => (image.w > 0.0 && image.h > 0.0).then(|| image.w / image.h),
            CropAspect::Ratio { w, h } => self.is_valid().then(|| w as f32 / h as f32),
        }
    }
}

/// What grabbing the frame at a point does.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum CropGrip {
    Resize(Handle),
    Move,
    /// Draws a new frame: outside the frame, or anywhere inside one that is
    /// still the whole image.
    New,
}

/// What a pointer at `p` grabs: a corner along its bracket, an edge along
/// its length, the inside, or nothing.
pub(crate) fn grip_at(frame: Rect, image: Rect, p: Point, zoom: f32) -> CropGrip {
    let f = frame.normalised();
    let reach = HANDLE_HIT_POINTS / zoom;
    let arm_x = (BRACKET_POINTS / zoom).min(f.w / 2.0);
    let arm_y = (BRACKET_POINTS / zoom).min(f.h / 2.0);
    // Each corner, with the direction its arms run into the frame.
    let corners = [
        (Handle::TopLeft, Point::new(f.x, f.y), 1.0, 1.0),
        (Handle::TopRight, Point::new(f.right(), f.y), -1.0, 1.0),
        (
            Handle::BottomRight,
            Point::new(f.right(), f.bottom()),
            -1.0,
            -1.0,
        ),
        (Handle::BottomLeft, Point::new(f.x, f.bottom()), 1.0, -1.0),
    ];
    let on_arm = |c: Point, sx: f32, sy: f32| {
        let (along_x, along_y) = ((p.x - c.x) * sx, (p.y - c.y) * sy);
        let horizontal = (p.y - c.y).abs() <= reach && along_x >= -reach && along_x <= arm_x;
        let vertical = (p.x - c.x).abs() <= reach && along_y >= -reach && along_y <= arm_y;
        horizontal || vertical
    };
    let corner = corners
        .into_iter()
        .filter(|&(_, c, sx, sy)| on_arm(c, sx, sy))
        .min_by(|a, b| a.1.distance(p).total_cmp(&b.1.distance(p)));
    if let Some((handle, ..)) = corner {
        return CropGrip::Resize(handle);
    }
    if let Some(handle) = edge_at(f, p, zoom) {
        return CropGrip::Resize(handle);
    }
    if f.contains(p) && f != image {
        CropGrip::Move
    } else {
        CropGrip::New
    }
}

/// `r` on whole pixels: each edge rounded, at least one pixel each way.
pub(crate) fn whole_pixels(r: Rect) -> Rect {
    let r = r.normalised();
    let (x0, y0) = (r.x.round(), r.y.round());
    let x1 = r.right().round().max(x0 + 1.0);
    let y1 = r.bottom().round().max(y0 + 1.0);
    Rect::new(x0, y0, x1 - x0, y1 - y0)
}

/// `r` moved, not resized, to lie inside `image`. `r` is no larger.
pub(crate) fn move_inside(r: Rect, image: Rect) -> Rect {
    let x = r.x.min(image.right() - r.w).max(image.x);
    let y = r.y.min(image.bottom() - r.h).max(image.y);
    Rect::new(x, y, r.w, r.h)
}

fn round_half_up(v: f32) -> f32 {
    (v + 0.5).floor()
}

/// `w` by `h` brought to `ratio`, the side that `width_leads` names kept,
/// the other rounded half up to a whole pixel and at least 1; then made
/// smaller, the ratio kept, until it fits `image`.
fn to_ratio(w: f32, h: f32, ratio: f32, width_leads: bool, image: Rect) -> (f32, f32) {
    let (mut w, mut h) = if width_leads {
        (w, round_half_up(w / ratio).max(1.0))
    } else {
        (round_half_up(h * ratio).max(1.0), h)
    };
    if w > image.w {
        w = image.w;
        h = round_half_up(w / ratio).max(1.0);
    }
    if h > image.h {
        h = image.h;
        w = round_half_up(h * ratio).max(1.0).min(image.w);
    }
    (w, h)
}

/// `frame` reshaped to `ratio` about its centre: its longer side is kept
/// (the width on a tie), then it is made to fit inside `image`.
pub(crate) fn reshaped(frame: Rect, ratio: f32, image: Rect) -> Rect {
    let f = frame.normalised();
    let (w, h) = to_ratio(f.w, f.h, ratio, f.w >= f.h, image);
    let c = f.center();
    move_inside(
        Rect::new((c.x - w / 2.0).round(), (c.y - h / 2.0).round(), w, h),
        image,
    )
}

/// `frame` at `w` by `h` pixels, each clamped to 1...the image, its
/// top-left kept where the result fits and moved in where it does not.
/// With a `ratio`, the side that changed sets the other (the width when
/// both did).
pub(crate) fn sized(frame: Rect, w: u32, h: u32, ratio: Option<f32>, image: Rect) -> Rect {
    let f = frame.normalised();
    let w = (w as f32).clamp(1.0, image.w);
    let h = (h as f32).clamp(1.0, image.h);
    let (w, h) = match ratio {
        Some(ratio) => to_ratio(w, h, ratio, w != f.w || h == f.h, image),
        None => (w, h),
    };
    move_inside(Rect::new(f.x, f.y, w, h), image)
}

/// Snapping for one drag step: the guides and how near counts, in image
/// pixels. None while snapping is off.
pub(crate) type Snapping<'a> = Option<(&'a Guides, f32)>;

/// A new frame dragged from `start` to `p`, kept to `ratio` when there is
/// one, its moving corner snapped.
pub(crate) fn drawn(
    start: Point,
    p: Point,
    ratio: Option<f32>,
    image: Rect,
    snapping: Snapping,
) -> Rect {
    let mut end = p;
    if let Some((guides, threshold)) = snapping {
        end = Point::new(
            snap(end.x, &guides.xs, threshold),
            snap(end.y, &guides.ys, threshold),
        );
    }
    let end = clamp_point(end, image);
    let seed = Rect::new(start.x, start.y, 0.0, 0.0);
    let r = resize_rect_to(
        seed,
        Handle::BottomRight,
        Point::new(end.x - start.x, end.y - start.y),
        ratio,
    );
    let r = if ratio.is_some() {
        scale_inside(r, start, image)
    } else {
        clamp_rect(r, image)
    };
    move_inside(whole_pixels(r), image)
}

/// `p` brought inside `image`.
pub(crate) fn clamp_point(p: Point, image: Rect) -> Point {
    Point::new(
        p.x.clamp(image.x, image.right()),
        p.y.clamp(image.y, image.bottom()),
    )
}

/// `original` with `handle` dragged by `delta`: the moving edges snapped
/// first, then the ratio kept, then the result fitted inside `image`.
pub(crate) fn resized(
    original: Rect,
    handle: Handle,
    delta: Point,
    ratio: Option<f32>,
    image: Rect,
    snapping: Snapping,
) -> Rect {
    let o = original.normalised();
    let (left, right, top, bottom) = sides(handle);
    let mut delta = delta;
    if let Some((guides, threshold)) = snapping {
        if left {
            delta.x = snap(o.x + delta.x, &guides.xs, threshold) - o.x;
        }
        if right {
            delta.x = snap(o.right() + delta.x, &guides.xs, threshold) - o.right();
        }
        if top {
            delta.y = snap(o.y + delta.y, &guides.ys, threshold) - o.y;
        }
        if bottom {
            delta.y = snap(o.bottom() + delta.y, &guides.ys, threshold) - o.bottom();
        }
    }
    let r = resize_rect_to(o, handle, delta, ratio);
    let r = match ratio {
        Some(_) => {
            // What stays put: the opposite corner, or the opposite edge on
            // the centre line.
            let ax = if left {
                o.right()
            } else if right {
                o.x
            } else {
                o.center().x
            };
            let ay = if top {
                o.bottom()
            } else if bottom {
                o.y
            } else {
                o.center().y
            };
            scale_inside(r, Point::new(ax, ay), image)
        }
        None => clamp_rect(r, image),
    };
    move_inside(whole_pixels(r), image)
}

/// `original` moved by `delta`, an edge or the centre snapped, kept inside
/// `image`. The size never changes.
pub(crate) fn moved(original: Rect, delta: Point, image: Rect, snapping: Snapping) -> Rect {
    let o = original.normalised();
    let (mut dx, mut dy) = (delta.x, delta.y);
    if let Some((guides, threshold)) = snapping {
        let r = o.translated(dx, dy);
        dx += snap_shift(&[r.x, r.right(), r.center().x], &guides.xs, threshold);
        dy += snap_shift(&[r.y, r.bottom(), r.center().y], &guides.ys, threshold);
    }
    move_inside(o.translated(dx.round(), dy.round()), image)
}

/// Which sides of the frame `handle` moves: left, right, top, bottom.
fn sides(handle: Handle) -> (bool, bool, bool, bool) {
    match handle {
        Handle::TopLeft => (true, false, true, false),
        Handle::Top => (false, false, true, false),
        Handle::TopRight => (false, true, true, false),
        Handle::Right => (false, true, false, false),
        Handle::BottomRight => (false, true, false, true),
        Handle::Bottom => (false, false, false, true),
        Handle::BottomLeft => (true, false, false, true),
        Handle::Left => (true, false, false, false),
        Handle::Start | Handle::End | Handle::Bend => (false, false, false, false),
    }
}

/// `r` with each edge brought inside `image`.
fn clamp_rect(r: Rect, image: Rect) -> Rect {
    let r = r.normalised();
    let x0 = r.x.clamp(image.x, image.right());
    let y0 = r.y.clamp(image.y, image.bottom());
    let x1 = r.right().clamp(image.x, image.right());
    let y1 = r.bottom().clamp(image.y, image.bottom());
    Rect::new(x0, y0, x1 - x0, y1 - y0)
}

/// `r` scaled about `anchor`, which is inside `image`, just enough to fit
/// inside it: its shape is kept.
fn scale_inside(r: Rect, anchor: Point, image: Rect) -> Rect {
    let r = r.normalised();
    let mut s: f32 = 1.0;
    let limits = [
        (r.x, anchor.x, image.x, image.right()),
        (r.right(), anchor.x, image.x, image.right()),
        (r.y, anchor.y, image.y, image.bottom()),
        (r.bottom(), anchor.y, image.y, image.bottom()),
    ];
    for (edge, a, low, high) in limits {
        if edge < low && edge != a {
            s = s.min((low - a) / (edge - a));
        } else if edge > high && edge != a {
            s = s.min((high - a) / (edge - a));
        }
    }
    let s = s.clamp(0.0, 1.0);
    let (x0, x1) = (
        anchor.x + (r.x - anchor.x) * s,
        anchor.x + (r.right() - anchor.x) * s,
    );
    let (y0, y1) = (
        anchor.y + (r.y - anchor.y) * s,
        anchor.y + (r.bottom() - anchor.y) * s,
    );
    Rect::new(x0, y0, x1 - x0, y1 - y0)
}
