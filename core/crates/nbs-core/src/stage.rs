//! The stage: everything under the annotations. From the inside out: the
//! oriented capture; the canvas, a rectangle that may reach past the
//! capture and is filled with `canvas_fill` there; the card, the canvas
//! grown by the inset, with rounded corners and a shadow; and the frame,
//! the card grown by the padding, on the background's fill.
//!
//! Every rectangle is in oriented-capture pixels, so the frame's origin may
//! be negative and nothing stored moves when the padding changes.

use serde::{Deserialize, Serialize};

use crate::document::Color;
use crate::geometry::{Rect, Size};

/// No side of the frame is longer than this, in pixels.
pub const MAX_FRAME_SIDE: f32 = 16384.0;
/// The number of built-in gradients.
pub const GRADIENT_COUNT: u8 = 20;
/// The longest image id a fill may name.
pub const MAX_IMAGE_ID_CHARS: usize = 128;
/// The largest term of a frame ratio.
pub const MAX_RATIO_TERM: u32 = 10_000;
/// The longest stored background (a preset, the last used one) read back.
pub const MAX_BACKGROUND_JSON: usize = 4096;

/// Ranges a stored stage's numbers must be in.
pub mod ranges {
    use std::ops::RangeInclusive;

    /// Points.
    pub const PADDING: RangeInclusive<f32> = 0.0..=300.0;
    /// Points.
    pub const INSET: RangeInclusive<f32> = 0.0..=100.0;
    pub const SHADOW: RangeInclusive<f32> = 0.0..=1.0;
    /// Points.
    pub const CORNERS: RangeInclusive<f32> = 0.0..=120.0;
    pub const OUTPUT_SCALE: RangeInclusive<f32> = 0.05..=1.0;
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Stage {
    /// None is the whole capture. May reach past it.
    pub canvas: Option<Rect>,
    /// Where the canvas is past the capture.
    pub canvas_fill: Color,
    /// 0...3, anticlockwise.
    pub quarter_turns: u8,
    /// Left to right, after turning.
    pub flipped: bool,
    /// 0.05...1: the exported image's size relative to the frame.
    pub output_scale: f32,
    pub background: Option<Background>,
    /// The part of the capture that may show, oriented-capture pixels;
    /// None is all of it. Set when the canvas grows for an added image
    /// across a side cropped inside the capture: the capture past the old
    /// crop edge stays hidden and the canvas there is its fill.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub capture_clip: Option<Rect>,
}

impl Default for Stage {
    fn default() -> Self {
        Stage {
            canvas: None,
            canvas_fill: Color::BLACK,
            quarter_turns: 0,
            flipped: false,
            output_scale: 1.0,
            background: None,
            capture_clip: None,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(default)]
pub struct Background {
    pub fill: Fill,
    /// Points, 0...300; none on a side the card is aligned to.
    pub padding: f32,
    /// Points, 0...100.
    pub inset: f32,
    /// Centres the capture's content inside the card by growing the inset
    /// on the side with the smaller margin.
    pub auto_balance: bool,
    /// 0...1.
    pub shadow: f32,
    /// The card's corner radius in points, 0...120. A corner on a side the
    /// card is aligned to stays square.
    pub corners: f32,
    pub alignment: Alignment,
    pub ratio: FrameRatio,
}

impl Default for Background {
    fn default() -> Self {
        Background {
            fill: Fill::Gradient { id: 3 },
            padding: 80.0,
            inset: 0.0,
            auto_balance: false,
            shadow: 0.28,
            corners: 16.0,
            alignment: Alignment::default(),
            ratio: FrameRatio::Auto,
        }
    }
}

#[derive(Clone, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Fill {
    /// One of the `GRADIENT_COUNT` built-in gradients.
    Gradient {
        id: u8,
    },
    Color(Color),
    Transparent,
    /// The capture itself, blurred beyond reading and toned.
    Blurred {
        tone: Tone,
    },
    /// Pixels the session holds under `id`; drawn as `Transparent` when it
    /// holds none.
    Image {
        id: String,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Tone {
    Light,
    Mid,
    Dark,
}

/// Where the card sits along one axis of the frame's free space.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum Place {
    Start,
    #[default]
    Center,
    End,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Alignment {
    pub h: Place,
    pub v: Place,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum FrameRatio {
    /// The card plus the padding.
    #[default]
    Auto,
    /// Width to height; the frame grows in one axis to match.
    Ratio { w: u32, h: u32 },
}

/// Pixels between the canvas and the card's edges.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct EdgeInsets {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
}

/// The stage's rectangles, in oriented-capture pixels, on whole pixels
/// (the capture's own size aside).
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct StageGeometry {
    pub capture: Rect,
    pub canvas: Rect,
    pub card: Rect,
    pub frame: Rect,
    pub insets: EdgeInsets,
}

impl Background {
    /// As JSON, for storing a preset or the background last used.
    pub fn to_json(&self) -> String {
        serde_json::to_string(self).unwrap_or_default()
    }

    /// A stored background read back, or None when it is not a valid one:
    /// longer than `MAX_BACKGROUND_JSON`, not JSON, an unknown fill, a bad
    /// image id or a number out of range. Missing fields take the defaults.
    pub fn from_json(json: &str) -> Option<Background> {
        // An object only: serde would also read a struct from an array.
        if json.len() > MAX_BACKGROUND_JSON || !json.trim_start().starts_with('{') {
            return None;
        }
        let b: Background = serde_json::from_str(json).ok()?;
        b.validate().ok()?;
        Some(b)
    }

    /// Every number finite and in its range, the gradient one of ours, the
    /// image id short and plain, the ratio's terms 1...`MAX_RATIO_TERM`.
    /// What a stored document or preset holds is untrusted.
    pub fn validate(&self) -> Result<(), &'static str> {
        // A range never contains NaN, so these also refuse non-finite values.
        if !ranges::PADDING.contains(&self.padding) {
            return Err("padding");
        }
        if !ranges::INSET.contains(&self.inset) {
            return Err("inset");
        }
        if !ranges::SHADOW.contains(&self.shadow) {
            return Err("shadow");
        }
        if !ranges::CORNERS.contains(&self.corners) {
            return Err("corners");
        }
        match &self.fill {
            Fill::Gradient { id } if *id >= GRADIENT_COUNT => return Err("gradient"),
            Fill::Image { id } if !is_valid_image_id(id) => return Err("image id"),
            _ => {}
        }
        if let FrameRatio::Ratio { w, h } = self.ratio
            && !((1..=MAX_RATIO_TERM).contains(&w) && (1..=MAX_RATIO_TERM).contains(&h))
        {
            return Err("ratio");
        }
        Ok(())
    }
}

/// 1...`MAX_IMAGE_ID_CHARS` letters, digits, '.', '-' and '_', not starting
/// with '.': safe as a file name.
pub fn is_valid_image_id(id: &str) -> bool {
    !id.is_empty()
        && id.len() <= MAX_IMAGE_ID_CHARS
        && !id.starts_with('.')
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_'))
}

impl Stage {
    /// Every field in range for a capture of `capture` pixels: the canvas
    /// finite and within reach of the capture, at most three turns, the
    /// output scale 0.05...1 and the background valid.
    pub fn validate(&self, capture: Size) -> Result<(), &'static str> {
        if let Some(c) = self.canvas {
            let reach = crate::document::limits::reach(capture);
            let ok = c.is_finite()
                && [c.x, c.y, c.right(), c.bottom()]
                    .iter()
                    .all(|v| reach.contains(v));
            if !ok {
                return Err("canvas");
            }
        }
        if let Some(c) = self.capture_clip {
            // A part of the capture, so it turns with it and stays inside.
            let ok = c.is_finite()
                && c.x >= 0.0
                && c.y >= 0.0
                && c.w >= 0.0
                && c.h >= 0.0
                && c.right() <= capture.w
                && c.bottom() <= capture.h;
            if !ok {
                return Err("capture clip");
            }
        }
        if self.quarter_turns > 3 {
            return Err("quarter turns");
        }
        if !ranges::OUTPUT_SCALE.contains(&self.output_scale) {
            return Err("output scale");
        }
        match &self.background {
            Some(b) => b.validate(),
            None => Ok(()),
        }
    }

    /// The stage's rectangles for a capture of `capture` pixels at `scale`
    /// pixels per point. `content` is the box of the capture's content
    /// inside the canvas, for auto-balance; None leaves the inset even.
    pub fn geometry(&self, capture: Size, scale: f32, content: Option<Rect>) -> StageGeometry {
        let whole = Rect::new(0.0, 0.0, capture.w.max(0.0), capture.h.max(0.0));
        let canvas = self.canvas_rect(capture);
        let Some(b) = &self.background else {
            return StageGeometry {
                capture: whole,
                canvas,
                card: canvas,
                frame: canvas,
                insets: EdgeInsets::default(),
            };
        };
        let px = |points: f32| {
            if points.is_finite() {
                (points.max(0.0) * scale).round()
            } else {
                0.0
            }
        };
        let inset = px(b.inset);
        let mut insets = EdgeInsets {
            left: inset,
            top: inset,
            right: inset,
            bottom: inset,
        };
        if b.auto_balance
            && let Some(c) = content.and_then(|c| c.intersect(canvas))
        {
            let (l, t) = ((c.x - canvas.x).round(), (c.y - canvas.y).round());
            let (r, bm) = (
                (canvas.right() - c.right()).round(),
                (canvas.bottom() - c.bottom()).round(),
            );
            insets.left += (r - l).max(0.0);
            insets.right += (l - r).max(0.0);
            insets.top += (bm - t).max(0.0);
            insets.bottom += (t - bm).max(0.0);
        }
        // The card fits under the cap: its insets give way, never the canvas.
        let fit = |near: &mut f32, far: &mut f32, side: f32| {
            let room = (MAX_FRAME_SIDE - side).max(0.0);
            let total = *near + *far;
            if total > room {
                *near = (*near * room / total).floor();
                *far = (*far * room / total).floor();
            }
        };
        fit(&mut insets.left, &mut insets.right, canvas.w);
        fit(&mut insets.top, &mut insets.bottom, canvas.h);
        let card = Rect::new(
            canvas.x - insets.left,
            canvas.y - insets.top,
            canvas.w + insets.left + insets.right,
            canvas.h + insets.top + insets.bottom,
        );
        let (fw, fh) = frame_size(card, px(b.padding), b.alignment, b.ratio);
        let free = |frame: f32, card: f32, place: Place| match place {
            Place::Start => 0.0,
            Place::Center => ((frame - card) / 2.0).floor(),
            Place::End => frame - card,
        };
        let frame = Rect::new(
            card.x - free(fw, card.w, b.alignment.h),
            card.y - free(fh, card.h, b.alignment.v),
            fw,
            fh,
        );
        StageGeometry {
            capture: whole,
            canvas,
            card,
            frame,
            insets,
        }
    }

    /// No background, no turn, no flip, scale 1, and the canvas the whole
    /// capture or inside it: exported exactly as before stages existed.
    pub fn is_trivial(&self, capture: Size) -> bool {
        self.background.is_none()
            && self.quarter_turns == 0
            && !self.flipped
            && self.output_scale == 1.0
            && self.canvas_within_capture(capture)
    }

    /// No background and the canvas the whole capture or inside it: the
    /// stage is a part of the capture, whatever its orientation.
    pub(crate) fn is_cut_from_capture(&self, capture: Size) -> bool {
        self.background.is_none() && self.canvas_within_capture(capture)
    }

    fn canvas_within_capture(&self, capture: Size) -> bool {
        let c = self.canvas_rect(capture);
        let shown = self.clip_rect(capture);
        c.x >= shown.x
            && c.y >= shown.y
            && c.right() <= shown.right()
            && c.bottom() <= shown.bottom()
    }

    /// The part of the capture that may show, on whole pixels rounded
    /// inward: the whole capture without a clip.
    pub(crate) fn clip_rect(&self, capture: Size) -> Rect {
        let whole = Rect::new(0.0, 0.0, capture.w.max(0.0), capture.h.max(0.0));
        let Some(c) = self
            .capture_clip
            .filter(|c| c.is_finite())
            .map(Rect::normalised)
        else {
            return whole;
        };
        let (x0, y0) = (c.x.ceil().max(0.0), c.y.ceil().max(0.0));
        let (x1, y1) = (
            c.right().floor().min(whole.w),
            c.bottom().floor().min(whole.h),
        );
        Rect::new(x0, y0, (x1 - x0).max(0.0), (y1 - y0).max(0.0))
    }

    /// The capture's pixels the canvas shows under `g` (this stage's
    /// geometry): the canvas, the capture and the clip in common. None when
    /// they have none.
    pub fn shown_capture(&self, g: &StageGeometry) -> Option<Rect> {
        let clip = self.clip_rect(Size::new(g.capture.w, g.capture.h));
        g.canvas
            .intersect(g.capture)?
            .intersect(clip)
            .filter(|r| r.w > 0.0 && r.h > 0.0)
    }

    /// The canvas rounded outward to whole pixels; the capture when there
    /// is none, it is not finite or it does not overlap the capture. One
    /// reaching past the capture, or under a background, is clamped about
    /// its centre to `MAX_FRAME_SIDE`.
    fn canvas_rect(&self, capture: Size) -> Rect {
        let whole = Rect::new(0.0, 0.0, capture.w.max(0.0), capture.h.max(0.0));
        let Some(c) = self.canvas.filter(|c| c.is_finite()).map(Rect::normalised) else {
            return self.capped(whole, whole);
        };
        let (x0, y0, x1, y1) = (
            c.x.floor(),
            c.y.floor(),
            c.right().ceil(),
            c.bottom().ceil(),
        );
        let rounded = Rect::new(x0, y0, (x1 - x0).max(1.0), (y1 - y0).max(1.0));
        if rounded.intersect(whole).is_none() {
            return self.capped(whole, whole);
        }
        self.capped(rounded, whole)
    }

    fn capped(&self, canvas: Rect, whole: Rect) -> Rect {
        let inside = canvas.x >= 0.0
            && canvas.y >= 0.0
            && canvas.right() <= whole.w
            && canvas.bottom() <= whole.h;
        if inside && self.background.is_none() {
            return canvas;
        }
        let clamp = |start: f32, len: f32| {
            if len <= MAX_FRAME_SIDE {
                (start, len)
            } else {
                (
                    (start + len / 2.0 - MAX_FRAME_SIDE / 2.0).floor(),
                    MAX_FRAME_SIDE,
                )
            }
        };
        let (x, w) = clamp(canvas.x, canvas.w);
        let (y, h) = clamp(canvas.y, canvas.h);
        Rect::new(x, y, w, h)
    }
}

/// The frame's size round `card` with `padding` pixels on each side it is
/// not aligned to, grown in one axis to `ratio`. Over the cap, the padding shrinks to the most
/// that fits; when even no padding fits the ratio, the ratio gives way.
fn frame_size(card: Rect, padding: f32, at: Alignment, ratio: FrameRatio) -> (f32, f32) {
    let sides = |place: Place| if place == Place::Center { 2.0 } else { 1.0 };
    let (across, down) = (sides(at.h), sides(at.v));
    let with = |pad: f32| -> (f32, f32) {
        let (w, h) = (card.w + across * pad, card.h + down * pad);
        match ratio {
            FrameRatio::Ratio { w: rw, h: rh } if rw > 0 && rh > 0 => {
                // In whole numbers, so the result does not drift with f32.
                let (iw, ih, rw, rh) = (w as u64, h as u64, rw as u64, rh as u64);
                if iw * rh < ih * rw {
                    (ih.saturating_mul(rw).div_ceil(rh) as f32, h)
                } else {
                    (w, iw.saturating_mul(rh).div_ceil(rw) as f32)
                }
            }
            _ => (w, h),
        }
    };
    let fits = |(w, h): (f32, f32)| w <= MAX_FRAME_SIDE && h <= MAX_FRAME_SIDE;
    // The most padding that fits without the ratio.
    let room = ((MAX_FRAME_SIDE - card.w) / across)
        .min((MAX_FRAME_SIDE - card.h) / down)
        .floor()
        .max(0.0);
    let most = padding.min(room).max(0.0);
    if fits(with(most)) {
        return with(most);
    }
    if !fits(with(0.0)) {
        let (w, h) = with(most);
        return (w.min(MAX_FRAME_SIDE), h.min(MAX_FRAME_SIDE));
    }
    // The size grows with the padding: find the most that fits.
    let (mut lo, mut hi) = (0u32, most as u32);
    while lo < hi {
        let mid = (lo + hi).div_ceil(2);
        if fits(with(mid as f32)) {
            lo = mid;
        } else {
            hi = mid - 1;
        }
    }
    with(lo as f32)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn capture() -> Size {
        Size::new(1000.0, 600.0)
    }

    fn with_background(b: Background) -> Stage {
        Stage {
            background: Some(b),
            ..Stage::default()
        }
    }

    #[test]
    fn a_capture_clip_hides_the_capture_outside_it() {
        let clip = Rect::new(0., 0., 800., 600.);
        let st = Stage {
            canvas: Some(Rect::new(0., 0., 900., 600.)),
            capture_clip: Some(clip),
            ..Stage::default()
        };
        assert!(st.validate(capture()).is_ok());
        assert!(
            !st.is_cut_from_capture(capture()) && !st.is_trivial(capture()),
            "a canvas past the clip is drawn"
        );
        assert_eq!(
            st.shown_capture(&st.geometry(capture(), 1.0, None)),
            Some(clip)
        );
        let inside = Stage {
            canvas: Some(Rect::new(0., 0., 500., 600.)),
            ..st.clone()
        };
        assert!(
            inside.is_trivial(capture()),
            "a canvas inside the clip is cut as before"
        );
        for bad in [
            Rect::new(f32::NAN, 0., 10., 10.),
            Rect::new(0., 0., 1e30, 10.),
            Rect::new(-1., 0., 10., 10.),
            Rect::new(0., 0., 1001., 10.),
            Rect::new(0., 0., -5., 10.),
        ] {
            let hostile = Stage {
                capture_clip: Some(bad),
                ..st.clone()
            };
            assert!(hostile.validate(capture()).is_err(), "{bad:?}");
        }
        // A stage without one is stored as before.
        assert!(
            !serde_json::to_string(&Stage::default())
                .unwrap()
                .contains("capture_clip")
        );
    }

    #[test]
    fn trivial_stage_is_the_capture() {
        let stage = Stage::default();
        assert!(stage.is_trivial(capture()));
        let g = stage.geometry(capture(), 2.0, None);
        let whole = Rect::new(0.0, 0.0, 1000.0, 600.0);
        assert_eq!(
            (g.capture, g.canvas, g.card, g.frame),
            (whole, whole, whole, whole)
        );
        assert_eq!(g.insets, EdgeInsets::default());
        // A canvas inside the capture is still trivial; it is the frame.
        let cropped = Stage {
            canvas: Some(Rect::new(10.4, 20.0, 100.2, 50.0)),
            ..Stage::default()
        };
        assert!(cropped.is_trivial(capture()));
        let g = cropped.geometry(capture(), 2.0, None);
        assert_eq!(g.canvas, Rect::new(10.0, 20.0, 101.0, 50.0));
        assert_eq!((g.card, g.frame), (g.canvas, g.canvas));
        // Anything else is not.
        for stage in [
            with_background(Background::default()),
            Stage {
                canvas: Some(Rect::new(-10.0, 0.0, 100.0, 100.0)),
                ..Stage::default()
            },
            Stage {
                quarter_turns: 1,
                ..Stage::default()
            },
            Stage {
                flipped: true,
                ..Stage::default()
            },
            Stage {
                output_scale: 0.5,
                ..Stage::default()
            },
        ] {
            assert!(!stage.is_trivial(capture()), "{stage:?}");
        }
    }

    #[test]
    fn padding_grows_the_frame_evenly() {
        let g = with_background(Background {
            padding: 64.0,
            ..Background::default()
        })
        .geometry(capture(), 2.0, None);
        assert_eq!(g.canvas, Rect::new(0.0, 0.0, 1000.0, 600.0));
        assert_eq!(g.card, g.canvas);
        assert_eq!(g.frame, Rect::new(-128.0, -128.0, 1256.0, 856.0));
    }

    #[test]
    fn ratio_grows_one_axis_only() {
        let padding = 64.0;
        let padded = Rect::new(-128.0, -128.0, 1256.0, 856.0);
        for (w, h) in [(16, 9), (9, 16), (1, 1), (4, 3), (3, 2)] {
            let b = Background {
                padding,
                ratio: FrameRatio::Ratio { w, h },
                ..Background::default()
            };
            let f = with_background(b).geometry(capture(), 2.0, None).frame;
            assert!(f.w >= padded.w && f.h >= padded.h, "{w}:{h} {f:?}");
            assert!(
                f.w == padded.w || f.h == padded.h,
                "only one axis grows: {w}:{h} {f:?}"
            );
            let want = w as f32 / h as f32;
            assert!(
                (f.w / f.h - want).abs() < 1.0 / f.h.min(f.w),
                "{w}:{h} {f:?}"
            );
        }
        let wide = with_background(Background {
            padding,
            ratio: FrameRatio::Ratio { w: 16, h: 9 },
            ..Background::default()
        })
        .geometry(capture(), 2.0, None)
        .frame;
        assert_eq!(wide.h, 856.0);
        assert_eq!(wide.w, 1522.0);
    }

    #[test]
    fn alignment_places_the_card_in_the_free_space() {
        let at = |h, v| {
            let b = Background {
                alignment: Alignment { h, v },
                ratio: FrameRatio::Ratio { w: 1, h: 1 },
                ..Background::default()
            };
            with_background(b).geometry(capture(), 2.0, None)
        };
        let g = at(Place::End, Place::End);
        assert_eq!(
            (g.card.right(), g.card.bottom()),
            (g.frame.right(), g.frame.bottom())
        );
        let g = at(Place::Start, Place::Start);
        assert_eq!((g.card.x, g.card.y), (g.frame.x, g.frame.y));
        let g = at(Place::Center, Place::Center);
        assert!(
            ((g.card.x - g.frame.x) - (g.frame.right() - g.card.right())).abs() <= 1.0,
            "{g:?}"
        );
        assert!(
            ((g.card.y - g.frame.y) - (g.frame.bottom() - g.card.bottom())).abs() <= 1.0,
            "{g:?}"
        );
        let g = at(Place::Start, Place::End);
        assert_eq!((g.card.x, g.card.bottom()), (g.frame.x, g.frame.bottom()));
        // The card never moves: the frame moves round it.
        assert_eq!(g.card, Rect::new(0.0, 0.0, 1000.0, 600.0));
    }

    #[test]
    fn a_side_the_card_is_aligned_to_has_no_padding() {
        let at = |h, v| {
            with_background(Background {
                padding: 50.0,
                alignment: Alignment { h, v },
                ..Background::default()
            })
            .geometry(capture(), 2.0, None)
            .frame
        };
        assert_eq!(
            at(Place::Start, Place::Start),
            Rect::new(0.0, 0.0, 1100.0, 700.0)
        );
        assert_eq!(
            at(Place::Center, Place::End),
            Rect::new(-100.0, -100.0, 1200.0, 700.0)
        );
    }

    #[test]
    fn inset_grows_the_card_not_the_canvas() {
        let g = with_background(Background {
            inset: 20.0,
            padding: 10.0,
            ..Background::default()
        })
        .geometry(capture(), 2.0, None);
        assert_eq!(g.canvas, Rect::new(0.0, 0.0, 1000.0, 600.0));
        assert_eq!(g.card, Rect::new(-40.0, -40.0, 1080.0, 680.0));
        assert_eq!(
            g.insets,
            EdgeInsets {
                left: 40.0,
                top: 40.0,
                right: 40.0,
                bottom: 40.0
            }
        );
        assert_eq!(g.frame, Rect::new(-60.0, -60.0, 1120.0, 720.0));
    }

    #[test]
    fn frame_is_capped() {
        let tall = Background {
            padding: 300.0,
            ratio: FrameRatio::Ratio { w: 9, h: 16 },
            ..Background::default()
        };
        let g = with_background(tall.clone()).geometry(Size::new(6000.0, 3000.0), 2.0, None);
        assert!(
            g.frame.w <= MAX_FRAME_SIDE && g.frame.h <= MAX_FRAME_SIDE,
            "{g:?}"
        );
        // The padding gives way first ...
        let g = with_background(Background {
            padding: 300.0,
            inset: 100.0,
            ..Background::default()
        })
        .geometry(Size::new(16000.0, 100.0), 2.0, None);
        assert!(
            g.frame.w <= MAX_FRAME_SIDE && g.frame.h <= MAX_FRAME_SIDE,
            "{g:?}"
        );
        assert!(g.card.w <= MAX_FRAME_SIDE && g.canvas.w == 16000.0, "{g:?}");
        // ... then the ratio, which cannot be met under the cap.
        let g = with_background(tall).geometry(Size::new(16000.0, 100.0), 2.0, None);
        assert!(
            g.frame.w <= MAX_FRAME_SIDE && g.frame.h <= MAX_FRAME_SIDE,
            "{g:?}"
        );
        assert!(g.frame.w >= g.card.w && g.frame.h >= g.card.h, "{g:?}");
        // A canvas over the cap on its own is clamped about its centre.
        let wide = Stage {
            canvas: Some(Rect::new(-10000.0, 0.0, 30000.0, 600.0)),
            ..Stage::default()
        };
        let g = wide.geometry(Size::new(10000.0, 600.0), 1.0, None);
        assert_eq!(g.canvas.w, MAX_FRAME_SIDE);
        assert_eq!(g.canvas.center().x, 5000.0);
        assert_eq!(g.frame, g.canvas);
    }

    #[test]
    fn a_canvas_clear_of_the_capture_is_the_capture() {
        let stage = Stage {
            canvas: Some(Rect::new(1200.0, 900.0, 10.0, 10.0)),
            ..Stage::default()
        };
        assert!(stage.is_trivial(capture()));
        assert_eq!(
            stage.geometry(capture(), 1.0, None).canvas,
            Rect::new(0.0, 0.0, 1000.0, 600.0)
        );
    }

    #[test]
    fn a_canvas_past_the_capture_extends_the_frame() {
        let stage = Stage {
            canvas: Some(Rect::new(-50.5, 0.0, 1100.0, 600.0)),
            ..Stage::default()
        };
        let g = stage.geometry(capture(), 1.0, None);
        assert_eq!(g.canvas, Rect::new(-51.0, 0.0, 1101.0, 600.0));
        assert_eq!((g.card, g.frame), (g.canvas, g.canvas));
    }

    #[test]
    fn a_stored_background_round_trips_and_hostile_ones_are_refused() {
        let b = Background {
            fill: Fill::Image {
                id: "a1.png".into(),
            },
            ratio: FrameRatio::Ratio { w: 16, h: 9 },
            ..Background::default()
        };
        assert_eq!(Background::from_json(&b.to_json()), Some(b));
        assert_eq!(
            Background::from_json(&Background::default().to_json()),
            Some(Background::default())
        );
        let hostile = [
            r#"{"fill":{"type":"gradient","id":200}}"#.to_string(),
            r#"{"fill":{"type":"image","id":"../x"}}"#.to_string(),
            r#"{"fill":{"type":"image","id":".hidden"}}"#.to_string(),
            r#"{"fill":{"type":"video","id":"x"}}"#.to_string(),
            r#"{"padding":1e999}"#.to_string(),
            r#"{"padding":"NaN"}"#.to_string(),
            r#"{"padding":-1}"#.to_string(),
            r#"{"corners":121}"#.to_string(),
            r#"{"shadow":2}"#.to_string(),
            r#"{"ratio":{"type":"ratio","w":0,"h":9}}"#.to_string(),
            "not json".to_string(),
            "[]".to_string(),
            format!(
                r#"{{"fill":{{"type":"image","id":"{}"}}}}"#,
                "a".repeat(129)
            ),
            format!(r#"{{"padding":1{}}}"#, " ".repeat(MAX_BACKGROUND_JSON)),
        ];
        for json in hostile {
            assert_eq!(Background::from_json(&json), None, "{json}");
        }
    }
}
