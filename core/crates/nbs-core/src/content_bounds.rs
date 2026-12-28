//! What the capture's edge looks like, and where its content is: the
//! colour of the canvas's outer ring of pixels, and the box of pixels that
//! differ from it. The inset is filled with the edge colour, and
//! auto-balance centres the content box inside the card.
//!
//! Pixels under a redaction never count towards the edge colour, so a
//! redaction on the edge cannot lend the inset its secret's colour; they
//! count as content, since the redaction is drawn there.

use std::collections::HashMap;

use crate::document::Color;
use crate::geometry::{Point, Rect};
use crate::render::Image;

/// Channels within this of the edge colour match it.
pub const TOLERANCE: u8 = 6;
/// The share of the ring that must match for the edge colour to be clear.
pub const CLEAR_SHARE: f32 = 0.6;

/// The edge colour and, when it is clear, the content box.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Measures {
    /// Straight alpha. The ring's most common colour when clear, else its
    /// mean.
    pub edge: Color,
    /// Whether at least `CLEAR_SHARE` of the ring matches the edge colour.
    pub clear: bool,
    /// The box of canvas pixels that differ from the edge colour, in
    /// oriented-capture pixels; None without a clear edge colour or when
    /// nothing differs.
    pub content: Option<Rect>,
}

impl Default for Measures {
    /// Nothing measured: a transparent edge, no content box.
    fn default() -> Self {
        Measures {
            edge: Color {
                r: 0,
                g: 0,
                b: 0,
                a: 0,
            },
            clear: false,
            content: None,
        }
    }
}

/// The canvas's pixels: the capture's inside it, `fill` where the canvas is
/// past the capture or past the part of it that shows. Premultiplied.
struct Canvas<'a> {
    capture: &'a Image<'a>,
    fill: [u8; 4],
    hidden: &'a [Rect],
    /// The part of the capture that shows, whole pixels: x0, y0, x1, y1.
    shown: (i64, i64, i64, i64),
}

impl Canvas<'_> {
    fn pixel(&self, x: i64, y: i64) -> [u8; 4] {
        let (w, h) = (self.capture.width as i64, self.capture.height as i64);
        let (sx0, sy0, sx1, sy1) = self.shown;
        if x < 0 || y < 0 || x >= w || y >= h || x < sx0 || y < sy0 || x >= sx1 || y >= sy1 {
            return self.fill;
        }
        let i = (y * w + x) as usize * 4;
        let d = &self.capture.data[i..i + 4];
        [d[0], d[1], d[2], d[3]]
    }

    fn hidden(&self, x: i64, y: i64) -> bool {
        let p = Point::new(x as f32 + 0.5, y as f32 + 0.5);
        self.hidden.iter().any(|r| r.contains(p))
    }
}

/// Measures `canvas` (whole pixels) on `capture` (the oriented capture,
/// premultiplied), the canvas being `canvas_fill` past it. `hidden` are
/// the redactions' areas. The content box is only looked for when
/// `content` is asked for: it reads every pixel of the canvas.
pub fn measure(
    capture: &Image,
    canvas: Rect,
    canvas_fill: Color,
    hidden: &[Rect],
    content: bool,
) -> Measures {
    let whole = Rect::new(0.0, 0.0, capture.width as f32, capture.height as f32);
    measure_shown(capture, canvas, whole, canvas_fill, hidden, content)
}

/// `measure` where only `shown` (whole pixels) of the capture shows: the
/// canvas is `canvas_fill` past it too.
pub fn measure_shown(
    capture: &Image,
    canvas: Rect,
    shown: Rect,
    canvas_fill: Color,
    hidden: &[Rect],
    content: bool,
) -> Measures {
    let shown = (
        shown.x as i64,
        shown.y as i64,
        (shown.x + shown.w.max(0.0)) as i64,
        (shown.y + shown.h.max(0.0)) as i64,
    );
    let c = Canvas {
        capture,
        fill: premultiplied(canvas_fill),
        hidden,
        shown,
    };
    let (x0, y0) = (canvas.x as i64, canvas.y as i64);
    let (x1, y1) = (x0 + canvas.w.max(1.0) as i64, y0 + canvas.h.max(1.0) as i64);
    // The ring, each pixel once.
    let mut ring: Vec<[u8; 4]> = Vec::new();
    let mut take = |x: i64, y: i64| {
        if !c.hidden(x, y) {
            ring.push(c.pixel(x, y));
        }
    };
    for x in x0..x1 {
        take(x, y0);
        if y1 - 1 > y0 {
            take(x, y1 - 1);
        }
    }
    for y in y0 + 1..y1 - 1 {
        take(x0, y);
        if x1 - 1 > x0 {
            take(x1 - 1, y);
        }
    }
    if ring.is_empty() {
        return Measures {
            edge: Color {
                r: 0,
                g: 0,
                b: 0,
                a: 0,
            },
            clear: false,
            content: None,
        };
    }
    let near = |a: &[u8; 4], b: &[u8; 4]| a.iter().zip(b).all(|(p, q)| p.abs_diff(*q) <= TOLERANCE);
    // The most common colours, each then counted with the tolerance.
    let mut counts: HashMap<[u8; 4], u32> = HashMap::new();
    for p in &ring {
        *counts.entry(*p).or_default() += 1;
    }
    let mut common: Vec<([u8; 4], u32)> = counts.into_iter().collect();
    common.sort_by(|a, b| b.1.cmp(&a.1).then(a.0.cmp(&b.0)));
    let (best, matches) = common
        .iter()
        .take(8)
        .map(|(colour, _)| (*colour, ring.iter().filter(|p| near(p, colour)).count()))
        .max_by(|a, b| a.1.cmp(&b.1).then(b.0.cmp(&a.0)))
        .unwrap_or(([0; 4], 0));
    let clear = matches as f32 >= CLEAR_SHARE * ring.len() as f32;
    if !clear {
        let mut sum = [0u64; 4];
        for p in &ring {
            for i in 0..4 {
                sum[i] += p[i] as u64;
            }
        }
        let n = ring.len() as u64;
        let mean = sum.map(|s| ((s + n / 2) / n) as u8);
        return Measures {
            edge: straight(mean),
            clear: false,
            content: None,
        };
    }
    let content = content
        .then(|| content_box(&c, (x0, y0, x1, y1), best, near))
        .flatten();
    Measures {
        edge: straight(best),
        clear: true,
        content,
    }
}

fn content_box(
    c: &Canvas,
    (x0, y0, x1, y1): (i64, i64, i64, i64),
    edge: [u8; 4],
    near: impl Fn(&[u8; 4], &[u8; 4]) -> bool,
) -> Option<Rect> {
    let (mut lx, mut ly, mut hx, mut hy) = (i64::MAX, i64::MAX, i64::MIN, i64::MIN);
    for y in y0..y1 {
        for x in x0..x1 {
            if !near(&c.pixel(x, y), &edge) || c.hidden(x, y) {
                lx = lx.min(x);
                hx = hx.max(x);
                ly = ly.min(y);
                hy = hy.max(y);
            }
        }
    }
    (lx <= hx).then(|| {
        Rect::new(
            lx as f32,
            ly as f32,
            (hx - lx + 1) as f32,
            (hy - ly + 1) as f32,
        )
    })
}

fn premultiplied(c: Color) -> [u8; 4] {
    let m = |v: u8| ((v as u16 * c.a as u16 + 127) / 255) as u8;
    [m(c.r), m(c.g), m(c.b), c.a]
}

fn straight(p: [u8; 4]) -> Color {
    if p[3] == 0 {
        return Color {
            r: 0,
            g: 0,
            b: 0,
            a: 0,
        };
    }
    let u = |v: u8| ((v as u16 * 255 + p[3] as u16 / 2) / p[3] as u16).min(255) as u8;
    Color {
        r: u(p[0]),
        g: u(p[1]),
        b: u(p[2]),
        a: p[3],
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn white_with_block() -> Vec<u8> {
        let mut data: Vec<u8> = (0..400 * 300)
            .flat_map(|_| [255u8, 255, 255, 255])
            .collect();
        for y in 40..140 {
            for x in 50..250 {
                data[(y * 400 + x) * 4..][..4].copy_from_slice(&[20, 30, 200, 255]);
            }
        }
        data
    }

    #[test]
    fn edge_colour_and_content_bounds() {
        let data = white_with_block();
        let image = Image {
            data: &data,
            width: 400,
            height: 300,
        };
        let m = measure(
            &image,
            Rect::new(0., 0., 400., 300.),
            Color::BLACK,
            &[],
            true,
        );
        assert_eq!(m.edge, Color::WHITE);
        assert!(m.clear);
        assert_eq!(m.content, Some(Rect::new(50., 40., 200., 100.)));
        // A little noise within the tolerance is still the edge.
        let mut noisy = data.clone();
        noisy[..4].copy_from_slice(&[250, 252, 255, 255]);
        let image = Image {
            data: &noisy,
            width: 400,
            height: 300,
        };
        assert_eq!(
            measure(
                &image,
                Rect::new(0., 0., 400., 300.),
                Color::BLACK,
                &[],
                true
            )
            .content,
            Some(Rect::new(50., 40., 200., 100.))
        );
        // Past the capture the canvas is its fill: content as before, the
        // edge now the fill.
        let image = Image {
            data: &data,
            width: 400,
            height: 300,
        };
        let m = measure(
            &image,
            Rect::new(-20., 0., 420., 300.),
            Color::BLACK,
            &[],
            true,
        );
        assert!(!m.clear || m.edge == Color::WHITE, "{m:?}");
    }

    #[test]
    fn no_clear_edge_colour_means_no_content_bounds() {
        // Photo-like noise: every pixel different.
        let mut state = 12345u32;
        let data: Vec<u8> = (0..200 * 150)
            .flat_map(|_| {
                state = state.wrapping_mul(1_103_515_245).wrapping_add(12345);
                let v = (state >> 16) as u8;
                [v, v.wrapping_mul(3), v.wrapping_mul(7), 255]
            })
            .collect();
        let image = Image {
            data: &data,
            width: 200,
            height: 150,
        };
        let m = measure(
            &image,
            Rect::new(0., 0., 200., 150.),
            Color::BLACK,
            &[],
            true,
        );
        assert!(!m.clear);
        assert_eq!(m.content, None);
        assert_eq!(m.edge.a, 255, "the ring's mean colour");
    }

    #[test]
    fn a_redaction_on_the_edge_does_not_colour_the_inset() {
        let mut data = white_with_block();
        // A secret colour along most of the top edge, under a redaction.
        for x in 0..400 {
            for y in 0..2 {
                data[(y * 400 + x) * 4..][..4].copy_from_slice(&[9, 9, 9, 255]);
            }
        }
        let image = Image {
            data: &data,
            width: 400,
            height: 300,
        };
        let hidden = [Rect::new(0., 0., 400., 2.)];
        let m = measure(
            &image,
            Rect::new(0., 0., 400., 300.),
            Color::BLACK,
            &hidden,
            true,
        );
        assert_eq!(m.edge, Color::WHITE);
        assert_eq!(
            m.content,
            Some(Rect::new(0., 0., 400., 140.)),
            "the redaction is content"
        );
    }
}
