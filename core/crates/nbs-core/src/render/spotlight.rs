//! The spotlight dim: one layer per document, however many spotlights it
//! has. Black at the opacity of the strongest spotlight covers the whole
//! output, with a hole for every spotlight's shape (their union, with
//! anti-aliased edges, so an overlap is never dimmed twice). The renderer
//! draws it at the z-position of the lowest spotlight, so annotations above
//! that one stay bright.

use tiny_skia::{FillRule, Mask, Paint, Path, PathBuilder, PixmapMut, Transform};

use super::Frame;
use super::shapes::rounded_rect;
use crate::document::{Document, SPOTLIGHT_CORNER_POINTS, Shape, SpotlightForm};
use crate::geometry::Rect;

/// Lays the dim over all of `out`; nothing without spotlights.
pub(crate) fn draw_dim(out: &mut PixmapMut, frame: &Frame, doc: &Document) {
    let Some((_, strength)) = doc.spotlight_layer() else {
        return;
    };
    let Some(mut mask) = Mask::new(out.width(), out.height()) else {
        return;
    };
    for a in &doc.annotations {
        if let Shape::Spotlight { rect, form, .. } = a.shape
            && !a.shape.is_degenerate()
            && let Some(path) = hole(
                rect.normalised(),
                form,
                SPOTLIGHT_CORNER_POINTS * frame.scale,
            )
        {
            mask.fill_path(&path, FillRule::Winding, true, frame.transform);
        }
    }
    mask.invert();
    let mut paint = Paint::default();
    paint.set_color_rgba8(0, 0, 0, (strength * 255.0).round() as u8);
    let Some(whole) = tiny_skia::Rect::from_xywh(0.0, 0.0, out.width() as f32, out.height() as f32)
    else {
        return;
    };
    out.fill_rect(whole, &paint, Transform::identity(), Some(&mask));
}

/// A spotlight's undimmed shape, in image pixels.
fn hole(r: Rect, form: SpotlightForm, radius: f32) -> Option<Path> {
    if !r.is_finite() || !(r.w > 0.0 && r.h > 0.0) {
        return None;
    }
    match form {
        SpotlightForm::RoundedRect => rounded_rect(r, radius),
        SpotlightForm::Rect => rounded_rect(r, 0.0),
        SpotlightForm::Ellipse => {
            PathBuilder::from_oval(tiny_skia::Rect::from_xywh(r.x, r.y, r.w, r.h)?)
        }
    }
}
