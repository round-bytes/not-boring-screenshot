//! Snapping a crop frame's edges to guides: the image's edges and centre
//! lines, and the bounds of every annotation.

use crate::geometry::Rect;

/// Guide lines in image pixels: `xs` are vertical lines, `ys` horizontal.
#[derive(Clone, Debug, Default, PartialEq)]
pub(crate) struct Guides {
    pub xs: Vec<f32>,
    pub ys: Vec<f32>,
}

impl Guides {
    /// The image's edges and centre lines, then each rectangle's edges.
    pub(crate) fn new(image: Rect, bounds: impl IntoIterator<Item = Rect>) -> Guides {
        let mut xs = vec![image.x, image.center().x, image.right()];
        let mut ys = vec![image.y, image.center().y, image.bottom()];
        for r in bounds
            .into_iter()
            .filter(|r| r.is_finite())
            .map(Rect::normalised)
        {
            xs.extend([r.x, r.right()]);
            ys.extend([r.y, r.bottom()]);
        }
        Guides { xs, ys }
    }
}

/// The guide nearest `value` when it is within `threshold` (inclusive),
/// else `value`. On a tie the guide listed first wins. Guides that are not
/// finite are ignored.
pub fn snap(value: f32, guides: &[f32], threshold: f32) -> f32 {
    nearest(value, guides, threshold).unwrap_or(value)
}

fn nearest(value: f32, guides: &[f32], threshold: f32) -> Option<f32> {
    guides
        .iter()
        .copied()
        .filter(|g| g.is_finite() && (g - value).abs() <= threshold)
        .min_by(|a, b| (a - value).abs().total_cmp(&(b - value).abs()))
}

/// How far to shift a span whose edges (and centre) are `edges` so that the
/// one nearest a guide lands on it; 0 when none is within `threshold`.
pub(crate) fn snap_shift(edges: &[f32], guides: &[f32], threshold: f32) -> f32 {
    edges
        .iter()
        .filter_map(|&e| nearest(e, guides, threshold).map(|g| g - e))
        .min_by(|a, b| a.abs().total_cmp(&b.abs()))
        .unwrap_or(0.0)
}
