//! The twenty built-in gradients: each a linear gradient at an angle with
//! two stops, plus up to two soft radial glows. All drawn by tiny-skia.

use tiny_skia::{
    GradientStop, LinearGradient, Paint, PixmapMut, RadialGradient, SpreadMode, Transform,
};

use crate::stage::GRADIENT_COUNT;

/// A glow: its centre in frame-relative units, its radius as a fraction of
/// the frame's longer side, and its colour, fading to transparent.
type Glow = (f32, f32, f32, u32);

struct Gradient {
    /// CSS convention: 0 points up, 90 right, 180 down.
    angle: f32,
    from: u32,
    to: u32,
    glows: &'static [Glow],
}

const fn g(angle: f32, from: u32, to: u32, glows: &'static [Glow]) -> Gradient {
    Gradient {
        angle,
        from,
        to,
        glows,
    }
}

const GRADIENTS: [Gradient; GRADIENT_COUNT as usize] = [
    g(
        135.0,
        0xFF5F8F,
        0x6A5BFF,
        &[(0.2, 0.8, 0.6, 0xFF9A5A), (0.9, 0.1, 0.5, 0x3EC8FF)],
    ), // Orchid
    g(180.0, 0x3A3FD9, 0xB06BF0, &[(0.5, 1.0, 0.6, 0xF08ACB)]), // Twilight
    g(160.0, 0x0B1E5B, 0x1F4FB8, &[(0.8, 0.2, 0.5, 0x3D7BFF)]), // Abyss
    g(
        140.0,
        0x2F8F8A,
        0xBFE8B0,
        &[(0.1, 0.9, 0.5, 0x6FD3E0), (0.9, 0.1, 0.4, 0xD9F5C4)],
    ), // Lagoon
    g(150.0, 0xFF6B6B, 0xFF9F45, &[(0.9, 0.9, 0.5, 0xFFC36B)]), // Ember
    g(
        125.0,
        0x29C5F6,
        0x7B2FF7,
        &[(0.5, 0.2, 0.5, 0xF05AD8), (0.1, 0.9, 0.4, 0x2FE0C8)],
    ), // Prism
    g(170.0, 0xE9EEF2, 0xF7D9D9, &[(0.8, 0.8, 0.5, 0xD9E8F2)]), // Pearl
    g(155.0, 0xCBD5DB, 0xF2C6A8, &[(0.2, 0.2, 0.5, 0xE6ECEF)]), // Dune
    g(135.0, 0x6C7BFF, 0x7FD8FF, &[(0.3, 0.7, 0.5, 0x9C6BFF)]), // Glacier
    g(165.0, 0x07051A, 0x3B1E9A, &[(0.9, 0.9, 0.5, 0x6A3BFF)]), // Midnight
    g(180.0, 0x13294B, 0xF2A65A, &[(0.5, 0.5, 0.5, 0x4F7CAC)]), // Dusk
    g(180.0, 0x7C93D6, 0xE2B8D8, &[]),                          // Haze
    g(
        120.0,
        0xB8A6F2,
        0xF2C1E6,
        &[(0.3, 0.3, 0.4, 0x8E7BE8), (0.8, 0.7, 0.4, 0xA9D1FF)],
    ), // Silk
    g(145.0, 0x3A1030, 0xD6453D, &[(0.8, 0.2, 0.5, 0x7A1E3A)]), // Garnet
    g(
        135.0,
        0x100B3D,
        0xC2307A,
        &[(0.2, 0.2, 0.5, 0x2F3BD9), (0.9, 0.9, 0.4, 0xFF6B5A)],
    ), // Nebula
    g(130.0, 0x8E8BFF, 0xFF9FCF, &[(0.1, 0.9, 0.5, 0xFF7EB6)]), // Candy
    g(140.0, 0xFF3D3D, 0xFFD45A, &[(0.8, 0.3, 0.5, 0xFF8A3D)]), // Blaze
    g(150.0, 0x2B6BE0, 0xFFC83D, &[(0.5, 0.9, 0.5, 0xF0553D)]), // Kite
    g(
        135.0,
        0x1A0B1F,
        0xE8452B,
        &[(0.4, 0.3, 0.4, 0xF2E6E6), (0.8, 0.8, 0.4, 0x5A1FB8)],
    ), // Lava
    g(125.0, 0x7C6BFF, 0xFF8E6B, &[(0.9, 0.2, 0.5, 0xFF6BB0)]), // Sorbet
];

fn colour(hex: u32, alpha: f32) -> tiny_skia::Color {
    let c = |shift: u32| ((hex >> shift) & 0xFF) as f32 / 255.0;
    tiny_skia::Color::from_rgba(c(16), c(8), c(0), alpha).unwrap_or(tiny_skia::Color::BLACK)
}

/// Fills `w` x `h` pixels at the pixmap's origin, under `transform`, with
/// gradient `id`; an unknown id draws nothing.
pub(crate) fn draw(pixmap: &mut PixmapMut, id: u8, w: f32, h: f32, transform: Transform) {
    let Some(grad) = GRADIENTS.get(id as usize) else {
        return;
    };
    let Some(rect) = tiny_skia::Rect::from_xywh(0.0, 0.0, w, h) else {
        return;
    };
    let theta = grad.angle.to_radians();
    let (dx, dy) = (theta.sin(), -theta.cos());
    // The gradient line's length, as CSS defines it for an angle.
    let half = (w * dx.abs() + h * dy.abs()) / 2.0;
    let (cx, cy) = (w / 2.0, h / 2.0);
    let start = tiny_skia::Point::from_xy(cx - dx * half, cy - dy * half);
    let end = tiny_skia::Point::from_xy(cx + dx * half, cy + dy * half);
    let stops = vec![
        GradientStop::new(0.0, colour(grad.from, 1.0)),
        GradientStop::new(1.0, colour(grad.to, 1.0)),
    ];
    let mut paint = Paint {
        anti_alias: false,
        ..Paint::default()
    };
    if let Some(shader) =
        LinearGradient::new(start, end, stops, SpreadMode::Pad, Transform::identity())
    {
        paint.shader = shader;
        pixmap.fill_rect(rect, &paint, transform, None);
    }
    let longer = w.max(h);
    for &(gx, gy, r, hex) in grad.glows {
        let centre = tiny_skia::Point::from_xy(gx * w, gy * h);
        // Soft: most of the colour near the centre, none at the radius.
        let stops = vec![
            GradientStop::new(0.0, colour(hex, 0.9)),
            GradientStop::new(0.5, colour(hex, 0.35)),
            GradientStop::new(1.0, colour(hex, 0.0)),
        ];
        if let Some(shader) = RadialGradient::new(
            centre,
            0.0,
            centre,
            r * longer,
            stops,
            SpreadMode::Pad,
            Transform::identity(),
        ) {
            paint.shader = shader;
            pixmap.fill_rect(rect, &paint, transform, None);
        }
    }
}

/// Gradient `id` filling a `size` x `size` square, premultiplied RGBA8, for
/// the panel's swatches. `out` must hold `size * size * 4` bytes; anything
/// else, or an unknown id, leaves it transparent.
pub fn gradient_swatch(id: u8, size: u32, out: &mut [u8]) {
    out.fill(0);
    if out.len() != size as usize * size as usize * 4 {
        return;
    }
    if let Some(mut pixmap) = PixmapMut::from_bytes(out, size, size) {
        draw(
            &mut pixmap,
            id,
            size as f32,
            size as f32,
            Transform::identity(),
        );
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_gradient_draws_opaque_and_distinct() {
        let size = 32u32;
        let swatches: Vec<Vec<u8>> = (0..GRADIENT_COUNT)
            .map(|id| {
                let mut out = vec![0u8; (size * size * 4) as usize];
                gradient_swatch(id, size, &mut out);
                out
            })
            .collect();
        for (id, s) in swatches.iter().enumerate() {
            assert!(
                s.chunks(4).all(|p| p[3] == 255),
                "gradient {id} is not opaque everywhere"
            );
            let first = &s[..4];
            assert!(s.chunks(4).any(|p| p != first), "gradient {id} is flat");
        }
        for a in 0..swatches.len() {
            for b in a + 1..swatches.len() {
                assert_ne!(
                    swatches[a], swatches[b],
                    "gradients {a} and {b} are the same"
                );
            }
        }
        let mut out = vec![9u8; (size * size * 4) as usize];
        gradient_swatch(GRADIENT_COUNT, size, &mut out);
        assert!(out.iter().all(|&b| b == 0), "an unknown id draws nothing");
    }
}
