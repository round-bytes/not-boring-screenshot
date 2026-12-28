//! Editor chrome drawn over the overlay: the selection outline and handles,
//! and the crop frame (dimmed outside, white frame, thirds, corner brackets
//! and edge bars). Never part of a final render.

use tiny_skia::{PathBuilder, PixmapMut, Stroke, Transform};

use super::{Frame, Viewport, dim_outside, shapes::paint};
use crate::document::Color;
use crate::geometry::{Point, Rect};

/// The accent used for outlines and handles.
pub const ACCENT: Color = Color::rgb(0x2F, 0x7B, 0xF6);
/// A selection handle's diameter and its white rim, in points.
pub const HANDLE_POINTS: f32 = 10.0;
pub const HANDLE_RIM_POINTS: f32 = 1.5;
/// The selection outline's width, in points.
const OUTLINE_POINTS: f32 = 1.5;
/// Crop mode dims the image outside the frame by 55%.
const CROP_DIM_ALPHA: u8 = 140;
/// The crop frame's outline, in points.
const CROP_OUTLINE_POINTS: f32 = 1.0;
/// The rule-of-thirds lines: 1 point of white at 60%.
const GRID_ALPHA: u8 = 153;
/// Corner brackets and edge bars: their thickness, a bracket arm's length
/// and an edge bar's length, in points.
const BRACKET_THICKNESS_POINTS: f32 = 3.0;
/// A crop corner can be grabbed anywhere along its bracket's arms.
pub(crate) const BRACKET_ARM_POINTS: f32 = 16.0;
const EDGE_BAR_POINTS: f32 = 24.0;
/// A faint dark edge round the brackets and bars, so they show on white.
const HALO_ALPHA: u8 = 90;

/// What to draw. Rects and points are in image pixels.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct Chrome {
    pub outline: Option<Rect>,
    pub handles: Vec<Point>,
    /// The crop frame: dims outside, draws the frame, thirds and brackets.
    pub crop: Option<Rect>,
}

/// Draws `chrome` onto an overlay already rendered into `out`. Chrome sizes
/// are in points of the document's scale, so they stay the same size on
/// screen at any zoom. `bounds` is the frame the view shows, in image
/// pixels: `out` may reach past it, and out there only the outline and the
/// handles are drawn. Annotations, dims and the pixels they hide stop at it.
pub(crate) fn draw(out: &mut [u8], viewport: &Viewport, scale: f32, chrome: &Chrome, bounds: Rect) {
    let Some(mut pixmap) = PixmapMut::from_bytes(out, viewport.out_width, viewport.out_height)
    else {
        return;
    };
    let frame = Frame::new(viewport, scale);
    let px = |pt: f32| pt * scale;
    let limit = output_limit(&pixmap, frame.device_rect(bounds));
    if let Some(crop) = chrome.crop {
        dim_outside(&mut pixmap, &frame, viewport.source, crop, CROP_DIM_ALPHA);
    }
    clear_outside(&mut pixmap, limit);
    if let Some(crop) = chrome.crop {
        crop_frame(
            &mut pixmap,
            frame.device_rect(crop.normalised()),
            scale,
            limit,
        );
    }
    if let Some(r) = chrome.outline {
        outline(
            &mut pixmap,
            frame.device_rect(r.normalised()),
            px(OUTLINE_POINTS),
            ACCENT,
        );
    }
    for p in &chrome.handles {
        let d = frame.transform;
        let c = Point::new(p.x * d.sx + d.tx, p.y * d.sy + d.ty);
        round_handle(&mut pixmap, c, px(HANDLE_POINTS), px(HANDLE_RIM_POINTS));
    }
}

/// The part of the output `d` (device pixels) covers, on whole pixels.
fn output_limit(pixmap: &PixmapMut, d: Rect) -> Rect {
    let (pw, ph) = (pixmap.width() as f32, pixmap.height() as f32);
    let (x0, y0) = (d.x.round().clamp(0.0, pw), d.y.round().clamp(0.0, ph));
    let (x1, y1) = (
        d.right().round().clamp(x0, pw),
        d.bottom().round().clamp(y0, ph),
    );
    Rect::new(x0, y0, x1 - x0, y1 - y0)
}

/// Makes every pixel outside `limit` (whole device pixels) transparent.
fn clear_outside(pixmap: &mut PixmapMut, limit: Rect) {
    let (w, h) = (pixmap.width() as usize, pixmap.height() as usize);
    let (x0, y0, x1, y1) = (
        limit.x as usize,
        limit.y as usize,
        limit.right() as usize,
        limit.bottom() as usize,
    );
    if (x0, y0, x1, y1) == (0, 0, w, h) {
        return;
    }
    for (y, row) in pixmap.data_mut().chunks_exact_mut(w * 4).enumerate() {
        if (y0..y1).contains(&y) {
            row[..x0 * 4].fill(0);
            row[x1 * 4..].fill(0);
        } else {
            row.fill(0);
        }
    }
}

/// The crop frame in device pixels `d`, on whole pixels: the outline just
/// inside its edges, the brackets and bars just outside them, slid inside
/// `limit` (the frame at the image's edge), so they are never cut off.
fn crop_frame(pixmap: &mut PixmapMut, d: Rect, scale: f32, limit: Rect) {
    let inside = |r: Rect| {
        let dx = (limit.x - r.x).max(0.0) - (r.right() - limit.right()).max(0.0);
        let dy = (limit.y - r.y).max(0.0) - (r.bottom() - limit.bottom()).max(0.0);
        r.translated(dx, dy)
    };
    let whole = |pt: f32| (pt * scale).round().max(1.0);
    let (x0, y0, x1, y1) = (
        d.x.round(),
        d.y.round(),
        d.right().round(),
        d.bottom().round(),
    );
    let (w, h) = (x1 - x0, y1 - y0);
    if w < 1.0 || h < 1.0 {
        return;
    }
    // Thirds.
    let grid = Color {
        r: 255,
        g: 255,
        b: 255,
        a: GRID_ALPHA,
    };
    let line = whole(1.0);
    for i in 1..3 {
        let t = i as f32 / 3.0;
        fill(pixmap, Rect::new((x0 + w * t).round(), y0, line, h), grid);
        fill(pixmap, Rect::new(x0, (y0 + h * t).round(), w, line), grid);
    }
    // Brackets and bars, each with its faint dark edge drawn first.
    let t = whole(BRACKET_THICKNESS_POINTS).min(w).min(h);
    let arm_x = whole(BRACKET_ARM_POINTS).min((w / 2.0).floor());
    let arm_y = whole(BRACKET_ARM_POINTS).min((h / 2.0).floor());
    // Each corner's two arms run from its outer corner along the edges.
    let mut marks = vec![
        Rect::new(x0 - t, y0 - t, arm_x + t, t),
        Rect::new(x0 - t, y0 - t, t, arm_y + t),
        Rect::new(x1 - arm_x, y0 - t, arm_x + t, t),
        Rect::new(x1, y0 - t, t, arm_y + t),
        Rect::new(x1 - arm_x, y1, arm_x + t, t),
        Rect::new(x1, y1 - arm_y, t, arm_y + t),
        Rect::new(x0 - t, y1, arm_x + t, t),
        Rect::new(x0 - t, y1 - arm_y, t, arm_y + t),
    ];
    let bar = whole(EDGE_BAR_POINTS);
    let (mx, my) = (
        (x0 + w / 2.0 - bar / 2.0).round(),
        (y0 + h / 2.0 - bar / 2.0).round(),
    );
    // An edge bar only where it clears both brackets.
    if w >= 2.0 * arm_x + bar + 2.0 * t {
        marks.extend([Rect::new(mx, y0 - t, bar, t), Rect::new(mx, y1, bar, t)]);
    }
    if h >= 2.0 * arm_y + bar + 2.0 * t {
        marks.extend([Rect::new(x0 - t, my, t, bar), Rect::new(x1, my, t, bar)]);
    }
    let marks: Vec<Rect> = marks.into_iter().map(inside).collect();
    let halo = Color {
        r: 0,
        g: 0,
        b: 0,
        a: HALO_ALPHA,
    };
    let edge = whole(0.5);
    for m in &marks {
        fill(pixmap, m.inset(-edge), halo);
    }
    // The outline, then the marks over it.
    let o = whole(CROP_OUTLINE_POINTS).min(w).min(h);
    for r in [
        Rect::new(x0, y0, w, o),
        Rect::new(x0, y1 - o, w, o),
        Rect::new(x0, y0, o, h),
        Rect::new(x1 - o, y0, o, h),
    ] {
        fill(pixmap, r, Color::WHITE);
    }
    for m in &marks {
        fill(pixmap, *m, Color::WHITE);
    }
}

/// `r` (device pixels, whole) filled with `color`, without anti-aliasing.
fn fill(pixmap: &mut PixmapMut, r: Rect, color: Color) {
    let mut p = paint(color);
    p.anti_alias = false;
    if let Some(r) = tiny_skia::Rect::from_xywh(r.x, r.y, r.w, r.h) {
        pixmap.fill_rect(r, &p, Transform::identity(), None);
    }
}

fn outline(pixmap: &mut PixmapMut, d: Rect, width: f32, color: Color) {
    if let Some(r) = tiny_skia::Rect::from_xywh(d.x, d.y, d.w.max(0.01), d.h.max(0.01)) {
        let path = PathBuilder::from_rect(r);
        let stroke = Stroke {
            width,
            ..Stroke::default()
        };
        pixmap.stroke_path(&path, &paint(color), &stroke, Transform::identity(), None);
    }
}

/// An accent disc `diameter` across centred on `c`, with a white rim.
fn round_handle(pixmap: &mut PixmapMut, c: Point, diameter: f32, rim: f32) {
    let radius = (diameter / 2.0).max(2.0);
    for (r, color) in [(radius, Color::WHITE), ((radius - rim).max(1.0), ACCENT)] {
        if let Some(path) = PathBuilder::from_circle(c.x, c.y, r) {
            pixmap.fill_path(
                &path,
                &paint(color),
                tiny_skia::FillRule::Winding,
                Transform::identity(),
                None,
            );
        }
    }
}
