//! The editing state machine: turns pointer and key events into document
//! changes, and renders the overlay with editor chrome.
//!
//! All geometry is in image pixels. `zoom` arguments are view points per
//! image pixel and size hit tolerances and handles so they stay constant on
//! screen.

mod clipboard;
mod crop;
mod handles;
mod hit;
mod orient;
mod snap;
mod tools;

use std::collections::HashMap;

use rand_chacha::ChaCha8Rng;
use rand_chacha::rand_core::{Rng, SeedableRng};

use crate::content_bounds::Measures;
use crate::document::Color;
use crate::document::{
    Annotation, AnnotationId, DEFAULT_FONT_SIZE, DEFAULT_STROKE_WIDTH, Document, FONT_SIZES,
    MAX_FIRST_NUMBER, MAX_IMAGE_OBJECT_SIDE, MAX_IMAGE_OBJECTS, SPOTLIGHT_DEFAULT_STRENGTH,
    STROKE_WIDTHS, Shape, SpotlightForm, Style, clamp_spotlight_strength, counter_size, metrics,
    nearest_in, shape_bounds, step_in,
};
use crate::geometry::{Point, Rect, Size};
use crate::history::History;
use crate::render::chrome::{self, Chrome};
use crate::render::stage::{Extras, stage_key, staged_document};
use crate::render::{
    FontFallback, Image, ImageStore, MAX_BACKGROUND_IMAGE_SIDE, OverlayOptions, RenderError,
    RenderOptions, Renderer, StageInputs, Viewport, redaction_rects,
};
use crate::stage::{Background, Fill, MAX_FRAME_SIDE, Stage, StageGeometry, Tone};
use crop::CropGrip;
pub use crop::{CropAspect, MAX_RATIO_TERM};
use handles::{Handle, resize_shape, shape_handle_at, shape_handles};
pub use snap::snap;

/// Hit tolerance around shapes, in view points.
const HIT_TOLERANCE_POINTS: f32 = 6.0;
/// How far a duplicate is offset, in points.
const DUPLICATE_OFFSET_POINTS: f32 = 10.0;
/// A crop frame dragged smaller than this on either side is ignored (a
/// click is not a crop). A typed size may be as small as one pixel.
const MIN_CROP: f32 = 2.0;
/// How near a crop edge must come to a guide to snap to it, in view points.
const SNAP_POINTS: f32 = 6.0;
/// How far right of the canvas an added image is placed, in points.
const ADDED_IMAGE_GAP_POINTS: f32 = 24.0;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Tool {
    Select,
    Arrow,
    Line,
    /// A rectangle outline, whatever the style's `filled` says.
    Rectangle,
    /// A filled rectangle, whatever the style's `filled` says.
    FilledRectangle,
    Ellipse,
    Pencil,
    Highlighter,
    Text,
    Counter,
    /// Draws the shape of the session's `RedactionStyle`.
    Redaction,
    /// Draws a spotlight of the session's form and strength.
    Spotlight,
    Crop,
}

/// What the Redaction tool draws, and what a selected redaction can be
/// converted to.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash, Default)]
pub enum RedactionStyle {
    #[default]
    Pixelate,
    /// The smooth blur.
    Blur,
    /// A blur that cannot be undone from what it shows.
    SecureBlur,
    BlackOut,
}

impl RedactionStyle {
    /// Whether its shape is jittered, and so takes a seed.
    fn is_seeded(self) -> bool {
        matches!(self, RedactionStyle::Pixelate | RedactionStyle::SecureBlur)
    }

    /// The style of a redaction shape; None for anything else.
    pub fn of(shape: &Shape) -> Option<RedactionStyle> {
        match shape {
            Shape::Pixelate { .. } => Some(RedactionStyle::Pixelate),
            Shape::Blur { seed: None, .. } => Some(RedactionStyle::Blur),
            Shape::Blur { seed: Some(_), .. } => Some(RedactionStyle::SecureBlur),
            Shape::BlackOut { .. } => Some(RedactionStyle::BlackOut),
            _ => None,
        }
    }
}

/// The kind of the selected annotation, for the shell's toolbar.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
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
    Image,
}

impl ShapeKind {
    /// The kind of `shape`.
    pub fn of(shape: &Shape) -> ShapeKind {
        match shape {
            Shape::Arrow { .. } => ShapeKind::Arrow,
            Shape::Line { .. } => ShapeKind::Line,
            Shape::Rectangle { .. } => ShapeKind::Rectangle,
            Shape::Ellipse { .. } => ShapeKind::Ellipse,
            Shape::Pencil { .. } => ShapeKind::Pencil,
            Shape::Highlighter { .. } | Shape::Marker { .. } => ShapeKind::Highlighter,
            Shape::Text { .. } => ShapeKind::Text,
            Shape::Counter { .. } => ShapeKind::Counter,
            Shape::Blur { seed: None, .. } => ShapeKind::Blur,
            Shape::Blur { seed: Some(_), .. } => ShapeKind::SecureBlur,
            Shape::Pixelate { .. } => ShapeKind::Pixelate,
            Shape::BlackOut { .. } => ShapeKind::BlackOut,
            Shape::Spotlight { .. } => ShapeKind::Spotlight,
            Shape::Image { .. } => ShapeKind::Image,
        }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Modifiers {
    pub shift: bool,
    pub option: bool,
    pub command: bool,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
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

/// Asks the shell to open an in-place text editor. `id` is None for new
/// text.
#[derive(Clone, Debug, PartialEq)]
pub struct TextEditRequest {
    pub id: Option<AnnotationId>,
    pub origin: Point,
    pub text: String,
    pub style: Style,
    /// The width in pixels at which a line being typed breaks.
    pub wrap_width: f32,
}

#[derive(Clone, Debug, PartialEq)]
pub enum EditorEvent {
    /// Nothing visible changed.
    None,
    /// Redraw, and refresh undo state and the toolbar.
    Changed,
    BeginTextEdit(TextEditRequest),
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum EditorError {
    /// The pixel buffer does not match the size, or the size or scale is
    /// unusable.
    InvalidImage,
    /// The operating system could not supply random bytes for the pixelate
    /// jitter seed.
    EntropyUnavailable,
    /// The document already holds `MAX_IMAGE_OBJECTS` images.
    TooManyImages,
    /// An image over `MAX_IMAGE_OBJECT_SIDE` pixels a side.
    ImageTooLarge,
    /// The frame cap leaves no room beside the canvas for another image.
    NoRoomForImage,
    /// A stored document that does not read, or is of another picture.
    InvalidDocument,
}

impl std::fmt::Display for EditorError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            EditorError::InvalidImage => write!(
                f,
                "the image is empty or its buffer does not match its size"
            ),
            EditorError::EntropyUnavailable => {
                write!(f, "the system random number source is unavailable")
            }
            EditorError::TooManyImages => {
                write!(f, "the document already holds {MAX_IMAGE_OBJECTS} images")
            }
            EditorError::ImageTooLarge => {
                write!(f, "the image is over {MAX_IMAGE_OBJECT_SIDE} pixels a side")
            }
            EditorError::NoRoomForImage => {
                write!(f, "there is no room beside the canvas for another image")
            }
            EditorError::InvalidDocument => write!(
                f,
                "the document cannot be read, or belongs to another image"
            ),
        }
    }
}

impl std::error::Error for EditorError {}

/// What a pointer drag is doing.
#[derive(Clone, Debug)]
enum Gesture {
    Idle,
    /// A drag tool's draft, live in the document as `id`.
    Draft {
        id: AnnotationId,
        start: Point,
    },
    /// `copy`: a duplicate is made, and dragged instead, on the first
    /// movement.
    Move {
        id: AnnotationId,
        start: Point,
        original: Shape,
        copy: bool,
    },
    Resize {
        id: AnnotationId,
        handle: Handle,
        start: Point,
        original: Shape,
    },
    CropNew {
        start: Point,
    },
    CropResize {
        handle: Handle,
        start: Point,
        original: Rect,
    },
    CropMove {
        start: Point,
        original: Rect,
    },
}

pub struct EditorSession {
    /// The oriented capture (see `orient`), `width` x `height`.
    base: Vec<u8>,
    width: u32,
    height: u32,
    /// The capture as decoded, with its size, while it is turned or
    /// flipped; None when `base` is it.
    decoded: Option<(Vec<u8>, u32, u32)>,
    /// `base`'s orientation: quarter turns and flip.
    orientation: (u8, bool),
    doc: Document,
    history: History,
    renderer: Renderer,
    tool: Tool,
    style: Style,
    redaction_style: RedactionStyle,
    selection: Option<AnnotationId>,
    gesture: Gesture,
    /// The crop frame while the Crop tool is on: the applied crop or the
    /// whole image to begin with.
    crop_draft: Option<Rect>,
    /// The crop draft as it was when the current crop gesture began.
    crop_before: Option<Rect>,
    /// The crop draft as crop mode began (or as an undo or Revert reset
    /// it): applied unchanged, it changes nothing.
    crop_start: Option<Rect>,
    /// The shape the crop frame keeps; Freeform each time crop mode begins.
    crop_aspect: CropAspect,
    /// Crop edges snap to guides (Command turns it off for a drag).
    crop_snapping: bool,
    editing: Option<AnnotationId>,
    text_sizes: HashMap<AnnotationId, Size>,
    rng: ChaCha8Rng,
    /// Overlay pixels per view point, for sizing chrome; the document's
    /// scale until the shell says otherwise.
    chrome_scale: Option<f32>,
    /// Arrows get their head at the start of the drag instead of the end.
    inverse_arrows: bool,
    /// The lines of text on the capture, in decoded pixels.
    text_lines: Vec<Rect>,
    /// The next counter placed begins a new run at 1.
    /// The number the next counter starts a new run at.
    first_number: Option<u32>,
    /// The pencil and highlighter draw over what is there; off, they pick
    /// it up as the other tools do.
    draws_over: bool,
    /// The style of the drawing tool in use while something it picked up is
    /// selected.
    tool_style: Option<Style>,
    /// What the Spotlight tool draws.
    spotlight_form: SpotlightForm,
    spotlight_strength: f32,
    /// The last stage drawn, for the overlay's effects, `render_stage` and
    /// the export.
    stage_image: Option<StageImage>,
    /// In crop mode, the capture with what the clip hides painted in the
    /// canvas fill, and what it was made for.
    clipped_base: Option<ClippedBase>,
    /// What each image object's id was used for, kept after its pixels are
    /// let go: an id never stands for other pixels.
    image_prints: HashMap<String, ImagePrint>,
    /// Background images by id.
    images: ImageStore,
    /// A slider is being dragged: background changes wait for its end to
    /// become one undo step.
    adjusting: bool,
    /// The capture's last measures and what they were taken for.
    measures: std::cell::RefCell<Option<(u64, Measures)>>,
    /// An annotation drawn or moved past the canvas grows it.
    auto_expand: bool,
}

/// A stage as the view or the export shows it, and what drawing it needs.
struct ShownStage {
    stage: Stage,
    g: StageGeometry,
    measures: Measures,
    /// The committed redactions' areas.
    hidden: Vec<Rect>,
    /// `stage_key`: changes when what is drawn does.
    key: u64,
    /// Cut from the capture: the view shows the capture itself.
    cut: bool,
}

/// What the capture's measures depend on.
fn measures_key(
    orientation: (u8, bool),
    canvas: Rect,
    shown: Rect,
    fill: Color,
    hidden: &[Rect],
    content: bool,
) -> u64 {
    use std::hash::{DefaultHasher, Hash, Hasher};
    let mut h = DefaultHasher::new();
    orientation.hash(&mut h);
    for r in [canvas, shown] {
        [r.x, r.y, r.w, r.h].map(f32::to_bits).hash(&mut h);
    }
    fill.hash(&mut h);
    for r in hidden {
        [r.x, r.y, r.w, r.h].map(f32::to_bits).hash(&mut h);
    }
    content.hash(&mut h);
    h.finish()
}

/// `b` with each number brought into its range (not a number: its
/// default); None when its gradient, image id or ratio is not one a
/// background may have.
fn sanitized(mut b: Background) -> Option<Background> {
    use crate::stage::ranges;
    let d = Background::default();
    let fit = |v: f32, r: std::ops::RangeInclusive<f32>, default: f32| {
        if v.is_nan() {
            default
        } else {
            v.clamp(*r.start(), *r.end())
        }
    };
    b.padding = fit(b.padding, ranges::PADDING, d.padding);
    b.inset = fit(b.inset, ranges::INSET, d.inset);
    b.shadow = fit(b.shadow, ranges::SHADOW, d.shadow);
    b.corners = fit(b.corners, ranges::CORNERS, d.corners);
    b.validate().ok().map(|_| b)
}

/// A drawn stage, frame size, and the `stage_key` it was drawn for.
struct StageImage {
    key: u64,
    data: Vec<u8>,
    width: u32,
    height: u32,
}

/// The oriented capture with the pixels outside `clip` in `fill`.
struct ClippedBase {
    clip: Rect,
    fill: Color,
    orientation: (u8, bool),
    data: Vec<u8>,
}

impl EditorSession {
    /// Pixelate jitter is seeded from the operating system's random source,
    /// so nobody holding an exported image can reproduce and subtract it.
    pub fn new(
        base_rgba: Vec<u8>,
        width: u32,
        height: u32,
        scale: f32,
        fallback: FontFallback,
    ) -> Result<Self, EditorError> {
        let mut seed = [0u8; 32];
        getrandom::fill(&mut seed).map_err(|_| EditorError::EntropyUnavailable)?;
        Self::with_seed(base_rgba, width, height, scale, fallback, seed)
    }

    /// Like `new` with a fixed jitter seed, for reproducible tests. Never
    /// exposed outside the crate.
    pub(crate) fn with_seed(
        base_rgba: Vec<u8>,
        width: u32,
        height: u32,
        scale: f32,
        fallback: FontFallback,
        seed: [u8; 32],
    ) -> Result<Self, EditorError> {
        let expected = (width as usize)
            .checked_mul(height as usize)
            .and_then(|n| n.checked_mul(4));
        if width == 0 || height == 0 || expected != Some(base_rgba.len()) {
            return Err(EditorError::InvalidImage);
        }
        // The scale must be one a document may have (`SCALE_RANGE`).
        let doc = Document::new(Size::new(width as f32, height as f32), scale)
            .map_err(|_| EditorError::InvalidImage)?;
        Ok(EditorSession {
            base: base_rgba,
            width,
            height,
            decoded: None,
            orientation: (0, false),
            history: History::new(&doc),
            doc,
            renderer: Renderer::new(fallback),
            tool: Tool::Select,
            style: Style::default(),
            redaction_style: RedactionStyle::default(),
            selection: None,
            gesture: Gesture::Idle,
            crop_draft: None,
            crop_before: None,
            crop_start: None,
            crop_aspect: CropAspect::Freeform,
            crop_snapping: true,
            editing: None,
            text_sizes: HashMap::new(),
            rng: ChaCha8Rng::from_seed(seed),
            chrome_scale: None,
            inverse_arrows: false,
            text_lines: Vec::new(),
            first_number: None,
            draws_over: true,
            tool_style: None,
            spotlight_form: SpotlightForm::default(),
            spotlight_strength: SPOTLIGHT_DEFAULT_STRENGTH,
            stage_image: None,
            clipped_base: None,
            image_prints: HashMap::new(),
            images: ImageStore::default(),
            adjusting: false,
            measures: std::cell::RefCell::new(None),
            auto_expand: false,
        })
    }

    pub fn document(&self) -> &Document {
        &self.doc
    }

    pub fn tool(&self) -> Tool {
        self.tool
    }

    pub fn set_tool(&mut self, tool: Tool) -> EditorEvent {
        self.abandon_gesture();
        if tool == self.tool {
            return EditorEvent::None;
        }
        self.resume_tool_style();
        self.tool = tool;
        self.crop_draft = None;
        self.crop_start = None;
        self.clipped_base = None;
        if tool == Tool::Crop {
            self.selection = None;
            self.crop_aspect = CropAspect::Freeform;
            self.crop_draft = Some(self.applied_crop_or_image());
            self.crop_start = self.crop_draft;
        }
        EditorEvent::Changed
    }

    pub fn style(&self) -> Style {
        self.style
    }

    /// Sets the style for new annotations and restyles the selection, as one
    /// undo step. Only the fields that change are applied to the selection,
    /// so a colour change keeps a rectangle drawn with the Filled Rectangle
    /// tool filled. A changed width or font size snaps to the nearest entry
    /// of its table (ties go up; not a number gives the default), and a
    /// changed effect strength is clamped to 0...1 (not a number gives 0).
    pub fn set_style(&mut self, style: Style) -> EditorEvent {
        let style = settle(self.style, style);
        let before = std::mem::replace(&mut self.style, style);
        let Some(a) = self.selection.and_then(|id| self.doc.get_mut(id)) else {
            return EditorEvent::None;
        };
        let restyled = restyle(a.style, before, style);
        if a.style == restyled {
            return EditorEvent::None;
        }
        size_counter(a, restyled.stroke_width);
        a.style = restyled;
        tools::sync_bend(&mut a.shape, &restyled);
        self.commit();
        EditorEvent::Changed
    }

    /// One step up or down the size table of what is being drawn or is
    /// selected: `FONT_SIZES` for text, `STROKE_WIDTHS` for everything
    /// else. Applies to the current style and to the selection when there
    /// is one (one undo step). Clamps at both ends; None when nothing
    /// changed.
    pub fn step_tool_size(&mut self, up: bool) -> EditorEvent {
        let text = match self.selection.and_then(|id| self.doc.get(id)) {
            Some(a) => matches!(a.shape, Shape::Text { .. }),
            None => self.tool == Tool::Text,
        };
        fn size(style: &mut Style, text: bool) -> &mut f32 {
            if text {
                &mut style.font_size
            } else {
                &mut style.stroke_width
            }
        }
        let table: &[f32] = if text { &FONT_SIZES } else { &STROKE_WIDTHS };
        let current = *size(&mut self.style, text);
        let next = step_in(table, current, up);
        let mut changed = current != next;
        *size(&mut self.style, text) = next;
        if let Some(a) = self.selection.and_then(|id| self.doc.get_mut(id))
            && *size(&mut a.style, text) != next
        {
            size_counter(a, next);
            *size(&mut a.style, text) = next;
            self.commit();
            changed = true;
        }
        if changed {
            EditorEvent::Changed
        } else {
            EditorEvent::None
        }
    }

    /// The number the next counter gets: the first of a new run, when one
    /// was asked for, else one more than the last counter's.
    pub fn next_counter_number(&self) -> u32 {
        self.first_number.unwrap_or_else(|| {
            let last = self
                .doc
                .annotations
                .iter()
                .rev()
                .find(|a| matches!(a.shape, Shape::Counter { .. }));
            last.and_then(|a| self.doc.counter_number(a.id))
                .map_or(1, |n| n.saturating_add(1))
        })
    }

    /// The next counter placed starts a new run at `number`.
    pub fn set_next_counter_number(&mut self, number: u32) {
        let number = number.clamp(1, MAX_FIRST_NUMBER);
        self.first_number = None;
        if number != self.next_counter_number() {
            self.first_number = Some(number);
        }
    }

    /// Whether the pencil and highlighter draw over what is already drawn
    /// (the default); off, they pick it up as the other tools do.
    pub fn draws_over(&self) -> bool {
        self.draws_over
    }

    pub fn set_draws_over(&mut self, on: bool) {
        self.draws_over = on;
    }

    /// The shape the Spotlight tool draws: rounded rectangle at first, then
    /// the last one set or that of the last spotlight selected.
    pub fn spotlight_form(&self) -> SpotlightForm {
        self.spotlight_form
    }

    /// Sets the shape the Spotlight tool draws; a selected spotlight of
    /// another shape takes it, as one undo step. None when the document did
    /// not change.
    pub fn set_spotlight_form(&mut self, form: SpotlightForm) -> EditorEvent {
        self.abandon_gesture();
        self.spotlight_form = form;
        self.edit_selected_spotlight(|f, _| *f = form)
    }

    /// How dark the Spotlight tool makes the rest: 0.5 at first.
    pub fn spotlight_strength(&self) -> f32 {
        self.spotlight_strength
    }

    /// Sets the spotlight strength, clamped to 0.2...0.9 (not a number gives
    /// the default); a selected spotlight takes it, as one undo step.
    pub fn set_spotlight_strength(&mut self, strength: f32) -> EditorEvent {
        self.abandon_gesture();
        let strength = clamp_spotlight_strength(strength);
        self.spotlight_strength = strength;
        self.edit_selected_spotlight(|_, s| *s = strength)
    }

    fn edit_selected_spotlight(
        &mut self,
        change: impl FnOnce(&mut SpotlightForm, &mut f32),
    ) -> EditorEvent {
        let Some(a) = self.selection.and_then(|id| self.doc.get_mut(id)) else {
            return EditorEvent::None;
        };
        let Shape::Spotlight { form, strength, .. } = &mut a.shape else {
            return EditorEvent::None;
        };
        let before = (*form, *strength);
        change(form, strength);
        if (*form, *strength) == before {
            return EditorEvent::None;
        }
        self.commit();
        EditorEvent::Changed
    }

    /// The tool that draws the selected annotation's kind: a filled
    /// rectangle names Filled Rectangle, any redaction names Redaction.
    pub fn selection_tool(&self) -> Option<Tool> {
        let a = self.selection.and_then(|id| self.doc.get(id))?;
        Some(match a.shape {
            // No tool draws an image.
            Shape::Image { .. } => return None,
            Shape::Arrow { .. } => Tool::Arrow,
            Shape::Line { .. } => Tool::Line,
            Shape::Rectangle { .. } if a.style.filled => Tool::FilledRectangle,
            Shape::Rectangle { .. } => Tool::Rectangle,
            Shape::Ellipse { .. } => Tool::Ellipse,
            Shape::Pencil { .. } => Tool::Pencil,
            Shape::Highlighter { .. } | Shape::Marker { .. } => Tool::Highlighter,
            Shape::Text { .. } => Tool::Text,
            Shape::Counter { .. } => Tool::Counter,
            Shape::Blur { .. } | Shape::Pixelate { .. } | Shape::BlackOut { .. } => Tool::Redaction,
            Shape::Spotlight { .. } => Tool::Spotlight,
        })
    }

    /// The tool whose options apply now: that of the selected drawing in the
    /// Move tool or while a drawing tool works on one it picked up, else the
    /// tool in use.
    pub fn options_tool(&self) -> Option<Tool> {
        if self.tool == Tool::Select || self.tool_style.is_some() {
            self.selection_tool()
        } else {
            Some(self.tool)
        }
    }

    /// The style the Redaction tool draws with: Pixelate at first, then the
    /// last one set or that of the last redaction selected or drawn.
    pub fn redaction_style(&self) -> RedactionStyle {
        self.redaction_style
    }

    /// Sets the style the Redaction tool draws with. A selected redaction of
    /// another style is converted in place (same rect, id and z-order) as
    /// one undo step; a pixelate made this way takes a fresh seed from the
    /// session generator. None when the document did not change.
    pub fn set_redaction_style(&mut self, style: RedactionStyle) -> EditorEvent {
        self.abandon_gesture();
        self.redaction_style = style;
        let Some(a) = self.selection.and_then(|id| self.doc.get(id)) else {
            return EditorEvent::None;
        };
        let (Some(current), Some(rect)) = (RedactionStyle::of(&a.shape), a.shape.rect()) else {
            return EditorEvent::None;
        };
        if current == style {
            return EditorEvent::None;
        }
        let seed = if style.is_seeded() {
            self.rng.next_u64()
        } else {
            0
        };
        if let Some(a) = self.selection.and_then(|id| self.doc.get_mut(id)) {
            a.shape = tools::redaction_shape(style, rect, seed);
        }
        self.commit();
        EditorEvent::Changed
    }

    pub fn selection(&self) -> Option<AnnotationId> {
        self.selection
    }

    /// The kind of the selected annotation, for the toolbar.
    pub fn selected_shape_kind(&self) -> Option<ShapeKind> {
        self.selection
            .and_then(|id| self.doc.get(id))
            .map(|a| ShapeKind::of(&a.shape))
    }

    /// Deselects (Esc outside the crop tool).
    pub fn clear_selection(&mut self) -> EditorEvent {
        self.abandon_gesture();
        self.resume_tool_style();
        if self.selection.take().is_some() {
            EditorEvent::Changed
        } else {
            EditorEvent::None
        }
    }

    /// The text annotation hidden while it is edited in place.
    pub fn editing_text(&self) -> Option<AnnotationId> {
        self.editing
    }

    /// The crop tool's current frame.
    pub fn crop_draft(&self) -> Option<Rect> {
        self.crop_draft
    }

    pub fn crop_aspect(&self) -> CropAspect {
        self.crop_aspect
    }

    /// The shape the crop frame keeps. In crop mode a fixed shape reshapes
    /// the frame about its centre: its longer side is kept, the other
    /// rounded half up to a whole pixel, and the result fitted inside the
    /// image and the frame as it was. A ratio with a zero or too large term
    /// changes nothing.
    pub fn set_crop_aspect(&mut self, aspect: CropAspect) -> EditorEvent {
        self.abandon_gesture();
        if !aspect.is_valid() {
            return EditorEvent::None;
        }
        let before = (self.crop_aspect, self.crop_draft);
        self.crop_aspect = aspect;
        if let (Some(draft), Some(ratio)) = (self.crop_draft, self.crop_ratio()) {
            let room = self
                .image_rect()
                .union(draft)
                .intersect(self.crop_limit())
                .unwrap_or(self.image_rect());
            self.crop_draft = Some(self.on_capture(crop::reshaped(draft, ratio, room)));
        }
        if (self.crop_aspect, self.crop_draft) != before {
            EditorEvent::Changed
        } else {
            EditorEvent::None
        }
    }

    /// Sets the crop frame's size in pixels, each side clamped to 1...the
    /// crop limit (`crop_limit`), keeping its top-left where it fits: inside
    /// the capture when the capture holds that size, else reaching past it.
    /// With a fixed shape the side that changed sets the other. Crop mode
    /// only.
    pub fn set_crop_size(&mut self, width: u32, height: u32) -> EditorEvent {
        self.abandon_gesture();
        let Some(draft) = self.crop_draft else {
            return EditorEvent::None;
        };
        // A size the capture holds stays inside it; a larger one reaches
        // past it, up to the limit. A fixed shape reaches past it on both
        // axes or neither.
        let (image, limit) = (self.image_rect(), self.crop_limit());
        let ratio = self.crop_ratio();
        let (past_x, past_y) = (width as f32 > image.w, height as f32 > image.h);
        let (past_x, past_y) = if ratio.is_some() {
            (past_x || past_y, past_x || past_y)
        } else {
            (past_x, past_y)
        };
        let (x, w) = if past_x {
            (limit.x, limit.w)
        } else {
            (image.x, image.w)
        };
        let (y, h) = if past_y {
            (limit.y, limit.h)
        } else {
            (image.y, image.h)
        };
        let sized = self.on_capture(crop::sized(
            draft,
            width,
            height,
            ratio,
            Rect::new(x, y, w, h),
        ));
        self.crop_draft = Some(sized);
        if sized != draft {
            EditorEvent::Changed
        } else {
            EditorEvent::None
        }
    }

    /// On (the default), crop edges snap to the image's edges and centre
    /// lines and to every annotation's bounds. Command held turns it off
    /// for that drag.
    pub fn set_crop_snapping(&mut self, on: bool) {
        self.crop_snapping = on;
    }

    pub fn crop_snapping(&self) -> bool {
        self.crop_snapping
    }

    /// Whether a crop is applied.
    pub fn is_cropped(&self) -> bool {
        self.doc.stage.canvas.is_some()
    }

    /// Whether the capture is cropped, extended, turned, flipped or scaled.
    /// A background is not a change to the capture.
    pub fn is_modified_from_original(&self) -> bool {
        let st = &self.doc.stage;
        st.canvas.is_some()
            || st.capture_clip.is_some()
            || !st.quarter_turns.is_multiple_of(4)
            || st.flipped
            || st.output_scale != 1.0
    }

    /// Back to the capture as taken, as one undo step: no canvas, turn,
    /// flip or scale. Annotations turn back with the capture; the
    /// background stays. In crop mode the frame becomes the whole image.
    pub fn revert_to_original(&mut self) -> EditorEvent {
        self.abandon_gesture();
        if !self.is_modified_from_original() {
            return EditorEvent::None;
        }
        let (t, f) = (self.doc.stage.quarter_turns, self.doc.stage.flipped);
        for turn in orient::undoing(t, f) {
            self.turn_document(turn);
        }
        let st = &mut self.doc.stage;
        st.canvas = None;
        st.capture_clip = None;
        st.output_scale = 1.0;
        self.sync_orientation();
        self.commit();
        if self.tool == Tool::Crop {
            self.crop_draft = Some(self.image_rect());
            self.crop_start = self.crop_draft;
        }
        EditorEvent::Changed
    }

    /// A quarter turn anticlockwise of the capture and everything on it, as
    /// one undo step.
    pub fn rotate_left(&mut self) -> EditorEvent {
        self.reorient(orient::Turn::Left)
    }

    /// Flips the capture and everything on it left to right, or top to
    /// bottom, as one undo step. Text keeps reading upright.
    pub fn flip(&mut self, vertical: bool) -> EditorEvent {
        self.reorient(if vertical {
            orient::Turn::FlipV
        } else {
            orient::Turn::FlipH
        })
    }

    /// The exported image's size relative to the frame, clamped to
    /// 0.05...1, as one undo step. Not a number changes nothing.
    pub fn set_output_scale(&mut self, scale: f32) -> EditorEvent {
        self.abandon_gesture();
        if scale.is_nan() {
            return EditorEvent::None;
        }
        let range = crate::stage::ranges::OUTPUT_SCALE;
        let scale = scale.clamp(*range.start(), *range.end());
        if scale == self.doc.stage.output_scale {
            return EditorEvent::None;
        }
        self.doc.stage.output_scale = scale;
        self.commit();
        EditorEvent::Changed
    }

    /// What fills the canvas where it lies past the capture, as one undo
    /// step.
    pub fn set_canvas_fill(&mut self, color: Color) -> EditorEvent {
        self.abandon_gesture();
        if color == self.doc.stage.canvas_fill {
            return EditorEvent::None;
        }
        self.doc.stage.canvas_fill = color;
        self.commit();
        EditorEvent::Changed
    }

    /// Off (the default), annotations past the canvas are cut off at the
    /// frame; on, an annotation drawn or moved past the canvas grows it to
    /// contain it when the pointer is released, within the frame cap, in
    /// the same undo step.
    pub fn set_auto_expand(&mut self, on: bool) {
        self.auto_expand = on;
    }

    pub fn auto_expand(&self) -> bool {
        self.auto_expand
    }

    /// Modifiers matter from the first drag step on, except that Command
    /// at the pointer-down keeps a new crop frame's corner where it is.
    pub fn pointer_down(
        &mut self,
        p: Point,
        m: Modifiers,
        zoom: f32,
        click_count: u32,
    ) -> EditorEvent {
        self.abandon_gesture();
        let zoom = sane_zoom(zoom);
        // A drawing tool picks up what is already there: its handles, or
        // the whole of it.
        if self.picks_up(p, zoom) {
            self.tool_style.get_or_insert(self.style);
            return self.select_down(p, m.option, zoom, click_count);
        }
        match self.tool {
            Tool::Select => self.select_down(p, m.option, zoom, click_count),
            Tool::Text => {
                if let Some(id) = self.hit(p, zoom).filter(|id| self.is_text(*id)) {
                    return self.begin_text_edit(id);
                }
                let wrap_width = self.column(p, &self.style);
                EditorEvent::BeginTextEdit(TextEditRequest {
                    id: None,
                    origin: p,
                    text: String::new(),
                    style: self.style,
                    wrap_width,
                })
            }
            Tool::Counter => {
                self.resume_tool_style();
                let first = self.first_number.take();
                let counter = Shape::Counter {
                    center: p,
                    restart: first.is_some(),
                    first,
                    size: Some(counter_size(self.style.stroke_width)),
                };
                let id = self.doc.add(counter, self.style);
                self.selection = Some(id);
                self.expand_for(id);
                self.commit();
                EditorEvent::Changed
            }
            Tool::Crop => {
                let image = self.image_rect();
                let limit = self.crop_limit();
                let frame = self.crop_draft.unwrap_or(image);
                self.crop_before = self.crop_draft;
                self.gesture = match crop::grip_at(frame, image, p, zoom) {
                    CropGrip::Resize(handle) => Gesture::CropResize {
                        handle,
                        start: p,
                        original: frame,
                    },
                    CropGrip::Move => Gesture::CropMove {
                        start: p,
                        original: frame,
                    },
                    CropGrip::New => {
                        let guides = self.crop_guides();
                        let mut start = p;
                        if let Some((guides, threshold)) = self.snapping(&guides, m, zoom) {
                            start = Point::new(
                                snap(p.x, &guides.xs, threshold),
                                snap(p.y, &guides.ys, threshold),
                            );
                        }
                        Gesture::CropNew {
                            start: crop::clamp_point(start, limit),
                        }
                    }
                };
                EditorEvent::None
            }
            tool => {
                let had_selection = self.selection.take().is_some();
                self.resume_tool_style();
                let shape = if tool == Tool::Pencil {
                    Shape::Pencil { points: vec![p] }
                } else if tool == Tool::Highlighter {
                    Shape::Marker { points: vec![p] }
                } else {
                    let seeded = tool == Tool::Redaction && self.redaction_style.is_seeded();
                    let seed = if seeded { self.rng.next_u64() } else { 0 };
                    let spotlight = (self.spotlight_form, self.spotlight_strength);
                    match tools::new_draft(tool, self.redaction_style, spotlight, p, seed) {
                        Some(s) => s,
                        None => return EditorEvent::None,
                    }
                };
                let style = self.draft_style(tool);
                let mut shape = shape;
                tools::sync_bend(&mut shape, &style);
                let id = self.doc.add(shape, style);
                self.gesture = Gesture::Draft { id, start: p };
                if had_selection {
                    EditorEvent::Changed
                } else {
                    EditorEvent::None
                }
            }
        }
    }

    pub fn pointer_drag(&mut self, p: Point, m: Modifiers, zoom: f32) -> EditorEvent {
        let zoom = sane_zoom(zoom);
        match self.gesture.clone() {
            Gesture::Idle => EditorEvent::None,
            Gesture::Draft { id, start } => {
                // Option turns the arrow setting round for this arrow alone.
                let reverse = self.inverse_arrows != m.option;
                // The highlighter fits itself to text it is drawn along;
                // Command leaves it as drawn.
                let line = (!m.command
                    && matches!(
                        self.doc.get(id).map(|a| &a.shape),
                        Some(Shape::Highlighter { .. } | Shape::Marker { .. })
                    ))
                .then(|| tools::snap_to_lines(&self.upright_lines(), start, p))
                .flatten();
                let Some(a) = self.doc.get_mut(id) else {
                    return EditorEvent::None;
                };
                if let Some(rect) = line {
                    a.shape = Shape::Highlighter { rect };
                    return EditorEvent::Changed;
                }
                if let Shape::Highlighter { .. } = a.shape {
                    // Command was pressed on the way.
                    a.shape = Shape::Marker {
                        points: vec![start],
                    };
                }
                if let Shape::Pencil { points } | Shape::Marker { points } = &mut a.shape {
                    if points.last().is_some_and(|last| last.distance(p) < 0.5) {
                        return EditorEvent::None;
                    }
                    points.push(p);
                } else if let Some(s) = tools::drag_shape(&a.shape, start, p, m.shift) {
                    a.shape = if reverse { tools::reversed(s) } else { s };
                    tools::sync_bend(&mut a.shape, &a.style);
                }
                EditorEvent::Changed
            }
            Gesture::Move {
                mut id,
                start,
                mut original,
                copy,
            } => {
                let (mut dx, mut dy) = (p.x - start.x, p.y - start.y);
                if m.shift {
                    (dx, dy) = tools::lock_axis(dx, dy);
                }
                if copy && (dx, dy) != (0.0, 0.0) && self.may_duplicate(id) {
                    if let Some((copied, shape)) = self
                        .doc
                        .duplicate(id, Point::new(0.0, 0.0))
                        .and_then(|new| self.doc.get(new).map(|a| (new, a.shape.clone())))
                    {
                        (id, original) = (copied, shape);
                        self.selection = Some(id);
                        self.gesture = Gesture::Move {
                            id,
                            start,
                            original: original.clone(),
                            copy: false,
                        };
                    }
                }
                let Some(a) = self.doc.get_mut(id) else {
                    return EditorEvent::None;
                };
                let mut shape = original;
                shape.translate(dx, dy);
                a.shape = shape;
                EditorEvent::Changed
            }
            Gesture::Resize {
                id,
                handle,
                start,
                original,
            } => {
                let delta = Point::new(p.x - start.x, p.y - start.y);
                let Some(shape) = resize_shape(&original, handle, delta, m.shift) else {
                    return EditorEvent::None;
                };
                let Some(a) = self.doc.get_mut(id) else {
                    return EditorEvent::None;
                };
                a.shape = shape;
                EditorEvent::Changed
            }
            Gesture::CropNew { start } => {
                let guides = self.crop_guides();
                let ratio = self.crop_ratio();
                let frame = crop::drawn(
                    start,
                    p,
                    ratio,
                    self.crop_limit(),
                    self.snapping(&guides, m, zoom),
                );
                self.crop_draft = Some(frame);
                EditorEvent::Changed
            }
            Gesture::CropResize {
                handle,
                start,
                original,
            } => {
                let guides = self.crop_guides();
                let delta = Point::new(p.x - start.x, p.y - start.y);
                // Shift keeps a freeform frame's shape.
                let ratio = self
                    .crop_ratio()
                    .or_else(|| (m.shift && original.h > 0.0).then(|| original.w / original.h));
                let frame = crop::resized(
                    original,
                    handle,
                    delta,
                    ratio,
                    self.crop_limit(),
                    self.snapping(&guides, m, zoom),
                );
                self.crop_draft = Some(frame);
                EditorEvent::Changed
            }
            Gesture::CropMove { start, original } => {
                let guides = self.crop_guides();
                let delta = Point::new(p.x - start.x, p.y - start.y);
                // A frame moves within the capture and where it already
                // reached, so moving never pushes it off the capture.
                let room = self.image_rect().union(original);
                self.crop_draft = Some(crop::moved(
                    original,
                    delta,
                    room,
                    self.snapping(&guides, m, zoom),
                ));
                EditorEvent::Changed
            }
        }
    }

    pub fn pointer_up(&mut self, p: Point, m: Modifiers, zoom: f32) -> EditorEvent {
        let moved = !matches!(self.gesture, Gesture::Idle)
            && self.pointer_drag(p, m, zoom) == EditorEvent::Changed;
        let gesture = std::mem::replace(&mut self.gesture, Gesture::Idle);
        match gesture {
            Gesture::Idle => EditorEvent::None,
            Gesture::Draft { id, .. } => {
                let keep = self.doc.get(id).is_some_and(|a| !a.shape.is_degenerate());
                if keep {
                    self.selection = Some(id);
                    self.follow_redaction(id);
                    self.expand_for(id);
                    self.commit();
                    EditorEvent::Changed
                } else {
                    self.doc = self.history.current().clone();
                    self.sync_orientation();
                    EditorEvent::None
                }
            }
            Gesture::Move { id, .. } | Gesture::Resize { id, .. } => {
                if self.doc != *self.history.current() {
                    self.expand_for(id);
                    self.commit();
                    EditorEvent::Changed
                } else if moved {
                    EditorEvent::Changed
                } else {
                    EditorEvent::None
                }
            }
            Gesture::CropNew { .. } | Gesture::CropResize { .. } | Gesture::CropMove { .. } => {
                // Large enough, and keeping some of the capture.
                let image = self.image_rect();
                let ok = self.crop_draft.map(|d| d.normalised()).is_some_and(|d| {
                    d.w >= MIN_CROP
                        && d.h >= MIN_CROP
                        && d.intersect(image).is_some_and(|i| i.w >= 1.0 && i.h >= 1.0)
                });
                if ok {
                    self.crop_draft = self.crop_draft.map(crop::whole_pixels);
                } else {
                    self.crop_draft = self.crop_before;
                }
                EditorEvent::Changed
            }
        }
    }

    pub fn cursor_at(&self, p: Point, zoom: f32) -> CursorKind {
        let zoom = sane_zoom(zoom);
        match self.tool {
            Tool::Select => {
                if let Some(h) = self.selected_handle_at(p, zoom) {
                    return h.cursor();
                }
                if self.hit(p, zoom).is_some() {
                    CursorKind::Move
                } else {
                    CursorKind::Arrow
                }
            }
            Tool::Text => CursorKind::Text,
            Tool::Crop => {
                let image = self.image_rect();
                match crop::grip_at(self.crop_draft.unwrap_or(image), image, p, zoom) {
                    CropGrip::Resize(handle) => handle.cursor(),
                    CropGrip::Move => CursorKind::Move,
                    CropGrip::New => CursorKind::Crosshair,
                }
            }
            _ if self.picks_up(p, zoom) => self
                .selected_handle_at(p, zoom)
                .map_or(CursorKind::Move, |handle| handle.cursor()),
            _ => CursorKind::Crosshair,
        }
    }

    /// Ends an in-place text edit. Empty text removes the annotation or
    /// does not create it. One commit is one undo step.
    pub fn commit_text(
        &mut self,
        id: Option<AnnotationId>,
        origin: Point,
        text: String,
    ) -> EditorEvent {
        self.abandon_gesture();
        let was_editing = self.editing.take().is_some();
        let empty = text.trim().is_empty();
        match id {
            Some(id) => {
                if self.doc.get(id).is_none() {
                    return if was_editing {
                        EditorEvent::Changed
                    } else {
                        EditorEvent::None
                    };
                }
                if empty {
                    self.doc.remove(id);
                    self.selection = None;
                } else if let Some(a) = self.doc.get(id) {
                    let style = a.style;
                    let kept = match &a.shape {
                        Shape::Text { wrap, .. } => *wrap,
                        _ => None,
                    };
                    let wrap = kept.or_else(|| self.wrap_for(origin, &text, &style));
                    if let Some(a) = self.doc.get_mut(id) {
                        a.shape = Shape::Text { origin, text, wrap };
                    }
                    self.selection = Some(id);
                    self.measure_texts();
                    self.expand_for(id);
                }
                self.commit();
                EditorEvent::Changed
            }
            None => {
                if empty {
                    return if was_editing {
                        EditorEvent::Changed
                    } else {
                        EditorEvent::None
                    };
                }
                let wrap = self.wrap_for(origin, &text, &self.style.clone());
                let id = self.doc.add(Shape::Text { origin, text, wrap }, self.style);
                self.selection = Some(id);
                self.tool = Tool::Select;
                self.measure_texts();
                self.expand_for(id);
                self.commit();
                EditorEvent::Changed
            }
        }
    }

    /// How wide text starting at `origin` may grow before it wraps: to the
    /// canvas's right edge, and never narrower than `MIN_COLUMN_EMS`.
    fn column(&self, origin: Point, style: &Style) -> f32 {
        let scale = self.doc.scale;
        let canvas = self
            .doc
            .stage
            .geometry(self.capture_size(), scale, None)
            .canvas;
        let padding = style.text_style.box_padding().map_or(0.0, |(x, _)| x);
        (canvas.x + canvas.w - origin.x - padding * scale)
            .max(metrics::MIN_COLUMN_EMS * style.font_size * scale)
    }

    /// The column to wrap `text` in; None while its lines fit, so that
    /// short labels stay as typed wherever they are moved.
    fn wrap_for(&mut self, origin: Point, text: &str, style: &Style) -> Option<f32> {
        let column = self.column(origin, style);
        let size = style.font_size * self.doc.scale;
        (self
            .renderer
            .measure_in(text, size, style.text_style.face(), None)
            .w
            > column)
            .then_some(column)
    }

    pub fn delete_selection(&mut self) -> EditorEvent {
        self.abandon_gesture();
        let Some(id) = self.selection.take() else {
            return EditorEvent::None;
        };
        if self.doc.remove(id) {
            self.commit();
        }
        EditorEvent::Changed
    }

    /// Copies the selection, offset by 10 points, and selects the copy.
    /// Whether another copy of `id` fits: image objects are capped.
    fn may_duplicate(&self, id: AnnotationId) -> bool {
        let is_image = self
            .doc
            .get(id)
            .is_some_and(|a| matches!(a.shape, Shape::Image { .. }));
        !(is_image && self.doc.image_object_count() >= MAX_IMAGE_OBJECTS)
    }

    pub fn duplicate_selection(&mut self) -> EditorEvent {
        self.abandon_gesture();
        let Some(id) = self.selection else {
            return EditorEvent::None;
        };
        if !self.may_duplicate(id) {
            return EditorEvent::None;
        }
        let d = DUPLICATE_OFFSET_POINTS * self.doc.scale;
        let Some(copy) = self.doc.duplicate(id, Point::new(d, d)) else {
            return EditorEvent::None;
        };
        self.selection = Some(copy);
        self.commit();
        EditorEvent::Changed
    }

    /// The selected annotation (shape and style) as JSON, for an app-level
    /// clipboard; None without a selection. A pixelate's seed is left out:
    /// the pasteboard is readable by any app.
    pub fn copy_selection(&self) -> Option<String> {
        let a = self.selection.and_then(|id| self.doc.get(id))?;
        clipboard::encode(&a.shape, a.style)
    }

    /// Adds an annotation from `copy_selection` JSON on top of the z-order,
    /// moved by 10 points from where it was copied, selects it and records
    /// one undo step. A pasted pixelate takes a fresh seed from the session
    /// generator. The tool switches to Select so the paste can be moved at
    /// once. The JSON is untrusted: anything too long, unparsable,
    /// degenerate, non-finite, far outside the image, with a font size out
    /// of range or with too many pencil points or characters changes
    /// nothing.
    pub fn paste(&mut self, json: &str) -> EditorEvent {
        self.abandon_gesture();
        let Some((mut shape, style)) = clipboard::decode(json) else {
            return EditorEvent::None;
        };
        let d = DUPLICATE_OFFSET_POINTS * self.doc.scale;
        shape.translate(d, d);
        if !clipboard::acceptable(&shape, &style, self.doc.image_size) {
            return EditorEvent::None;
        }
        // An image only where its pixels are held, and within the cap.
        if let Shape::Image { image, .. } = &shape
            && (!self.renderer.objects().contains(image)
                || self.doc.image_object_count() >= MAX_IMAGE_OBJECTS)
        {
            return EditorEvent::None;
        }
        if let Shape::Pixelate { seed, .. }
        | Shape::Blur {
            seed: Some(seed), ..
        } = &mut shape
        {
            *seed = self.rng.next_u64();
        }
        self.set_tool(Tool::Select);
        let id = self.doc.add(shape, style);
        self.select(id);
        self.commit();
        EditorEvent::Changed
    }

    pub fn nudge_selection(&mut self, dx: f32, dy: f32) -> EditorEvent {
        self.abandon_gesture();
        if !dx.is_finite() || !dy.is_finite() {
            return EditorEvent::None;
        }
        let Some(a) = self.selection.and_then(|id| self.doc.get_mut(id)) else {
            return EditorEvent::None;
        };
        a.shape.translate(dx, dy);
        self.commit();
        EditorEvent::Changed
    }

    /// Commits the crop frame, clamped to the crop limit, and returns to
    /// Select: it becomes the canvas, filled past the capture. A frame that
    /// is the whole image removes the crop; one that keeps none of the
    /// capture changes nothing, and so does the frame crop mode began with.
    /// A crop never widens what a clip lets show (only Revert to Original
    /// does): the clip becomes what it and the frame have in common. A
    /// change is one undo step.
    pub fn apply_crop(&mut self) -> EditorEvent {
        self.abandon_gesture();
        let untouched = self.crop_draft.is_some() && self.crop_draft == self.crop_start;
        self.crop_start = None;
        self.clipped_base = None;
        if untouched {
            self.crop_draft = None;
            self.tool = Tool::Select;
            return EditorEvent::Changed;
        }
        let image = self.image_rect();
        let draft = self
            .crop_draft
            .take()
            .and_then(|d| d.normalised().intersect(self.crop_limit()))
            .filter(|d| d.intersect(image).is_some_and(|i| i.w >= 1.0 && i.h >= 1.0));
        let was_crop = self.tool == Tool::Crop;
        self.tool = Tool::Select;
        match draft.filter(|d| d.w >= 1.0 && d.h >= 1.0) {
            Some(d) => {
                let crop = (d != image).then_some(d);
                // Without a clip a crop shows the capture it covers; with
                // one, no more of the capture than the clip already did.
                let clip = self
                    .doc
                    .stage
                    .capture_clip
                    .map(|c| c.intersect(d).unwrap_or_default());
                if crop != self.doc.stage.canvas || clip != self.doc.stage.capture_clip {
                    self.doc.stage.canvas = crop;
                    self.doc.stage.capture_clip = clip;
                    self.commit();
                }
                EditorEvent::Changed
            }
            None if was_crop => EditorEvent::Changed,
            None => EditorEvent::None,
        }
    }

    /// Discards the crop draft and returns to Select.
    pub fn cancel_crop(&mut self) -> EditorEvent {
        self.abandon_gesture();
        self.crop_draft = None;
        self.crop_start = None;
        self.clipped_base = None;
        if self.tool == Tool::Crop {
            self.tool = Tool::Select;
            EditorEvent::Changed
        } else {
            EditorEvent::None
        }
    }

    pub fn undo(&mut self) -> EditorEvent {
        self.abandon_gesture();
        match self.history.undo() {
            Some(doc) => self.restore(doc),
            None => EditorEvent::None,
        }
    }

    pub fn redo(&mut self) -> EditorEvent {
        self.abandon_gesture();
        match self.history.redo() {
            Some(doc) => self.restore(doc),
            None => EditorEvent::None,
        }
    }

    pub fn can_undo(&self) -> bool {
        self.history.can_undo()
    }

    pub fn can_redo(&self) -> bool {
        self.history.can_redo()
    }

    pub fn has_annotations(&self) -> bool {
        !self.doc.annotations.is_empty()
    }

    /// Annotations plus editor chrome for one viewport, in oriented-capture
    /// pixels. Over a drawn stage (see `frame_rect`) the annotations' effects
    /// read the stage, so they reach into the padding. The viewport may
    /// reach past `frame_rect`: only the selection's outline and handles are
    /// drawn there, so a handle on the edge is whole.
    pub fn render_overlay(
        &mut self,
        viewport: &Viewport,
        out: &mut [u8],
    ) -> Result<(), RenderError> {
        let live = match self.gesture {
            Gesture::Draft { id, .. } | Gesture::Move { id, .. } | Gesture::Resize { id, .. } => {
                Some(id)
            }
            _ => None,
        };
        let shown = self.displayed_stage();
        self.renderer.use_base(shown.key);
        if shown.cut {
            if let Some(clip) = self.crop_clip() {
                self.clipped_base(clip);
            }
            let data = match (&self.clipped_base, self.crop_clip()) {
                (Some(c), Some(_)) => &c.data,
                _ => &self.base,
            };
            let base = Image {
                data,
                width: self.width,
                height: self.height,
            };
            let options = OverlayOptions {
                dim_crop: self.tool != Tool::Crop,
                hidden: self.editing,
                live,
            };
            self.renderer
                .render_overlay_with(&base, &self.doc, viewport, out, options)?;
        } else {
            self.ensure_stage_image(&shown);
            let frame = shown.g.frame;
            let staged = staged_document(&self.doc, frame);
            let shifted = Viewport {
                source: viewport.source.translated(-frame.x, -frame.y),
                ..*viewport
            };
            let options = OverlayOptions {
                dim_crop: false,
                hidden: self.editing,
                live,
            };
            let Some(image) = &self.stage_image else {
                return Err(RenderError::EmptyViewport);
            };
            let base = Image {
                data: &image.data,
                width: image.width,
                height: image.height,
            };
            self.renderer
                .render_overlay_with(&base, &staged, &shifted, out, options)?;
        }
        chrome::draw(
            out,
            viewport,
            self.chrome_scale.unwrap_or(self.doc.scale),
            &self.chrome(),
            shown.g.frame,
        );
        Ok(())
    }

    /// The flattened result, without chrome: the stage, the annotations
    /// over it, at the stage's output scale.
    pub fn render_final(&mut self, out: &mut [u8]) -> Result<(), RenderError> {
        let shown = self.exported_stage();
        let drawn = self
            .stage_image
            .as_ref()
            .filter(|i| i.key == shown.key)
            .map(|i| Image {
                data: &i.data,
                width: i.width,
                height: i.height,
            });
        let base = Image {
            data: &self.base,
            width: self.width,
            height: self.height,
        };
        let inputs = StageInputs {
            measures: Some(shown.measures),
            hidden: Some(&shown.hidden),
            images: Some(&self.images),
            drawn,
        };
        self.renderer
            .render_final_with(&base, &self.doc, inputs, out)
    }

    pub fn final_size(&self) -> (u32, u32) {
        crate::render::stage::scaled_size(self.stage_geometry().frame, self.doc.stage.output_scale)
    }

    /// The document's stage: canvas, turn, flip, output scale, background.
    pub fn stage(&self) -> Stage {
        self.doc.stage.clone()
    }

    /// The stage's rectangles as exported.
    pub fn stage_geometry(&self) -> StageGeometry {
        self.exported_stage().g
    }

    /// Whether the export is the capture cut as before stages existed (see
    /// `Stage::is_trivial`); then the view shows the capture itself.
    pub fn stage_is_trivial(&self) -> bool {
        self.doc.stage.is_trivial(self.capture_size())
    }

    /// Whether the view's base is the capture as decoded: the stage is cut
    /// from it, and it is neither turned nor flipped.
    pub fn shows_capture(&self) -> bool {
        self.orientation == (0, false) && self.displayed_stage().cut && self.crop_clip().is_none()
    }

    /// The rectangle the view shows, in oriented-capture pixels: the whole
    /// oriented capture when the stage is cut from it (the canvas dimmed
    /// outside, as a crop always was), else the stage's frame.
    pub fn frame_rect(&self) -> Rect {
        self.displayed_stage().g.frame
    }

    /// The rectangle `render_stage` covers, in oriented-capture pixels:
    /// the capture when the stage is cut from it, else the frame. In crop
    /// mode the frame may reach past it; the view fills that reach with the
    /// canvas fill.
    pub fn stage_rect(&self) -> Rect {
        let shown = self.displayed_stage();
        if shown.cut {
            self.image_rect()
        } else {
            shown.g.frame
        }
    }

    /// `stage_rect`'s size in pixels: what `render_stage` draws.
    pub fn stage_size(&self) -> (u32, u32) {
        let r = self.stage_rect();
        (r.w.max(0.0) as u32, r.h.max(0.0) as u32)
    }

    /// Changes whenever what `render_stage` draws changes, and only then:
    /// an annotation is not the stage.
    pub fn stage_revision(&self) -> u64 {
        self.displayed_stage().key
    }

    /// What lies under the annotations in the view, `stage_size` pixels,
    /// premultiplied RGBA8: the oriented capture, or the drawn stage.
    pub fn render_stage(&mut self, out: &mut [u8]) -> Result<(), RenderError> {
        let shown = self.displayed_stage();
        let (w, h) = if shown.cut {
            (self.width as usize, self.height as usize)
        } else {
            (shown.g.frame.w as usize, shown.g.frame.h as usize)
        };
        if out.len() != w * h * 4 {
            return Err(RenderError::BufferSizeMismatch {
                expected: w * h * 4,
                actual: out.len(),
            });
        }
        if shown.cut {
            match self.crop_clip() {
                Some(clip) => out.copy_from_slice(self.clipped_base(clip)),
                None => out.copy_from_slice(&self.base),
            }
            return Ok(());
        }
        self.ensure_stage_image(&shown);
        match &self.stage_image {
            Some(image) => {
                out.copy_from_slice(&image.data);
                Ok(())
            }
            None => Err(RenderError::EmptyViewport),
        }
    }

    /// Sets or removes the background, as one undo step. Numbers are brought
    /// into their ranges; an unknown gradient, a malformed image id or a bad
    /// ratio changes nothing.
    pub fn set_background(&mut self, background: Option<Background>) -> EditorEvent {
        self.abandon_gesture();
        self.adjusting = false;
        let background = match background {
            Some(b) => match sanitized(b) {
                Some(b) => Some(b),
                None => return EditorEvent::None,
            },
            None => None,
        };
        if background == self.doc.stage.background {
            return EditorEvent::None;
        }
        self.doc.stage.background = background;
        self.commit();
        EditorEvent::Changed
    }

    /// A slider drag begins: every `adjust_background` until
    /// `end_background_adjust` is one undo step.
    pub fn begin_background_adjust(&mut self) {
        self.abandon_gesture();
        self.adjusting = true;
    }

    /// The background while a slider moves; outside a drag, one undo step.
    pub fn adjust_background(&mut self, background: Background) -> EditorEvent {
        if !self.adjusting {
            return self.set_background(Some(background));
        }
        let Some(b) = sanitized(background) else {
            return EditorEvent::None;
        };
        if self.doc.stage.background.as_ref() == Some(&b) {
            return EditorEvent::None;
        }
        self.doc.stage.background = Some(b);
        EditorEvent::Changed
    }

    /// The slider drag ends: what it reached becomes one undo step.
    pub fn end_background_adjust(&mut self) {
        if std::mem::take(&mut self.adjusting) {
            self.commit();
        }
    }

    /// Holds a background image's pixels (premultiplied RGBA8) under `id`,
    /// for `Fill::Image`. At most `MAX_BACKGROUND_IMAGE_SIDE` a side; the
    /// session keeps `MAX_BACKGROUND_IMAGES`, never dropping the one the
    /// document uses.
    pub fn set_background_image(
        &mut self,
        id: String,
        rgba: Vec<u8>,
        width: u32,
        height: u32,
    ) -> Result<(), EditorError> {
        let side = 1..=MAX_BACKGROUND_IMAGE_SIDE;
        let expected = width as usize * height as usize * 4;
        if !crate::stage::is_valid_image_id(&id)
            || !side.contains(&width)
            || !side.contains(&height)
            || rgba.len() != expected
        {
            return Err(EditorError::InvalidImage);
        }
        let keep: Vec<String> = match self.doc.stage.background.as_ref().map(|b| &b.fill) {
            Some(Fill::Image { id }) => vec![id.clone()],
            _ => Vec::new(),
        };
        self.images.insert(id, rgba, width, height, &keep);
        Ok(())
    }

    /// A background picture's size and premultiplied RGBA8, when held.
    pub fn background_pixels(&self, id: &str) -> Option<(u32, u32, &[u8])> {
        self.images.get(id).map(|i| (i.width, i.height, i.data))
    }

    /// Whether the session holds pixels for `id`.
    pub fn has_background_image(&self, id: &str) -> bool {
        self.images.contains(id)
    }

    /// Places another screenshot (premultiplied RGBA8, `width` x `height`,
    /// `scale` pixels per point) as an image object right of the canvas,
    /// top-aligned, 24 points away, at its own size in points, and grows
    /// the canvas to contain it whatever the automatic-expansion setting.
    /// It becomes the selection with the Move tool; all of it is one undo
    /// step. Repeats of `id` share the pixels first held under it.
    ///
    /// Never uncovers capture pixels a crop left out: when the canvas grows
    /// across a side cropped inside the capture, the capture past the old
    /// canvas stays hidden (`Stage::capture_clip`) and the canvas there is
    /// its fill. An image too large for the room the frame cap and a stored
    /// document's reach leave is made smaller to fit, its ratio kept.
    pub fn add_image(
        &mut self,
        id: String,
        rgba: Vec<u8>,
        width: u32,
        height: u32,
        scale: f32,
    ) -> Result<EditorEvent, EditorError> {
        self.add_image_at(id, rgba, width, height, scale, None)
    }

    /// `add_image` with the image centred on `at`, where it was dropped, and
    /// the canvas grown to hold it on whichever side it hangs over.
    pub fn add_image_at(
        &mut self,
        id: String,
        rgba: Vec<u8>,
        width: u32,
        height: u32,
        scale: f32,
        at: Option<Point>,
    ) -> Result<EditorEvent, EditorError> {
        self.abandon_gesture();
        check_image(&id, &rgba, width, height)?;
        if !crate::document::is_valid_scale(scale) {
            return Err(EditorError::InvalidImage);
        }
        if self.doc.image_object_count() >= MAX_IMAGE_OBJECTS {
            return Err(EditorError::TooManyImages);
        }
        let capture = self.capture_size();
        let g = self.doc.stage.geometry(capture, self.doc.scale, None);
        let canvas = g.canvas;
        let (w, h) = (
            width as f32 / scale * self.doc.scale,
            height as f32 / scale * self.doc.scale,
        );
        // The canvas stays within the frame cap and a stored document's reach.
        let reach = crate::document::limits::reach(capture);
        let (reach_start, reach_end) = (reach.start().ceil(), reach.end().floor());
        let at = at.filter(|p| p.x.is_finite() && p.y.is_finite());
        let (rect, fit) = match at {
            Some(at) => {
                let room = MAX_FRAME_SIDE.min(reach_end - reach_start);
                let fit = (room / w).min(room / h).min(1.0);
                let (w, h) = (w * fit, h * fit);
                // No further out than the frame, and a stored document, reach.
                let place = |centre: f32, size: f32, start: f32, end: f32| {
                    let low = (end - MAX_FRAME_SIDE).max(reach_start);
                    let high = (start + MAX_FRAME_SIDE).min(reach_end) - size;
                    (centre - size / 2.0).round().min(high).max(low)
                };
                let x = place(at.x, w, canvas.x, canvas.right());
                let y = place(at.y, h, canvas.y, canvas.bottom());
                (Rect::new(x, y, w, h), fit)
            }
            None => {
                let (x, y) = (
                    canvas.right() + (ADDED_IMAGE_GAP_POINTS * self.doc.scale).round(),
                    canvas.y,
                );
                let room_w = (MAX_FRAME_SIDE - (x - canvas.x)).min(reach_end - x);
                let room_h = MAX_FRAME_SIDE.min(reach_end - y);
                let fit = (room_w / w).min(room_h / h).min(1.0);
                (Rect::new(x, y, w * fit, h * fit), fit)
            }
        };
        let print = image_print(&rgba, width, height);
        let id = self.image_id_for(id, print, &rgba);
        let shape = Shape::Image {
            rect,
            image: id.clone(),
            quarter_turns: 0,
            flipped: false,
        };
        if !(fit > 0.0) || shape.is_degenerate() {
            return Err(EditorError::NoRoomForImage);
        }
        let grown = Rect::from_points(
            Point::new(rect.x.floor().min(canvas.x), rect.y.floor().min(canvas.y)),
            Point::new(
                rect.right().ceil().max(canvas.right()),
                rect.bottom().ceil().max(canvas.bottom()),
            ),
        );
        // What the capture shows now stays all it shows.
        let before = self.doc.stage.shown_capture(&g);
        let mut stage = self.doc.stage.clone();
        stage.canvas = (grown != self.image_rect()).then_some(grown);
        if stage.shown_capture(&stage.geometry(capture, self.doc.scale, None)) != before {
            stage.capture_clip = Some(before.unwrap_or_default());
        }
        if !self.renderer.objects().contains(&id) {
            let keep = self.named_images();
            self.image_prints.insert(id.clone(), print);
            self.renderer
                .objects_mut()
                .insert(id, rgba, width, height, &keep);
        }
        self.set_tool(Tool::Select);
        self.doc.stage = stage;
        let added = self.doc.add(shape, self.style);
        self.select(added);
        self.commit();
        Ok(EditorEvent::Changed)
    }

    /// Supplies the pixels of an image object the document names but the
    /// session let go (see `missing_images`). Refused when they are not the
    /// pixels it was placed with: a file changed since is not that image.
    pub fn set_image_pixels(
        &mut self,
        id: String,
        rgba: Vec<u8>,
        width: u32,
        height: u32,
    ) -> Result<(), EditorError> {
        check_image(&id, &rgba, width, height)?;
        let print = image_print(&rgba, width, height);
        if *self.image_prints.entry(id.clone()).or_insert(print) != print {
            return Err(EditorError::InvalidImage);
        }
        let keep = self.named_images();
        self.renderer
            .objects_mut()
            .insert(id, rgba, width, height, &keep);
        Ok(())
    }

    /// The ids image objects in the document name whose pixels the session
    /// does not hold, each once, back to front: after an undo it may name
    /// one it let go. They are drawn once supplied again.
    pub fn missing_images(&self) -> Vec<String> {
        let mut missing: Vec<String> = Vec::new();
        for id in self.named_images() {
            if !self.renderer.objects().contains(&id) && !missing.contains(&id) {
                missing.push(id);
            }
        }
        missing
    }

    /// The id the selected image object's pixels are held under: the one
    /// given to `add_image`, or another when that id had other pixels.
    pub fn selected_image(&self) -> Option<String> {
        match &self.doc.get(self.selection?)?.shape {
            Shape::Image { image, .. } => Some(image.clone()),
            _ => None,
        }
    }

    /// `id`, or `id` with a counter: the first that has not been used for
    /// other pixels in this session.
    fn image_id_for(&self, id: String, print: ImagePrint, rgba: &[u8]) -> String {
        let free = |id: &str| {
            self.image_prints.get(id).is_none_or(|p| *p == print)
                && self
                    .renderer
                    .objects()
                    .get(id)
                    .is_none_or(|held| held.data == rgba)
        };
        if free(&id) {
            return id;
        }
        // Room for the counter within the longest id; ids are ASCII.
        let stem = &id[..id.len().min(100)];
        (2u64..)
            .map(|n| format!("{stem}.{n}"))
            .find(|c| free(c))
            .expect("some counter is free")
    }

    /// Whether the session holds an image object's pixels under `id`.
    pub fn has_image(&self, id: &str) -> bool {
        self.renderer.objects().contains(id)
    }

    /// How many image objects' pixels the session holds.
    #[cfg(test)]
    pub(crate) fn held_images(&self) -> usize {
        self.renderer.objects().len()
    }

    /// The ids the document's image objects name, back to front.
    fn named_images(&self) -> Vec<String> {
        self.doc
            .annotations
            .iter()
            .filter_map(|a| {
                if let Shape::Image { image, .. } = &a.shape {
                    Some(image.clone())
                } else {
                    None
                }
            })
            .collect()
    }

    /// The box of the canvas's pixels that differ from its edge colour;
    /// None without a clear edge colour or when nothing differs.
    pub fn content_bounds(&mut self) -> Option<Rect> {
        self.measure(true).content
    }

    /// The colour of the canvas's outer ring of pixels: the most common one
    /// when clear, else the ring's mean. It fills the inset.
    pub fn edge_color(&mut self) -> Color {
        self.measure(false).edge
    }

    /// The Blurred fill in `tone` as a `width` x `height` swatch.
    pub fn render_blurred_swatch(
        &mut self,
        tone: Tone,
        width: u32,
        height: u32,
        out: &mut [u8],
    ) -> Result<(), RenderError> {
        let expected = width as usize * height as usize * 4;
        if out.len() != expected {
            return Err(RenderError::BufferSizeMismatch {
                expected,
                actual: out.len(),
            });
        }
        let base = Image {
            data: &self.base,
            width: self.width,
            height: self.height,
        };
        let g = self
            .doc
            .stage
            .geometry(self.capture_size(), self.doc.scale, None);
        let hidden = redaction_rects(self.history.current());
        match self.doc.stage.shown_capture(&g) {
            Some(shown) => crate::render::stage::blurred_swatch(
                &base, shown, &hidden, tone, width, height, out,
            ),
            None => out.fill(0),
        }
        Ok(())
    }

    /// Session-wide render options for the overlay and the export alike.
    /// Not an undo step; the next render reflects them.
    pub fn set_render_options(&mut self, options: RenderOptions) {
        self.renderer.set_options(options);
    }

    /// Off (the default), an arrow's head is at the end of the drag; on, at
    /// its start. Holding Option while drawing gives the opposite for that
    /// arrow.
    pub fn set_inverse_arrows(&mut self, on: bool) {
        self.inverse_arrows = on;
    }

    /// Where the capture's text is, one rectangle a line, in the pixels of
    /// the decoded image. A highlighter drawn along a line takes its height.
    pub fn set_text_lines(&mut self, lines: Vec<Rect>) {
        self.text_lines = lines
            .into_iter()
            .filter(|l| l.is_finite())
            .map(Rect::normalised)
            .collect();
    }

    /// The text lines on the capture as it is now turned; none while it
    /// lies on its side, where lines run upright.
    fn upright_lines(&self) -> Vec<Rect> {
        let (quarter_turns, flipped) = self.orientation;
        if quarter_turns % 2 == 1 {
            return Vec::new();
        }
        let size = self.capture_size();
        let turn = |mut line: Rect| {
            for _ in 0..quarter_turns / 2 {
                line = orient::rect(orient::Turn::Left, size, line);
                line = orient::rect(orient::Turn::Left, Size::new(size.h, size.w), line);
            }
            if flipped {
                orient::rect(orient::Turn::FlipH, size, line)
            } else {
                line
            }
        };
        self.text_lines.iter().copied().map(turn).collect()
    }

    /// How many overlay pixels make one view point: the display's backing
    /// scale when the overlay is rendered at display resolution. Keeps
    /// handles 8 points on screen whatever the capture's own scale.
    pub fn set_chrome_scale(&mut self, px_per_point: f32) {
        self.chrome_scale =
            (px_per_point.is_finite() && px_per_point > 0.0).then_some(px_per_point);
    }

    pub fn document_json(&self) -> String {
        self.doc.to_json()
    }

    /// Takes a stored document of this same picture, as when a project file
    /// is opened: it is where undo starts. Its image objects and background
    /// picture are supplied afterwards.
    pub fn load_document(&mut self, json: &str) -> Result<(), EditorError> {
        let doc = Document::from_json(json).map_err(|_| EditorError::InvalidDocument)?;
        if doc.image_size != self.doc.image_size || doc.scale != self.doc.scale {
            return Err(EditorError::InvalidDocument);
        }
        self.abandon_gesture();
        self.selection = None;
        self.tool = Tool::Select;
        self.history = History::new(&doc);
        self.restore(doc);
        Ok(())
    }

    /// The ids of the document's image objects, each once, back to front.
    pub fn image_ids(&self) -> Vec<String> {
        let mut ids: Vec<String> = Vec::new();
        for id in self.named_images() {
            if !ids.contains(&id) {
                ids.push(id);
            }
        }
        ids
    }

    /// An image object's size and premultiplied RGBA8, when held.
    pub fn image_pixels(&self, id: &str) -> Option<(u32, u32, &[u8])> {
        self.renderer
            .objects()
            .get(id)
            .map(|i| (i.width, i.height, i.data))
    }

    /// Areas the canvas must hide in the base layer, because a blur,
    /// pixelate or black-out replaces them: clamped to the capture when the
    /// view shows it, to the frame over a drawn stage.
    pub fn base_mask_rects(&self) -> Vec<Rect> {
        let shown = self.displayed_stage();
        if shown.cut {
            return redaction_rects(&self.doc);
        }
        let frame = shown.g.frame;
        let staged = staged_document(&self.doc, frame);
        redaction_rects(&staged)
            .into_iter()
            .map(|r| r.translated(frame.x, frame.y))
            .collect()
    }

    // ---- internals ----

    fn select_down(&mut self, p: Point, option: bool, zoom: f32, click_count: u32) -> EditorEvent {
        if let (Some(id), Some(handle)) = (self.selection, self.selected_handle_at(p, zoom))
            && let Some(a) = self.doc.get(id)
        {
            self.gesture = Gesture::Resize {
                id,
                handle,
                start: p,
                original: a.shape.clone(),
            };
            return EditorEvent::None;
        }
        let Some(id) = self.hit(p, zoom) else {
            return if self.selection.take().is_some() {
                EditorEvent::Changed
            } else {
                EditorEvent::None
            };
        };
        if click_count >= 2 && self.is_text(id) {
            self.selection = Some(id);
            return self.begin_text_edit(id);
        }
        let changed = self.selection != Some(id);
        self.select(id);
        if let Some(a) = self.doc.get(id) {
            self.gesture = Gesture::Move {
                id,
                start: p,
                original: a.shape.clone(),
                copy: option,
            };
        }
        if changed {
            EditorEvent::Changed
        } else {
            EditorEvent::None
        }
    }

    /// Selects `id` and adopts its style, and its redaction style or
    /// spotlight shape and strength if it has them.
    fn select(&mut self, id: AnnotationId) {
        self.selection = Some(id);
        if let Some(a) = self.doc.get(id) {
            self.style = a.style;
            if let Shape::Spotlight { form, strength, .. } = a.shape {
                self.spotlight_form = form;
                self.spotlight_strength = clamp_spotlight_strength(strength);
            }
        }
        self.follow_redaction(id);
    }

    /// Makes the Redaction tool draw what `id` is, when it is a redaction.
    fn follow_redaction(&mut self, id: AnnotationId) {
        if let Some(style) = self.doc.get(id).and_then(|a| RedactionStyle::of(&a.shape)) {
            self.redaction_style = style;
        }
    }

    /// The style a drag tool draws with: the session's, except that the two
    /// rectangle tools decide `filled` themselves.
    fn draft_style(&self, tool: Tool) -> Style {
        match tool {
            Tool::Rectangle => Style {
                filled: false,
                ..self.style
            },
            Tool::FilledRectangle => Style {
                filled: true,
                ..self.style
            },
            _ => self.style,
        }
    }

    fn begin_text_edit(&mut self, id: AnnotationId) -> EditorEvent {
        let Some(Annotation {
            shape: Shape::Text { origin, text, wrap },
            style,
            ..
        }) = self.doc.get(id).cloned()
        else {
            return EditorEvent::None;
        };
        self.selection = Some(id);
        self.style = style;
        self.editing = Some(id);
        let wrap_width = wrap.unwrap_or_else(|| self.column(origin, &style));
        EditorEvent::BeginTextEdit(TextEditRequest {
            id: Some(id),
            origin,
            text,
            style,
            wrap_width,
        })
    }

    fn is_text(&self, id: AnnotationId) -> bool {
        self.doc
            .get(id)
            .is_some_and(|a| matches!(a.shape, Shape::Text { .. }))
    }

    /// The front-most annotation under `p`; else the selected rect-based
    /// shape when `p` is inside it, so an outlined shape, whose edges
    /// resize, is moved by its middle.
    fn hit(&self, p: Point, zoom: f32) -> Option<AnnotationId> {
        self.drawn_at(p, zoom).map(|a| a.id).or_else(|| {
            let a = self.selection.and_then(|id| self.doc.get(id))?;
            let r = a.shape.rect()?.normalised();
            (p.x >= r.x && p.x <= r.right() && p.y >= r.y && p.y <= r.bottom()).then_some(a.id)
        })
    }

    /// The topmost annotation drawn at `p`.
    fn drawn_at(&self, p: Point, zoom: f32) -> Option<&Annotation> {
        let tolerance = HIT_TOLERANCE_POINTS / zoom;
        self.doc
            .annotations
            .iter()
            .rev()
            .filter(|a| !a.shape.is_degenerate() && Some(a.id) != self.editing)
            .find(|a| hit::hits(a, self.bounds(a), p, self.doc.scale, tolerance))
    }

    /// Whether the tool in use picks up what is at `p` instead of drawing.
    fn picks_up(&self, p: Point, zoom: f32) -> bool {
        match self.tool {
            Tool::Select | Tool::Text | Tool::Crop => return false,
            Tool::Pencil | Tool::Highlighter if self.draws_over => return false,
            _ => {}
        }
        let selected = self.selection.and_then(|id| self.doc.get(id));
        if selected.is_some_and(|a| self.is_picked_up(&a.shape))
            && self.selected_handle_at(p, zoom).is_some()
        {
            return true;
        }
        self.drawn_at(p, zoom)
            .is_some_and(|a| self.is_picked_up(&a.shape))
    }

    /// Redactions and spotlights go over whatever is there, so their tools
    /// pick up their own kind only. The other tools draw on added
    /// screenshots and on what a spotlight shows.
    fn is_picked_up(&self, shape: &Shape) -> bool {
        match self.tool {
            Tool::Redaction => shape.is_redaction(),
            Tool::Spotlight => matches!(shape, Shape::Spotlight { .. }),
            _ => !matches!(shape, Shape::Image { .. } | Shape::Spotlight { .. }),
        }
    }

    /// Back to the drawing tool's own style, after something it picked up.
    fn resume_tool_style(&mut self) {
        if let Some(style) = self.tool_style.take() {
            self.style = style;
        }
    }

    fn selected_handle_at(&self, p: Point, zoom: f32) -> Option<Handle> {
        let a = self.selection.and_then(|id| self.doc.get(id))?;
        shape_handle_at(&a.shape, p, zoom)
    }

    fn bounds(&self, a: &Annotation) -> Rect {
        shape_bounds(
            &a.shape,
            &a.style,
            self.doc.scale,
            self.text_sizes.get(&a.id).copied(),
            self.doc.label_chars(a.id),
        )
    }

    pub(crate) fn chrome(&self) -> Chrome {
        if self.tool == Tool::Crop {
            return Chrome {
                outline: None,
                handles: Vec::new(),
                crop: self.crop_draft.map(|d| d.normalised()),
            };
        }
        let Some(a) = self
            .selection
            .filter(|id| Some(*id) != self.editing)
            .and_then(|id| self.doc.get(id))
        else {
            return Chrome::default();
        };
        if !matches!(
            self.gesture,
            Gesture::Idle | Gesture::Move { .. } | Gesture::Resize { .. }
        ) {
            return Chrome::default();
        }
        Chrome {
            outline: Some(
                a.shape
                    .rect()
                    .map(|r| r.normalised())
                    .unwrap_or_else(|| self.bounds(a)),
            ),
            handles: shape_handles(&a.shape)
                .into_iter()
                .map(|(_, p)| p)
                .collect(),
            crop: None,
        }
    }

    /// Records the document as an undo step and refreshes measured text.
    fn commit(&mut self) {
        self.history.commit(&self.doc);
        self.measure_texts();
    }

    fn restore(&mut self, doc: Document) -> EditorEvent {
        self.adjusting = false;
        self.doc = doc;
        self.sync_orientation();
        self.editing = None;
        if self.selection.is_some_and(|id| self.doc.get(id).is_none()) {
            self.selection = None;
        }
        if self.tool == Tool::Crop {
            self.crop_draft = Some(self.applied_crop_or_image());
            self.crop_start = self.crop_draft;
        }
        self.measure_texts();
        EditorEvent::Changed
    }

    fn image_rect(&self) -> Rect {
        Rect::new(0.0, 0.0, self.width as f32, self.height as f32)
    }

    /// Turns or flips the document, the crop frame and the capture, as one
    /// undo step.
    fn reorient(&mut self, turn: orient::Turn) -> EditorEvent {
        self.abandon_gesture();
        let size = self.capture_size();
        self.turn_document(turn);
        if self.tool == Tool::Crop {
            self.crop_draft = self.crop_draft.map(|d| orient::rect(turn, size, d));
            self.crop_before = self.crop_before.map(|d| orient::rect(turn, size, d));
        }
        self.sync_orientation();
        self.commit();
        EditorEvent::Changed
    }

    /// Moves every annotation and the canvas with `turn` and records the
    /// new orientation and size in the document. `base` follows in
    /// `sync_orientation`.
    fn turn_document(&mut self, turn: orient::Turn) {
        let size = self.doc.image_size;
        let centers: HashMap<AnnotationId, Point> = self
            .doc
            .annotations
            .iter()
            .filter(|a| matches!(a.shape, Shape::Text { .. }))
            .map(|a| (a.id, self.bounds(a).center()))
            .collect();
        for a in &mut self.doc.annotations {
            orient::shape(turn, size, &mut a.shape, centers.get(&a.id).copied());
        }
        let st = &mut self.doc.stage;
        st.canvas = st.canvas.map(|c| orient::rect(turn, size, c));
        st.capture_clip = st.capture_clip.map(|c| orient::rect(turn, size, c));
        (st.quarter_turns, st.flipped) = orient::compose(st.quarter_turns, st.flipped, turn);
        self.doc.image_size = orient::turned_size(turn, size);
    }

    /// Makes `base` the capture in the document's orientation.
    fn sync_orientation(&mut self) {
        let want = (self.doc.stage.quarter_turns % 4, self.doc.stage.flipped);
        if want == self.orientation {
            return;
        }
        let (decoded, w, h) = match self.decoded.take() {
            Some(d) => d,
            None => (std::mem::take(&mut self.base), self.width, self.height),
        };
        if want == (0, false) {
            (self.base, self.width, self.height) = (decoded, w, h);
        } else {
            (self.base, self.width, self.height) = orient::pixels(&decoded, w, h, want.0, want.1);
            self.decoded = Some((decoded, w, h));
        }
        self.orientation = want;
        self.stage_image = None;
    }

    /// The oriented capture's size.
    fn capture_size(&self) -> Size {
        Size::new(self.width as f32, self.height as f32)
    }

    /// The stage as exported, with what drawing it needs.
    fn exported_stage(&self) -> ShownStage {
        self.shown(self.doc.stage.clone())
    }

    /// The stage the view shows. A stage cut from the capture shows the
    /// whole capture. Crop mode shows the capture itself, without the
    /// background, and its frame reaches as far as the crop frame does:
    /// the view fills the reach past the capture with the canvas fill, so
    /// nothing is drawn again while the crop frame moves. What a clip
    /// hides shows there in the canvas fill, as the result will show it
    /// (`crop_clip`).
    fn displayed_stage(&self) -> ShownStage {
        let image = self.image_rect();
        if self.tool == Tool::Crop {
            let mut stage = self.doc.stage.clone();
            stage.background = None;
            stage.canvas = None;
            let mut shown = self.shown(stage);
            // The view's base is the capture, clipped or not.
            shown.cut = true;
            shown.g.frame = self
                .crop_draft
                .map_or(image, |d| image.union(crop::whole_pixels(d)));
            return shown;
        }
        let mut shown = self.shown(self.doc.stage.clone());
        if shown.cut {
            shown.g.frame = image;
        }
        shown
    }

    fn shown(&self, stage: Stage) -> ShownStage {
        let capture = self.capture_size();
        // Redactions as committed: the stage does not change during a drag.
        let hidden = redaction_rects(self.history.current());
        let measures = if stage.background.is_some() {
            self.measures_for(&stage, &hidden)
        } else {
            Measures::default()
        };
        let g = stage.geometry(capture, self.doc.scale, measures.content);
        let extras = Extras {
            edge: measures.edge,
            hidden: &hidden,
            images: Some(&self.images),
            scale: self.doc.scale,
        };
        let key = stage_key(&stage, &g, capture, &extras);
        let cut = stage.is_cut_from_capture(capture);
        ShownStage {
            stage,
            g,
            measures,
            hidden,
            key,
            cut,
        }
    }

    /// The capture's measures for `stage`, cached: the content box is read
    /// only for auto-balance.
    fn measures_for(&self, stage: &Stage, hidden: &[Rect]) -> Measures {
        let content = stage.background.as_ref().is_some_and(|b| b.auto_balance);
        let g = stage.geometry(self.capture_size(), self.doc.scale, None);
        let (canvas, shown) = (g.canvas, stage.shown_capture(&g).unwrap_or_default());
        let key = measures_key(
            self.orientation,
            canvas,
            shown,
            stage.canvas_fill,
            hidden,
            content,
        );
        if let Some((k, m)) = *self.measures.borrow()
            && k == key
        {
            return m;
        }
        let base = Image {
            data: &self.base,
            width: self.width,
            height: self.height,
        };
        let m = crate::content_bounds::measure_shown(
            &base,
            canvas,
            shown,
            stage.canvas_fill,
            hidden,
            content,
        );
        *self.measures.borrow_mut() = Some((key, m));
        m
    }

    /// `measures_for` the document's stage, with or without the content box.
    fn measure(&mut self, content: bool) -> Measures {
        let mut stage = self.doc.stage.clone();
        let b = stage.background.get_or_insert_with(Background::default);
        b.auto_balance = content;
        let hidden = redaction_rects(self.history.current());
        self.measures_for(&stage, &hidden)
    }

    /// In crop mode, the part of the capture the clip lets show, when it
    /// hides some: crop mode then draws the rest in the canvas fill.
    fn crop_clip(&self) -> Option<Rect> {
        if self.tool != Tool::Crop || self.doc.stage.capture_clip.is_none() {
            return None;
        }
        let capture = self.capture_size();
        let clip = self.doc.stage.clip_rect(capture);
        (clip != Rect::new(0.0, 0.0, capture.w, capture.h)).then_some(clip)
    }

    /// The oriented capture with the pixels outside `clip` (whole pixels)
    /// in the canvas fill, premultiplied; made again only when the clip,
    /// the fill or the orientation changes.
    fn clipped_base(&mut self, clip: Rect) -> &[u8] {
        let fill = self.doc.stage.canvas_fill;
        let fresh = self
            .clipped_base
            .as_ref()
            .is_some_and(|c| c.clip == clip && c.fill == fill && c.orientation == self.orientation);
        if !fresh {
            let a = u16::from(fill.a);
            let pm = |c: u8| ((u16::from(c) * a + 127) / 255) as u8;
            let px = [pm(fill.r), pm(fill.g), pm(fill.b), fill.a];
            let (x0, y0) = (clip.x as usize, clip.y as usize);
            let (x1, y1) = (clip.right() as usize, clip.bottom() as usize);
            let w = self.width as usize;
            let mut data = self.base.clone();
            for (y, row) in data.chunks_exact_mut(w * 4).enumerate() {
                for (x, p) in row.chunks_exact_mut(4).enumerate() {
                    if x < x0 || x >= x1 || y < y0 || y >= y1 {
                        p.copy_from_slice(&px);
                    }
                }
            }
            self.clipped_base = Some(ClippedBase {
                clip,
                fill,
                orientation: self.orientation,
                data,
            });
        }
        &self.clipped_base.as_ref().expect("made above").data
    }

    /// Draws the shown stage unless the last drawn stage is it.
    fn ensure_stage_image(&mut self, shown: &ShownStage) {
        if self
            .stage_image
            .as_ref()
            .is_some_and(|i| i.key == shown.key)
        {
            return;
        }
        let g = shown.g;
        let (w, h) = (g.frame.w as u32, g.frame.h as u32);
        let mut data = vec![0u8; w as usize * h as usize * 4];
        let base = Image {
            data: &self.base,
            width: self.width,
            height: self.height,
        };
        let extras = Extras {
            edge: shown.measures.edge,
            hidden: &shown.hidden,
            images: Some(&self.images),
            scale: self.doc.scale,
        };
        crate::render::stage::draw(&base, &shown.stage, &g, &extras, &mut data);
        self.stage_image = Some(StageImage {
            key: shown.key,
            data,
            width: w,
            height: h,
        });
    }

    /// Where a crop frame starts: the applied canvas, else the whole image.
    fn applied_crop_or_image(&self) -> Rect {
        let image = self.image_rect();
        self.doc
            .stage
            .canvas
            .filter(|c| c.is_finite())
            .and_then(|c| c.normalised().intersect(self.crop_limit()))
            .filter(|c| c.intersect(image).is_some())
            .map(crop::whole_pixels)
            .unwrap_or(image)
    }

    /// How far the crop frame reaches: the capture's own size again on
    /// every side, at most `MAX_FRAME_SIDE` a side about its centre.
    fn crop_limit(&self) -> Rect {
        let axis = |len: f32| {
            let reach = (3.0 * len).min(MAX_FRAME_SIDE).max(len);
            (((len - reach) / 2.0).floor(), reach)
        };
        let (x, w) = axis(self.width as f32);
        let (y, h) = axis(self.height as f32);
        Rect::new(x, y, w, h)
    }

    /// `r` moved, the least needed, to keep some of the capture, then
    /// inside the crop limit.
    fn on_capture(&self, r: Rect) -> Rect {
        let image = self.image_rect();
        if r.intersect(image).is_some_and(|i| i.w >= 1.0 && i.h >= 1.0) {
            return r;
        }
        crop::move_inside(crop::move_inside(r, image), self.crop_limit())
    }

    /// With automatic expansion on, grows the canvas to contain annotation
    /// `id`, within the frame cap. Recorded with the change that caused it.
    /// Never uncovers capture pixels a crop left out: only sides at or past
    /// the capture's edge grow.
    fn expand_for(&mut self, id: AnnotationId) {
        if !self.auto_expand {
            return;
        }
        let Some(b) = self
            .doc
            .get(id)
            .map(|a| self.bounds(a))
            .filter(|b| b.is_finite())
        else {
            return;
        };
        let capture = self.capture_size();
        let canvas = self
            .doc
            .stage
            .geometry(capture, self.doc.scale, None)
            .canvas;
        // Within the reach a stored document may have, so it opens again.
        let reach = crate::document::limits::reach(capture);
        let room = Rect::new(
            reach.start().ceil(),
            reach.start().ceil(),
            (reach.end() - reach.start()).floor(),
            (reach.end() - reach.start()).floor(),
        );
        // A side cropped inside the capture stays: growing it would bring
        // back pixels the crop removed.
        let Some(grown) = grown_to_contain(canvas, b, self.image_rect()).intersect(room) else {
            return;
        };
        if grown != canvas {
            self.doc.stage.canvas = (grown != self.image_rect()).then_some(grown);
        }
    }

    /// Width over height for the crop frame; None in Freeform.
    fn crop_ratio(&self) -> Option<f32> {
        self.crop_aspect
            .ratio(Size::new(self.width as f32, self.height as f32))
    }

    /// What crop edges snap to: the image's edges and centre lines and
    /// every annotation's bounds.
    fn crop_guides(&self) -> snap::Guides {
        snap::Guides::new(
            self.image_rect(),
            self.doc.annotations.iter().map(|a| self.bounds(a)),
        )
    }

    /// Snapping for a drag step: on unless turned off or Command is held.
    /// The reach is `SNAP_POINTS` on screen.
    fn snapping<'a>(
        &self,
        guides: &'a snap::Guides,
        m: Modifiers,
        zoom: f32,
    ) -> crop::Snapping<'a> {
        (self.crop_snapping && !m.command).then_some((guides, SNAP_POINTS / sane_zoom(zoom)))
    }

    fn measure_texts(&mut self) {
        let scale = self.doc.scale;
        let mut sizes = HashMap::new();
        for a in &self.doc.annotations {
            if let Shape::Text { text, wrap, .. } = &a.shape {
                let size = a.style.font_size * scale;
                sizes.insert(
                    a.id,
                    self.renderer
                        .measure_in(text, size, a.style.text_style.face(), *wrap),
                );
            }
        }
        self.text_sizes = sizes;
    }

    /// Drops an unfinished gesture, restoring the last committed document.
    fn abandon_gesture(&mut self) {
        match std::mem::replace(&mut self.gesture, Gesture::Idle) {
            Gesture::Idle => {}
            Gesture::Draft { .. } | Gesture::Move { .. } | Gesture::Resize { .. } => {
                let editing = self.editing;
                self.doc = self.history.current().clone();
                self.sync_orientation();
                self.editing = editing;
                if self.selection.is_some_and(|id| self.doc.get(id).is_none()) {
                    self.selection = None;
                }
            }
            Gesture::CropNew { .. } | Gesture::CropResize { .. } | Gesture::CropMove { .. } => {
                self.crop_draft = self.crop_before
            }
        }
    }
}

/// An image object's id and pixels: a plain id, premultiplied RGBA8 that
/// matches the size, at most `MAX_IMAGE_OBJECT_SIDE` a side.
fn check_image(id: &str, rgba: &[u8], width: u32, height: u32) -> Result<(), EditorError> {
    if width > MAX_IMAGE_OBJECT_SIDE || height > MAX_IMAGE_OBJECT_SIDE {
        return Err(EditorError::ImageTooLarge);
    }
    let expected = width as usize * height as usize * 4;
    if !crate::stage::is_valid_image_id(id) || width == 0 || height == 0 || rgba.len() != expected {
        return Err(EditorError::InvalidImage);
    }
    Ok(())
}

/// An image's size and a hash of its pixels: enough to tell it from a
/// changed one after its pixels were let go.
type ImagePrint = (u32, u32, u64);

fn image_print(rgba: &[u8], width: u32, height: u32) -> ImagePrint {
    use std::hash::Hasher;
    let mut h = std::collections::hash_map::DefaultHasher::new();
    h.write(rgba);
    (width, height, h.finish())
}

fn sane_zoom(zoom: f32) -> f32 {
    if zoom.is_finite() && zoom > 0.0 {
        zoom
    } else {
        1.0
    }
}

/// `canvas` grown on whole pixels toward `b` until it contains it, each
/// side at most `MAX_FRAME_SIDE`: where there is not room for all, each
/// direction gets its share. Only the sides at or past `capture`'s edge
/// grow, so what is added is canvas fill, never capture pixels a crop left
/// out; a side cropped inside the capture stays where it is.
fn grown_to_contain(canvas: Rect, b: Rect, capture: Rect) -> Rect {
    let axis = |c0: f32, c1: f32, b0: f32, b1: f32, i0: f32, i1: f32| {
        let before = if c0 <= i0 {
            (c0 - b0.floor()).max(0.0)
        } else {
            0.0
        };
        let after = if c1 >= i1 {
            (b1.ceil() - c1).max(0.0)
        } else {
            0.0
        };
        let room = (MAX_FRAME_SIDE - (c1 - c0)).max(0.0);
        let (before, after) = if before + after <= room {
            (before, after)
        } else {
            let first = (before * room / (before + after)).floor();
            (first, (room - first).min(after))
        };
        (c0 - before, c1 + after)
    };
    let (x0, x1) = axis(
        canvas.x,
        canvas.right(),
        b.x,
        b.right(),
        capture.x,
        capture.right(),
    );
    let (y0, y1) = axis(
        canvas.y,
        canvas.bottom(),
        b.y,
        b.bottom(),
        capture.y,
        capture.bottom(),
    );
    Rect::new(x0, y0, x1 - x0, y1 - y0)
}

/// Gives a counter the size that goes with `width` when that is a change of
/// its stroke width.
fn size_counter(a: &mut Annotation, width: f32) {
    if a.style.stroke_width != width
        && let Shape::Counter { size, .. } = &mut a.shape
    {
        *size = Some(counter_size(width));
    }
}

/// `current` with every field that differs between `from` and `to` taken
/// from `to`.
fn restyle(current: Style, from: Style, to: Style) -> Style {
    fn pick<T: PartialEq>(current: T, from: T, to: T) -> T {
        if from != to { to } else { current }
    }
    Style {
        color: pick(current.color, from.color, to.color),
        stroke_width: pick(current.stroke_width, from.stroke_width, to.stroke_width),
        filled: pick(current.filled, from.filled, to.filled),
        text_style: pick(current.text_style, from.text_style, to.text_style),
        font_size: pick(current.font_size, from.font_size, to.font_size),
        arrow_style: pick(current.arrow_style, from.arrow_style, to.arrow_style),
        counter_style: pick(current.counter_style, from.counter_style, to.counter_style),
        effect_strength: pick(
            current.effect_strength,
            from.effect_strength,
            to.effect_strength,
        ),
    }
}

/// `to` with each number that differs from `from` brought into range: a
/// width or font size to the nearest table entry, a strength to 0...1.
/// Unchanged numbers stay as they are, so a pasted text's 22.5-point size
/// survives a colour change.
fn settle(from: Style, mut to: Style) -> Style {
    // `!=` is also true for NaN, so a NaN is always settled.
    if to.stroke_width != from.stroke_width {
        to.stroke_width = nearest_in(&STROKE_WIDTHS, to.stroke_width, DEFAULT_STROKE_WIDTH);
    }
    if to.font_size != from.font_size {
        to.font_size = nearest_in(&FONT_SIZES, to.font_size, DEFAULT_FONT_SIZE);
    }
    if to.effect_strength != from.effect_strength {
        to.effect_strength = if to.effect_strength.is_nan() {
            0.0
        } else {
            to.effect_strength.clamp(0.0, 1.0)
        };
    }
    to
}

#[cfg(test)]
mod tests;
