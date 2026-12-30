//! The editor session as one UniFFI object. Records and enums mirror the
//! core types 1:1. Every call is blocking; a panic or a poisoned lock maps
//! to `EditorError::Internal` instead of unwinding into Swift.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, Mutex};

use nbs_core::document::SpotlightForm as CoreSpotlight;
use nbs_core::editor::{self as core, EditorSession};
use nbs_core::render::{FontFallback, RenderError, RenderOptions, Viewport};
use nbs_core::stage::{
    self as stage, Alignment, Background, EdgeInsets, Fill, Place, Stage, StageGeometry, Tone,
};
use nbs_core::{
    AnnotationId, ArrowStyle as CoreArrow, Color, CounterStyle as CoreCounter, Point, Rect, Style,
    TextStyle as CoreText,
};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Error)]
pub enum EditorError {
    InvalidImage,
    BufferSizeMismatch,
    EmptyViewport,
    Internal,
    /// The document already holds the most image objects it may.
    TooManyImages,
    /// An image over 8192 pixels a side.
    ImageTooLarge,
    /// The frame cap leaves no room beside the canvas for another image.
    NoRoomForImage,
    /// A stored document that does not read, or is of another picture.
    InvalidDocument,
}

impl std::fmt::Display for EditorError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        let text = match self {
            EditorError::InvalidImage => "the image is empty or its buffer does not match its size",
            EditorError::BufferSizeMismatch => "the buffer does not match the requested size",
            EditorError::EmptyViewport => "the viewport is empty",
            EditorError::Internal => "the editor failed internally",
            EditorError::TooManyImages => "the document already holds the most images it may",
            EditorError::ImageTooLarge => "the image is over 8192 pixels a side",
            EditorError::NoRoomForImage => "there is no room beside the canvas for another image",
            EditorError::InvalidDocument => {
                "the document cannot be read, or belongs to another image"
            }
        };
        f.write_str(text)
    }
}

impl std::error::Error for EditorError {}

impl From<RenderError> for EditorError {
    fn from(e: RenderError) -> Self {
        match e {
            RenderError::BufferSizeMismatch { .. } => EditorError::BufferSizeMismatch,
            RenderError::EmptyViewport => EditorError::EmptyViewport,
        }
    }
}

impl From<core::EditorError> for EditorError {
    fn from(e: core::EditorError) -> Self {
        match e {
            core::EditorError::InvalidImage => EditorError::InvalidImage,
            core::EditorError::EntropyUnavailable => EditorError::Internal,
            core::EditorError::TooManyImages => EditorError::TooManyImages,
            core::EditorError::ImageTooLarge => EditorError::ImageTooLarge,
            core::EditorError::NoRoomForImage => EditorError::NoRoomForImage,
            core::EditorError::InvalidDocument => EditorError::InvalidDocument,
        }
    }
}

// ---- records and enums ----

/// Premultiplied RGBA8 of a whole picture.
#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct FfiPixels {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiPoint {
    pub x: f32,
    pub y: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiRect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiSize {
    pub width: u32,
    pub height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiViewport {
    pub source: FfiRect,
    pub out_width: u32,
    pub out_height: u32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct FfiColor {
    pub r: u8,
    pub g: u8,
    pub b: u8,
    pub a: u8,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum TextStyle {
    Plain,
    Rounded,
    Monospaced,
    Outlined,
    Boxed,
    RoundedBoxed,
    MonospacedBoxed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ArrowStyle {
    Tapered,
    Straight,
    Double,
    Curved,
    Fancy,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CounterStyle {
    Numbers,
    UpperLetters,
    LowerLetters,
    Roman,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiStyle {
    pub color: FfiColor,
    /// In points; one of `stroke_widths()` once set through the editor.
    pub stroke_width: f32,
    pub filled: bool,
    pub text_style: TextStyle,
    /// In points; one of `font_sizes()` once set through the editor.
    pub font_size: f32,
    pub arrow_style: ArrowStyle,
    pub counter_style: CounterStyle,
    /// 0...1: how much stronger than the standard a pixelate or blur is.
    pub effect_strength: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Tool {
    Select,
    Arrow,
    Line,
    Rectangle,
    FilledRectangle,
    Ellipse,
    Pencil,
    Highlighter,
    Text,
    Counter,
    Redaction,
    Spotlight,
    Crop,
}

/// The shape the crop frame keeps. A ratio's terms are 1...10000; any
/// other is refused.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CropAspect {
    Freeform,
    Original,
    Ratio { w: u32, h: u32 },
}

impl From<CropAspect> for core::CropAspect {
    fn from(a: CropAspect) -> Self {
        match a {
            CropAspect::Freeform => core::CropAspect::Freeform,
            CropAspect::Original => core::CropAspect::Original,
            CropAspect::Ratio { w, h } => core::CropAspect::Ratio { w, h },
        }
    }
}

impl From<core::CropAspect> for CropAspect {
    fn from(a: core::CropAspect) -> Self {
        match a {
            core::CropAspect::Freeform => CropAspect::Freeform,
            core::CropAspect::Original => CropAspect::Original,
            core::CropAspect::Ratio { w, h } => CropAspect::Ratio { w, h },
        }
    }
}

/// The shape a spotlight leaves undimmed.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum SpotlightForm {
    RoundedRect,
    Rect,
    Ellipse,
}

/// What the Redaction tool draws.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum RedactionStyle {
    Pixelate,
    Blur,
    SecureBlur,
    BlackOut,
}

/// The kind of the selected annotation.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum ShapeKind {
    Arrow,
    Line,
    Rectangle,
    Ellipse,
    Pencil,
    Highlighter,
    Text,
    Counter,
    Blur,
    SecureBlur,
    Pixelate,
    BlackOut,
    Spotlight,
    /// Another screenshot placed on the canvas.
    Image,
}

/// Session-wide drawing choices; both on by default.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct FfiRenderOptions {
    /// A soft drop shadow under vector shapes, text and counters.
    pub object_shadow: bool,
    /// Pencil strokes as a smooth curve; off, straight segments.
    pub smooth_pencil: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Default, uniffi::Record)]
pub struct Modifiers {
    pub shift: bool,
    pub option: bool,
    pub command: bool,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum CursorKind {
    Arrow,
    Crosshair,
    Move,
    ResizeNwse,
    ResizeNesw,
    ResizeEw,
    ResizeNs,
    Text,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct TextEditRequest {
    pub id: Option<AnnotationId>,
    pub origin: FfiPoint,
    pub text: String,
    pub style: FfiStyle,
    /// The width in image pixels at which a line being typed breaks.
    pub wrap_width: f32,
}

#[derive(Debug, Clone, PartialEq, uniffi::Enum)]
pub enum EditorEvent {
    None,
    Changed,
    BeginTextEdit { request: TextEditRequest },
}

// ---- conversions ----

impl From<FfiPoint> for Point {
    fn from(p: FfiPoint) -> Self {
        Point::new(p.x, p.y)
    }
}

impl From<Point> for FfiPoint {
    fn from(p: Point) -> Self {
        FfiPoint { x: p.x, y: p.y }
    }
}

impl From<FfiRect> for Rect {
    fn from(r: FfiRect) -> Self {
        Rect::new(r.x, r.y, r.w, r.h)
    }
}

impl From<Rect> for FfiRect {
    fn from(r: Rect) -> Self {
        FfiRect {
            x: r.x,
            y: r.y,
            w: r.w,
            h: r.h,
        }
    }
}

impl From<FfiViewport> for Viewport {
    fn from(v: FfiViewport) -> Self {
        Viewport {
            source: v.source.into(),
            out_width: v.out_width,
            out_height: v.out_height,
        }
    }
}

impl From<FfiStyle> for Style {
    fn from(s: FfiStyle) -> Self {
        Style {
            color: Color {
                r: s.color.r,
                g: s.color.g,
                b: s.color.b,
                a: s.color.a,
            },
            stroke_width: s.stroke_width,
            filled: s.filled,
            text_style: match s.text_style {
                TextStyle::Plain => CoreText::Plain,
                TextStyle::Outlined => CoreText::Outlined,
                TextStyle::Boxed => CoreText::Boxed,
                TextStyle::Rounded => CoreText::Rounded,
                TextStyle::Monospaced => CoreText::Monospaced,
                TextStyle::RoundedBoxed => CoreText::RoundedBoxed,
                TextStyle::MonospacedBoxed => CoreText::MonospacedBoxed,
            },
            font_size: s.font_size,
            arrow_style: match s.arrow_style {
                ArrowStyle::Tapered => CoreArrow::Tapered,
                ArrowStyle::Straight => CoreArrow::Straight,
                ArrowStyle::Double => CoreArrow::Double,
                ArrowStyle::Curved => CoreArrow::Curved,
                ArrowStyle::Fancy => CoreArrow::Fancy,
            },
            counter_style: s.counter_style.into(),
            effect_strength: s.effect_strength,
        }
    }
}

impl From<Style> for FfiStyle {
    fn from(s: Style) -> Self {
        FfiStyle {
            color: FfiColor {
                r: s.color.r,
                g: s.color.g,
                b: s.color.b,
                a: s.color.a,
            },
            stroke_width: s.stroke_width,
            filled: s.filled,
            text_style: match s.text_style {
                CoreText::Plain => TextStyle::Plain,
                CoreText::Outlined => TextStyle::Outlined,
                CoreText::Boxed => TextStyle::Boxed,
                CoreText::Rounded => TextStyle::Rounded,
                CoreText::Monospaced => TextStyle::Monospaced,
                CoreText::RoundedBoxed => TextStyle::RoundedBoxed,
                CoreText::MonospacedBoxed => TextStyle::MonospacedBoxed,
            },
            font_size: s.font_size,
            arrow_style: match s.arrow_style {
                CoreArrow::Tapered => ArrowStyle::Tapered,
                CoreArrow::Straight => ArrowStyle::Straight,
                CoreArrow::Double => ArrowStyle::Double,
                CoreArrow::Curved => ArrowStyle::Curved,
                CoreArrow::Fancy => ArrowStyle::Fancy,
            },
            counter_style: match s.counter_style {
                CoreCounter::Numbers => CounterStyle::Numbers,
                CoreCounter::UpperLetters => CounterStyle::UpperLetters,
                CoreCounter::LowerLetters => CounterStyle::LowerLetters,
                CoreCounter::Roman => CounterStyle::Roman,
            },
            effect_strength: s.effect_strength,
        }
    }
}

impl From<SpotlightForm> for CoreSpotlight {
    fn from(f: SpotlightForm) -> Self {
        match f {
            SpotlightForm::RoundedRect => CoreSpotlight::RoundedRect,
            SpotlightForm::Rect => CoreSpotlight::Rect,
            SpotlightForm::Ellipse => CoreSpotlight::Ellipse,
        }
    }
}

impl From<CoreSpotlight> for SpotlightForm {
    fn from(f: CoreSpotlight) -> Self {
        match f {
            CoreSpotlight::RoundedRect => SpotlightForm::RoundedRect,
            CoreSpotlight::Rect => SpotlightForm::Rect,
            CoreSpotlight::Ellipse => SpotlightForm::Ellipse,
        }
    }
}

impl From<CounterStyle> for CoreCounter {
    fn from(s: CounterStyle) -> Self {
        match s {
            CounterStyle::Numbers => CoreCounter::Numbers,
            CounterStyle::UpperLetters => CoreCounter::UpperLetters,
            CounterStyle::LowerLetters => CoreCounter::LowerLetters,
            CounterStyle::Roman => CoreCounter::Roman,
        }
    }
}

impl From<Tool> for core::Tool {
    fn from(t: Tool) -> Self {
        match t {
            Tool::Select => core::Tool::Select,
            Tool::Arrow => core::Tool::Arrow,
            Tool::Line => core::Tool::Line,
            Tool::Rectangle => core::Tool::Rectangle,
            Tool::FilledRectangle => core::Tool::FilledRectangle,
            Tool::Ellipse => core::Tool::Ellipse,
            Tool::Pencil => core::Tool::Pencil,
            Tool::Highlighter => core::Tool::Highlighter,
            Tool::Text => core::Tool::Text,
            Tool::Counter => core::Tool::Counter,
            Tool::Redaction => core::Tool::Redaction,
            Tool::Spotlight => core::Tool::Spotlight,
            Tool::Crop => core::Tool::Crop,
        }
    }
}

impl From<core::Tool> for Tool {
    fn from(t: core::Tool) -> Self {
        match t {
            core::Tool::Select => Tool::Select,
            core::Tool::Arrow => Tool::Arrow,
            core::Tool::Line => Tool::Line,
            core::Tool::Rectangle => Tool::Rectangle,
            core::Tool::FilledRectangle => Tool::FilledRectangle,
            core::Tool::Ellipse => Tool::Ellipse,
            core::Tool::Pencil => Tool::Pencil,
            core::Tool::Highlighter => Tool::Highlighter,
            core::Tool::Text => Tool::Text,
            core::Tool::Counter => Tool::Counter,
            core::Tool::Redaction => Tool::Redaction,
            core::Tool::Spotlight => Tool::Spotlight,
            core::Tool::Crop => Tool::Crop,
        }
    }
}

impl From<RedactionStyle> for core::RedactionStyle {
    fn from(s: RedactionStyle) -> Self {
        match s {
            RedactionStyle::Pixelate => core::RedactionStyle::Pixelate,
            RedactionStyle::Blur => core::RedactionStyle::Blur,
            RedactionStyle::SecureBlur => core::RedactionStyle::SecureBlur,
            RedactionStyle::BlackOut => core::RedactionStyle::BlackOut,
        }
    }
}

impl From<core::RedactionStyle> for RedactionStyle {
    fn from(s: core::RedactionStyle) -> Self {
        match s {
            core::RedactionStyle::Pixelate => RedactionStyle::Pixelate,
            core::RedactionStyle::Blur => RedactionStyle::Blur,
            core::RedactionStyle::SecureBlur => RedactionStyle::SecureBlur,
            core::RedactionStyle::BlackOut => RedactionStyle::BlackOut,
        }
    }
}

impl From<core::ShapeKind> for ShapeKind {
    fn from(k: core::ShapeKind) -> Self {
        match k {
            core::ShapeKind::Arrow => ShapeKind::Arrow,
            core::ShapeKind::Line => ShapeKind::Line,
            core::ShapeKind::Rectangle => ShapeKind::Rectangle,
            core::ShapeKind::Ellipse => ShapeKind::Ellipse,
            core::ShapeKind::Pencil => ShapeKind::Pencil,
            core::ShapeKind::Highlighter => ShapeKind::Highlighter,
            core::ShapeKind::Text => ShapeKind::Text,
            core::ShapeKind::Counter => ShapeKind::Counter,
            core::ShapeKind::Blur => ShapeKind::Blur,
            core::ShapeKind::SecureBlur => ShapeKind::SecureBlur,
            core::ShapeKind::Pixelate => ShapeKind::Pixelate,
            core::ShapeKind::BlackOut => ShapeKind::BlackOut,
            core::ShapeKind::Spotlight => ShapeKind::Spotlight,
            core::ShapeKind::Image => ShapeKind::Image,
        }
    }
}

impl From<FfiRenderOptions> for RenderOptions {
    fn from(o: FfiRenderOptions) -> Self {
        RenderOptions {
            object_shadow: o.object_shadow,
            smooth_pencil: o.smooth_pencil,
        }
    }
}

impl From<Modifiers> for core::Modifiers {
    fn from(m: Modifiers) -> Self {
        core::Modifiers {
            shift: m.shift,
            option: m.option,
            command: m.command,
        }
    }
}

impl From<core::CursorKind> for CursorKind {
    fn from(c: core::CursorKind) -> Self {
        match c {
            core::CursorKind::Arrow => CursorKind::Arrow,
            core::CursorKind::Crosshair => CursorKind::Crosshair,
            core::CursorKind::Move => CursorKind::Move,
            core::CursorKind::ResizeNwse => CursorKind::ResizeNwse,
            core::CursorKind::ResizeNesw => CursorKind::ResizeNesw,
            core::CursorKind::ResizeEw => CursorKind::ResizeEw,
            core::CursorKind::ResizeNs => CursorKind::ResizeNs,
            core::CursorKind::Text => CursorKind::Text,
        }
    }
}

impl From<core::EditorEvent> for EditorEvent {
    fn from(e: core::EditorEvent) -> Self {
        match e {
            core::EditorEvent::None => EditorEvent::None,
            core::EditorEvent::Changed => EditorEvent::Changed,
            core::EditorEvent::BeginTextEdit(r) => EditorEvent::BeginTextEdit {
                request: TextEditRequest {
                    id: r.id,
                    origin: r.origin.into(),
                    text: r.text,
                    style: r.style.into(),
                    wrap_width: r.wrap_width,
                },
            },
        }
    }
}

// ---- the stage ----

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum BackgroundTone {
    Light,
    Mid,
    Dark,
}

/// Where the card sits along one axis of the frame's free space.
#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum StagePlace {
    Start,
    Center,
    End,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Record)]
pub struct FfiAlignment {
    pub h: StagePlace,
    pub v: StagePlace,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum FrameRatio {
    Auto,
    Ratio { w: u32, h: u32 },
}

#[derive(Debug, Clone, PartialEq, Eq, uniffi::Enum)]
pub enum FfiFill {
    /// One of the built-in gradients, 0...`gradient_count() - 1`.
    Gradient {
        id: u8,
    },
    Color {
        color: FfiColor,
    },
    Transparent,
    Blurred {
        tone: BackgroundTone,
    },
    /// Pixels the session holds under `id`; transparent when it holds none.
    Image {
        id: String,
    },
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct FfiBackground {
    pub fill: FfiFill,
    /// Points, 0...240.
    pub padding: f32,
    /// Points, 0...96.
    pub inset: f32,
    pub auto_balance: bool,
    /// 0...1.
    pub shadow: f32,
    /// Points, 0...48.
    pub corners: f32,
    pub alignment: FfiAlignment,
    pub ratio: FrameRatio,
}

#[derive(Debug, Clone, PartialEq, uniffi::Record)]
pub struct FfiStage {
    /// Oriented-capture pixels; None is the whole capture.
    pub canvas: Option<FfiRect>,
    pub canvas_fill: FfiColor,
    /// 0...3, anticlockwise.
    pub quarter_turns: u8,
    pub flipped: bool,
    /// 0.05...1.
    pub output_scale: f32,
    pub background: Option<FfiBackground>,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiEdgeInsets {
    pub left: f32,
    pub top: f32,
    pub right: f32,
    pub bottom: f32,
}

#[derive(Debug, Clone, Copy, PartialEq, uniffi::Record)]
pub struct FfiStageGeometry {
    pub capture: FfiRect,
    pub canvas: FfiRect,
    pub card: FfiRect,
    pub frame: FfiRect,
    pub insets: FfiEdgeInsets,
}

impl From<Color> for FfiColor {
    fn from(c: Color) -> Self {
        FfiColor {
            r: c.r,
            g: c.g,
            b: c.b,
            a: c.a,
        }
    }
}

impl From<FfiColor> for Color {
    fn from(c: FfiColor) -> Self {
        Color {
            r: c.r,
            g: c.g,
            b: c.b,
            a: c.a,
        }
    }
}

impl From<Tone> for BackgroundTone {
    fn from(t: Tone) -> Self {
        match t {
            Tone::Light => BackgroundTone::Light,
            Tone::Mid => BackgroundTone::Mid,
            Tone::Dark => BackgroundTone::Dark,
        }
    }
}

impl From<BackgroundTone> for Tone {
    fn from(t: BackgroundTone) -> Self {
        match t {
            BackgroundTone::Light => Tone::Light,
            BackgroundTone::Mid => Tone::Mid,
            BackgroundTone::Dark => Tone::Dark,
        }
    }
}

impl From<Place> for StagePlace {
    fn from(p: Place) -> Self {
        match p {
            Place::Start => StagePlace::Start,
            Place::Center => StagePlace::Center,
            Place::End => StagePlace::End,
        }
    }
}

impl From<StagePlace> for Place {
    fn from(p: StagePlace) -> Self {
        match p {
            StagePlace::Start => Place::Start,
            StagePlace::Center => Place::Center,
            StagePlace::End => Place::End,
        }
    }
}

impl From<Fill> for FfiFill {
    fn from(f: Fill) -> Self {
        match f {
            Fill::Gradient { id } => FfiFill::Gradient { id },
            Fill::Color(c) => FfiFill::Color { color: c.into() },
            Fill::Transparent => FfiFill::Transparent,
            Fill::Blurred { tone } => FfiFill::Blurred { tone: tone.into() },
            Fill::Image { id } => FfiFill::Image { id },
        }
    }
}

impl From<FfiFill> for Fill {
    fn from(f: FfiFill) -> Self {
        match f {
            FfiFill::Gradient { id } => Fill::Gradient { id },
            FfiFill::Color { color } => Fill::Color(color.into()),
            FfiFill::Transparent => Fill::Transparent,
            FfiFill::Blurred { tone } => Fill::Blurred { tone: tone.into() },
            FfiFill::Image { id } => Fill::Image { id },
        }
    }
}

impl From<Background> for FfiBackground {
    fn from(b: Background) -> Self {
        FfiBackground {
            fill: b.fill.into(),
            padding: b.padding,
            inset: b.inset,
            auto_balance: b.auto_balance,
            shadow: b.shadow,
            corners: b.corners,
            alignment: FfiAlignment {
                h: b.alignment.h.into(),
                v: b.alignment.v.into(),
            },
            ratio: match b.ratio {
                stage::FrameRatio::Auto => FrameRatio::Auto,
                stage::FrameRatio::Ratio { w, h } => FrameRatio::Ratio { w, h },
            },
        }
    }
}

impl From<FfiBackground> for Background {
    fn from(b: FfiBackground) -> Self {
        Background {
            fill: b.fill.into(),
            padding: b.padding,
            inset: b.inset,
            auto_balance: b.auto_balance,
            shadow: b.shadow,
            corners: b.corners,
            alignment: Alignment {
                h: b.alignment.h.into(),
                v: b.alignment.v.into(),
            },
            ratio: match b.ratio {
                FrameRatio::Auto => stage::FrameRatio::Auto,
                FrameRatio::Ratio { w, h } => stage::FrameRatio::Ratio { w, h },
            },
        }
    }
}

impl From<Stage> for FfiStage {
    fn from(s: Stage) -> Self {
        FfiStage {
            canvas: s.canvas.map(Into::into),
            canvas_fill: s.canvas_fill.into(),
            quarter_turns: s.quarter_turns,
            flipped: s.flipped,
            output_scale: s.output_scale,
            background: s.background.map(Into::into),
        }
    }
}

impl From<EdgeInsets> for FfiEdgeInsets {
    fn from(i: EdgeInsets) -> Self {
        FfiEdgeInsets {
            left: i.left,
            top: i.top,
            right: i.right,
            bottom: i.bottom,
        }
    }
}

impl From<StageGeometry> for FfiStageGeometry {
    fn from(g: StageGeometry) -> Self {
        FfiStageGeometry {
            capture: g.capture.into(),
            canvas: g.canvas.into(),
            card: g.card.into(),
            frame: g.frame.into(),
            insets: g.insets.into(),
        }
    }
}

// ---- the object ----

#[derive(uniffi::Object)]
pub struct Editor {
    inner: Mutex<EditorSession>,
}

impl Editor {
    /// Runs `f` on the session; a panic or a poisoned lock is `Internal`.
    fn with<T>(&self, f: impl FnOnce(&mut EditorSession) -> T) -> Result<T, EditorError> {
        catch_unwind(AssertUnwindSafe(|| {
            let mut session = self.inner.lock().map_err(|_| EditorError::Internal)?;
            Ok(f(&mut session))
        }))
        .unwrap_or(Err(EditorError::Internal))
    }

    /// For calls whose result type has no error: a failure becomes `or`.
    fn get<T>(&self, or: T, f: impl FnOnce(&mut EditorSession) -> T) -> T {
        self.with(f).unwrap_or(or)
    }

    fn event(&self, f: impl FnOnce(&mut EditorSession) -> core::EditorEvent) -> EditorEvent {
        self.get(EditorEvent::None, |s| f(s).into())
    }
}

#[uniffi::export]
impl Editor {
    /// `base_rgba` is premultiplied RGBA8 of exactly `width * height * 4`
    /// bytes. Text falls back to system fonts for characters Inter lacks.
    #[uniffi::constructor]
    pub fn new(
        base_rgba: &[u8],
        width: u32,
        height: u32,
        scale: f32,
    ) -> Result<Arc<Self>, EditorError> {
        let expected = (width as u64) * (height as u64) * 4;
        if width == 0 || height == 0 || base_rgba.len() as u64 != expected {
            return Err(EditorError::InvalidImage);
        }
        let session = catch_unwind(|| {
            EditorSession::new(
                base_rgba.to_vec(),
                width,
                height,
                scale,
                FontFallback::System,
            )
        })
        .map_err(|_| EditorError::Internal)??;
        Ok(Arc::new(Editor {
            inner: Mutex::new(session),
        }))
    }

    pub fn tool(&self) -> Tool {
        self.get(Tool::Select, |s| s.tool().into())
    }

    pub fn set_tool(&self, tool: Tool) -> EditorEvent {
        self.event(|s| s.set_tool(tool.into()))
    }

    pub fn style(&self) -> FfiStyle {
        self.get(Style::default().into(), |s| s.style().into())
    }

    pub fn set_style(&self, style: FfiStyle) -> EditorEvent {
        self.event(|s| s.set_style(style.into()))
    }

    /// Steps the size of the current style and of the selection through
    /// `stroke_widths()`, or `font_sizes()` for text; `None` at either end.
    pub fn step_tool_size(&self, up: bool) -> EditorEvent {
        self.event(|s| s.step_tool_size(up))
    }

    /// The number the next counter placed gets.
    pub fn next_counter_number(&self) -> u32 {
        self.get(1, |s| s.next_counter_number())
    }

    /// The next counter placed starts a new run at `number` (1...9999).
    pub fn set_next_counter_number(&self, number: u32) {
        let _ = self.with(|s| s.set_next_counter_number(number));
    }

    /// Whether the pencil and highlighter draw over what is already drawn
    /// (the default); off, they pick it up as the other tools do.
    pub fn draws_over(&self) -> bool {
        self.get(true, |s| s.draws_over())
    }

    pub fn set_draws_over(&self, on: bool) {
        self.get((), |s| s.set_draws_over(on))
    }

    /// The shape the Spotlight tool draws.
    pub fn spotlight_form(&self) -> SpotlightForm {
        self.get(SpotlightForm::RoundedRect, |s| s.spotlight_form().into())
    }

    /// Sets the Spotlight tool's shape; a selected spotlight takes it, as
    /// one undo step.
    pub fn set_spotlight_form(&self, form: SpotlightForm) -> EditorEvent {
        self.event(|s| s.set_spotlight_form(form.into()))
    }

    /// How dark a spotlight makes the rest, 0.2...0.9.
    pub fn spotlight_strength(&self) -> f32 {
        self.get(nbs_core::document::SPOTLIGHT_DEFAULT_STRENGTH, |s| {
            s.spotlight_strength()
        })
    }

    /// Sets the strength, clamped; a selected spotlight takes it, as one
    /// undo step.
    pub fn set_spotlight_strength(&self, strength: f32) -> EditorEvent {
        self.event(|s| s.set_spotlight_strength(strength))
    }

    /// The tool that draws the selected annotation's kind.
    pub fn selection_tool(&self) -> Option<Tool> {
        self.get(None, |s| s.selection_tool().map(Into::into))
    }

    /// The tool whose options apply now: the selected drawing's in the Move
    /// tool or when another tool picked it up, else the tool in use.
    pub fn options_tool(&self) -> Option<Tool> {
        self.get(None, |s| s.options_tool().map(Into::into))
    }

    pub fn redaction_style(&self) -> RedactionStyle {
        self.get(RedactionStyle::Pixelate, |s| s.redaction_style().into())
    }

    /// Sets what the Redaction tool draws and converts a selected redaction
    /// of another style, as one undo step.
    pub fn set_redaction_style(&self, style: RedactionStyle) -> EditorEvent {
        self.event(|s| s.set_redaction_style(style.into()))
    }

    pub fn selection(&self) -> Option<AnnotationId> {
        self.get(None, |s| s.selection())
    }

    /// The kind of the selected annotation, for the toolbar.
    pub fn selected_shape_kind(&self) -> Option<ShapeKind> {
        self.get(None, |s| s.selected_shape_kind().map(Into::into))
    }

    pub fn clear_selection(&self) -> EditorEvent {
        self.event(|s| s.clear_selection())
    }

    pub fn pointer_down(
        &self,
        p: FfiPoint,
        m: Modifiers,
        zoom: f32,
        click_count: u32,
    ) -> EditorEvent {
        self.event(|s| s.pointer_down(p.into(), m.into(), zoom, click_count))
    }

    pub fn pointer_drag(&self, p: FfiPoint, m: Modifiers, zoom: f32) -> EditorEvent {
        self.event(|s| s.pointer_drag(p.into(), m.into(), zoom))
    }

    pub fn pointer_up(&self, p: FfiPoint, m: Modifiers, zoom: f32) -> EditorEvent {
        self.event(|s| s.pointer_up(p.into(), m.into(), zoom))
    }

    pub fn cursor_at(&self, p: FfiPoint, zoom: f32) -> CursorKind {
        self.get(CursorKind::Arrow, |s| s.cursor_at(p.into(), zoom).into())
    }

    pub fn commit_text(
        &self,
        id: Option<AnnotationId>,
        origin: FfiPoint,
        text: String,
    ) -> EditorEvent {
        self.event(|s| s.commit_text(id, origin.into(), text))
    }

    pub fn delete_selection(&self) -> EditorEvent {
        self.event(|s| s.delete_selection())
    }

    pub fn duplicate_selection(&self) -> EditorEvent {
        self.event(|s| s.duplicate_selection())
    }

    /// The selected annotation as JSON for the app's clipboard; None without
    /// a selection.
    pub fn copy_selection(&self) -> Option<String> {
        self.get(None, |s| s.copy_selection())
    }

    /// Adds the annotation in `copy_selection` JSON, offset by 10 points,
    /// selected, and switches to Select. Anything unreadable is `None`.
    pub fn paste(&self, json: String) -> EditorEvent {
        self.event(|s| s.paste(&json))
    }

    pub fn nudge_selection(&self, dx: f32, dy: f32) -> EditorEvent {
        self.event(|s| s.nudge_selection(dx, dy))
    }

    pub fn apply_crop(&self) -> EditorEvent {
        self.event(|s| s.apply_crop())
    }

    pub fn cancel_crop(&self) -> EditorEvent {
        self.event(|s| s.cancel_crop())
    }

    /// The shape the crop frame keeps; Freeform each time crop mode begins.
    pub fn crop_aspect(&self) -> CropAspect {
        self.get(CropAspect::Freeform, |s| s.crop_aspect().into())
    }

    /// Reshapes the crop frame about its centre to a fixed shape; a ratio
    /// with a zero or too large term changes nothing.
    pub fn set_crop_aspect(&self, aspect: CropAspect) -> EditorEvent {
        self.event(|s| s.set_crop_aspect(aspect.into()))
    }

    /// The crop frame's size in pixels, each side clamped to 1...the image,
    /// the frame kept inside it. Crop mode only.
    pub fn set_crop_size(&self, width: u32, height: u32) -> EditorEvent {
        self.event(|s| s.set_crop_size(width, height))
    }

    /// On (the default), crop edges snap to the image's edges and centre
    /// lines and to annotations; Command held turns it off for a drag.
    pub fn set_crop_snapping(&self, on: bool) {
        self.get((), |s| s.set_crop_snapping(on))
    }

    pub fn crop_snapping(&self) -> bool {
        self.get(true, |s| s.crop_snapping())
    }

    /// Back to the capture as taken, as one undo step: no canvas, turn,
    /// flip or image size. The background stays.
    pub fn revert_to_original(&self) -> EditorEvent {
        self.event(|s| s.revert_to_original())
    }

    /// Whether the capture is cropped, extended, turned, flipped or scaled.
    pub fn is_modified_from_original(&self) -> bool {
        self.get(false, |s| s.is_modified_from_original())
    }

    /// A quarter turn anticlockwise of the capture and its annotations, as
    /// one undo step.
    pub fn rotate_left(&self) -> EditorEvent {
        self.event(|s| s.rotate_left())
    }

    /// Flips the capture and its annotations left to right, or top to
    /// bottom, as one undo step.
    pub fn flip(&self, vertical: bool) -> EditorEvent {
        self.event(|s| s.flip(vertical))
    }

    /// The exported image's size relative to the frame, clamped to
    /// 0.05...1, as one undo step.
    pub fn set_output_scale(&self, scale: f32) -> EditorEvent {
        self.event(|s| s.set_output_scale(scale))
    }

    /// What fills the canvas where it lies past the capture, as one undo
    /// step.
    pub fn set_canvas_fill(&self, color: FfiColor) -> EditorEvent {
        self.event(|s| s.set_canvas_fill(color.into()))
    }

    /// On, an annotation drawn or moved past the canvas grows it when the
    /// pointer is released, within the frame cap. Off by default.
    pub fn set_auto_expand(&self, on: bool) {
        self.get((), |s| s.set_auto_expand(on))
    }

    pub fn auto_expand(&self) -> bool {
        self.get(false, |s| s.auto_expand())
    }

    /// Whether the view's base is the capture as decoded (cut from it, not
    /// turned or flipped); else it is `editor_render_stage`'s image.
    pub fn shows_capture(&self) -> bool {
        self.get(true, |s| s.shows_capture())
    }

    /// Whether a crop is applied.
    pub fn is_cropped(&self) -> bool {
        self.get(false, |s| s.is_cropped())
    }

    pub fn undo(&self) -> EditorEvent {
        self.event(|s| s.undo())
    }

    pub fn redo(&self) -> EditorEvent {
        self.event(|s| s.redo())
    }

    pub fn can_undo(&self) -> bool {
        self.get(false, |s| s.can_undo())
    }

    pub fn can_redo(&self) -> bool {
        self.get(false, |s| s.can_redo())
    }

    pub fn has_annotations(&self) -> bool {
        self.get(false, |s| s.has_annotations())
    }

    pub fn final_size(&self) -> FfiSize {
        self.get(
            FfiSize {
                width: 0,
                height: 0,
            },
            |s| {
                let (width, height) = s.final_size();
                FfiSize { width, height }
            },
        )
    }

    /// Overlay pixels per view point (the window's backing scale), so
    /// handles stay 8 points on screen.
    pub fn set_chrome_scale(&self, px_per_point: f32) {
        self.get((), |s| s.set_chrome_scale(px_per_point))
    }

    pub fn document_json(&self) -> String {
        self.get(String::new(), |s| s.document_json())
    }

    /// Takes a stored document of this same picture (a project file's).
    pub fn load_document(&self, json: String) -> Result<(), EditorError> {
        self.with(|s| s.load_document(&json))?.map_err(Into::into)
    }

    /// The ids of the document's image objects.
    pub fn image_ids(&self) -> Vec<String> {
        self.get(Vec::new(), |s| s.image_ids())
    }

    /// A background picture's pixels, when the session holds them.
    pub fn background_pixels(&self, id: String) -> Option<FfiPixels> {
        self.get(None, |s| {
            s.background_pixels(&id)
                .map(|(width, height, rgba)| FfiPixels {
                    rgba: rgba.to_vec(),
                    width,
                    height,
                })
        })
    }

    /// An image object's pixels, when the session holds them.
    pub fn image_pixels(&self, id: String) -> Option<FfiPixels> {
        self.get(None, |s| {
            s.image_pixels(&id).map(|(width, height, rgba)| FfiPixels {
                rgba: rgba.to_vec(),
                width,
                height,
            })
        })
    }

    /// Shadows and smooth pencil strokes, for the overlay and the export
    /// alike. Not an undo step.
    pub fn set_render_options(&self, options: FfiRenderOptions) {
        self.get((), |s| s.set_render_options(options.into()))
    }

    /// Where the capture's text is, one rectangle a line, in the pixels of
    /// the decoded image; for the highlighter.
    pub fn set_text_lines(&self, lines: Vec<FfiRect>) {
        self.get((), |s| {
            s.set_text_lines(lines.into_iter().map(Into::into).collect())
        })
    }

    /// On, an arrow's head is at the start of the drag; Option held while
    /// drawing gives the opposite for that arrow.
    pub fn set_inverse_arrows(&self, on: bool) {
        self.get((), |s| s.set_inverse_arrows(on))
    }

    /// Image areas where the canvas must hide its base layer, because a blur,
    /// pixelate or black-out replaces them.
    pub fn base_mask_rects(&self) -> Vec<FfiRect> {
        self.get(Vec::new(), |s| {
            s.base_mask_rects().into_iter().map(Into::into).collect()
        })
    }

    /// The text annotation hidden while it is edited in place.
    pub fn editing_text(&self) -> Option<AnnotationId> {
        self.get(None, |s| s.editing_text())
    }

    /// The crop tool's draft, in image pixels.
    pub fn crop_draft(&self) -> Option<FfiRect> {
        self.get(None, |s| s.crop_draft().map(Into::into))
    }

    /// Everything under the annotations: canvas, turn, flip, output scale
    /// and background.
    pub fn stage(&self) -> FfiStage {
        self.get(Stage::default().into(), |s| s.stage().into())
    }

    /// The stage's rectangles as exported, in oriented-capture pixels.
    pub fn stage_geometry(&self) -> FfiStageGeometry {
        let zero = FfiRect {
            x: 0.,
            y: 0.,
            w: 0.,
            h: 0.,
        };
        let none = FfiStageGeometry {
            capture: zero,
            canvas: zero,
            card: zero,
            frame: zero,
            insets: FfiEdgeInsets {
                left: 0.,
                top: 0.,
                right: 0.,
                bottom: 0.,
            },
        };
        self.get(none, |s| s.stage_geometry().into())
    }

    /// The export is the capture cut as before stages existed; the view
    /// then shows the capture itself.
    pub fn stage_is_trivial(&self) -> bool {
        self.get(true, |s| s.stage_is_trivial())
    }

    /// The rectangle the view shows, in oriented-capture pixels (its origin
    /// may be negative): the capture, or the stage's frame.
    pub fn frame_rect(&self) -> FfiRect {
        self.get(
            FfiRect {
                x: 0.,
                y: 0.,
                w: 0.,
                h: 0.,
            },
            |s| s.frame_rect().into(),
        )
    }

    /// The rectangle `editor_render_stage` covers, in oriented-capture
    /// pixels: the capture when the stage is cut from it, else the frame.
    /// The view fills any part of `frame_rect` outside it with the canvas
    /// fill (crop mode, a frame reaching past the capture).
    pub fn stage_rect(&self) -> FfiRect {
        self.get(
            FfiRect {
                x: 0.,
                y: 0.,
                w: 0.,
                h: 0.,
            },
            |s| s.stage_rect().into(),
        )
    }

    /// The size `editor_render_stage` draws: `stage_rect`'s.
    pub fn stage_size(&self) -> FfiSize {
        self.get(
            FfiSize {
                width: 0,
                height: 0,
            },
            |s| {
                let (width, height) = s.stage_size();
                FfiSize { width, height }
            },
        )
    }

    /// Changes when, and only when, what `editor_render_stage` draws does.
    pub fn stage_revision(&self) -> u64 {
        self.get(0, |s| s.stage_revision())
    }

    /// Sets or removes the background, as one undo step. Numbers are
    /// brought into range; an unknown gradient or a malformed image id
    /// changes nothing.
    pub fn set_background(&self, background: Option<FfiBackground>) -> EditorEvent {
        self.event(|s| s.set_background(background.map(Into::into)))
    }

    /// A slider drag begins: the adjustments until it ends are one undo
    /// step.
    pub fn begin_background_adjust(&self) {
        self.get((), |s| s.begin_background_adjust())
    }

    pub fn adjust_background(&self, background: FfiBackground) -> EditorEvent {
        self.event(|s| s.adjust_background(background.into()))
    }

    pub fn end_background_adjust(&self) {
        self.get((), |s| s.end_background_adjust())
    }

    /// Holds an image's pixels (premultiplied RGBA8, at most 8192 a side)
    /// for an `FfiFill::Image` with `id`.
    pub fn set_background_image(
        &self,
        id: String,
        rgba: &[u8],
        width: u32,
        height: u32,
    ) -> Result<(), EditorError> {
        let rgba = rgba.to_vec();
        self.with(|s| s.set_background_image(id, rgba, width, height))?
            .map_err(Into::into)
    }

    /// Whether the session holds the pixels for `id`; after an undo the
    /// document may name one it let go.
    pub fn has_background_image(&self, id: String) -> bool {
        self.get(false, |s| s.has_background_image(&id))
    }

    /// Places another screenshot (premultiplied RGBA8, at most 8192 a
    /// side, `scale` pixels per point) right of the canvas at its own size,
    /// growing the canvas, as one undo step; it becomes the selection.
    /// Repeats of `id` with the same pixels share them; changed pixels are
    /// held under another id (`selected_image`).
    pub fn add_image(
        &self,
        id: String,
        rgba: &[u8],
        width: u32,
        height: u32,
        scale: f32,
    ) -> Result<EditorEvent, EditorError> {
        let rgba = rgba.to_vec();
        Ok(self
            .with(|s| s.add_image(id, rgba, width, height, scale))??
            .into())
    }

    /// `add_image` with the image centred on `at`, in image pixels: where it
    /// was dropped.
    #[allow(clippy::too_many_arguments)]
    pub fn add_image_at(
        &self,
        id: String,
        rgba: &[u8],
        width: u32,
        height: u32,
        scale: f32,
        at: FfiPoint,
    ) -> Result<EditorEvent, EditorError> {
        let rgba = rgba.to_vec();
        Ok(self
            .with(|s| s.add_image_at(id, rgba, width, height, scale, Some(at.into())))??
            .into())
    }

    /// Supplies pixels for an image object the session let go (see
    /// `missing_images`); refused when they are not the ones it had.
    pub fn set_image_pixels(
        &self,
        id: String,
        rgba: &[u8],
        width: u32,
        height: u32,
    ) -> Result<(), EditorError> {
        let rgba = rgba.to_vec();
        self.with(|s| s.set_image_pixels(id, rgba, width, height))?
            .map_err(Into::into)
    }

    /// The ids image objects in the document name whose pixels the session
    /// does not hold; after an undo it may name one it let go.
    pub fn missing_images(&self) -> Vec<String> {
        self.get(Vec::new(), |s| s.missing_images())
    }

    /// The id the selected image object's pixels are held under.
    pub fn selected_image(&self) -> Option<String> {
        self.get(None, |s| s.selected_image())
    }

    /// Whether the session holds an image object's pixels under `id`.
    pub fn has_image(&self, id: String) -> bool {
        self.get(false, |s| s.has_image(&id))
    }

    /// The box of the canvas's pixels that differ from its edge colour.
    pub fn content_bounds(&self) -> Option<FfiRect> {
        self.get(None, |s| s.content_bounds().map(Into::into))
    }

    /// The colour of the canvas's outer ring of pixels; it fills the inset.
    pub fn edge_color(&self) -> FfiColor {
        self.get(
            FfiColor {
                r: 0,
                g: 0,
                b: 0,
                a: 0,
            },
            |s| s.edge_color().into(),
        )
    }
}

// UniFFI 0.33's Swift generator declares `&mut [u8]` object methods in the
// object's protocol without `inout`, so the bindings do not compile. Free
// functions taking the object generate correct `inout Data` and still fill
// the caller's buffer in place, without a copy. CoreBridge.swift wraps them
// as methods on `Editor`.

/// Fills `out` (`out_width * out_height * 4` bytes) with annotations and
/// editor chrome. A wrong size is an error and nothing is written.
#[uniffi::export]
pub fn editor_render_overlay(
    editor: Arc<Editor>,
    viewport: FfiViewport,
    out: &mut [u8],
) -> Result<(), EditorError> {
    editor
        .with(|s| s.render_overlay(&viewport.into(), out))?
        .map_err(Into::into)
}

/// Fills `out` (`final_size` pixels) with the flattened, cropped image.
#[uniffi::export]
pub fn editor_render_final(editor: Arc<Editor>, out: &mut [u8]) -> Result<(), EditorError> {
    editor.with(|s| s.render_final(out))?.map_err(Into::into)
}

/// Fills `out` (`stage_size` pixels) with what lies under the annotations
/// in the view: the oriented capture or the drawn stage.
#[uniffi::export]
pub fn editor_render_stage(editor: Arc<Editor>, out: &mut [u8]) -> Result<(), EditorError> {
    editor.with(|s| s.render_stage(out))?.map_err(Into::into)
}

/// Fills `out` (`width * height * 4` bytes) with the Blurred fill in
/// `tone`, made from the capture, for the panel's swatches.
#[uniffi::export]
pub fn editor_render_blurred_swatch(
    editor: Arc<Editor>,
    tone: BackgroundTone,
    width: u32,
    height: u32,
    out: &mut [u8],
) -> Result<(), EditorError> {
    editor
        .with(|s| s.render_blurred_swatch(tone.into(), width, height, out))?
        .map_err(Into::into)
}

/// The number of built-in gradients.
#[uniffi::export]
pub fn gradient_count() -> u8 {
    stage::GRADIENT_COUNT
}

/// Gradient `id` filling a `size` x `size` square into `out`, premultiplied
/// RGBA8; a wrong size or an unknown id leaves it transparent.
#[uniffi::export]
pub fn gradient_swatch(id: u8, size: u32, out: &mut [u8]) {
    nbs_core::render::gradient_swatch(id, size, out)
}

/// `background` as JSON, for storing a preset or the one last used.
#[uniffi::export]
pub fn background_to_json(background: FfiBackground) -> String {
    Background::from(background).to_json()
}

/// A stored background read back and checked, or None when it is not a
/// valid one (too long, not JSON, an unknown fill or image id, a number out
/// of range). What is stored is untrusted.
#[uniffi::export]
pub fn background_from_json(json: String) -> Option<FfiBackground> {
    Background::from_json(&json).map(Into::into)
}

/// The background a capture gets the first time: gradient 3, padding 80,
/// no inset, shadow 0.28, corners 16, centred, Auto.
#[uniffi::export]
pub fn default_background() -> FfiBackground {
    Background::default().into()
}

/// The spotlight strength a new session starts with; the slider's tick.
#[uniffi::export]
pub fn spotlight_default_strength() -> f32 {
    nbs_core::document::SPOTLIGHT_DEFAULT_STRENGTH
}

/// The stroke widths a style may have, in points.
#[uniffi::export]
pub fn stroke_widths() -> Vec<f32> {
    nbs_core::STROKE_WIDTHS.to_vec()
}

/// A counter's label size for each of `stroke_widths()`, in points.
#[uniffi::export]
pub fn counter_sizes() -> Vec<f32> {
    nbs_core::document::COUNTER_SIZES.to_vec()
}

/// The font sizes a style may have, in points.
#[uniffi::export]
pub fn font_sizes() -> Vec<f32> {
    nbs_core::FONT_SIZES.to_vec()
}

/// A counter's label for its 1-based `index`: "1", "A", "a" or "I".
#[uniffi::export]
pub fn counter_label(index: u32, style: CounterStyle) -> String {
    nbs_core::counter_label(index, style.into())
}

/// The bundled Inter font, for registering with the platform's text system
/// so in-place text editing matches the rendered result.
#[uniffi::export]
pub fn default_font_data() -> Vec<u8> {
    nbs_core::render::default_font_data().to_vec()
}

#[uniffi::export]
pub fn default_font_family() -> String {
    nbs_core::render::DEFAULT_FONT_FAMILY.to_string()
}
