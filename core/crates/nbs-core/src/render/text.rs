//! Text layout with cosmic-text and the bundled Inter font. Glyphs are drawn
//! from their unhinted outlines, so text scales cleanly with the zoom and
//! looks the same in the overlay and the export.

use std::collections::HashMap;
use std::sync::Arc;

use cosmic_text::{
    Attrs, Buffer, CacheKey, CacheKeyFlags, Command, Fallback, Family, FontSystem, Metrics, PlatformFallback, Shaping,
    SwashCache, Weight, fontdb,
};
use tiny_skia::{FillRule, Path, PathBuilder, PixmapMut, Transform};
use unicode_script::Script;

use super::FontFallback;
use super::composite::with_shadow;
use super::shapes::{paint, round_stroke, rounded_rect};
use super::Frame;
use crate::document::{Annotation, Color, TextStyle, metrics};
use crate::geometry::{Point, Rect, Size};

/// The family name the bundled font registers under.
pub const DEFAULT_FONT_FAMILY: &str = "Inter";

static DEFAULT_FONT: &[u8] = include_bytes!("../../../../assets/fonts/Inter-SemiBold.ttf");

/// Inter SemiBold, the bundled font. Native code registers the same bytes
/// for in-place text editing.
pub fn default_font_data() -> &'static [u8] {
    DEFAULT_FONT
}

/// No fallback families: everything comes from the bundled font.
struct NoFallback;

impl Fallback for NoFallback {
    fn common_fallback(&self) -> &[&'static str] {
        &[]
    }
    fn forbidden_fallback(&self) -> &[&'static str] {
        &[]
    }
    fn script_fallback(&self, _script: Script, _locale: &str) -> &[&'static str] {
        &[]
    }
}

/// Laid-out text: glyph outlines with the block's top-left at (0, 0).
#[derive(Debug)]
pub(crate) struct TextLayout {
    pub size: Size,
    pub path: Option<Path>,
}

const LAYOUT_CACHE_LIMIT: usize = 256;

pub(crate) struct TextEngine {
    fonts: FontSystem,
    swash: SwashCache,
    fallback: FontFallback,
    system_loaded: bool,
    cache: HashMap<(String, u32), Arc<TextLayout>>,
}

impl TextEngine {
    pub fn new(fallback: FontFallback) -> Self {
        let mut db = fontdb::Database::new();
        db.load_font_data(DEFAULT_FONT.to_vec());
        db.set_sans_serif_family(DEFAULT_FONT_FAMILY);
        // A fixed locale: layout must not depend on the machine.
        let locale = "en-US".to_string();
        let fonts = match fallback {
            FontFallback::BundledOnly => FontSystem::new_with_locale_and_db_and_fallback(locale, db, NoFallback),
            FontFallback::System => FontSystem::new_with_locale_and_db_and_fallback(locale, db, PlatformFallback),
        };
        TextEngine { fonts, swash: SwashCache::new(), fallback, system_loaded: false, cache: HashMap::new() }
    }

    /// Lays out `text` at `font_px` pixels, with explicit line breaks only.
    pub fn layout(&mut self, text: &str, font_px: f32) -> Arc<TextLayout> {
        let font_px = if font_px.is_finite() { font_px.clamp(1.0, 4096.0) } else { 18.0 };
        let key = (text.to_string(), font_px.to_bits());
        if let Some(found) = self.cache.get(&key) {
            return found.clone();
        }
        let (mut layout, missing) = self.shape(text, font_px);
        if missing && self.fallback == FontFallback::System && !self.system_loaded {
            // First text with a character Inter lacks: load the OS fonts now,
            // so Latin-only sessions never pay for it.
            self.system_loaded = true;
            self.fonts.db_mut().load_system_fonts();
            self.cache.clear();
            layout = self.shape(text, font_px).0;
        }
        let layout = Arc::new(layout);
        if self.cache.len() >= LAYOUT_CACHE_LIMIT {
            self.cache.clear();
        }
        self.cache.insert(key, layout.clone());
        layout
    }

    /// The layout and whether any visible character had no glyph.
    fn shape(&mut self, text: &str, font_px: f32) -> (TextLayout, bool) {
        let line_height = font_px * metrics::LINE_HEIGHT;
        let mut buffer = Buffer::new(&mut self.fonts, Metrics::new(font_px, line_height));
        buffer.set_size(None, None);
        let attrs = Attrs::new().family(Family::Name(DEFAULT_FONT_FAMILY)).weight(Weight::SEMIBOLD);
        buffer.set_text(text, &attrs, Shaping::Advanced, None);
        buffer.shape_until_scroll(&mut self.fonts, false);

        let mut pb = PathBuilder::new();
        let mut width: f32 = 0.0;
        let mut missing = false;
        for run in buffer.layout_runs() {
            width = width.max(run.line_w);
            for glyph in run.glyphs.iter() {
                if glyph.glyph_id == 0 {
                    let visible = run.text.get(glyph.start..glyph.end).is_some_and(|s| s.chars().any(|c| !c.is_whitespace()));
                    missing |= visible;
                }
                let (key, _, _) = CacheKey::new(
                    glyph.font_id,
                    glyph.glyph_id,
                    glyph.font_size,
                    (0.0, 0.0),
                    glyph.font_weight,
                    glyph.cache_key_flags | CacheKeyFlags::DISABLE_HINTING,
                );
                let x = glyph.x + glyph.font_size * glyph.x_offset;
                let y = run.line_y + glyph.y - glyph.font_size * glyph.y_offset;
                if let Some(commands) = self.swash.get_outline_commands(&mut self.fonts, key) {
                    append_outline(&mut pb, commands, x, y);
                }
            }
        }
        let lines = text.split('\n').count().max(1) as f32;
        let size = Size::new(width, lines * line_height);
        (TextLayout { size, path: pb.finish() }, missing)
    }
}

/// Swash outlines are y-up around the glyph origin; the layout is y-down.
fn append_outline(pb: &mut PathBuilder, commands: &[Command], x: f32, y: f32) {
    let p = |vx: f32, vy: f32| (x + vx, y - vy);
    for command in commands {
        match *command {
            Command::MoveTo(a) => {
                let (ax, ay) = p(a.x, a.y);
                pb.move_to(ax, ay);
            }
            Command::LineTo(a) => {
                let (ax, ay) = p(a.x, a.y);
                pb.line_to(ax, ay);
            }
            Command::QuadTo(c, a) => {
                let ((cx, cy), (ax, ay)) = (p(c.x, c.y), p(a.x, a.y));
                pb.quad_to(cx, cy, ax, ay);
            }
            Command::CurveTo(c1, c2, a) => {
                let ((c1x, c1y), (c2x, c2y), (ax, ay)) = (p(c1.x, c1.y), p(c2.x, c2.y), p(a.x, a.y));
                pb.cubic_to(c1x, c1y, c2x, c2y, ax, ay);
            }
            Command::Close => pb.close(),
        }
    }
}

/// Draws a text annotation: plain text in its colour, the same over an
/// outline in the contrasting colour, or a rounded block in its colour with
/// white or black text; with a soft shadow when `shadow` is on.
#[allow(clippy::too_many_arguments)]
pub(crate) fn draw_text(
    out: &mut PixmapMut,
    frame: &Frame,
    a: &Annotation,
    origin: Point,
    layout: &TextLayout,
    bounds: Rect,
    shadow: bool,
) {
    let style = a.style;
    let scale = frame.scale;
    let device = frame.device_rect(bounds);
    let text_at = |t: Transform| t.pre_translate(origin.x, origin.y);
    match style.text_style {
        TextStyle::Plain => {
            let Some(path) = &layout.path else { return };
            let paint = paint(style.color);
            with_shadow(out, frame, device, shadow, |layer, t| {
                layer.fill_path(path, &paint, FillRule::Winding, text_at(t), None);
            });
        }
        TextStyle::Outlined => {
            let Some(path) = &layout.path else { return };
            let fill = paint(style.color);
            let outline = paint(style.color.contrasting_text());
            let stroke = round_stroke(metrics::TEXT_OUTLINE * style.font_size * scale);
            with_shadow(out, frame, device, shadow, |layer, t| {
                layer.stroke_path(path, &outline, &stroke, text_at(t), None);
                layer.fill_path(path, &fill, FillRule::Winding, text_at(t), None);
            });
        }
        TextStyle::Boxed => {
            let Some(block) = rounded_rect(bounds, metrics::BOX_RADIUS * scale) else { return };
            let fill = paint(style.color);
            let ink = paint(style.color.contrasting_text());
            with_shadow(out, frame, device, shadow, |layer, t| {
                layer.fill_path(&block, &fill, FillRule::Winding, t, None);
                if let Some(path) = &layout.path {
                    layer.fill_path(path, &ink, FillRule::Winding, text_at(t), None);
                }
            });
        }
    }
}

/// A filled circle with a white ring and its label centred (a capsule when
/// the label is longer than two characters); with a soft shadow when
/// `shadow` is on.
#[allow(clippy::too_many_arguments)]
pub(crate) fn draw_counter(
    out: &mut PixmapMut,
    frame: &Frame,
    engine: &mut TextEngine,
    a: &Annotation,
    center: Point,
    label: &str,
    bounds: Rect,
    shadow: bool,
) {
    if !center.x.is_finite() || !center.y.is_finite() {
        return;
    }
    let style = a.style;
    let scale = frame.scale;
    let (width, diameter) = metrics::counter_size_px(&style, scale, label.chars().count());
    let ring = metrics::COUNTER_RING_POINTS * scale;
    let (disc, ring_path) = if width > diameter {
        let body = Rect::new(center.x - width / 2.0, center.y - diameter / 2.0, width, diameter);
        let Some(disc) = rounded_rect(body, diameter / 2.0) else { return };
        let Some(ring_path) = rounded_rect(body.inset(-ring / 2.0), diameter / 2.0 + ring / 2.0) else { return };
        (disc, ring_path)
    } else {
        let Some(disc) = PathBuilder::from_circle(center.x, center.y, diameter / 2.0) else { return };
        let Some(ring_path) = PathBuilder::from_circle(center.x, center.y, diameter / 2.0 + ring / 2.0) else { return };
        (disc, ring_path)
    };

    // The label, shrunk if it would not fit, centred on its ink bounds.
    let mut font_px = metrics::counter_font_px(&style, scale);
    let mut layout = engine.layout(label, font_px);
    let limit = width - diameter * 0.28;
    if layout.size.w > limit && layout.size.w > 0.0 {
        font_px *= limit / layout.size.w;
        layout = engine.layout(label, font_px);
    }
    let label_path = layout.path.as_ref().and_then(|path| {
        let ink = path.compute_tight_bounds()?;
        let dx = center.x - (ink.x() + ink.width() / 2.0);
        let dy = center.y - (ink.y() + ink.height() / 2.0);
        path.clone().transform(Transform::from_translate(dx, dy))
    });

    let fill = paint(style.color);
    let white = paint(Color::WHITE);
    let ink = paint(style.color.contrasting_text());
    let ring_stroke = round_stroke(ring);
    with_shadow(out, frame, frame.device_rect(bounds), shadow, |layer, t| {
        layer.stroke_path(&ring_path, &white, &ring_stroke, t, None);
        layer.fill_path(&disc, &fill, FillRule::Winding, t, None);
        if let Some(path) = &label_path {
            layer.fill_path(path, &ink, FillRule::Winding, t, None);
        }
    });
}
