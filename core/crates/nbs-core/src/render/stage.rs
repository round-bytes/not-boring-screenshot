//! Drawing the stage: the frame's fill, the card's shadow, then the card
//! (the inset in the edge colour, the canvas fill, the capture) clipped to
//! its rounded corners, at frame size, before any annotation. Annotations
//! are then drawn over it as over a capture, through `staged_document`.
//!
//! Nothing a crop or a redaction removed reaches the stage: the capture is
//! drawn only inside the canvas, and the Blurred fill is made from the
//! canvas's part of the capture with every redaction's area left out.

use std::collections::HashMap;
use std::hash::{DefaultHasher, Hash, Hasher};

use tiny_skia::{
    FillRule, FilterQuality, Mask, Path, Pixmap, PixmapMut, PixmapPaint, PixmapRef, Transform,
};

use super::Image;
use super::composite::{blur_channels_extended, gaussian_blur};
use super::gradients;
use super::shapes::{paint, smooth_rect};
use crate::content_bounds::Measures;
use crate::document::{Color, Document};
use crate::geometry::{Rect, Size};
use crate::stage::{Alignment, Fill, Place, Stage, StageGeometry, Tone};

/// One layer of the card's shadow at strength 1, blur and offset in points.
/// The opacity scales with the strength, the sizes with its power `spread`.
struct ShadowLayer {
    sigma: f32,
    offset: f32,
    opacity: f32,
    spread: f32,
}

/// A wide soft layer, then a tight one that sets the card off its ground.
const SHADOW: [ShadowLayer; 2] = [
    ShadowLayer {
        sigma: 101.0,
        offset: 80.0,
        opacity: 0.75,
        spread: 1.25,
    },
    ShadowLayer {
        sigma: 16.5,
        offset: 25.5,
        opacity: 0.45,
        spread: 1.0,
    },
];
/// The Blurred fill's radius: this share of the capture's longer side, and
/// never less than `BLURRED_MIN_RADIUS` pixels. It is computed on a copy
/// reduced by `BLURRED_REDUCTION`.
const BLURRED_SHARE: f32 = 0.08;
const BLURRED_MIN_RADIUS: f32 = 48.0;
const BLURRED_REDUCTION: u32 = 8;
/// The largest side a background image may have, in pixels.
pub const MAX_BACKGROUND_IMAGE_SIDE: u32 = 8192;
/// How many background images a session holds.
pub const MAX_BACKGROUND_IMAGES: usize = 8;

/// Background images by id: premultiplied RGBA8.
#[derive(Default)]
pub struct ImageStore {
    images: HashMap<String, StoredImage>,
    next: u64,
}

struct StoredImage {
    data: Vec<u8>,
    width: u32,
    height: u32,
    /// Changes each time pixels are set under the id.
    generation: u64,
}

impl ImageStore {
    /// Holds `data` under `id`, replacing what was there. Past
    /// `MAX_BACKGROUND_IMAGES`, the image set longest ago that `keep` does
    /// not name is dropped; a document naming it then draws it transparent.
    pub fn insert(&mut self, id: String, data: Vec<u8>, width: u32, height: u32, keep: &[String]) {
        self.next += 1;
        self.images.insert(
            id,
            StoredImage {
                data,
                width,
                height,
                generation: self.next,
            },
        );
        while self.images.len() > MAX_BACKGROUND_IMAGES {
            let oldest = self
                .images
                .iter()
                .filter(|(id, _)| !keep.contains(id))
                .min_by_key(|(_, image)| image.generation)
                .map(|(id, _)| id.clone());
            match oldest {
                Some(id) => self.images.remove(&id),
                None => break,
            };
        }
    }

    pub fn get(&self, id: &str) -> Option<Image<'_>> {
        self.images.get(id).map(|i| Image {
            data: &i.data,
            width: i.width,
            height: i.height,
        })
    }

    pub fn contains(&self, id: &str) -> bool {
        self.images.contains_key(id)
    }

    fn generation(&self, id: &str) -> Option<u64> {
        self.images.get(id).map(|i| i.generation)
    }
}

/// What drawing a stage needs besides the stage and the capture.
#[derive(Clone, Copy)]
pub(crate) struct Extras<'a> {
    /// The inset's colour.
    pub edge: Color,
    /// The redactions' areas, oriented-capture pixels: left out of the
    /// Blurred fill.
    pub hidden: &'a [Rect],
    pub images: Option<&'a ImageStore>,
    /// Pixels per point.
    pub scale: f32,
}

/// What the stage image depends on besides the capture's pixels: whether
/// it is cut from the capture (then only the orientation matters) or drawn
/// (then the whole stage, its geometry and what `extras` gives it). Effects
/// cached over one stage image are stale over another with a different key.
pub(crate) fn stage_key(stage: &Stage, g: &StageGeometry, capture: Size, extras: &Extras) -> u64 {
    let mut h = DefaultHasher::new();
    (capture.w.to_bits(), capture.h.to_bits()).hash(&mut h);
    stage.quarter_turns.hash(&mut h);
    stage.flipped.hash(&mut h);
    if stage.is_cut_from_capture(capture) {
        "cut".hash(&mut h);
        return h.finish();
    }
    "drawn".hash(&mut h);
    let mut drawn = stage.clone();
    // The scale only resizes the result.
    drawn.output_scale = 1.0;
    serde_json::to_string(&drawn)
        .unwrap_or_default()
        .hash(&mut h);
    for r in [g.canvas, g.card, g.frame] {
        [r.x, r.y, r.w, r.h].map(f32::to_bits).hash(&mut h);
    }
    extras.scale.to_bits().hash(&mut h);
    extras.edge.hash(&mut h);
    match stage.background.as_ref().map(|b| &b.fill) {
        Some(Fill::Blurred { .. }) => {
            for r in extras.hidden {
                [r.x, r.y, r.w, r.h].map(f32::to_bits).hash(&mut h);
            }
        }
        Some(Fill::Image { id }) => extras.images.and_then(|s| s.generation(id)).hash(&mut h),
        _ => {}
    }
    h.finish()
}

/// The stage at frame size into `out` (`g.frame` pixels, premultiplied
/// RGBA8). `capture` is the oriented capture; `g` its geometry under
/// `stage`.
pub(crate) fn draw(
    capture: &Image,
    stage: &Stage,
    g: &StageGeometry,
    extras: &Extras,
    out: &mut [u8],
) {
    let (fw, fh) = (g.frame.w as u32, g.frame.h as u32);
    out.fill(0);
    let Some(mut pixmap) = PixmapMut::from_bytes(out, fw, fh) else {
        return;
    };
    // Frame pixels from oriented-capture pixels.
    let to_frame = Transform::from_translate(-g.frame.x, -g.frame.y);
    // Only the capture's part the canvas shows is ever drawn or read.
    let shown = stage.shown_capture(g);
    let Some(b) = &stage.background else {
        draw_canvas(
            &mut pixmap,
            capture,
            stage.canvas_fill,
            g,
            shown,
            to_frame,
            false,
            None,
        );
        return;
    };
    match &b.fill {
        Fill::Gradient { id } => gradients::draw(
            &mut pixmap,
            *id,
            fw as f32,
            fh as f32,
            Transform::identity(),
        ),
        Fill::Color(c) => fill_rect(&mut pixmap, g.frame, *c, to_frame, None),
        Fill::Transparent => {}
        Fill::Blurred { tone } => {
            if let Some(blurred) =
                shown.and_then(|area| blurred(capture, area, extras.hidden, *tone))
            {
                cover(&mut pixmap, blurred.as_ref(), fw as f32, fh as f32);
            }
        }
        Fill::Image { id } => {
            if let Some(image) = extras.images.and_then(|s| s.get(id))
                && let Some(src) = PixmapRef::from_bytes(image.data, image.width, image.height)
            {
                cover(&mut pixmap, src, fw as f32, fh as f32);
            }
        }
    }
    let card = g.card.translated(-g.frame.x, -g.frame.y);
    let radius = corner_radius(b.corners * extras.scale, card);
    let shape = smooth_rect(card, radius, rounded_corners(b.alignment));
    if let Some(shape) = &shape {
        for layer in &SHADOW {
            draw_shadow(&mut pixmap, card, shape, layer, b.shadow, extras.scale);
        }
    }
    let mask = shape
        .filter(|_| radius > 0.0)
        .and_then(|shape| card_mask(fw, fh, &shape));
    // The inset: the card round the canvas.
    let c = g.canvas;
    for band in bands(g.card, c) {
        fill_rect(&mut pixmap, band, extras.edge, to_frame, mask.as_ref());
    }
    draw_canvas(
        &mut pixmap,
        capture,
        stage.canvas_fill,
        g,
        shown,
        to_frame,
        true,
        mask.as_ref(),
    );
}

/// The capture's edge colour, and its content box when auto-balance needs
/// it, for `stage` on `capture`; nothing to measure without a background.
pub(crate) fn measures(capture: &Image, stage: &Stage, scale: f32, hidden: &[Rect]) -> Measures {
    let Some(b) = &stage.background else {
        return Measures::default();
    };
    let size = Size::new(capture.width as f32, capture.height as f32);
    let g = stage.geometry(size, scale, None);
    let shown = stage.shown_capture(&g).unwrap_or_default();
    crate::content_bounds::measure_shown(
        capture,
        g.canvas,
        shown,
        stage.canvas_fill,
        hidden,
        b.auto_balance,
    )
}

/// The corner radius in pixels, at most half the card's shorter side.
fn corner_radius(px: f32, card: Rect) -> f32 {
    if !px.is_finite() || px <= 0.0 {
        return 0.0;
    }
    px.min(card.w.min(card.h) / 2.0).round()
}

/// Which of the card's corners are round, clockwise from the top left: not
/// those on a side it is aligned to, which is the frame's own edge.
fn rounded_corners(at: Alignment) -> [bool; 4] {
    let (left, right) = (at.h != Place::Start, at.h != Place::End);
    let (top, bottom) = (at.v != Place::Start, at.v != Place::End);
    [top && left, top && right, bottom && right, bottom && left]
}

/// The card's shape as a clip, anti-aliased.
fn card_mask(fw: u32, fh: u32, shape: &Path) -> Option<Mask> {
    let mut mask = Mask::new(fw, fh)?;
    mask.fill_path(shape, FillRule::Winding, true, Transform::identity());
    Some(mask)
}

/// `outer` minus `inner` as up to four rectangles: above, below, left and
/// right of it.
fn bands(outer: Rect, inner: Rect) -> Vec<Rect> {
    let Some(i) = inner.intersect(outer) else {
        return vec![outer];
    };
    [
        Rect::new(outer.x, outer.y, outer.w, i.y - outer.y),
        Rect::new(outer.x, i.bottom(), outer.w, outer.bottom() - i.bottom()),
        Rect::new(outer.x, i.y, i.x - outer.x, i.h),
        Rect::new(i.right(), i.y, outer.right() - i.right(), i.h),
    ]
    .into_iter()
    .filter(|b| b.w > 0.0 && b.h > 0.0)
    .collect()
}

/// One layer of the card's soft shadow: black, blurred and moved down. Computed at a reduced resolution: it is
/// soft, so nothing is lost.
fn draw_shadow(
    pixmap: &mut PixmapMut,
    card: Rect,
    shape: &Path,
    shadow: &ShadowLayer,
    strength: f32,
    scale: f32,
) {
    if !(strength > 0.0) || !(scale > 0.0) {
        return;
    }
    let spread = strength.powf(shadow.spread) * scale;
    let sigma = shadow.sigma * spread;
    let offset = (shadow.offset * spread).round();
    let opacity = shadow.opacity * strength;
    let k = (sigma / 4.0).floor().clamp(1.0, 16.0);
    let margin = (sigma * 3.0).ceil();
    let region = card.inset(-margin);
    let (lw, lh) = ((region.w / k).ceil() as u32, (region.h / k).ceil() as u32);
    let Some(mut layer) = Pixmap::new(lw.max(1), lh.max(1)) else {
        return;
    };
    let to_layer = Transform::from_row(1.0 / k, 0.0, 0.0, 1.0 / k, -region.x / k, -region.y / k);
    layer.fill_path(
        shape,
        &paint(Color::BLACK),
        FillRule::Winding,
        to_layer,
        None,
    );
    let mut alpha: Vec<f32> = layer
        .data()
        .as_chunks::<4>()
        .0
        .iter()
        .map(|p| p[3] as f32 / 255.0)
        .collect();
    gaussian_blur(&mut alpha, lw as usize, lh as usize, sigma / k);
    for (px, a) in layer
        .data_mut()
        .as_chunks_mut::<4>()
        .0
        .iter_mut()
        .zip(&alpha)
    {
        let a = (a * opacity * 255.0).round().clamp(0.0, 255.0) as u8;
        *px = [0, 0, 0, a];
    }
    let back = Transform::from_row(k, 0.0, 0.0, k, region.x, region.y + offset);
    let paint = PixmapPaint {
        quality: FilterQuality::Bilinear,
        ..PixmapPaint::default()
    };
    pixmap.draw_pixmap(0, 0, layer.as_ref(), &paint, back, None);
}

/// `src` scaled to cover `w` x `h` (aspect fill), centred.
fn cover(pixmap: &mut PixmapMut, src: PixmapRef, w: f32, h: f32) {
    let (sw, sh) = (src.width() as f32, src.height() as f32);
    let s = (w / sw).max(h / sh);
    let (tx, ty) = ((w - sw * s) / 2.0, (h - sh * s) / 2.0);
    let paint = PixmapPaint {
        quality: FilterQuality::Bilinear,
        ..PixmapPaint::default()
    };
    pixmap.draw_pixmap(
        0,
        0,
        src,
        &paint,
        Transform::from_row(s, 0.0, 0.0, s, tx, ty),
        None,
    );
}

/// The Blurred fill before it is scaled to the frame: the canvas's part of
/// the capture reduced by `BLURRED_REDUCTION`, every redaction's area left
/// out (a block it covers in part is the mean of the rest; one it covers
/// wholly, the mean of everything left), blurred at a radius of at least
/// `BLURRED_SHARE` of the capture's longer side and `BLURRED_MIN_RADIUS`
/// pixels, and toned.
pub(crate) fn blurred(
    capture: &Image,
    canvas: Rect,
    hidden: &[Rect],
    tone: Tone,
) -> Option<Pixmap> {
    let whole = Rect::new(0.0, 0.0, capture.width as f32, capture.height as f32);
    let area = canvas.intersect(whole)?;
    let (x0, y0) = (area.x as usize, area.y as usize);
    let (aw, ah) = (area.w as usize, area.h as usize);
    let f = BLURRED_REDUCTION as usize;
    let (lw, lh) = (aw.div_ceil(f), ah.div_ceil(f));
    let mut sums = vec![[0u64; 4]; lw * lh];
    let mut counts = vec![0u64; lw * lh];
    // Per row, the spans the redactions cover.
    let hidden: Vec<(usize, usize, usize, usize)> = hidden
        .iter()
        .filter_map(|r| r.normalised().intersect(area))
        .map(|r| {
            (
                r.x.floor() as usize,
                r.y.floor() as usize,
                r.right().ceil() as usize,
                r.bottom().ceil() as usize,
            )
        })
        .collect();
    let stride = capture.width as usize * 4;
    for y in y0..y0 + ah {
        let spans: Vec<(usize, usize)> = hidden
            .iter()
            .filter(|h| y >= h.1 && y < h.3)
            .map(|h| (h.0, h.2))
            .collect();
        let row = &capture.data[y * stride..(y + 1) * stride];
        let by = (y - y0) / f;
        for x in x0..x0 + aw {
            if spans.iter().any(|&(a, b)| x >= a && x < b) {
                continue;
            }
            let b = by * lw + (x - x0) / f;
            let px = &row[x * 4..x * 4 + 4];
            for c in 0..4 {
                sums[b][c] += px[c] as u64;
            }
            counts[b] += 1;
        }
    }
    let (total, n) = sums
        .iter()
        .zip(&counts)
        .fold(([0u64; 4], 0u64), |(mut t, n), (s, c)| {
            for i in 0..4 {
                t[i] += s[i];
            }
            (t, n + c)
        });
    let mean = if n == 0 {
        [128u64, 128, 128, 255]
    } else {
        total.map(|t| t / n)
    };
    let mut channels: [Vec<f32>; 4] = std::array::from_fn(|_| vec![0f32; lw * lh]);
    for b in 0..lw * lh {
        for c in 0..4 {
            channels[c][b] = if counts[b] == 0 {
                mean[c] as f32
            } else {
                sums[b][c] as f32 / counts[b] as f32
            };
        }
    }
    let longer = capture.width.max(capture.height) as f32;
    let radius = (BLURRED_SHARE * longer).max(BLURRED_MIN_RADIUS);
    // The radius is about two standard deviations.
    let sigma = radius / 2.0 / f as f32;
    for ch in &mut channels {
        blur_channels_extended(ch, lw, lh, sigma);
    }
    let brightness = match tone {
        Tone::Light => 0.10,
        Tone::Mid => -0.05,
        Tone::Dark => -0.30,
    };
    let mut data = vec![0u8; lw * lh * 4];
    for b in 0..lw * lh {
        let a = channels[3][b].round().clamp(0.0, 255.0);
        for c in 0..3 {
            data[b * 4 + c] = (channels[c][b] + brightness * a).round().clamp(0.0, a) as u8;
        }
        data[b * 4 + 3] = a as u8;
    }
    Pixmap::from_vec(data, tiny_skia::IntSize::from_wh(lw as u32, lh as u32)?)
}

/// The Blurred fill as a `w` x `h` swatch, premultiplied RGBA8.
pub(crate) fn blurred_swatch(
    capture: &Image,
    canvas: Rect,
    hidden: &[Rect],
    tone: Tone,
    w: u32,
    h: u32,
    out: &mut [u8],
) {
    out.fill(0);
    if out.len() != w as usize * h as usize * 4 {
        return;
    }
    let Some(small) = blurred(capture, canvas, hidden, tone) else {
        return;
    };
    if let Some(mut pixmap) = PixmapMut::from_bytes(out, w, h) {
        cover(&mut pixmap, small.as_ref(), w as f32, h as f32);
    }
}

/// The canvas: its fill where it is past `inside`, the capture's part it
/// shows, then the capture's own pixels there. On a transparent frame (no
/// background) they replace what is there, exactly; on a background they
/// are drawn over it, through the card's rounded clip when it has one.
#[allow(clippy::too_many_arguments)]
fn draw_canvas(
    pixmap: &mut PixmapMut,
    capture: &Image,
    canvas_fill: Color,
    g: &StageGeometry,
    inside: Option<Rect>,
    to_frame: Transform,
    on_background: bool,
    clip: Option<&Mask>,
) {
    let past = match inside {
        Some(i) => bands(g.canvas, i),
        None => vec![g.canvas],
    };
    for band in past {
        fill_rect(pixmap, band, canvas_fill, to_frame, clip);
    }
    let Some(i) = inside else { return };
    if !on_background {
        copy_capture(pixmap, capture, i, g.frame);
        return;
    }
    // Only the canvas's part of the capture, at whole pixels.
    let Some(area) = tiny_skia::IntRect::from_xywh(i.x as i32, i.y as i32, i.w as u32, i.h as u32)
    else {
        return;
    };
    let Some(src) = PixmapRef::from_bytes(capture.data, capture.width, capture.height) else {
        return;
    };
    let Some(part) = src.clone_rect(area) else {
        return;
    };
    let paint = PixmapPaint {
        quality: FilterQuality::Nearest,
        ..PixmapPaint::default()
    };
    let (x, y) = ((i.x - g.frame.x) as i32, (i.y - g.frame.y) as i32);
    pixmap.draw_pixmap(x, y, part.as_ref(), &paint, Transform::identity(), clip);
}

/// Copies the capture's pixels of `area` (oriented-capture pixels, whole)
/// to where they are in the frame, replacing what is there.
fn copy_capture(pixmap: &mut PixmapMut, capture: &Image, area: Rect, frame: Rect) {
    let (fw, fh) = (pixmap.width() as i64, pixmap.height() as i64);
    let (x0, y0) = (area.x as i64, area.y as i64);
    let (w, h) = (area.w as i64, area.h as i64);
    let (ox, oy) = (frame.x as i64, frame.y as i64);
    let stride = capture.width as usize * 4;
    let out_stride = fw as usize * 4;
    let data = pixmap.data_mut();
    for y in 0..h {
        let (sy, dy) = (y0 + y, y0 + y - oy);
        if sy < 0 || sy >= capture.height as i64 || dy < 0 || dy >= fh {
            continue;
        }
        // Clip the row to both images.
        let sx0 = x0.max(0).max(ox);
        let sx1 = (x0 + w).min(capture.width as i64).min(ox + fw);
        if sx1 <= sx0 {
            continue;
        }
        let src = sy as usize * stride + sx0 as usize * 4;
        let dst = dy as usize * out_stride + (sx0 - ox) as usize * 4;
        let n = (sx1 - sx0) as usize * 4;
        if let (Some(s), Some(d)) = (capture.data.get(src..src + n), data.get_mut(dst..dst + n)) {
            d.copy_from_slice(s);
        }
    }
}

/// Fills `r` (under `transform`) with `color`, over what is there, through
/// `clip` when given.
fn fill_rect(
    pixmap: &mut PixmapMut,
    r: Rect,
    color: Color,
    transform: Transform,
    clip: Option<&Mask>,
) {
    if let Some(r) = tiny_skia::Rect::from_xywh(r.x, r.y, r.w, r.h) {
        let mut p = paint(color);
        p.anti_alias = false;
        pixmap.fill_rect(r, &p, transform, clip);
    }
}

/// The document as it is drawn over the stage image: every annotation
/// moved by the frame's origin, the image the frame, and no stage of its
/// own. Effects then read the stage and stop at the frame's edges.
pub(crate) fn staged_document(doc: &Document, frame: Rect) -> Document {
    let mut staged = doc.clone();
    for a in &mut staged.annotations {
        a.shape.translate(-frame.x, -frame.y);
    }
    staged.image_size = Size::new(frame.w, frame.h);
    staged.stage = Stage::default();
    staged
}

/// The export's size: the frame times `scale`, rounded, at least 1 x 1.
pub(crate) fn scaled_size(frame: Rect, scale: f32) -> (u32, u32) {
    let s = if scale.is_finite() {
        scale.clamp(0.0, 1.0)
    } else {
        1.0
    };
    let side = |v: f32| ((v * s).round() as u32).max(1);
    (side(frame.w), side(frame.h))
}

/// `src` (`sw` x `sh`, premultiplied RGBA8) reduced to `dw` x `dh` in
/// `out`, each output pixel the area-weighted mean of the source pixels it
/// covers.
pub(crate) fn downscale(src: &[u8], sw: u32, sh: u32, out: &mut [u8], dw: u32, dh: u32) {
    let weights = |from: u32, to: u32| -> Vec<Vec<(usize, f32)>> {
        let step = from as f32 / to as f32;
        (0..to)
            .map(|i| {
                let (a, b) = (i as f32 * step, ((i + 1) as f32 * step).min(from as f32));
                let mut taps = Vec::new();
                let mut x = a.floor() as usize;
                while (x as f32) < b && x < from as usize {
                    let cover = (b.min(x as f32 + 1.0) - a.max(x as f32)).max(0.0);
                    if cover > 0.0 {
                        taps.push((x, cover / (b - a)));
                    }
                    x += 1;
                }
                taps
            })
            .collect()
    };
    let (wx, wy) = (weights(sw, dw), weights(sh, dh));
    let dw = dw as usize;
    // One output row at a time: each source row it covers, reduced across,
    // weighted into it. Two rows of floats, whatever the image's size.
    let mut line = vec![0f32; dw * 4];
    let mut acc = vec![0f32; dw * 4];
    for (oy, taps) in wy.iter().enumerate() {
        acc.fill(0.0);
        for &(y, wy) in taps {
            let row = &src[y * sw as usize * 4..(y + 1) * sw as usize * 4];
            for (ox, xs) in wx.iter().enumerate() {
                let mut px = [0f32; 4];
                for &(x, w) in xs {
                    for c in 0..4 {
                        px[c] += row[x * 4 + c] as f32 * w;
                    }
                }
                line[ox * 4..ox * 4 + 4].copy_from_slice(&px);
            }
            for (a, l) in acc.iter_mut().zip(&line) {
                *a += l * wy;
            }
        }
        for ox in 0..dw {
            let o = (oy * dw + ox) * 4;
            let a = acc[ox * 4 + 3].round().clamp(0.0, 255.0);
            out[o + 3] = a as u8;
            for c in 0..3 {
                // Premultiplied: a colour never exceeds its alpha.
                out[o + c] = acc[ox * 4 + c].round().clamp(0.0, a) as u8;
            }
        }
    }
}
