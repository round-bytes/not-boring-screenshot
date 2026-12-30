//! Effects that depend on what lies beneath them: highlighter, blur and
//! pixelate, plus black-out, which replaces pixels the same way. Each works on the composite below it (the base plus every lower
//! annotation), never on the raw base, so stacking a highlighter or a second
//! blur on a redaction cannot re-reveal the original. Patches are computed at
//! image resolution, clamped to the image, and cached per annotation under a
//! key that covers the lower annotations they saw; at zooms below 100% a
//! downsampled copy is cached too.
//!
//! Blur, pixelate and black-out replace the destination pixels (no blending,
//! whole pixels, no anti-aliasing), so nothing of the original shows through
//! where the image is translucent. The highlighter multiplies the composite.

use std::collections::HashMap;

use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{Rng, SeedableRng};
use tiny_skia::{
    BlendMode, FillRule, FilterQuality, IntRect, LineCap, Mask, Paint, Path, PathBuilder, Pattern,
    Pixmap, PixmapMut, SpreadMode, Stroke, Transform,
};

use super::composite::blur_channels_extended;
use super::shapes::{catmull_rom, round_stroke, rounded_rect};
use super::{Frame, Image};
use crate::document::{Annotation, AnnotationId, Color, Document, Shape, Style, metrics};

use crate::geometry::{Point, Rect};

/// The scale a blur or pixelate is computed at: the document's, times 1 at
/// effect strength 0 (the standard sizes) up to 4 at strength 1. A strength
/// out of range or not a number counts as 0 or 1, never weaker than the
/// standard. Every size an effect has (block, sigma, read margin, preview
/// factor) follows this scale, and so does its cache key.
pub(crate) fn effect_scale(style: &Style, scale: f32) -> f32 {
    let strength = if style.effect_strength.is_nan() {
        0.0
    } else {
        style.effect_strength.clamp(0.0, 1.0)
    };
    scale * (1.0 + (MAX_STRENGTH_FACTOR - 1.0) * strength)
}

/// How much larger the block and the blur are at strength 1.
const MAX_STRENGTH_FACTOR: f32 = 4.0;

/// How far beyond its region an effect reads, in pixels, at the effect's
/// scale (see `effect_scale`).
pub(crate) fn read_margin(shape: &Shape, scale: f32) -> i32 {
    match shape {
        // The cast saturates; the read area is clamped to the image anyway.
        // A secure blur reads its own area and nothing beyond it.
        Shape::Blur { seed: None, .. } => ((BLUR_SIGMA * scale * 3.0).ceil() as i32).max(0),
        _ => 0,
    }
}

/// `region` grown by `margin` on every side and clamped to a `w` x `h`
/// image: what an effect reads. Never larger than the image.
pub(crate) fn read_area(region: IntRect, margin: i32, w: u32, h: u32) -> Option<IntRect> {
    let (w, h) = (
        i32::try_from(w).unwrap_or(i32::MAX),
        i32::try_from(h).unwrap_or(i32::MAX),
    );
    IntRect::from_ltrb(
        region.x().saturating_sub(margin).max(0),
        region.y().saturating_sub(margin).max(0),
        region.right().saturating_add(margin).min(w),
        region.bottom().saturating_add(margin).min(h),
    )
}

/// What a blur preview was computed from: everything except the blur's own
/// rectangle.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct PreviewKey {
    pub id: AnnotationId,
    pub scale_bits: u32,
    pub factor: u32,
    pub hidden: Option<AnnotationId>,
    /// A hash of every lower annotation, anywhere in the image.
    pub below: u64,
}

/// The whole composite beneath a blur being dragged, blurred at
/// `1 / factor` of the image's resolution.
pub(crate) struct BlurPreview {
    pub key: PreviewKey,
    pub factor: u32,
    pub pixmap: Pixmap,
}

/// The reduction for a blur preview: one preview pixel per a quarter of
/// the blur's sigma, so the preview is well sampled and still smooth when
/// scaled back up.
pub(crate) fn preview_factor(scale: f32) -> u32 {
    ((BLUR_SIGMA * scale / 4.0).floor() as u32).max(1)
}

/// The base reduced by `factor` in each direction, each pixel the mean of
/// its `factor` x `factor` block (partial blocks at the right and bottom).
pub(crate) fn downsample_base(base: &Image, factor: u32) -> Option<Pixmap> {
    let f = factor.max(1) as usize;
    let (w, h) = (base.width as usize, base.height as usize);
    let (lw, lh) = (w.div_ceil(f), h.div_ceil(f));
    let mut out = vec![0u8; lw * lh * 4];
    let mut sums = vec![0u32; lw * 4];
    for by in 0..lh {
        sums.fill(0);
        let y0 = by * f;
        let y1 = (y0 + f).min(h);
        for y in y0..y1 {
            let row = base.data.get(y * w * 4..(y + 1) * w * 4)?;
            for (x, px) in row.as_chunks::<4>().0.iter().enumerate() {
                let s = &mut sums[(x / f) * 4..(x / f) * 4 + 4];
                s[0] += px[0] as u32;
                s[1] += px[1] as u32;
                s[2] += px[2] as u32;
                s[3] += px[3] as u32;
            }
        }
        for bx in 0..lw {
            let x0 = bx * f;
            let n = (((x0 + f).min(w) - x0) * (y1 - y0)) as u32;
            for c in 0..4 {
                out[(by * lw + bx) * 4 + c] = ((sums[bx * 4 + c] + n / 2) / n) as u8;
            }
        }
    }
    Pixmap::from_vec(out, tiny_skia::IntSize::from_wh(lw as u32, lh as u32)?)
}

/// The blur of a reduced composite, at the blur's sigma scaled down to it.
pub(crate) fn blur_preview(composite: &Pixmap, factor: u32, scale: f32) -> Option<Pixmap> {
    let image = Image {
        data: composite.data(),
        width: composite.width(),
        height: composite.height(),
    };
    let whole = IntRect::from_xywh(0, 0, composite.width(), composite.height())?;
    blur(&image, whole, BLUR_SIGMA * scale / factor.max(1) as f32)
}

impl BlurPreview {
    /// Replaces the whole-pixel `region` (image pixels), snapped outward in
    /// output pixels, with the preview scaled back up: the same pixels a
    /// finished blur replaces, with the same blend and no anti-aliasing.
    pub fn draw(&self, out: &mut PixmapMut, frame: &Frame, region: IntRect) {
        let Some(path) = snapped_device_path(frame, region) else {
            return;
        };
        let f = self.factor as f32;
        let to_image = Transform::from_scale(f, f);
        let paint = Paint {
            shader: Pattern::new(
                self.pixmap.as_ref(),
                SpreadMode::Pad,
                FilterQuality::Bilinear,
                1.0,
                frame.transform.pre_concat(to_image),
            ),
            blend_mode: BlendMode::Source,
            anti_alias: false,
            ..Paint::default()
        };
        out.fill_path(
            &path,
            &paint,
            FillRule::Winding,
            Transform::identity(),
            None,
        );
    }
}

/// Highlighter: multiply at this strength; a rectangle's corners have this
/// radius (points), a marker's ends a quarter of its width.
const HIGHLIGHT_STRENGTH: f32 = 0.3;
const HIGHLIGHT_RADIUS: f32 = 3.0;
const MARKER_END_RADIUS: f32 = 0.25;
/// Blur sigma and pixelate block size, in points.
const BLUR_SIGMA: f32 = 12.0;
const PIXELATE_BLOCK: f32 = 10.0;
/// How far a secure blur softens its blocks, in blocks: enough that their
/// edges do not show.
const SECURE_BLUR_SIGMA: f32 = 0.6;
/// Pixelate jitter per channel: -12...12.
const PIXELATE_JITTER: i32 = 12;

/// What a cached effect was computed from.
#[derive(Clone, Debug, PartialEq)]
pub(crate) struct Key {
    pub shape: Shape,
    pub color: Color,
    /// The stroke width, which a marker's area depends on.
    pub width_bits: u32,
    /// The effect's scale (`effect_scale`): the document's and the strength.
    pub scale_bits: u32,
    /// A hash of every lower annotation that reaches the area read.
    pub below: u64,
}

struct Entry {
    key: Key,
    /// The image-pixel area the patch covers.
    region: IntRect,
    /// The effect at image resolution.
    full: Pixmap,
    /// A copy for one zoom below 100%: (zoom bits, pixmap).
    scaled: Option<(u32, Pixmap)>,
}

#[derive(Default)]
pub(crate) struct EffectCache {
    entries: HashMap<AnnotationId, Entry>,
}

impl EffectCache {
    /// Drops entries of annotations no longer in the document, or no longer
    /// an effect with a patch (a blur converted to a black-out).
    pub fn retain(&mut self, doc: &Document) {
        self.entries.retain(|id, _| {
            doc.get(*id).is_some_and(|a| {
                matches!(
                    a.shape,
                    Shape::Highlighter { .. }
                        | Shape::Marker { .. }
                        | Shape::Blur { .. }
                        | Shape::Pixelate { .. }
                )
            })
        });
    }

    pub fn is_fresh(&self, id: AnnotationId, key: &Key) -> bool {
        self.entries.get(&id).is_some_and(|e| e.key == *key)
    }

    pub fn insert(&mut self, id: AnnotationId, key: Key, region: IntRect, full: Pixmap) {
        self.entries.insert(
            id,
            Entry {
                key,
                region,
                full,
                scaled: None,
            },
        );
    }

    pub fn remove(&mut self, id: AnnotationId) {
        self.entries.remove(&id);
    }

    /// Draws the cached patch of `a` (see `is_fresh` / `insert`).
    pub fn draw(&mut self, out: &mut PixmapMut, frame: &Frame, a: &Annotation) {
        let Some(rect) = area(a, frame.scale) else {
            return;
        };
        let Some(entry) = self.entries.get_mut(&a.id) else {
            return;
        };

        // Below 100% draw from an area-averaged copy, so fine detail (text
        // under a highlighter) does not alias.
        let zoom = frame.zoom;
        let use_scaled = zoom < 0.999;
        if use_scaled
            && entry
                .scaled
                .as_ref()
                .is_none_or(|(bits, _)| *bits != zoom.to_bits())
        {
            let w = ((entry.region.width() as f32 * zoom).ceil() as u32).max(1);
            let h = ((entry.region.height() as f32 * zoom).ceil() as u32).max(1);
            entry.scaled = downsample(&entry.full, w, h).map(|p| (zoom.to_bits(), p));
        }
        let patch = match (&entry.scaled, use_scaled) {
            (Some((_, p)), true) => p,
            _ => &entry.full,
        };

        let region = entry.region;
        let sx = region.width() as f32 / patch.width() as f32;
        let sy = region.height() as f32 / patch.height() as f32;
        let to_image = Transform::from_row(sx, 0.0, 0.0, sy, region.x() as f32, region.y() as f32);
        // Exact pixels at 100% and above 200%; smooth in between.
        let aligned = (frame.zoom - 1.0).abs() < 1e-4 && patch.width() == region.width();
        let quality = if aligned || frame.zoom >= 2.0 {
            FilterQuality::Nearest
        } else {
            FilterQuality::Bilinear
        };
        let clip = Rect::new(
            region.x() as f32,
            region.y() as f32,
            region.width() as f32,
            region.height() as f32,
        );

        match &a.shape {
            Shape::Highlighter { .. } | Shape::Marker { .. } => {
                // A multiply of the composite, which already holds whatever
                // the overlay has drawn beneath; replace with coverage.
                let shape = match &a.shape {
                    Shape::Marker { points } => {
                        marker_body(points, metrics::marker_px(&a.style, frame.scale))
                            .map(|(body, grown)| (body, Some(grown)))
                    }
                    _ => rect
                        .intersect(clip)
                        .and_then(|area| {
                            clipped_rounded(rect, area, HIGHLIGHT_RADIUS * frame.scale)
                        })
                        .map(|path| (path, None)),
                };
                let Some((path, grown)) = shape else { return };
                let paint = Paint {
                    shader: Pattern::new(patch.as_ref(), SpreadMode::Pad, quality, 1.0, to_image),
                    blend_mode: BlendMode::Source,
                    anti_alias: true,
                    ..Paint::default()
                };
                // The patch ends with the image: so does the stroke.
                let mask = grown
                    .is_some()
                    .then(|| image_mask(out, frame, clip))
                    .flatten();
                let mask = mask.as_ref();
                out.fill_path(&path, &paint, FillRule::Winding, frame.transform, mask);
                if let Some(grown) = grown {
                    out.stroke_path(&path, &paint, &grown, frame.transform, mask);
                }
            }
            _ => {
                // Blur and pixelate: the whole-pixel region, snapped outward
                // in output pixels too, replaced outright.
                let Some(path) = snapped_device_path(frame, region) else {
                    return;
                };
                let paint = Paint {
                    shader: Pattern::new(
                        patch.as_ref(),
                        SpreadMode::Pad,
                        quality,
                        1.0,
                        frame.transform.pre_concat(to_image),
                    ),
                    blend_mode: BlendMode::Source,
                    anti_alias: false,
                    ..Paint::default()
                };
                out.fill_path(
                    &path,
                    &paint,
                    FillRule::Winding,
                    Transform::identity(),
                    None,
                );
            }
        }
    }
}

fn rect_path(r: Rect) -> Option<Path> {
    Some(PathBuilder::from_rect(tiny_skia::Rect::from_xywh(
        r.x, r.y, r.w, r.h,
    )?))
}

/// The whole-pixel image `region` in output pixels, snapped outward to whole
/// output pixels and clamped to the output: the exact pixels a redaction
/// replaces. None when nothing of it is in the output.
fn snapped_device_path(frame: &Frame, region: IntRect) -> Option<Path> {
    let clip = Rect::new(
        region.x() as f32,
        region.y() as f32,
        region.width() as f32,
        region.height() as f32,
    );
    let device = frame.device_rect(clip);
    let x0 = device.x.floor().max(0.0);
    let y0 = device.y.floor().max(0.0);
    let x1 = device.right().ceil().min(frame.out_width as f32);
    let y1 = device.bottom().ceil().min(frame.out_height as f32);
    if !(x1 > x0 && y1 > y0) {
        return None;
    }
    rect_path(Rect::new(x0, y0, x1 - x0, y1 - y0))
}

/// Black-out: opaque black replacing the whole-pixel `region` (image pixels)
/// outright, over the same pixels a blur or pixelate there replaces. It reads
/// nothing beneath, so it needs no cache.
pub(crate) fn draw_black_out(out: &mut PixmapMut, frame: &Frame, region: IntRect) {
    let Some(path) = snapped_device_path(frame, region) else {
        return;
    };
    let mut paint = Paint {
        blend_mode: BlendMode::Source,
        anti_alias: false,
        ..Paint::default()
    };
    paint.set_color_rgba8(0, 0, 0, 255);
    out.fill_path(
        &path,
        &paint,
        FillRule::Winding,
        Transform::identity(),
        None,
    );
}

/// The image area an effect covers, in pixels.
pub(crate) fn area(a: &Annotation, scale: f32) -> Option<Rect> {
    match &a.shape {
        Shape::Marker { points } => {
            Rect::bounding(points).map(|r| r.inset(-metrics::marker_px(&a.style, scale) / 2.0))
        }
        shape => shape.rect().map(Rect::normalised),
    }
}

/// A mask of the image area `clip`.
fn image_mask(out: &PixmapMut, frame: &Frame, clip: Rect) -> Option<Mask> {
    let mut mask = Mask::new(out.width(), out.height())?;
    let path = rect_path(clip)?;
    mask.fill_path(&path, FillRule::Winding, true, frame.transform);
    Some(mask)
}

/// The inner half of a marker's stroke and the round-cornered line that
/// grows it to its full width: together flat ends with rounded corners, and
/// round turns.
fn marker_body(points: &[Point], width: f32) -> Option<(Path, Stroke)> {
    let grown = 2.0 * MARKER_END_RADIUS * width;
    let inner = Stroke {
        line_cap: LineCap::Butt,
        ..round_stroke(width - grown)
    };
    let body = catmull_rom(points)?.stroke(&inner, 1.0)?;
    Some((body, round_stroke(grown)))
}

/// The rounded highlighter shape. When the image clips it, the clipped edges
/// are straight (the rounding belongs to the full rectangle).
fn clipped_rounded(full: Rect, area: Rect, radius: f32) -> Option<Path> {
    if full == area {
        rounded_rect(full, radius)
    } else {
        rect_path(area)
    }
}

/// The effect's patch for `region` (image pixels). `src` holds the
/// composite below the effect for the image area `src_rect`, which covers
/// `region` plus the effect's read margin, clamped to the image.
pub(crate) fn compute(
    src: &Image,
    src_rect: IntRect,
    region: IntRect,
    shape: &Shape,
    color: Color,
    scale: f32,
) -> Option<Pixmap> {
    let local = IntRect::from_xywh(
        region.x() - src_rect.x(),
        region.y() - src_rect.y(),
        region.width(),
        region.height(),
    )?;
    match shape {
        Shape::Highlighter { .. } | Shape::Marker { .. } => highlight(src, local, color),
        Shape::Blur { seed: None, .. } => blur(src, local, BLUR_SIGMA * scale),
        Shape::Blur {
            rect,
            seed: Some(seed),
        } => {
            let r = rect
                .normalised()
                .translated(-src_rect.x() as f32, -src_rect.y() as f32);
            secure_blur(
                src,
                local,
                r,
                (PIXELATE_BLOCK * scale).round().max(1.0),
                *seed,
            )
        }
        Shape::Pixelate { rect, seed } => {
            let r = rect
                .normalised()
                .translated(-src_rect.x() as f32, -src_rect.y() as f32);
            pixelate(
                src,
                local,
                r,
                (PIXELATE_BLOCK * scale).round().max(1.0),
                *seed,
            )
        }
        _ => None,
    }
}

/// `rect` rounded outward to whole pixels and clamped to a `w` x `h` image.
pub(crate) fn snapped_region(rect: Rect, w: u32, h: u32) -> Option<IntRect> {
    if !rect.is_finite() {
        return None;
    }
    let rect = rect.normalised();
    let x0 = rect.x.floor().max(0.0);
    let y0 = rect.y.floor().max(0.0);
    let x1 = rect.right().ceil().min(w as f32);
    let y1 = rect.bottom().ceil().min(h as f32);
    if !(x1 > x0 && y1 > y0) {
        return None;
    }
    IntRect::from_ltrb(x0 as i32, y0 as i32, x1 as i32, y1 as i32)
}

/// Copies the base pixels of `region`.
fn crop(base: &Image, region: IntRect) -> Option<Pixmap> {
    let (w, h) = (region.width() as usize, region.height() as usize);
    let mut data = Vec::with_capacity(w * h * 4);
    let stride = base.width as usize * 4;
    for y in 0..h {
        let start = (region.y() as usize + y) * stride + region.x() as usize * 4;
        data.extend_from_slice(base.data.get(start..start + w * 4)?);
    }
    Pixmap::from_vec(data, tiny_skia::IntSize::from_wh(w as u32, h as u32)?)
}

/// Multiplies the base by the colour at 0.9 strength. The base's alpha is
/// kept, so premultiplied values stay valid.
fn highlight(base: &Image, region: IntRect, color: Color) -> Option<Pixmap> {
    let mut pixmap = crop(base, region)?;
    let factor = |c: u8| {
        let f = 1.0 - HIGHLIGHT_STRENGTH + HIGHLIGHT_STRENGTH * c as f32 / 255.0;
        (f * 256.0).round() as u32
    };
    let (fr, fg, fb) = (factor(color.r), factor(color.g), factor(color.b));
    for px in pixmap.data_mut().chunks_exact_mut(4) {
        px[0] = ((px[0] as u32 * fr + 128) >> 8) as u8;
        px[1] = ((px[1] as u32 * fg + 128) >> 8) as u8;
        px[2] = ((px[2] as u32 * fb + 128) >> 8) as u8;
    }
    Some(pixmap)
}

/// A Gaussian blur of `src` over `region`, reading the whole of `src` (the
/// region plus a margin inside the image) with its edge pixels extended.
fn blur(src: &Image, region: IntRect, sigma: f32) -> Option<Pixmap> {
    let (w, h) = (src.width as usize, src.height as usize);
    let mut channels: [Vec<f32>; 4] =
        std::array::from_fn(|c| src.data.chunks_exact(4).map(|p| p[c] as f32).collect());
    for channel in channels.iter_mut() {
        blur_channels_extended(channel, w, h, sigma);
    }
    let (rw, rh) = (region.width() as usize, region.height() as usize);
    let (ox, oy) = (region.x() as usize, region.y() as usize);
    let mut data = vec![0u8; rw * rh * 4];
    for y in 0..rh {
        for x in 0..rw {
            let s = (oy + y) * w + ox + x;
            let d = (y * rw + x) * 4;
            let a = channels[3][s].round().clamp(0.0, 255.0);
            data[d + 3] = a as u8;
            for c in 0..3 {
                // Premultiplied: a colour channel never exceeds alpha.
                data[d + c] = channels[c][s].round().clamp(0.0, a) as u8;
            }
        }
    }
    Pixmap::from_vec(data, tiny_skia::IntSize::from_wh(rw as u32, rh as u32)?)
}

/// A blur that cannot be worked back: the mosaic `pixelate` makes of the
/// region, softened. Nothing but the jittered block averages goes into it, so
/// detail finer than a block, and everything outside the region, is gone.
fn secure_blur(base: &Image, region: IntRect, rect: Rect, block: f32, seed: u64) -> Option<Pixmap> {
    let mosaic = pixelate(base, region, rect, block, seed)?;
    let patch = Image {
        data: mosaic.data(),
        width: mosaic.width(),
        height: mosaic.height(),
    };
    let whole = IntRect::from_xywh(0, 0, mosaic.width(), mosaic.height())?;
    blur(&patch, whole, block * SECURE_BLUR_SIGMA)
}

/// Blocks of `block` pixels aligned to the annotation's own corner: each is
/// the mean of its pixels inside `region`, plus a per-block offset from a
/// generator seeded with `seed ^ block_index`. Only the blocks that reach
/// into `region` (already clamped to the image) are summed, so a rectangle
/// far larger than the image costs no more than one that covers it.
fn pixelate(base: &Image, region: IntRect, rect: Rect, block: f32, seed: u64) -> Option<Pixmap> {
    let (rw, rh) = (region.width() as usize, region.height() as usize);
    let grid = BlockGrid::new(region, rect, block);
    // Sum each block's pixels (only those inside the clamped region).
    let mut sums = vec![[0u64; 4]; grid.len()];
    let mut counts = vec![0u64; grid.len()];
    let stride = base.width as usize * 4;
    let mut index = vec![0usize; rw * rh];
    for y in 0..rh {
        let iy = region.y() + y as i32;
        let by = grid.row(iy);
        for x in 0..rw {
            let ix = region.x() + x as i32;
            let b = grid.local(grid.col(ix), by);
            index[y * rw + x] = b;
            let s = iy as usize * stride + ix as usize * 4;
            let px = base.data.get(s..s + 4)?;
            for c in 0..4 {
                sums[b][c] += px[c] as u64;
            }
            counts[b] += 1;
        }
    }
    let colours: Vec<[u8; 4]> = sums
        .iter()
        .zip(&counts)
        .enumerate()
        .map(|(b, (sum, &n))| {
            if n == 0 {
                return [0; 4];
            }
            let mean = |c: usize| ((sum[c] as f64 / n as f64).round()) as i32;
            let a = mean(3).clamp(0, 255);
            let mut rng = ChaCha8Rng::seed_from_u64(seed ^ grid.number(b));
            let mut out = [0u8; 4];
            out[3] = a as u8;
            for (c, slot) in out.iter_mut().enumerate().take(3) {
                let jitter =
                    (rng.next_u32() % (2 * PIXELATE_JITTER as u32 + 1)) as i32 - PIXELATE_JITTER;
                // The jitter applies to the straight colour; premultiply it.
                let offset = (jitter * a + 127) / 255;
                *slot = (mean(c) + offset).clamp(0, a) as u8;
            }
            out
        })
        .collect();
    let mut data = vec![0u8; rw * rh * 4];
    for (i, &b) in index.iter().enumerate() {
        data[i * 4..i * 4 + 4].copy_from_slice(&colours[b]);
    }
    Pixmap::from_vec(data, tiny_skia::IntSize::from_wh(rw as u32, rh as u32)?)
}

/// A pixelate's blocks, anchored at its rectangle's corner, of which only
/// those reaching into the clamped region are held. Block positions are
/// global (counted from the corner, in u64 with saturating casts), so the
/// grid stays aligned whatever part of the rectangle is in view.
struct BlockGrid {
    origin: (f32, f32),
    block: f32,
    /// The rectangle's columns and rows of blocks, at least one each.
    cols: u64,
    rows: u64,
    /// The first and last block column and row reaching into the region.
    first: (u64, u64),
    last: (u64, u64),
    /// Blocks per row when numbering them for their jitter: the
    /// rectangle's columns, or only those reaching into the image when it
    /// runs past the region's right edge, so a rectangle hanging far off
    /// the image matches, inside it, one cut off at the image's edge.
    stride: u64,
}

impl BlockGrid {
    fn new(region: IntRect, rect: Rect, block: f32) -> Self {
        // Float to integer casts saturate, and NaN becomes 0.
        let count = |extent: f32| ((extent / block).ceil() as u64).max(1);
        let (cols, rows) = (count(rect.w), count(rect.h));
        let past_right = rect.right() > region.right() as f32;
        let stride = if past_right {
            count(region.right() as f32 - rect.x).min(cols)
        } else {
            cols
        };
        let mut grid = BlockGrid {
            origin: (rect.x, rect.y),
            block,
            cols,
            rows,
            first: (0, 0),
            last: (0, 0),
            stride,
        };
        grid.first = (grid.col(region.x()), grid.row(region.y()));
        grid.last = (grid.col(region.right() - 1), grid.row(region.bottom() - 1));
        grid
    }

    fn index(&self, px: i32, origin: f32, count: u64) -> u64 {
        (((px as f32 + 0.5 - origin) / self.block).floor().max(0.0) as u64).min(count - 1)
    }

    /// The block column of image column `x`.
    fn col(&self, x: i32) -> u64 {
        self.index(x, self.origin.0, self.cols)
    }

    /// The block row of image row `y`.
    fn row(&self, y: i32) -> u64 {
        self.index(y, self.origin.1, self.rows)
    }

    fn width(&self) -> usize {
        (self.last.0.saturating_sub(self.first.0) + 1) as usize
    }

    /// How many blocks reach into the region: no more than its pixels.
    fn len(&self) -> usize {
        self.width() * (self.last.1.saturating_sub(self.first.1) + 1) as usize
    }

    /// The held block at a global column and row.
    fn local(&self, col: u64, row: u64) -> usize {
        (row - self.first.1) as usize * self.width() + (col - self.first.0) as usize
    }

    /// The jitter number of held block `b`: its global position, row by row.
    fn number(&self, b: usize) -> u64 {
        let (col, row) = (
            self.first.0 + (b % self.width()) as u64,
            self.first.1 + (b / self.width()) as u64,
        );
        row.wrapping_mul(self.stride).wrapping_add(col)
    }
}

/// Area-averaged downsampling to `w` x `h`.
fn downsample(src: &Pixmap, w: u32, h: u32) -> Option<Pixmap> {
    let (sw, sh) = (src.width() as usize, src.height() as usize);
    let (w, h) = (w as usize, h as usize);
    let data = src.data();
    let mut out = vec![0u8; w * h * 4];
    for y in 0..h {
        let y0 = y * sh / h;
        let y1 = ((y + 1) * sh).div_ceil(h).clamp(y0 + 1, sh);
        for x in 0..w {
            let x0 = x * sw / w;
            let x1 = ((x + 1) * sw).div_ceil(w).clamp(x0 + 1, sw);
            let mut sum = [0u32; 4];
            for yy in y0..y1 {
                for xx in x0..x1 {
                    let s = (yy * sw + xx) * 4;
                    for c in 0..4 {
                        sum[c] += data[s + c] as u32;
                    }
                }
            }
            let n = ((y1 - y0) * (x1 - x0)) as u32;
            for c in 0..4 {
                out[(y * w + x) * 4 + c] = ((sum[c] + n / 2) / n) as u8;
            }
        }
    }
    Pixmap::from_vec(out, tiny_skia::IntSize::from_wh(w as u32, h as u32)?)
}
