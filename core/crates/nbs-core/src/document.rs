//! The annotation document: shapes with their style, in z-order, plus the
//! stage under them. Geometry is in oriented-capture pixels; stroke widths,
//! font sizes and other metrics are in points and multiplied by
//! `Document::scale`.

use std::ops::RangeInclusive;

use serde::{Deserialize, Serialize};

use crate::geometry::{Point, Rect, Size};
use crate::stage::Stage;

/// The current document format. `to_json` writes it; `from_json` also
/// reads `CROP_FORMAT` and `LEGACY_FORMAT` and migrates them.
pub const DOCUMENT_FORMAT: u32 = 3;
/// The second format: a crop inside the image instead of a stage.
pub const CROP_FORMAT: u32 = 2;
/// The first format: stroke as small, medium or large, arrows straight.
pub const LEGACY_FORMAT: u32 = 1;

/// The points-to-pixels scales a document may have. Blur, pixelate and
/// shadow sizes grow with the scale, so an absurd one would make a single
/// render run for hours; nothing outside this range is created or loaded.
pub const SCALE_RANGE: RangeInclusive<f32> = 0.25..=8.0;

/// Whether `scale` may be a document's scale (a range never holds NaN).
pub fn is_valid_scale(scale: f32) -> bool {
    SCALE_RANGE.contains(&scale)
}

/// Straight (not premultiplied) alpha.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
pub struct Color {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

impl Color {
    pub const WHITE: Color = Color::rgb(255, 255, 255);
    pub const BLACK: Color = Color::rgb(0, 0, 0);

    pub const fn rgb(r: u8, g: u8, b: u8) -> Self {
        Self { r, g, b, a: 255 }
    }

    /// WCAG relative luminance, 0...1, of the colour on its own (alpha ignored).
    pub fn relative_luminance(self) -> f32 {
        fn channel(c: u8) -> f32 {
            let c = c as f32 / 255.0;
            if c <= 0.04045 {
                c / 12.92
            } else {
                ((c + 0.055) / 1.055).powf(2.4)
            }
        }
        0.2126 * channel(self.r) + 0.7152 * channel(self.g) + 0.0722 * channel(self.b)
    }

    /// Black on light colours, white on dark ones (threshold 0.6).
    pub fn contrasting_text(self) -> Color {
        if self.relative_luminance() > 0.6 {
            Color::BLACK
        } else {
            Color::WHITE
        }
    }
}

/// Stroke widths a style may have, in points.
pub const STROKE_WIDTHS: [f32; 6] = [1.0, 3.0, 7.0, 10.0, 15.0, 25.0];
pub const DEFAULT_STROKE_WIDTH: f32 = 7.0;
/// The width format 1's counters get: the standard one of their time.
const LEGACY_COUNTER_WIDTH: f32 = 4.0;
/// The label sizes of counters, in points: one for each stroke width.
pub const COUNTER_SIZES: [f32; 6] = [11.0, 14.0, 20.0, 24.0, 31.0, 45.0];
/// Font sizes a style may have, in points.
pub const FONT_SIZES: [f32; 13] = [
    10.0, 13.0, 16.0, 20.0, 24.0, 30.0, 36.0, 48.0, 72.0, 96.0, 144.0, 216.0, 288.0,
];
pub const DEFAULT_FONT_SIZE: f32 = 30.0;

/// Format 1's three stroke sizes. Read from old documents only.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum StrokeSize {
    Small,
    Medium,
    Large,
}

impl StrokeSize {
    /// The width in points: 2, 4 or 8.
    pub fn points(self) -> f32 {
        match self {
            StrokeSize::Small => 2.0,
            StrokeSize::Medium => 4.0,
            StrokeSize::Large => 8.0,
        }
    }
}

/// The widest column a stored text may wrap in, far past any image.
pub(crate) const MAX_WRAP: f32 = 1_000_000.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum TextStyle {
    /// The bundled font on its own, shown as "Standard".
    Plain,
    /// The rounded system font.
    Rounded,
    /// The fixed-width system font.
    Monospaced,
    /// The text with a contrasting outline under it.
    Outlined,
    /// On a rounded block of the colour.
    Boxed,
    /// The rounded font on a pill.
    RoundedBoxed,
    /// The fixed-width font on a square-cornered block.
    MonospacedBoxed,
}

/// The font a text style is set in.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash)]
pub(crate) enum TextFace {
    #[default]
    Standard,
    Rounded,
    Monospaced,
}

impl TextStyle {
    pub(crate) fn face(self) -> TextFace {
        match self {
            TextStyle::Rounded | TextStyle::RoundedBoxed => TextFace::Rounded,
            TextStyle::Monospaced | TextStyle::MonospacedBoxed => TextFace::Monospaced,
            TextStyle::Plain | TextStyle::Outlined | TextStyle::Boxed => TextFace::Standard,
        }
    }

    /// The padding, across and down, of the block behind the text, in
    /// points; None for a style without one.
    pub(crate) fn box_padding(self) -> Option<(f32, f32)> {
        match self {
            TextStyle::Boxed | TextStyle::MonospacedBoxed => {
                Some((metrics::BOX_PADDING_X, metrics::BOX_PADDING_Y))
            }
            TextStyle::RoundedBoxed => Some((metrics::PILL_PADDING_X, metrics::BOX_PADDING_Y)),
            TextStyle::Plain | TextStyle::Rounded | TextStyle::Monospaced | TextStyle::Outlined => {
                None
            }
        }
    }

    /// The radius of the block's corners, in points.
    pub(crate) fn box_radius(self, font_size: f32) -> f32 {
        match self {
            // Half the height of one line with its padding: a pill.
            TextStyle::RoundedBoxed => {
                font_size * metrics::LINE_HEIGHT / 2.0 + metrics::BOX_PADDING_Y
            }
            TextStyle::MonospacedBoxed => 0.0,
            _ => metrics::BOX_RADIUS,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum ArrowStyle {
    /// One filled shape with round corners: a shaft widening from tail to
    /// head.
    #[default]
    Tapered,
    /// An even shaft and a head (format 1's arrow).
    Straight,
    /// `Curved` with a head at both ends.
    Double,
    /// An even line with an open head, bent through the arrow's middle
    /// point.
    Curved,
    /// Like `Tapered` with sharp corners, the barbs of its head swept back.
    Fancy,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CounterStyle {
    /// 1, 2, 3
    #[default]
    Numbers,
    /// A, B, C … Z, AA
    UpperLetters,
    /// a, b, c … z, aa
    LowerLetters,
    /// I, II, III up to 3999, digits above
    Roman,
}

#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub struct Style {
    pub color: Color,
    /// Points; one of `STROKE_WIDTHS` when set through the editor.
    pub stroke_width: f32,
    pub filled: bool,
    pub text_style: TextStyle,
    /// Points.
    pub font_size: f32,
    pub arrow_style: ArrowStyle,
    pub counter_style: CounterStyle,
    /// 0...1: how much stronger than the standard a pixelate or blur is
    /// (up to four times the block size or radius). Ignored elsewhere.
    pub effect_strength: f32,
}

impl Default for Style {
    fn default() -> Self {
        Style {
            color: Color::rgb(0xF8, 0x34, 0x42),
            stroke_width: DEFAULT_STROKE_WIDTH,
            filled: false,
            text_style: TextStyle::Plain,
            font_size: DEFAULT_FONT_SIZE,
            arrow_style: ArrowStyle::Tapered,
            counter_style: CounterStyle::Numbers,
            effect_strength: 0.0,
        }
    }
}

/// The shape a spotlight leaves undimmed.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, Hash, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SpotlightForm {
    /// Corners of `SPOTLIGHT_CORNER_POINTS`, capped at half the shorter side.
    #[default]
    RoundedRect,
    Rect,
    Ellipse,
}

/// How dark a spotlight makes everything outside it: the opacity of the
/// black laid over the rest.
pub const SPOTLIGHT_STRENGTH: RangeInclusive<f32> = 0.2..=0.9;
pub const SPOTLIGHT_DEFAULT_STRENGTH: f32 = 0.5;
/// The corner radius of a rounded spotlight, in points.
pub const SPOTLIGHT_CORNER_POINTS: f32 = 12.0;

/// `strength` brought into `SPOTLIGHT_STRENGTH`; not a number gives the
/// default.
pub fn clamp_spotlight_strength(strength: f32) -> f32 {
    if strength.is_nan() {
        SPOTLIGHT_DEFAULT_STRENGTH
    } else {
        strength.clamp(*SPOTLIGHT_STRENGTH.start(), *SPOTLIGHT_STRENGTH.end())
    }
}

/// A style as format 1 stored it.
#[derive(Clone, Copy, Debug, PartialEq, Serialize, Deserialize)]
pub(crate) struct LegacyStyle {
    pub color: Color,
    pub stroke: StrokeSize,
    pub filled: bool,
    pub text_style: TextStyle,
    pub font_size: f32,
}

impl LegacyStyle {
    /// The same look in the current format: the stroke in points, arrows
    /// straight (as they were drawn), numbers, no extra effect strength. A
    /// counter's size never followed format 1's stroke, so it gets the
    /// standard width, which keeps it the size it was.
    pub(crate) fn migrate(self, shape: &Shape) -> Style {
        let stroke_width = if matches!(shape, Shape::Counter { .. }) {
            LEGACY_COUNTER_WIDTH
        } else {
            self.stroke.points()
        };
        Style {
            color: self.color,
            stroke_width,
            filled: self.filled,
            text_style: self.text_style,
            font_size: self.font_size,
            arrow_style: ArrowStyle::Straight,
            counter_style: CounterStyle::Numbers,
            effect_strength: 0.0,
        }
    }
}

/// The table value nearest `value`; ties go to the larger, and a value that
/// is not a number gives `fallback`.
pub fn nearest_in(table: &[f32], value: f32, fallback: f32) -> f32 {
    if value.is_nan() {
        return fallback;
    }
    let mut best = table[0];
    for &t in table {
        let (d, b) = ((t - value).abs(), (best - value).abs());
        if d < b || (d == b && t > best) {
            best = t;
        }
    }
    best
}

/// The next table value above (`up`) or below `value`, or `value` itself at
/// either end. A value between entries steps to the neighbouring entry.
pub fn step_in(table: &[f32], value: f32, up: bool) -> f32 {
    let next = if up {
        table.iter().copied().find(|&t| t > value)
    } else {
        table.iter().rev().copied().find(|&t| t < value)
    };
    next.unwrap_or_else(|| if value.is_nan() { table[0] } else { value })
}

/// A counter's label for its 1-based `index`: "1", "A", "a" or "I". Letters
/// go on AA after Z; Roman numerals stop at 3999 and digits take over.
pub fn counter_label(index: u32, style: CounterStyle) -> String {
    fn letters(mut n: u32, base: u8) -> String {
        let mut out = Vec::new();
        while n > 0 {
            n -= 1;
            out.push(base + (n % 26) as u8);
            n /= 26;
        }
        out.reverse();
        String::from_utf8(out).unwrap_or_default()
    }
    fn roman(mut n: u32) -> String {
        const TABLE: [(u32, &str); 13] = [
            (1000, "M"),
            (900, "CM"),
            (500, "D"),
            (400, "CD"),
            (100, "C"),
            (90, "XC"),
            (50, "L"),
            (40, "XL"),
            (10, "X"),
            (9, "IX"),
            (5, "V"),
            (4, "IV"),
            (1, "I"),
        ];
        let mut out = String::new();
        for (value, glyph) in TABLE {
            while n >= value {
                out.push_str(glyph);
                n -= value;
            }
        }
        out
    }
    match style {
        _ if index == 0 => "0".to_string(),
        CounterStyle::Numbers => index.to_string(),
        CounterStyle::UpperLetters => letters(index, b'A'),
        CounterStyle::LowerLetters => letters(index, b'a'),
        CounterStyle::Roman if index <= 3999 => roman(index),
        CounterStyle::Roman => index.to_string(),
    }
}

pub type AnnotationId = u64;

/// The highest number a run of counters may start at.
pub const MAX_FIRST_NUMBER: u32 = 9999;

/// The label size of a counter drawn with `stroke_width`: the size beside
/// the nearest width in the table.
pub fn counter_size(stroke_width: f32) -> f32 {
    let off = |w: f32| (w - stroke_width).abs();
    STROKE_WIDTHS
        .into_iter()
        .zip(COUNTER_SIZES)
        .min_by(|a, b| off(a.0).total_cmp(&off(b.0)))
        .map_or(COUNTER_SIZES[0], |(_, size)| size)
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
#[serde(tag = "type", rename_all = "snake_case")]
pub enum Shape {
    /// `via` is the point a curved or double arrow passes through halfway;
    /// arrows in every other style have none.
    Arrow {
        from: Point,
        to: Point,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        via: Option<Point>,
    },
    Line {
        from: Point,
        to: Point,
    },
    Rectangle {
        rect: Rect,
    },
    Ellipse {
        rect: Rect,
    },
    Pencil {
        points: Vec<Point>,
    },
    /// A highlight over lines of text, or a document's from before the
    /// highlighter was a marker.
    Highlighter {
        rect: Rect,
    },
    /// The highlighter drawn freehand: a wide translucent stroke.
    Marker {
        points: Vec<Point>,
    },
    /// Lines longer than `wrap` pixels break between words; None keeps
    /// only the breaks typed.
    Text {
        origin: Point,
        text: String,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        wrap: Option<f32>,
    },
    /// The number is derived from the z-order, not stored. `restart` begins
    /// a new run, at `first` or at 1. `size` is the label's size in points;
    /// a counter without one (a document's from before counters had sizes)
    /// takes it from the style's font size and stroke width.
    Counter {
        center: Point,
        #[serde(default)]
        restart: bool,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        first: Option<u32>,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        size: Option<f32>,
    },
    /// Smooth without a `seed`: a Gaussian blur of what lies beneath. With
    /// one it is secure: a blur of the area's own block averages, jittered.
    Blur {
        rect: Rect,
        #[serde(default, skip_serializing_if = "Option::is_none")]
        seed: Option<u64>,
    },
    Pixelate {
        rect: Rect,
        seed: u64,
    },
    /// Opaque black over the rectangle.
    BlackOut {
        rect: Rect,
    },
    /// Dims everything outside `rect` (in `form`) by `strength`. However
    /// many there are, the document has one dim layer: see
    /// `Document::spotlight_layer`.
    Spotlight {
        rect: Rect,
        form: SpotlightForm,
        strength: f32,
    },
    /// Another screenshot on the canvas: pixels the session holds under
    /// `image`, drawn into `rect` turned `quarter_turns` times anticlockwise
    /// and then flipped left to right when `flipped`, as the stage is, so
    /// it turns with everything else.
    Image {
        rect: Rect,
        image: String,
        #[serde(default)]
        quarter_turns: u8,
        #[serde(default)]
        flipped: bool,
    },
}

/// The most image objects a document may hold.
pub const MAX_IMAGE_OBJECTS: usize = 12;
/// The longest side an image object's pixels may have.
pub const MAX_IMAGE_OBJECT_SIDE: u32 = 8192;

/// Below this many pixels a line, or either side of a rectangle, counts as
/// a click rather than a drag.
const MIN_EXTENT: f32 = 2.0;

impl Shape {
    /// True for shapes too small to keep: lines and arrows shorter than 2 px,
    /// rect-based shapes under 2 px on either side, a pencil stroke with fewer
    /// than 2 points, text that is empty after trimming. Counters never are.
    pub fn is_degenerate(&self) -> bool {
        match self {
            Shape::Arrow { from, to, .. } | Shape::Line { from, to } => {
                from.distance(*to) < MIN_EXTENT
            }
            Shape::Rectangle { rect }
            | Shape::Ellipse { rect }
            | Shape::Highlighter { rect }
            | Shape::Blur { rect, .. }
            | Shape::Pixelate { rect, .. }
            | Shape::BlackOut { rect }
            | Shape::Spotlight { rect, .. }
            | Shape::Image { rect, .. } => {
                let r = rect.normalised();
                !(r.w >= MIN_EXTENT && r.h >= MIN_EXTENT)
            }
            Shape::Pencil { points } | Shape::Marker { points } => points.len() < 2,
            Shape::Text { text, .. } => text.trim().is_empty(),
            Shape::Counter { .. } => false,
        }
    }

    pub fn translate(&mut self, dx: f32, dy: f32) {
        let mv = |p: &mut Point| {
            p.x += dx;
            p.y += dy;
        };
        match self {
            Shape::Arrow { from, to, via } => {
                mv(from);
                mv(to);
                via.iter_mut().for_each(mv);
            }
            Shape::Line { from, to } => {
                mv(from);
                mv(to);
            }
            Shape::Rectangle { rect }
            | Shape::Ellipse { rect }
            | Shape::Highlighter { rect }
            | Shape::Blur { rect, .. }
            | Shape::Pixelate { rect, .. }
            | Shape::BlackOut { rect }
            | Shape::Spotlight { rect, .. }
            | Shape::Image { rect, .. } => {
                rect.x += dx;
                rect.y += dy;
            }
            Shape::Pencil { points } | Shape::Marker { points } => points.iter_mut().for_each(mv),
            Shape::Text { origin, .. } => mv(origin),
            Shape::Counter { center, .. } => mv(center),
        }
    }

    /// The rectangle of a rect-based shape.
    pub fn rect(&self) -> Option<Rect> {
        match self {
            Shape::Rectangle { rect }
            | Shape::Ellipse { rect }
            | Shape::Highlighter { rect }
            | Shape::Blur { rect, .. }
            | Shape::Pixelate { rect, .. }
            | Shape::BlackOut { rect }
            | Shape::Spotlight { rect, .. }
            | Shape::Image { rect, .. } => Some(*rect),
            _ => None,
        }
    }

    /// True for blur, pixelate and black-out: shapes that replace what lies
    /// beneath them, so the original never shows through.
    pub fn is_redaction(&self) -> bool {
        matches!(
            self,
            Shape::Blur { .. } | Shape::Pixelate { .. } | Shape::BlackOut { .. }
        )
    }

    /// True for shapes that draw a stroke with the style's stroke width.
    pub fn is_stroked(&self, style: &Style) -> bool {
        match self {
            Shape::Arrow { .. }
            | Shape::Line { .. }
            | Shape::Pencil { .. }
            | Shape::Marker { .. } => true,
            Shape::Rectangle { .. } | Shape::Ellipse { .. } => !style.filled,
            _ => false,
        }
    }
}

/// Size metrics shared by the renderer, hit-testing and bounds, in pixels.
pub mod metrics {
    use super::{ArrowStyle, Style};

    pub fn stroke_px(style: &Style, scale: f32) -> f32 {
        style.stroke_width * scale
    }

    /// The highlighter's marker is twice as wide as a pencil.
    pub fn marker_px(style: &Style, scale: f32) -> f32 {
        2.0 * stroke_px(style, scale)
    }

    /// The straight style's head (length, width) in pixels.
    pub fn arrow_head_px(style: &Style, scale: f32) -> (f32, f32) {
        let s = style.stroke_width;
        ((4.0 * s + 6.0) * scale, (3.0 * s + 4.0) * scale)
    }

    /// An arrow drawn as one filled outline, in pixels.
    #[derive(Clone, Copy, Debug, PartialEq)]
    pub struct TaperedArrow {
        /// From the tip back to the ends of the barbs, and across them.
        pub head_length: f32,
        pub head_width: f32,
        /// From the tip back to where the shaft meets the head.
        pub notch: f32,
        /// The shaft's width there; it narrows to a point at the tail.
        pub shaft: f32,
        /// The round stroke that goes around all of it; none at 0.
        pub join: f32,
    }

    /// The outline of the standard or the fancy arrow.
    pub fn tapered_arrow_px(style: &Style, scale: f32) -> TaperedArrow {
        let s = style.stroke_width;
        if style.arrow_style == ArrowStyle::Fancy {
            let head_length = (2.8 * s + 19.5) * scale;
            return TaperedArrow {
                head_length,
                head_width: (2.75 * s + 18.0) * scale,
                notch: 0.83 * head_length,
                shaft: (1.05 * s + 8.0) * scale,
                join: 0.0,
            };
        }
        // Measured across the join, which is as wide as the tail.
        let join = 0.29 * s + 2.0;
        let head_length = (2.87 * s + 12.5 - join) * scale;
        TaperedArrow {
            head_length,
            head_width: (2.8 * s + 12.2 - join) * scale,
            notch: 0.95 * head_length,
            shaft: (0.97 * s + 4.9 - join) * scale,
            join: join * scale,
        }
    }

    /// The curved and double arrows: the width of their one even line, and
    /// how far each barb of the open head goes back and out from the tip.
    pub fn open_arrow_px(style: &Style, scale: f32) -> (f32, f32) {
        let s = style.stroke_width;
        ((0.69 * s + 1.2) * scale, (0.97 * s + 3.7) * scale)
    }

    /// How far an arrow reaches from its centre line, in pixels.
    pub fn arrow_reach_px(style: &Style, scale: f32) -> f32 {
        match style.arrow_style {
            ArrowStyle::Tapered | ArrowStyle::Fancy => {
                let arrow = tapered_arrow_px(style, scale);
                (arrow.head_width + arrow.join) / 2.0
            }
            ArrowStyle::Curved | ArrowStyle::Double => {
                let (line, barb) = open_arrow_px(style, scale);
                barb + line / 2.0
            }
            ArrowStyle::Straight => {
                let (_, head_w) = arrow_head_px(style, scale);
                stroke_px(style, scale).max(head_w) / 2.0
            }
        }
    }

    /// A counter without a size of its own grows with the stroke width.
    const OLD_COUNTER_WIDTH: f32 = 4.0;
    const OLD_COUNTER_DISC: f32 = 1.6;
    /// The disc's diameter, in label sizes.
    const COUNTER_DISC: f32 = 1.4;

    /// The label's font size in pixels.
    pub fn counter_font_px(style: &Style, size: Option<f32>, scale: f32) -> f32 {
        if let Some(size) = size {
            return size * scale;
        }
        let w = style.stroke_width / OLD_COUNTER_WIDTH;
        let factor = if w.is_finite() && w > 0.0 { w } else { 1.0 };
        style.font_size * scale * factor
    }

    /// The counter's disc (width, height) for a label of `chars`
    /// characters: a circle for up to two, then a capsule wide enough for
    /// the rest.
    pub fn counter_size_px(
        style: &Style,
        size: Option<f32>,
        scale: f32,
        chars: usize,
    ) -> (f32, f32) {
        let font = counter_font_px(style, size, scale);
        let disc = if size.is_some() {
            COUNTER_DISC
        } else {
            OLD_COUNTER_DISC
        };
        let d = font * disc;
        (
            d + chars.saturating_sub(2) as f32 * font * COUNTER_CHAR_WIDTH,
            d,
        )
    }

    /// The width a counter adds per character past two, in ems.
    pub const COUNTER_CHAR_WIDTH: f32 = 0.62;
    /// The white ring of a counter without a size of its own.
    pub const COUNTER_RING_POINTS: f32 = 1.5;
    /// Outlined text: the outline's stroke as a fraction of the font size.
    pub const TEXT_OUTLINE: f32 = 0.12;
    pub const LINE_HEIGHT: f32 = 1.25;
    pub const BOX_PADDING_X: f32 = 8.0;
    pub const BOX_PADDING_Y: f32 = 4.0;
    pub const BOX_RADIUS: f32 = 6.0;
    /// A pill needs more room at its round ends.
    pub const PILL_PADDING_X: f32 = 12.0;
    /// Wrapped text is never narrower than this many ems.
    pub const MIN_COLUMN_EMS: f32 = 8.0;
}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Annotation {
    pub id: AnnotationId,
    pub shape: Shape,
    pub style: Style,
}

#[derive(Debug, Clone, PartialEq)]
pub enum DocumentError {
    UnsupportedFormat(u32),
    Invalid(String),
}

impl std::fmt::Display for DocumentError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            DocumentError::UnsupportedFormat(v) => write!(f, "unsupported document format {v}"),
            DocumentError::Invalid(m) => write!(f, "invalid document: {m}"),
        }
    }
}

impl std::error::Error for DocumentError {}

#[derive(Clone, Debug, PartialEq, Serialize, Deserialize)]
pub struct Document {
    pub format: u32,
    pub image_size: Size,
    pub scale: f32,
    /// Z-order, back to front.
    pub annotations: Vec<Annotation>,
    /// Everything under the annotations: canvas, turn, flip, output scale
    /// and background.
    pub stage: Stage,
    next_id: AnnotationId,
}

impl Document {
    /// An empty document. A scale outside `SCALE_RANGE` is refused.
    pub fn new(image_size: Size, scale: f32) -> Result<Self, DocumentError> {
        check_scale(scale)?;
        Ok(Document {
            format: DOCUMENT_FORMAT,
            image_size,
            scale,
            annotations: Vec::new(),
            stage: Stage::default(),
            next_id: 1,
        })
    }

    /// Adds on top of the z-order. Ids are never reused within a document.
    pub fn add(&mut self, shape: Shape, style: Style) -> AnnotationId {
        let id = self.next_id;
        self.next_id += 1;
        self.annotations.push(Annotation { id, shape, style });
        id
    }

    pub fn remove(&mut self, id: AnnotationId) -> bool {
        let before = self.annotations.len();
        self.annotations.retain(|a| a.id != id);
        self.annotations.len() != before
    }

    pub fn get(&self, id: AnnotationId) -> Option<&Annotation> {
        self.annotations.iter().find(|a| a.id == id)
    }

    pub fn get_mut(&mut self, id: AnnotationId) -> Option<&mut Annotation> {
        self.annotations.iter_mut().find(|a| a.id == id)
    }

    /// Copies an annotation, moved by `offset`, on top of the z-order. A
    /// pixelate copy gets its own seed, derived from the original's seed and
    /// the new id, so it stays reproducible.
    pub fn duplicate(&mut self, id: AnnotationId, offset: Point) -> Option<AnnotationId> {
        let source = self.get(id)?.clone();
        let mut shape = source.shape;
        shape.translate(offset.x, offset.y);
        let new_id = self.next_id;
        if let Shape::Pixelate { seed, .. }
        | Shape::Blur {
            seed: Some(seed), ..
        } = &mut shape
        {
            *seed = splitmix64(*seed ^ new_id.rotate_left(32));
        }
        Some(self.add(shape, source.style))
    }

    /// 1-based rank among counters in z-order, counted from the nearest
    /// counter at or below it that starts a new run; None for
    /// anything else.
    pub fn counter_number(&self, id: AnnotationId) -> Option<u32> {
        let mut n: u32 = 0;
        for a in &self.annotations {
            if let Shape::Counter { restart, first, .. } = a.shape {
                n = if restart {
                    first.unwrap_or(1)
                } else {
                    n.saturating_add(1)
                };
                if a.id == id {
                    return Some(n);
                }
            } else if a.id == id {
                return None;
            }
        }
        None
    }

    /// A counter's label in its own numbering style; None for anything else.
    pub fn counter_label(&self, id: AnnotationId) -> Option<String> {
        let number = self.counter_number(id)?;
        Some(counter_label(number, self.get(id)?.style.counter_style))
    }

    /// The index of the lowest spotlight, where the one dim layer is drawn,
    /// and the layer's opacity: the largest strength of any spotlight.
    /// None without spotlights. Degenerate ones (a drag not yet 2 pixels
    /// across) do not count.
    pub fn spotlight_layer(&self) -> Option<(usize, f32)> {
        let spotlight = |a: &Annotation| match a.shape {
            Shape::Spotlight { strength, .. } if !a.shape.is_degenerate() => {
                Some(clamp_spotlight_strength(strength))
            }
            _ => None,
        };
        let lowest = self
            .annotations
            .iter()
            .position(|a| spotlight(a).is_some())?;
        let strength = self
            .annotations
            .iter()
            .filter_map(spotlight)
            .fold(0.0, f32::max);
        Some((lowest, strength))
    }

    /// How many image objects the document holds.
    pub fn image_object_count(&self) -> usize {
        self.annotations
            .iter()
            .filter(|a| matches!(a.shape, Shape::Image { .. }))
            .count()
    }

    /// The characters in a counter's label (0 for anything else).
    pub fn label_chars(&self, id: AnnotationId) -> usize {
        self.counter_label(id).map_or(0, |l| l.chars().count())
    }

    /// Geometric bounds, stroke included. Text bounds are an estimate from
    /// the character count; the editor measures text with the renderer.
    pub fn bounds(&self, id: AnnotationId) -> Option<Rect> {
        let a = self.get(id)?;
        Some(shape_bounds(
            &a.shape,
            &a.style,
            self.scale,
            None,
            self.label_chars(id),
        ))
    }

    pub fn to_json(&self) -> String {
        // Serialising plain data with no maps keyed by non-strings cannot fail.
        serde_json::to_string(self).unwrap_or_default()
    }

    /// Reads the current format, or format 1 or 2 migrated to the same
    /// look. What is read is untrusted: a scale, size, stage, count or style
    /// field out of range refuses the whole document.
    pub fn from_json(s: &str) -> Result<Self, DocumentError> {
        #[derive(Deserialize)]
        struct Header {
            format: u32,
        }
        #[derive(Deserialize)]
        struct LegacyAnnotation {
            id: AnnotationId,
            shape: Shape,
            style: LegacyStyle,
        }
        #[derive(Deserialize)]
        struct CropDocument {
            image_size: Size,
            scale: f32,
            annotations: Vec<Annotation>,
            crop: Option<Rect>,
            next_id: AnnotationId,
        }
        #[derive(Deserialize)]
        struct LegacyDocument {
            image_size: Size,
            scale: f32,
            annotations: Vec<LegacyAnnotation>,
            crop: Option<Rect>,
            next_id: AnnotationId,
        }
        let invalid = |e: serde_json::Error| DocumentError::Invalid(e.to_string());
        if s.len() > limits::MAX_DOCUMENT_BYTES {
            return Err(DocumentError::Invalid("the document is too long".into()));
        }
        let header: Header = serde_json::from_str(s).map_err(invalid)?;
        let mut doc = match header.format {
            DOCUMENT_FORMAT => serde_json::from_str::<Document>(s).map_err(invalid)?,
            CROP_FORMAT => {
                let old: CropDocument = serde_json::from_str(s).map_err(invalid)?;
                let stage = Stage {
                    canvas: crop_as_canvas(old.crop, old.image_size),
                    ..Stage::default()
                };
                Document {
                    format: DOCUMENT_FORMAT,
                    image_size: old.image_size,
                    scale: old.scale,
                    annotations: old.annotations,
                    stage,
                    next_id: old.next_id,
                }
            }
            LEGACY_FORMAT => {
                let old: LegacyDocument = serde_json::from_str(s).map_err(invalid)?;
                let annotations = old
                    .annotations
                    .into_iter()
                    .map(|a| {
                        let style = a.style.migrate(&a.shape);
                        Annotation {
                            id: a.id,
                            shape: a.shape,
                            style,
                        }
                    })
                    .collect();
                Document {
                    format: DOCUMENT_FORMAT,
                    image_size: old.image_size,
                    scale: old.scale,
                    annotations,
                    stage: Stage {
                        canvas: crop_as_canvas(old.crop, old.image_size),
                        ..Stage::default()
                    },
                    next_id: old.next_id,
                }
            }
            other => return Err(DocumentError::UnsupportedFormat(other)),
        };
        check_scale(doc.scale)?;
        doc.validate()?;
        // Never hand out an id that is already in use, whatever the file says.
        let max_id = doc.annotations.iter().map(|a| a.id).max().unwrap_or(0);
        doc.next_id = doc.next_id.max(max_id.saturating_add(1));
        Ok(doc)
    }

    /// Every field within the limits a document may have.
    fn validate(&self) -> Result<(), DocumentError> {
        let bad = |what: &str| Err(DocumentError::Invalid(what.to_string()));
        let size = self.image_size;
        if !limits::IMAGE_SIDE.contains(&size.w) || !limits::IMAGE_SIDE.contains(&size.h) {
            return bad("the image size is out of range");
        }
        if self.annotations.len() > limits::MAX_ANNOTATIONS {
            return bad("too many annotations");
        }
        if self.image_object_count() > MAX_IMAGE_OBJECTS {
            return bad("too many image objects");
        }
        if let Err(what) = self.stage.validate(size) {
            return Err(DocumentError::Invalid(format!(
                "the stage is out of range: {what}"
            )));
        }
        if let Some(a) = self
            .annotations
            .iter()
            .find(|a| !limits::fields_in_range(&a.shape, &a.style, size))
        {
            return Err(DocumentError::Invalid(format!(
                "annotation {} is out of range",
                a.id
            )));
        }
        Ok(())
    }
}

/// Bounds on what an untrusted document or pasted annotation may hold.
pub mod limits {
    use std::ops::RangeInclusive;

    use super::{SPOTLIGHT_STRENGTH, STROKE_WIDTHS, Shape, Style};
    use crate::geometry::{Point, Rect, Size};

    /// Longer document JSON is refused before it is parsed.
    pub const MAX_DOCUMENT_BYTES: usize = 64 * 1024 * 1024;
    pub const MAX_ANNOTATIONS: usize = 100_000;
    /// An image side, in pixels.
    pub const IMAGE_SIDE: RangeInclusive<f32> = 1.0..=1_000_000.0;
    /// The most points a pencil stroke may have.
    pub const MAX_PENCIL_POINTS: usize = 100_000;
    /// The most characters a text may have.
    pub const MAX_TEXT_CHARS: usize = 100_000;
    /// Font sizes, in points. The editor's own table is 10...64.
    pub const FONT_SIZE_POINTS: RangeInclusive<f32> = 1.0..=1000.0;
    /// Stroke widths, in points: the table's range.
    pub const STROKE_WIDTH_POINTS: RangeInclusive<f32> =
        STROKE_WIDTHS[0]..=STROKE_WIDTHS[STROKE_WIDTHS.len() - 1];
    pub const EFFECT_STRENGTH: RangeInclusive<f32> = 0.0..=1.0;
    /// How far past the image a shape may reach, in multiples of the
    /// image's longer side: it may hang off the edge, but not be
    /// astronomical.
    const REACH_BEFORE: f32 = 4.0;
    const REACH_AFTER: f32 = 5.0;

    /// The coordinates a shape or the canvas may have on an `image` pixels
    /// image.
    pub fn reach(image: Size) -> RangeInclusive<f32> {
        let side = image.w.max(image.h);
        (-REACH_BEFORE * side)..=(REACH_AFTER * side)
    }

    /// True when every coordinate is finite and within reach of an `image`
    /// pixels image, the pencil and text are within their limits, and each
    /// style number is in its range. Colours and the enums are bounded by
    /// parsing. Degenerate shapes pass: they are simply not drawn.
    pub fn fields_in_range(shape: &Shape, style: &Style, image: Size) -> bool {
        let reach = reach(image);
        let near = |p: &Point| reach.contains(&p.x) && reach.contains(&p.y);
        let rect_near =
            |r: &Rect| near(&Point::new(r.x, r.y)) && near(&Point::new(r.right(), r.bottom()));
        let geometry = match shape {
            Shape::Arrow { from, to, via } => {
                near(from) && near(to) && via.as_ref().is_none_or(near)
            }
            Shape::Line { from, to } => near(from) && near(to),
            Shape::Pencil { points } | Shape::Marker { points } => {
                points.len() <= MAX_PENCIL_POINTS && points.iter().all(near)
            }
            Shape::Text { origin, text, wrap } => {
                near(origin)
                    && text.chars().count() <= MAX_TEXT_CHARS
                    && wrap.is_none_or(|w| w > 0.0 && w <= super::MAX_WRAP)
            }
            Shape::Counter {
                center,
                first,
                size,
                ..
            } => {
                near(center)
                    && first.is_none_or(|n| (1..=super::MAX_FIRST_NUMBER).contains(&n))
                    && size.is_none_or(|s| FONT_SIZE_POINTS.contains(&s))
            }
            Shape::Spotlight { rect, strength, .. } => {
                rect_near(rect) && SPOTLIGHT_STRENGTH.contains(strength)
            }
            Shape::Image {
                rect,
                image,
                quarter_turns,
                ..
            } => rect_near(rect) && crate::stage::is_valid_image_id(image) && *quarter_turns <= 3,
            _ => shape.rect().is_some_and(|r| rect_near(&r)),
        };
        // A range never contains NaN, so these also refuse non-finite values.
        geometry
            && FONT_SIZE_POINTS.contains(&style.font_size)
            && STROKE_WIDTH_POINTS.contains(&style.stroke_width)
            && EFFECT_STRENGTH.contains(&style.effect_strength)
    }
}

/// A format 1 or 2 crop as a canvas: those formats clamped the crop to the
/// image, so the canvas is that part of it, and none when it missed the
/// image or was not finite.
fn crop_as_canvas(crop: Option<Rect>, image: Size) -> Option<Rect> {
    let crop = crop.filter(|c| c.is_finite())?;
    crop.normalised()
        .intersect(Rect::new(0.0, 0.0, image.w, image.h))
}

fn check_scale(scale: f32) -> Result<(), DocumentError> {
    if is_valid_scale(scale) {
        Ok(())
    } else {
        Err(DocumentError::Invalid(format!(
            "scale {scale} is outside {}...{}",
            SCALE_RANGE.start(),
            SCALE_RANGE.end()
        )))
    }
}

/// Bounds of a shape. `text_size` is the measured size of a text block in
/// pixels (box padding not included); estimated when None. `label_chars` is
/// the length of a counter's label (see `Document::label_chars`).
pub fn shape_bounds(
    shape: &Shape,
    style: &Style,
    scale: f32,
    text_size: Option<Size>,
    label_chars: usize,
) -> Rect {
    let half = metrics::stroke_px(style, scale) / 2.0;
    match shape {
        Shape::Arrow { from, to, via } => {
            let ends = Rect::from_points(*from, *to);
            via.map_or(ends, |via| {
                crate::geometry::curve_points(*from, via, *to)
                    .into_iter()
                    .fold(ends, |r, p| r.union(Rect::new(p.x, p.y, 0.0, 0.0)))
            })
            .inset(-metrics::arrow_reach_px(style, scale))
        }
        Shape::Line { from, to } => Rect::from_points(*from, *to).inset(-half),
        Shape::Rectangle { rect } | Shape::Ellipse { rect } => {
            let r = rect.normalised();
            if style.filled { r } else { r.inset(-half) }
        }
        Shape::Highlighter { rect }
        | Shape::Blur { rect, .. }
        | Shape::Pixelate { rect, .. }
        | Shape::BlackOut { rect }
        | Shape::Spotlight { rect, .. }
        | Shape::Image { rect, .. } => rect.normalised(),
        Shape::Pencil { points } => Rect::bounding(points).unwrap_or_default().inset(-half),
        Shape::Marker { points } => Rect::bounding(points)
            .unwrap_or_default()
            .inset(-metrics::marker_px(style, scale) / 2.0),
        Shape::Text { origin, text, .. } => {
            let size =
                text_size.unwrap_or_else(|| estimate_text_size(text, style.font_size * scale));
            let r = Rect::new(origin.x, origin.y, size.w, size.h);
            match style.text_style {
                TextStyle::Outlined => {
                    r.inset(-metrics::TEXT_OUTLINE * style.font_size * scale / 2.0)
                }
                other => other.box_padding().map_or(r, |(x, y)| {
                    Rect::new(
                        r.x - x * scale,
                        r.y - y * scale,
                        r.w + 2.0 * x * scale,
                        r.h + 2.0 * y * scale,
                    )
                }),
            }
        }
        Shape::Counter { center, size, .. } => {
            let (w, h) = metrics::counter_size_px(style, *size, scale, label_chars);
            let ring = metrics::COUNTER_RING_POINTS * scale;
            Rect::new(
                center.x - w / 2.0 - ring,
                center.y - h / 2.0 - ring,
                w + 2.0 * ring,
                h + 2.0 * ring,
            )
        }
    }
}

fn estimate_text_size(text: &str, font_px: f32) -> Size {
    let lines: Vec<&str> = text.split('\n').collect();
    let widest = lines.iter().map(|l| l.chars().count()).max().unwrap_or(0) as f32;
    Size::new(
        widest * font_px * 0.6,
        lines.len() as f32 * font_px * metrics::LINE_HEIGHT,
    )
}

/// A small, well-mixed hash for deriving seeds.
pub(crate) fn splitmix64(mut x: u64) -> u64 {
    x = x.wrapping_add(0x9E37_79B9_7F4A_7C15);
    x = (x ^ (x >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    x = (x ^ (x >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    x ^ (x >> 31)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::stage::{Alignment, Background, Fill, FrameRatio, MAX_IMAGE_ID_CHARS, Place, Tone};

    fn doc() -> Document {
        Document::new(Size::new(400., 300.), 1.0).unwrap()
    }

    fn rect_shape() -> Shape {
        Shape::Rectangle {
            rect: Rect::new(10., 10., 50., 40.),
        }
    }

    #[test]
    fn ids_are_unique_and_never_reused() {
        let mut d = doc();
        let a = d.add(rect_shape(), Style::default());
        let b = d.add(rect_shape(), Style::default());
        assert_ne!(a, b);
        assert!(d.remove(a));
        let c = d.add(rect_shape(), Style::default());
        assert!(c > b);
        assert!(!d.remove(a));
    }

    #[test]
    fn counters_number_in_z_order_and_renumber_on_delete() {
        let mut doc = doc();
        let s = Style::default();
        let a = doc.add(
            Shape::Counter {
                center: Point::new(10., 10.),
                restart: false,
                first: None,
                size: None,
            },
            s,
        );
        let rect_id = doc.add(rect_shape(), s);
        let b = doc.add(
            Shape::Counter {
                center: Point::new(20., 10.),
                restart: false,
                first: None,
                size: None,
            },
            s,
        );
        let c = doc.add(
            Shape::Counter {
                center: Point::new(30., 10.),
                restart: false,
                first: None,
                size: None,
            },
            s,
        );
        assert_eq!(doc.counter_number(a), Some(1));
        assert_eq!(doc.counter_number(b), Some(2));
        assert_eq!(doc.counter_number(c), Some(3));
        doc.remove(a);
        assert_eq!(doc.counter_number(b), Some(1));
        assert_eq!(doc.counter_number(c), Some(2));
        assert_eq!(doc.counter_number(rect_id), None);
        assert_eq!(doc.counter_number(999), None);
    }

    #[test]
    fn duplicate_offsets_and_gets_new_seed_for_pixelate() {
        let mut d = doc();
        let id = d.add(
            Shape::Pixelate {
                rect: Rect::new(10., 10., 50., 40.),
                seed: 42,
            },
            Style::default(),
        );
        let copy = d.duplicate(id, Point::new(10., 10.)).unwrap();
        assert_ne!(copy, id);
        assert_eq!(d.annotations.last().unwrap().id, copy);
        match &d.get(copy).unwrap().shape {
            Shape::Pixelate { rect, seed } => {
                assert_eq!(*rect, Rect::new(20., 20., 50., 40.));
                assert_ne!(*seed, 42);
            }
            other => panic!("unexpected {other:?}"),
        }
        let r = d.add(rect_shape(), Style::default());
        let r2 = d.duplicate(r, Point::new(-5., 5.)).unwrap();
        assert_eq!(
            d.get(r2).unwrap().shape,
            Shape::Rectangle {
                rect: Rect::new(5., 15., 50., 40.)
            }
        );
        assert_eq!(d.duplicate(12345, Point::default()), None);
    }

    #[test]
    fn json_round_trips() {
        let mut doc = doc();
        let s = Style {
            color: Color {
                r: 1,
                g: 2,
                b: 3,
                a: 200,
            },
            stroke_width: 8.0,
            filled: true,
            text_style: TextStyle::Boxed,
            font_size: 22.5,
            arrow_style: ArrowStyle::Double,
            counter_style: CounterStyle::LowerLetters,
            effect_strength: 0.75,
        };
        doc.add(
            Shape::Arrow {
                from: Point::new(1.5, 2.25),
                to: Point::new(100.1, 3.3),
                via: None,
            },
            s,
        );
        doc.add(
            Shape::Line {
                from: Point::new(0., 0.),
                to: Point::new(10., 10.),
            },
            Style::default(),
        );
        doc.add(
            Shape::Rectangle {
                rect: Rect::new(1., 2., 3., 4.),
            },
            s,
        );
        doc.add(
            Shape::Ellipse {
                rect: Rect::new(1., 2., 3., 4.),
            },
            s,
        );
        doc.add(
            Shape::Pencil {
                points: vec![Point::new(0.1, 0.2), Point::new(3.3, 4.4)],
            },
            s,
        );
        doc.add(
            Shape::Highlighter {
                rect: Rect::new(1., 2., 3., 4.),
            },
            s,
        );
        doc.add(
            Shape::Text {
                origin: Point::new(5., 5.),
                text: "Hi \"there\"\nnext".into(),
                wrap: None,
            },
            s,
        );
        doc.add(
            Shape::Counter {
                center: Point::new(7., 7.),
                restart: true,
                first: None,
                size: None,
            },
            s,
        );
        doc.add(
            Shape::Blur {
                rect: Rect::new(1., 2., 3., 4.),
                seed: None,
            },
            s,
        );
        doc.add(
            Shape::Pixelate {
                rect: Rect::new(1., 2., 3., 4.),
                seed: u64::MAX - 3,
            },
            s,
        );
        doc.add(
            Shape::BlackOut {
                rect: Rect::new(5., 6., 7., 8.),
            },
            s,
        );
        doc.stage.canvas = Some(Rect::new(-20.5, 0.5, 500., 80.));
        doc.stage.canvas_fill = Color {
            r: 9,
            g: 8,
            b: 7,
            a: 6,
        };
        doc.stage.quarter_turns = 3;
        doc.stage.flipped = true;
        doc.stage.output_scale = 0.5;
        doc.remove(2);
        assert_eq!(Document::from_json(&doc.to_json()).unwrap(), doc);
        for fill in [
            Fill::Gradient { id: 19 },
            Fill::Color(Color {
                r: 1,
                g: 2,
                b: 3,
                a: 4,
            }),
            Fill::Transparent,
            Fill::Blurred { tone: Tone::Dark },
            Fill::Image {
                id: "desktop-1.png".into(),
            },
        ] {
            doc.stage.background = Some(Background {
                fill,
                padding: 240.0,
                inset: 12.5,
                auto_balance: true,
                shadow: 1.0,
                corners: 48.0,
                alignment: Alignment {
                    h: Place::End,
                    v: Place::Start,
                },
                ratio: FrameRatio::Ratio { w: 9, h: 16 },
            });
            assert_eq!(Document::from_json(&doc.to_json()).unwrap(), doc);
        }
    }

    #[test]
    fn format_2_crop_becomes_the_canvas() {
        let json = r#"{"format":2,"image_size":{"w":400.0,"h":300.0},"scale":2.0,"annotations":[],
            "crop":{"x":10.0,"y":20.0,"w":100.0,"h":50.0},"next_id":1}"#;
        let doc = Document::from_json(json).unwrap();
        assert_eq!(doc.format, DOCUMENT_FORMAT);
        assert_eq!(
            doc.stage,
            Stage {
                canvas: Some(Rect::new(10., 20., 100., 50.)),
                ..Stage::default()
            }
        );
        // Format 2 clamped its crop to the image when exporting; the canvas
        // keeps that, so an old document exports as it did.
        let past = json.replace(r#""x":10.0"#, r#""x":350.0"#);
        assert_eq!(
            Document::from_json(&past).unwrap().stage.canvas,
            Some(Rect::new(350., 20., 50., 50.))
        );
        let clear = json.replace(r#""x":10.0"#, r#""x":900.0"#);
        assert_eq!(Document::from_json(&clear).unwrap().stage.canvas, None);
        let none = json.replace(
            r#""crop":{"x":10.0,"y":20.0,"w":100.0,"h":50.0}"#,
            "\"crop\":null",
        );
        assert_eq!(Document::from_json(&none).unwrap().stage, Stage::default());
        // Format 1 carries its crop the same way.
        let legacy = r#"{"format":1,"image_size":{"w":400.0,"h":300.0},"scale":1.0,"annotations":[],
            "crop":{"x":1.0,"y":2.0,"w":30.0,"h":40.0},"next_id":1}"#;
        assert_eq!(
            Document::from_json(legacy).unwrap().stage.canvas,
            Some(Rect::new(1., 2., 30., 40.))
        );
    }

    #[test]
    fn a_stored_image_object_is_validated() {
        let image = |rect: Rect, id: &str| Shape::Image {
            rect,
            image: id.into(),
            quarter_turns: 0,
            flipped: false,
        };
        let mut d = doc();
        for _ in 0..MAX_IMAGE_OBJECTS {
            d.add(
                image(Rect::new(424., 0., 40., 20.), "shot-1"),
                Style::default(),
            );
        }
        d.stage.canvas = Some(Rect::new(0., 0., 464., 300.));
        d.stage.capture_clip = Some(Rect::new(0., 0., 250., 300.));
        let json = d.to_json();
        assert_eq!(
            Document::from_json(&json).unwrap(),
            d,
            "up to the cap round-trips"
        );
        let mut more = d.clone();
        more.add(image(Rect::new(0., 0., 4., 4.), "x"), Style::default());
        assert!(
            matches!(
                Document::from_json(&more.to_json()),
                Err(DocumentError::Invalid(_))
            ),
            "one past the cap"
        );
        for (from, to) in [
            (r#""image":"shot-1""#, r#""image":"../shot""#),
            (r#""image":"shot-1""#, r#""image":"""#),
            (r#""quarter_turns":0"#, r#""quarter_turns":4"#),
            (r#""quarter_turns":0"#, r#""quarter_turns":-1"#),
            (r#""x":424.0"#, r#""x":1e39"#),
            (r#""w":40.0"#, r#""w":null"#),
            (r#""capture_clip":{"x":0.0"#, r#""capture_clip":{"x":-1.0"#),
            (
                r#""capture_clip":{"x":0.0,"y":0.0,"w":250.0"#,
                r#""capture_clip":{"x":0.0,"y":0.0,"w":1e39"#,
            ),
        ] {
            let bad = json.replacen(from, to, 1);
            assert_ne!(bad, json, "{from}");
            assert!(Document::from_json(&bad).is_err(), "{to}");
        }
    }

    #[test]
    fn a_stored_stage_with_hostile_numbers_is_refused() {
        let mut d = doc();
        d.stage.background = Some(Background::default());
        let json = d.to_json();
        assert!(Document::from_json(&json).is_ok());
        let refused = |path: &[&str], value: &str| {
            let mut v: serde_json::Value = serde_json::from_str(&json).unwrap();
            let mut at = &mut v["stage"];
            for p in &path[..path.len() - 1] {
                at = &mut at[*p];
            }
            at[path[path.len() - 1]] = serde_json::from_str(value).unwrap();
            // Too large for an f32 parses as infinity; written out as text so
            // the JSON keeps it.
            let text = v.to_string().replace("1e300", "1e39");
            let loaded = Document::from_json(&text);
            assert!(
                matches!(loaded, Err(DocumentError::Invalid(_))),
                "{path:?} = {value}: {loaded:?}"
            );
        };
        for (path, value) in [
            (&["background", "padding"][..], "1e300"),
            (&["background", "padding"], "null"),
            (&["background", "padding"], "-1"),
            (&["background", "padding"], "301"),
            (&["background", "inset"], "101"),
            (&["background", "shadow"], "1.01"),
            (&["background", "corners"], "-0.5"),
            (&["background", "corners"], "121"),
            (&["background", "fill"], r#"{"type":"gradient","id":20}"#),
            (&["background", "fill"], r#"{"type":"marble"}"#),
            (&["background", "fill"], r#"{"type":"image","id":""}"#),
            (
                &["background", "fill"],
                r#"{"type":"image","id":"../../etc/passwd"}"#,
            ),
            (&["background", "ratio"], r#"{"type":"ratio","w":0,"h":9}"#),
            (
                &["background", "ratio"],
                r#"{"type":"ratio","w":16,"h":100000}"#,
            ),
            (&["background", "alignment"], r#"{"h":"left","v":"center"}"#),
            (&["canvas"], r#"{"x":0,"y":0,"w":1e30,"h":10}"#),
            (&["canvas"], r#"{"x":-1e30,"y":0,"w":10,"h":10}"#),
            (&["canvas"], r#"{"x":0,"y":0,"w":1e300,"h":10}"#),
            (&["quarter_turns"], "9"),
            (&["quarter_turns"], "-1"),
            (&["output_scale"], "0"),
            (&["output_scale"], "1.5"),
            (&["output_scale"], "1e300"),
        ] {
            refused(path, value);
        }
        let long = format!(
            r#"{{"type":"image","id":"{}"}}"#,
            "a".repeat(MAX_IMAGE_ID_CHARS + 1)
        );
        refused(&["background", "fill"], &long);
    }

    #[test]
    fn from_json_rejects_unknown_format() {
        let mut v: serde_json::Value = serde_json::from_str(&doc().to_json()).unwrap();
        v["format"] = 99.into();
        assert_eq!(
            Document::from_json(&v.to_string()),
            Err(DocumentError::UnsupportedFormat(99))
        );
        assert!(matches!(
            Document::from_json("not json"),
            Err(DocumentError::Invalid(_))
        ));
    }

    #[test]
    fn a_scale_outside_the_range_is_refused() {
        for scale in [1.0, 2.0, 0.25, 8.0, 3.0] {
            assert!(Document::new(Size::new(10., 10.), scale).is_ok(), "{scale}");
        }
        for scale in [
            1e30,
            f32::INFINITY,
            f32::NEG_INFINITY,
            f32::NAN,
            0.0,
            -1.0,
            0.24,
            8.01,
        ] {
            assert!(
                matches!(
                    Document::new(Size::new(10., 10.), scale),
                    Err(DocumentError::Invalid(_))
                ),
                "{scale}"
            );
        }
    }

    #[test]
    fn a_stored_document_with_a_scale_outside_the_range_is_refused() {
        let json = doc().to_json();
        for (scale, fine) in [
            ("1.0", true),
            ("2.0", true),
            ("1e30", false),
            ("0", false),
            ("-2", false),
            ("9", false),
        ] {
            let mut v: serde_json::Value = serde_json::from_str(&json).unwrap();
            v["scale"] = serde_json::from_str(scale).unwrap();
            let loaded = Document::from_json(&v.to_string());
            assert_eq!(loaded.is_ok(), fine, "{scale}: {loaded:?}");
        }
        // Too large for an f32: parses as infinity, and is refused.
        assert!(Document::from_json(&json.replace(r#""scale":1.0"#, r#""scale":1e39"#)).is_err());
    }

    #[test]
    fn degenerate_shapes() {
        let p = Point::new;
        assert!(
            Shape::Arrow {
                from: p(0., 0.),
                to: p(1.9, 0.),
                via: None
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Arrow {
                from: p(0., 0.),
                to: p(2., 0.),
                via: None
            }
            .is_degenerate()
        );
        assert!(
            Shape::Line {
                from: p(5., 5.),
                to: p(5., 5.)
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Line {
                from: p(0., 0.),
                to: p(0., 3.)
            }
            .is_degenerate()
        );
        assert!(
            Shape::Rectangle {
                rect: Rect::new(0., 0., 100., 1.)
            }
            .is_degenerate()
        );
        assert!(
            Shape::Rectangle {
                rect: Rect::new(0., 0., -1.5, 100.)
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Rectangle {
                rect: Rect::new(0., 0., -2., -2.)
            }
            .is_degenerate()
        );
        assert!(
            Shape::Ellipse {
                rect: Rect::new(0., 0., 0., 0.)
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Ellipse {
                rect: Rect::new(0., 0., 10., 10.)
            }
            .is_degenerate()
        );
        assert!(
            Shape::Highlighter {
                rect: Rect::new(0., 0., 1., 50.)
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Highlighter {
                rect: Rect::new(0., 0., 3., 50.)
            }
            .is_degenerate()
        );
        assert!(
            Shape::Blur {
                rect: Rect::new(0., 0., 50., 0.5),
                seed: None
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Blur {
                rect: Rect::new(0., 0., 50., 5.),
                seed: None
            }
            .is_degenerate()
        );
        assert!(
            Shape::Pixelate {
                rect: Rect::new(0., 0., 1., 1.),
                seed: 1
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Pixelate {
                rect: Rect::new(0., 0., 10., 10.),
                seed: 1
            }
            .is_degenerate()
        );
        assert!(
            Shape::BlackOut {
                rect: Rect::new(0., 0., 1.5, 10.)
            }
            .is_degenerate()
        );
        assert!(
            !Shape::BlackOut {
                rect: Rect::new(0., 0., 10., 10.)
            }
            .is_degenerate()
        );
        assert!(Shape::Pencil { points: vec![] }.is_degenerate());
        assert!(
            Shape::Pencil {
                points: vec![p(1., 1.)]
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Pencil {
                points: vec![p(1., 1.), p(2., 2.)]
            }
            .is_degenerate()
        );
        assert!(
            Shape::Text {
                origin: p(0., 0.),
                text: " \n\t ".into(),
                wrap: None
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Text {
                origin: p(0., 0.),
                text: " a ".into(),
                wrap: None
            }
            .is_degenerate()
        );
        assert!(
            !Shape::Counter {
                center: p(0., 0.),
                restart: false,
                first: None,
                size: None,
            }
            .is_degenerate()
        );
        assert!(
            Shape::Rectangle {
                rect: Rect::new(0., 0., f32::NAN, 10.)
            }
            .is_degenerate()
        );
    }

    #[test]
    fn rect_normalised_handles_negative_size() {
        assert_eq!(
            Rect {
                x: 10.,
                y: 10.,
                w: -4.,
                h: -6.
            }
            .normalised(),
            Rect {
                x: 6.,
                y: 4.,
                w: 4.,
                h: 6.
            }
        );
    }

    #[test]
    fn bounds_include_the_stroke() {
        let mut d = doc();
        let id = d.add(rect_shape(), Style::default()); // 7 px at scale 1
        assert_eq!(d.bounds(id), Some(Rect::new(6.5, 6.5, 57., 47.)));
        let filled = d.add(
            rect_shape(),
            Style {
                filled: true,
                ..Style::default()
            },
        );
        assert_eq!(d.bounds(filled), Some(Rect::new(10., 10., 50., 40.)));
    }

    #[test]
    fn contrast_rule() {
        assert_eq!(Color::rgb(255, 220, 0).contrasting_text(), Color::BLACK);
        assert_eq!(Color::rgb(30, 136, 255).contrasting_text(), Color::WHITE);
    }
}
