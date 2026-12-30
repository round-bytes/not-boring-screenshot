//! The CPU renderer. Draws a document's annotations as a transparent
//! overlay for one viewport, straight into a buffer the caller owns.
//!
//! Every pixel buffer is RGBA8, premultiplied, row-major, without padding.

pub(crate) mod chrome;
mod composite;
mod effects;
pub(crate) mod gradients;
pub(crate) mod objects;
mod shapes;
mod spotlight;
pub(crate) mod stage;
mod text;

pub use gradients::gradient_swatch;
pub use objects::ObjectImages;
pub use stage::{ImageStore, MAX_BACKGROUND_IMAGE_SIDE, MAX_BACKGROUND_IMAGES};
pub use text::{DEFAULT_FONT_FAMILY, default_font_data};

use std::hash::{DefaultHasher, Hash, Hasher};

use tiny_skia::{FillRule, IntRect, PathBuilder, PixmapMut, Transform};

use crate::document::{Annotation, AnnotationId, Document, Shape, TextFace, shape_bounds};
use crate::geometry::{Rect, Size};
use effects::{BlurPreview, EffectCache, Key, PreviewKey};
use text::TextEngine;

/// A borrowed base image: premultiplied RGBA8.
#[derive(Clone, Copy, Debug)]
pub struct Image<'a> {
    pub data: &'a [u8],
    pub width: u32,
    pub height: u32,
}

/// Which part of the image to draw (`source`, in image pixels) and the size
/// of the output buffer it is scaled to.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Viewport {
    pub source: Rect,
    pub out_width: u32,
    pub out_height: u32,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum RenderError {
    BufferSizeMismatch { expected: usize, actual: usize },
    EmptyViewport,
}

impl std::fmt::Display for RenderError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            RenderError::BufferSizeMismatch { expected, actual } => {
                write!(f, "buffer holds {actual} bytes, expected {expected}")
            }
            RenderError::EmptyViewport => write!(f, "the viewport is empty"),
        }
    }
}

impl std::error::Error for RenderError {}

/// Where text falls back to for characters the bundled font lacks.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum FontFallback {
    /// Bundled Inter only; missing glyphs draw Inter's `.notdef` box.
    BundledOnly,
    /// Also the operating system's fonts, loaded on first need.
    System,
}

/// Session-wide drawing choices. The overlay and the final render both use
/// them, so an export matches what is seen.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub struct RenderOptions {
    /// A soft drop shadow under vector shapes, text and counters.
    /// Redactions and the highlighter never have one.
    pub object_shadow: bool,
    /// Pencil strokes as a smooth curve through their points; off, straight
    /// segments through the points as drawn.
    pub smooth_pencil: bool,
}

impl Default for RenderOptions {
    fn default() -> Self {
        RenderOptions {
            object_shadow: true,
            smooth_pencil: true,
        }
    }
}

/// The soft shadow under every vector shape, text and counter, in points.
pub(crate) const SHADOW_ALPHA: f32 = 0.25;
pub(crate) const SHADOW_OFFSET_Y: f32 = 1.0;
pub(crate) const SHADOW_BLUR_RADIUS: f32 = 2.0;

/// The mapping from image pixels to output pixels for one render.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Frame {
    pub transform: Transform,
    /// Output pixels per image pixel (the mean of x and y).
    pub zoom: f32,
    /// The document's points-to-pixels scale.
    pub scale: f32,
    pub out_width: u32,
    pub out_height: u32,
}

impl Frame {
    pub(crate) fn new(viewport: &Viewport, scale: f32) -> Self {
        let s = viewport.source;
        let zx = viewport.out_width as f32 / s.w;
        let zy = viewport.out_height as f32 / s.h;
        Frame {
            transform: Transform::from_row(zx, 0.0, 0.0, zy, -s.x * zx, -s.y * zy),
            zoom: (zx + zy) / 2.0,
            scale,
            out_width: viewport.out_width,
            out_height: viewport.out_height,
        }
    }

    /// An image-pixel rectangle in output pixels.
    pub fn device_rect(&self, r: Rect) -> Rect {
        let t = self.transform;
        Rect::new(r.x * t.sx + t.tx, r.y * t.sy + t.ty, r.w * t.sx, r.h * t.sy).normalised()
    }

    /// Points to output pixels.
    pub fn points(&self, pt: f32) -> f32 {
        pt * self.scale * self.zoom
    }
}

/// Overlay options the editor uses; the defaults are what a saved document
/// looks like.
#[derive(Clone, Copy, Debug)]
pub(crate) struct OverlayOptions {
    /// Dim the area outside `doc.stage.canvas`. Off while the crop tool is active.
    pub dim_crop: bool,
    /// An annotation not to draw (text being edited in place).
    pub hidden: Option<AnnotationId>,
    /// The annotation a pointer gesture is drawing, moving or resizing. A
    /// blur in that state is drawn from a reduced-resolution preview, so
    /// each drag step costs a fill instead of a full-resolution blur.
    pub live: Option<AnnotationId>,
}

impl Default for OverlayOptions {
    fn default() -> Self {
        OverlayOptions {
            dim_crop: true,
            hidden: None,
            live: None,
        }
    }
}

/// Black at this alpha covers the area outside an applied crop.
pub(crate) const CROP_DIM_ALPHA: u8 = 128;

/// Owns what rendering needs between frames: fonts, cached effects and the
/// render options.
pub struct Renderer {
    text: TextEngine,
    effects: EffectCache,
    /// The blurred under-layer of the blur being dragged, if any.
    preview: Option<BlurPreview>,
    options: RenderOptions,
    /// Identifies the base the cached effects were computed over (see
    /// `use_base`).
    base_key: Option<u64>,
    /// Image objects' pixels.
    objects: ObjectImages,
}

/// What drawing a document's stage needs besides the document and the
/// capture; what is not given is worked out from them.
#[derive(Clone, Copy, Default)]
pub(crate) struct StageInputs<'a> {
    /// The capture's edge colour and content box.
    pub measures: Option<crate::content_bounds::Measures>,
    /// The redactions' areas, oriented-capture pixels.
    pub hidden: Option<&'a [Rect]>,
    pub images: Option<&'a ImageStore>,
    /// The stage image already drawn for this document's stage, frame size.
    pub drawn: Option<Image<'a>>,
}

impl Renderer {
    /// System fonts, when allowed, are loaded lazily on the first text that
    /// needs them. The options start at their defaults.
    pub fn new(fallback: FontFallback) -> Self {
        Renderer {
            text: TextEngine::new(fallback),
            effects: EffectCache::default(),
            preview: None,
            options: RenderOptions::default(),
            base_key: None,
            objects: ObjectImages::default(),
        }
    }

    /// The pixels image objects are drawn from.
    pub fn objects(&self) -> &ObjectImages {
        &self.objects
    }

    pub fn objects_mut(&mut self) -> &mut ObjectImages {
        &mut self.objects
    }

    /// Effects are cached over one base image; a base with another `key`
    /// (another stage, another orientation) makes them stale.
    pub(crate) fn use_base(&mut self, key: u64) {
        if self.base_key != Some(key) {
            self.effects = EffectCache::default();
            self.preview = None;
            self.base_key = Some(key);
        }
    }

    /// The options every render uses.
    pub fn options(&self) -> RenderOptions {
        self.options
    }

    /// Applies to every later render. Cached effects that read annotations
    /// drawn differently under the new options are recomputed.
    pub fn set_options(&mut self, options: RenderOptions) {
        self.options = options;
    }

    /// Clears `out` to transparent and draws every annotation that
    /// intersects `viewport.source`.
    pub fn render_overlay(
        &mut self,
        base: &Image,
        doc: &Document,
        viewport: &Viewport,
        out: &mut [u8],
    ) -> Result<(), RenderError> {
        self.render_overlay_with(base, doc, viewport, out, OverlayOptions::default())
            .map(|_| ())
    }

    /// Like `render_overlay`; returns the output pixmap's frame for drawing
    /// editor chrome on top.
    pub(crate) fn render_overlay_with(
        &mut self,
        base: &Image,
        doc: &Document,
        viewport: &Viewport,
        out: &mut [u8],
        options: OverlayOptions,
    ) -> Result<(), RenderError> {
        let mut pixmap = prepare(base, viewport, out)?;
        let frame = Frame::new(viewport, doc.scale);
        self.effects.retain(doc);
        if options.live.is_none() {
            self.preview = None;
        }
        for index in 0..doc.annotations.len() {
            let a = &doc.annotations[index];
            if options.live == Some(a.id)
                && matches!(a.shape, Shape::Blur { seed: None, .. })
                && options.hidden != Some(a.id)
            {
                self.draw_live_blur(
                    &mut pixmap,
                    &frame,
                    base,
                    doc,
                    index,
                    viewport.source,
                    options.hidden,
                );
            } else {
                self.draw_annotation(
                    &mut pixmap,
                    &frame,
                    base,
                    doc,
                    index,
                    viewport.source,
                    options.hidden,
                );
            }
        }
        if options.dim_crop
            && let Some(crop) = doc.stage.canvas
        {
            dim_outside(&mut pixmap, &frame, viewport.source, crop, CROP_DIM_ALPHA);
        }
        Ok(())
    }

    /// The full-resolution flattened result: the stage under the
    /// annotations, scaled by the stage's output scale. `base` is the
    /// oriented capture. `out` must hold `final_size` pixels. A stage
    /// without a background whose canvas lies inside the capture is cut from
    /// it exactly as a crop always was.
    pub fn render_final(
        &mut self,
        base: &Image,
        doc: &Document,
        out: &mut [u8],
    ) -> Result<(), RenderError> {
        self.render_final_with(base, doc, StageInputs::default(), out)
    }

    pub(crate) fn render_final_with(
        &mut self,
        base: &Image,
        doc: &Document,
        inputs: StageInputs,
        out: &mut [u8],
    ) -> Result<(), RenderError> {
        let base_expected = base.width as usize * base.height as usize * 4;
        if base.data.len() != base_expected {
            return Err(RenderError::BufferSizeMismatch {
                expected: base_expected,
                actual: base.data.len(),
            });
        }
        let capture = Size::new(base.width as f32, base.height as f32);
        let own_hidden;
        let hidden = match inputs.hidden {
            Some(h) => h,
            None => {
                own_hidden = redaction_rects(doc);
                &own_hidden
            }
        };
        let measures = inputs
            .measures
            .unwrap_or_else(|| stage::measures(base, &doc.stage, doc.scale, hidden));
        let g = doc.stage.geometry(capture, doc.scale, measures.content);
        let extras = stage::Extras {
            edge: measures.edge,
            hidden,
            images: inputs.images,
            scale: doc.scale,
        };
        let (w, h) = stage::scaled_size(g.frame, doc.stage.output_scale);
        let expected = w as usize * h as usize * 4;
        if out.len() != expected {
            return Err(RenderError::BufferSizeMismatch {
                expected,
                actual: out.len(),
            });
        }
        let (fw, fh) = (g.frame.w as u32, g.frame.h as u32);
        if fw == 0 || fh == 0 {
            return Err(RenderError::EmptyViewport);
        }
        let mut full = Vec::new();
        let scaled = (w, h) != (fw, fh);
        if scaled {
            full = vec![0u8; fw as usize * fh as usize * 4];
        }
        let target: &mut [u8] = if scaled { &mut full } else { out };
        self.use_base(stage::stage_key(&doc.stage, &g, capture, &extras));
        if doc.stage.is_cut_from_capture(capture) {
            self.render_region(base, doc, g.frame, target)?;
        } else {
            let drawn: Vec<u8>;
            let stage_image = match inputs.drawn.filter(|d| (d.width, d.height) == (fw, fh)) {
                Some(image) => image,
                None => {
                    let mut pixels = vec![0u8; fw as usize * fh as usize * 4];
                    stage::draw(base, &doc.stage, &g, &extras, &mut pixels);
                    drawn = pixels;
                    Image {
                        data: &drawn,
                        width: fw,
                        height: fh,
                    }
                }
            };
            let staged = stage::staged_document(doc, g.frame);
            self.render_region(
                &stage_image,
                &staged,
                Rect::new(0.0, 0.0, fw as f32, fh as f32),
                target,
            )?;
        }
        if scaled {
            stage::downscale(&full, fw, fh, out, w, h);
        }
        Ok(())
    }

    /// The base pixels of `region` (whole pixels inside the base) with every
    /// annotation over them; annotations outside it are clipped by the
    /// output's bounds.
    fn render_region(
        &mut self,
        base: &Image,
        doc: &Document,
        region: Rect,
        out: &mut [u8],
    ) -> Result<(), RenderError> {
        let (w, h) = (region.w as u32, region.h as u32);
        let stride = base.width as usize * 4;
        let row = w as usize * 4;
        for y in 0..h as usize {
            let start = (region.y as usize + y) * stride + region.x as usize * 4;
            out[y * row..(y + 1) * row].copy_from_slice(&base.data[start..start + row]);
        }
        let viewport = Viewport {
            source: region,
            out_width: w,
            out_height: h,
        };
        let mut pixmap = PixmapMut::from_bytes(out, w, h).ok_or(RenderError::EmptyViewport)?;
        let frame = Frame::new(&viewport, doc.scale);
        self.effects.retain(doc);
        for index in 0..doc.annotations.len() {
            self.draw_annotation(&mut pixmap, &frame, base, doc, index, region, None);
        }
        Ok(())
    }

    /// The size of `render_final`'s output: the stage's frame times its
    /// output scale. Without a background and with the canvas inside the
    /// capture, that is the canvas rounded outward, as a crop always was; a
    /// canvas wholly outside the capture is ignored. Auto-balance is not
    /// counted: it needs the pixels (see `EditorSession::final_size`).
    pub fn final_size(doc: &Document) -> (u32, u32) {
        let capture = Size::new(
            doc.image_size.w.max(0.0).round(),
            doc.image_size.h.max(0.0).round(),
        );
        let g = doc.stage.geometry(capture, doc.scale, None);
        stage::scaled_size(g.frame, doc.stage.output_scale)
    }

    /// The size of a text block (no box padding), in pixels.
    pub fn measure_text(&mut self, text: &str, font_size_px: f32) -> Size {
        self.measure_in(text, font_size_px, TextFace::Standard, None)
    }

    /// `measure_text` in a text style's font, wrapped to `wrap` pixels.
    pub(crate) fn measure_in(
        &mut self,
        text: &str,
        font_size_px: f32,
        face: TextFace,
        wrap: Option<f32>,
    ) -> Size {
        if text.is_empty() {
            let line = font_size_px.max(0.0) * crate::document::metrics::LINE_HEIGHT;
            return Size::new(0.0, line);
        }
        self.text.layout(text, font_size_px, face, wrap).size
    }

    /// Bounds in image pixels, text measured; None when not drawable.
    fn annotation_bounds(
        &mut self,
        doc: &Document,
        a: &Annotation,
    ) -> Option<(Rect, Option<std::sync::Arc<text::TextLayout>>)> {
        if a.shape.is_degenerate() {
            return None;
        }
        let layout = match &a.shape {
            Shape::Text { text, wrap, .. } => Some(self.text.layout(
                text,
                a.style.font_size * doc.scale,
                a.style.text_style.face(),
                *wrap,
            )),
            _ => None,
        };
        let bounds = shape_bounds(
            &a.shape,
            &a.style,
            doc.scale,
            layout.as_ref().map(|l| l.size),
            doc.label_chars(a.id),
        );
        bounds.is_finite().then_some((bounds, layout))
    }

    #[allow(clippy::too_many_arguments)]
    fn draw_annotation(
        &mut self,
        pixmap: &mut PixmapMut,
        frame: &Frame,
        base: &Image,
        doc: &Document,
        index: usize,
        source: Rect,
        hidden: Option<AnnotationId>,
    ) {
        let a = &doc.annotations[index];
        if hidden == Some(a.id) {
            return;
        }
        if let Shape::Spotlight { .. } = a.shape {
            // The one dim layer, at the lowest spotlight, wherever the
            // spotlights are: one outside the view still dims all of it.
            if doc
                .spotlight_layer()
                .is_some_and(|(lowest, _)| lowest == index)
            {
                spotlight::draw_dim(pixmap, frame, doc);
            }
            return;
        }
        let Some((bounds, layout)) = self.annotation_bounds(doc, a) else {
            return;
        };
        // The shadow reaches beyond the shape.
        let margin = (SHADOW_BLUR_RADIUS * 2.0 + SHADOW_OFFSET_Y) * doc.scale;
        if bounds.inset(-margin).intersect(source).is_none() {
            return;
        }
        let options = self.options;
        match &a.shape {
            Shape::Arrow { .. }
            | Shape::Line { .. }
            | Shape::Rectangle { .. }
            | Shape::Ellipse { .. }
            | Shape::Pencil { .. } => {
                shapes::draw_vector(pixmap, frame, a, bounds, options);
            }
            Shape::Text { origin, .. } => {
                if let Some(layout) = &layout {
                    text::draw_text(
                        pixmap,
                        frame,
                        a,
                        *origin,
                        layout,
                        bounds,
                        options.object_shadow,
                    );
                }
            }
            Shape::Counter { center, .. } => {
                let label = doc.counter_label(a.id).unwrap_or_else(|| "1".to_string());
                text::draw_counter(
                    pixmap,
                    frame,
                    &mut self.text,
                    a,
                    *center,
                    &label,
                    bounds,
                    options.object_shadow,
                );
            }
            Shape::Highlighter { .. }
            | Shape::Marker { .. }
            | Shape::Blur { .. }
            | Shape::Pixelate { .. } => {
                self.draw_effect(pixmap, frame, base, doc, index, hidden);
            }
            Shape::BlackOut { rect } => {
                if let Some(region) = effects::snapped_region(*rect, base.width, base.height) {
                    effects::draw_black_out(pixmap, frame, region);
                }
            }
            Shape::Spotlight { .. } => {}
            Shape::Image { image, .. } => {
                // Pixels let go are drawn again once they are supplied.
                if let Some(pixels) = self.objects.get(image) {
                    objects::draw(pixmap, frame, a, pixels, bounds, options.object_shadow);
                }
            }
        }
    }

    /// An effect works on the composite below it: the base plus every lower
    /// annotation, built here for the area it reads and cached.
    fn draw_effect(
        &mut self,
        pixmap: &mut PixmapMut,
        frame: &Frame,
        base: &Image,
        doc: &Document,
        index: usize,
        hidden: Option<AnnotationId>,
    ) {
        let a = &doc.annotations[index];
        let Some(rect) = effects::area(a, doc.scale) else {
            return;
        };
        let Some(region) = effects::snapped_region(rect, base.width, base.height) else {
            return;
        };
        let scale = effects::effect_scale(&a.style, doc.scale);
        let m = effects::read_margin(&a.shape, scale);
        let Some(src_rect) = effects::read_area(region, m, base.width, base.height) else {
            return;
        };
        let key = Key {
            shape: a.shape.clone(),
            color: a.style.color,
            width_bits: a.style.stroke_width.to_bits(),
            scale_bits: scale.to_bits(),
            below: self.below_hash(doc, index, src_rect, hidden),
        };
        if !self.effects.is_fresh(a.id, &key) {
            self.effects.remove(a.id);
            let (w, h) = (src_rect.width(), src_rect.height());
            let stride = base.width as usize * 4;
            let row = w as usize * 4;
            let mut scratch = Vec::with_capacity(row * h as usize);
            for y in 0..h as usize {
                let start = (src_rect.y() as usize + y) * stride + src_rect.x() as usize * 4;
                scratch.extend_from_slice(&base.data[start..start + row]);
            }
            let viewport = Viewport {
                source: Rect::new(src_rect.x() as f32, src_rect.y() as f32, w as f32, h as f32),
                out_width: w,
                out_height: h,
            };
            if let Some(mut below) = PixmapMut::from_bytes(&mut scratch, w, h) {
                let below_frame = Frame::new(&viewport, doc.scale);
                for j in 0..index {
                    self.draw_annotation(
                        &mut below,
                        &below_frame,
                        base,
                        doc,
                        j,
                        viewport.source,
                        hidden,
                    );
                }
            }
            let composite = Image {
                data: &scratch,
                width: w,
                height: h,
            };
            match effects::compute(&composite, src_rect, region, &a.shape, a.style.color, scale) {
                Some(patch) => self.effects.insert(a.id, key, region, patch),
                None => return,
            }
        }
        self.effects.draw(pixmap, frame, a);
    }

    /// A blur that a gesture is drawing, moving or resizing. Its exact patch
    /// is used while it is still fresh; otherwise the region is filled from
    /// a blur of the whole composite beneath it at reduced resolution. That
    /// preview depends only on what lies beneath, not on the rectangle, so
    /// it is computed once per gesture and each step only fills the region.
    /// It obeys the redaction rule like the exact patch: it reads the
    /// composite of the base and the lower annotations, and replaces the
    /// snapped region outright with no anti-aliasing. Exports never use it.
    #[allow(clippy::too_many_arguments)]
    fn draw_live_blur(
        &mut self,
        pixmap: &mut PixmapMut,
        frame: &Frame,
        base: &Image,
        doc: &Document,
        index: usize,
        source: Rect,
        hidden: Option<AnnotationId>,
    ) {
        let a = &doc.annotations[index];
        if a.shape.is_degenerate() {
            return;
        }
        let Some(rect) = a.shape.rect() else { return };
        let Some(region) = effects::snapped_region(rect, base.width, base.height) else {
            return;
        };
        // Off screen, the preview is still built now, so the cost falls on
        // the drag's first step and not on the step that brings it into view.
        let visible = Rect::new(
            region.x() as f32,
            region.y() as f32,
            region.width() as f32,
            region.height() as f32,
        )
        .intersect(source)
        .is_some();
        // The exact patch, when the last full render left one for this very
        // rectangle and what lies beneath (the first frame after a pause).
        let scale = effects::effect_scale(&a.style, doc.scale);
        let m = effects::read_margin(&a.shape, scale);
        if let Some(src_rect) = effects::read_area(region, m, base.width, base.height) {
            let key = Key {
                shape: a.shape.clone(),
                color: a.style.color,
                width_bits: a.style.stroke_width.to_bits(),
                scale_bits: scale.to_bits(),
                below: self.below_hash(doc, index, src_rect, hidden),
            };
            if self.effects.is_fresh(a.id, &key) {
                if visible {
                    self.effects.draw(pixmap, frame, a);
                }
                return;
            }
        }
        let Some(whole) = IntRect::from_xywh(0, 0, base.width, base.height) else {
            return;
        };
        let factor = effects::preview_factor(scale);
        let key = PreviewKey {
            id: a.id,
            scale_bits: scale.to_bits(),
            factor,
            hidden,
            below: self.below_hash(doc, index, whole, hidden),
        };
        if self.preview.as_ref().is_none_or(|p| p.key != key) {
            self.preview = None;
            let Some(mut below) = effects::downsample_base(base, factor) else {
                return;
            };
            let (lw, lh) = (below.width(), below.height());
            let viewport = Viewport {
                source: Rect::new(0.0, 0.0, (lw * factor) as f32, (lh * factor) as f32),
                out_width: lw,
                out_height: lh,
            };
            let below_frame = Frame::new(&viewport, doc.scale);
            {
                let mut below_mut = below.as_mut();
                for j in 0..index {
                    self.draw_annotation(
                        &mut below_mut,
                        &below_frame,
                        base,
                        doc,
                        j,
                        viewport.source,
                        hidden,
                    );
                }
            }
            let Some(blurred) = effects::blur_preview(&below, factor, scale) else {
                return;
            };
            self.preview = Some(BlurPreview {
                key,
                factor,
                pixmap: blurred,
            });
        }
        if let Some(preview) = &self.preview
            && visible
        {
            preview.draw(pixmap, frame, region);
        }
    }

    /// Identifies every lower annotation that can reach `area`, and the
    /// options they are drawn with, so a cached effect is recomputed
    /// whenever what it sampled changes.
    fn below_hash(
        &mut self,
        doc: &Document,
        index: usize,
        area: IntRect,
        hidden: Option<AnnotationId>,
    ) -> u64 {
        let area = Rect::new(
            area.x() as f32,
            area.y() as f32,
            area.width() as f32,
            area.height() as f32,
        );
        let margin = (SHADOW_BLUR_RADIUS * 2.0 + SHADOW_OFFSET_Y) * doc.scale + 2.0;
        let mut hasher = DefaultHasher::new();
        self.options.hash(&mut hasher);
        // A dim beneath covers the whole area, and every spotlight shapes it
        // (its hole, and the strongest sets the opacity), above or not.
        if doc
            .spotlight_layer()
            .is_some_and(|(lowest, _)| lowest < index)
        {
            for a in doc
                .annotations
                .iter()
                .filter(|a| matches!(a.shape, Shape::Spotlight { .. }))
            {
                serde_json::to_string(a)
                    .unwrap_or_default()
                    .hash(&mut hasher);
            }
        }
        for a in &doc.annotations[..index] {
            if hidden == Some(a.id) {
                continue;
            }
            let Some((bounds, _)) = self.annotation_bounds(doc, a) else {
                continue;
            };
            if bounds.inset(-margin).intersect(area).is_none() {
                continue;
            }
            a.id.hash(&mut hasher);
            serde_json::to_string(a)
                .unwrap_or_default()
                .hash(&mut hasher);
            doc.counter_number(a.id).hash(&mut hasher);
            if let Shape::Image { image, .. } = &a.shape {
                self.objects.generation(image).hash(&mut hasher);
            }
        }
        hasher.finish()
    }
}

/// The image areas blur, pixelate and black-out annotations replace, snapped
/// outward to whole pixels and clamped to the image: the editor hides the
/// base image there, so nothing original shows under a redaction.
pub fn redaction_rects(doc: &Document) -> Vec<Rect> {
    let (w, h) = (
        doc.image_size.w.max(0.0).round() as u32,
        doc.image_size.h.max(0.0).round() as u32,
    );
    doc.annotations
        .iter()
        .filter(|a| a.shape.is_redaction() && !a.shape.is_degenerate())
        .filter_map(|a| effects::snapped_region(a.shape.rect()?, w, h))
        .map(|r| {
            Rect::new(
                r.x() as f32,
                r.y() as f32,
                r.width() as f32,
                r.height() as f32,
            )
        })
        .collect()
}

/// Covers everything in `source` outside `crop` with black at `alpha`.
pub(crate) fn dim_outside(
    pixmap: &mut PixmapMut,
    frame: &Frame,
    source: Rect,
    crop: Rect,
    alpha: u8,
) {
    let c = crop.normalised();
    let outer = source.union(c).inset(-2.0);
    let mut pb = PathBuilder::new();
    if let (Some(o), Some(i)) = (
        tiny_skia::Rect::from_xywh(outer.x, outer.y, outer.w, outer.h),
        tiny_skia::Rect::from_xywh(c.x, c.y, c.w, c.h),
    ) {
        pb.push_rect(o);
        pb.push_rect(i);
    }
    let Some(path) = pb.finish() else { return };
    let paint = shapes::paint(crate::document::Color {
        r: 0,
        g: 0,
        b: 0,
        a: alpha,
    });
    pixmap.fill_path(&path, &paint, FillRule::EvenOdd, frame.transform, None);
}

/// Validates the buffers and the viewport, then clears `out` and wraps it.
/// Nothing is written when validation fails.
fn prepare<'a>(
    base: &Image,
    viewport: &Viewport,
    out: &'a mut [u8],
) -> Result<PixmapMut<'a>, RenderError> {
    let expected = viewport.out_width as usize * viewport.out_height as usize * 4;
    if out.len() != expected {
        return Err(RenderError::BufferSizeMismatch {
            expected,
            actual: out.len(),
        });
    }
    let base_expected = base.width as usize * base.height as usize * 4;
    if base.data.len() != base_expected {
        return Err(RenderError::BufferSizeMismatch {
            expected: base_expected,
            actual: base.data.len(),
        });
    }
    let s = viewport.source;
    if viewport.out_width == 0
        || viewport.out_height == 0
        || !s.is_finite()
        || !(s.w > 0.0)
        || !(s.h > 0.0)
    {
        return Err(RenderError::EmptyViewport);
    }
    out.fill(0);
    PixmapMut::from_bytes(out, viewport.out_width, viewport.out_height)
        .ok_or(RenderError::EmptyViewport)
}
