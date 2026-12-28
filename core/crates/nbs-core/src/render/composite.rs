//! Layers and their soft shadows, composited by hand onto the output.

use tiny_skia::{IntRect, Pixmap, PixmapMut, Transform};

use super::{Frame, SHADOW_ALPHA, SHADOW_BLUR_RADIUS, SHADOW_OFFSET_Y};
use crate::geometry::Rect;

/// Draws something into an offscreen layer covering `device_bounds` (output
/// pixels), then composites its soft drop shadow, when `shadow` is on, and
/// the layer onto `out`. `draw` receives the layer and the image-to-layer
/// transform.
pub(crate) fn with_shadow(
    out: &mut PixmapMut,
    frame: &Frame,
    device_bounds: Rect,
    shadow: bool,
    draw: impl FnOnce(&mut PixmapMut, Transform),
) {
    let sigma = frame.points(SHADOW_BLUR_RADIUS) / 2.0;
    let offset = frame.points(SHADOW_OFFSET_Y).round() as i32;
    let margin = (sigma * 3.0).ceil() as i32 + offset.abs() + 2;
    // The layer covers the shape plus the blur margin, and reaches the same
    // margin past the output's edges so the shadow there is still right.
    let Some(region) = layer_region(device_bounds, frame, margin) else {
        return;
    };
    let Some(mut layer) = Pixmap::new(region.width(), region.height()) else {
        return;
    };
    let to_layer = frame
        .transform
        .post_translate(-region.x() as f32, -region.y() as f32);
    draw(&mut layer.as_mut(), to_layer);

    let shadow_px = shadow.then(|| shadow_alpha(&layer, sigma));
    let (w, h) = (region.width() as i32, region.height() as i32);
    let data = out_data(out);
    let (ow, oh) = (frame.out_width as i32, frame.out_height as i32);
    let layer_px = layer.data();
    for ly in 0..h {
        let oy = region.y() + ly;
        if oy < 0 || oy >= oh {
            continue;
        }
        for lx in 0..w {
            let ox = region.x() + lx;
            if ox < 0 || ox >= ow {
                continue;
            }
            let o = ((oy * ow + ox) * 4) as usize;
            // The shadow pixel at this spot comes from `offset` rows above.
            let sy = ly - offset;
            if let Some(shadow_px) = &shadow_px
                && sy >= 0
                && sy < h
            {
                let a = shadow_px[(sy * w + lx) as usize] * SHADOW_ALPHA;
                if a > 0.0 {
                    over_black(&mut data[o..o + 4], a);
                }
            }
            let l = ((ly * w + lx) * 4) as usize;
            if layer_px[l + 3] != 0 {
                over(&mut data[o..o + 4], &layer_px[l..l + 4]);
            }
        }
    }
}

fn out_data<'b>(out: &'b mut PixmapMut) -> &'b mut [u8] {
    out.data_mut()
}

fn layer_region(device_bounds: Rect, frame: &Frame, margin: i32) -> Option<IntRect> {
    if !device_bounds.is_finite() {
        return None;
    }
    let m = margin as f32;
    let limit = Rect::new(
        -m,
        -m,
        frame.out_width as f32 + 2.0 * m,
        frame.out_height as f32 + 2.0 * m,
    );
    let r = device_bounds.inset(-m).intersect(limit)?;
    let x0 = r.x.floor() as i32;
    let y0 = r.y.floor() as i32;
    let x1 = r.right().ceil() as i32;
    let y1 = r.bottom().ceil() as i32;
    IntRect::from_ltrb(x0, y0, x1, y1)
}

/// The layer's alpha, 0...1, blurred with an approximate Gaussian.
fn shadow_alpha(layer: &Pixmap, sigma: f32) -> Vec<f32> {
    let (w, h) = (layer.width() as usize, layer.height() as usize);
    let mut alpha: Vec<f32> = layer
        .data()
        .chunks_exact(4)
        .map(|p| p[3] as f32 / 255.0)
        .collect();
    gaussian_blur(&mut alpha, w, h, sigma);
    alpha
}

/// How a blur treats pixels beyond the buffer's edges.
#[derive(Clone, Copy, PartialEq)]
enum Edge {
    /// Transparent (shadows).
    Zero,
    /// The edge pixel repeated (blurring the base image).
    Extend,
}

/// Three box blurs approximate a Gaussian of `sigma` (W3C filter effects).
pub(crate) fn gaussian_blur(data: &mut [f32], w: usize, h: usize, sigma: f32) {
    blur3(data, w, h, sigma, Edge::Zero);
}

/// A Gaussian blur of one channel, with edge pixels extended.
pub(crate) fn blur_channels_extended(data: &mut [f32], w: usize, h: usize, sigma: f32) {
    blur3(data, w, h, sigma, Edge::Extend);
}

fn blur3(data: &mut [f32], w: usize, h: usize, sigma: f32, edge: Edge) {
    if !(sigma > 0.25) || w == 0 || h == 0 {
        return;
    }
    let d = (sigma * 3.0 * (2.0 * std::f32::consts::PI).sqrt() / 4.0 + 0.5).floor() as usize;
    if d < 1 {
        return;
    }
    let mut tmp = vec![0f32; data.len()];
    // For odd d: three boxes of size d centred. For even d: two of size d
    // offset by half a pixel each way, then one of size d + 1 centred.
    let passes: [(usize, usize); 3] = if d % 2 == 1 {
        [(d / 2, d / 2), (d / 2, d / 2), (d / 2, d / 2)]
    } else {
        [(d / 2, d / 2 - 1), (d / 2 - 1, d / 2), (d / 2, d / 2)]
    };
    let mut sums = vec![0f32; w];
    for (left, right) in passes {
        // Rows.
        for y in 0..h {
            box_line(
                &data[y * w..(y + 1) * w],
                &mut tmp[y * w..(y + 1) * w],
                left,
                right,
                edge,
            );
        }
        // Columns, swept a row at a time so memory is read in order.
        box_columns(&tmp, data, w, h, left, right, edge, &mut sums);
    }
}

/// `box_line` down every column of `src` into `dst`, all columns at once.
/// Each column gets exactly `box_line`'s additions and subtractions, in the
/// same order, so the result is bit-for-bit what `box_line` would give.
#[allow(clippy::too_many_arguments)]
fn box_columns(
    src: &[f32],
    dst: &mut [f32],
    w: usize,
    h: usize,
    left: usize,
    right: usize,
    edge: Edge,
    sums: &mut [f32],
) {
    let count = (left + right + 1) as f32;
    let row = |i: isize| -> Option<&[f32]> {
        let y = if i >= 0 && (i as usize) < h {
            i as usize
        } else if edge == Edge::Extend {
            i.clamp(0, h as isize - 1) as usize
        } else {
            return None;
        };
        Some(&src[y * w..(y + 1) * w])
    };
    // As `box_line` starts its sums; the sign of a zero never reaches an output.
    sums.fill(-0.0);
    for k in -(left as isize)..=right as isize {
        add_row(sums, row(k));
    }
    for i in 0..h {
        for (d, s) in dst[i * w..(i + 1) * w].iter_mut().zip(sums.iter()) {
            *d = *s / count;
        }
        add_row(sums, row(i as isize + right as isize + 1));
        match row(i as isize - left as isize) {
            Some(r) => sums.iter_mut().zip(r).for_each(|(s, v)| *s -= *v),
            None => sums.iter_mut().for_each(|s| *s -= 0.0),
        }
    }
}

fn add_row(sums: &mut [f32], row: Option<&[f32]>) {
    match row {
        Some(r) => sums.iter_mut().zip(r).for_each(|(s, v)| *s += *v),
        None => sums.iter_mut().for_each(|s| *s += 0.0),
    }
}

/// out[i] = mean of src[i - left ..= i + right].
fn box_line(src: &[f32], dst: &mut [f32], left: usize, right: usize, edge: Edge) {
    let n = src.len();
    let count = (left + right + 1) as f32;
    let at = |i: isize| -> f32 {
        if i >= 0 && (i as usize) < n {
            src[i as usize]
        } else if edge == Edge::Extend {
            src[i.clamp(0, n as isize - 1) as usize]
        } else {
            0.0
        }
    };
    let mut sum: f32 = (-(left as isize)..=right as isize).map(at).sum();
    for i in 0..n {
        dst[i] = sum / count;
        sum += at(i as isize + right as isize + 1);
        sum -= at(i as isize - left as isize);
    }
}

/// Premultiplied source-over of `src` onto `dst`.
pub(crate) fn over(dst: &mut [u8], src: &[u8]) {
    let inv = 255 - src[3] as u32;
    for c in 0..4 {
        dst[c] = (src[c] as u32 + div255(dst[c] as u32 * inv)).min(255) as u8;
    }
}

/// Black at alpha `a` (0...1) over `dst`.
fn over_black(dst: &mut [u8], a: f32) {
    let a8 = (a * 255.0 + 0.5) as u32;
    if a8 == 0 {
        return;
    }
    let inv = 255 - a8.min(255);
    for c in 0..3 {
        dst[c] = div255(dst[c] as u32 * inv) as u8;
    }
    dst[3] = (a8 + div255(dst[3] as u32 * inv)).min(255) as u8;
}

/// x / 255, rounded, for x in 0...65025.
#[inline]
pub(crate) fn div255(x: u32) -> u32 {
    (x + 128 + ((x + 128) >> 8)) >> 8
}
