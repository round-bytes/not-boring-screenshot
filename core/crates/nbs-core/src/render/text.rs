//! Text layout with cosmic-text and the bundled Inter font. Glyphs are drawn
//! from their unhinted outlines, so text scales cleanly with the zoom and
//! looks the same in the overlay and the export.

use std::collections::HashMap;
use std::sync::Arc;

use cosmic_text::{
    Align, Attrs, Buffer, CacheKey, CacheKeyFlags, Command, Fallback, Family, FontSystem, Metrics,
    PlatformFallback, Shaping, SwashCache, Weight, fontdb,
};
use tiny_skia::{FillRule, Path, PathBuilder, PixmapMut, Transform};
use unicode_script::Script;

use super::FontFallback;
use super::Frame;
use super::composite::with_shadow;
use super::shapes::{paint, round_stroke, rounded_rect};
use crate::document::{Annotation, Color, Shape, TextFace, TextStyle, metrics};
use crate::geometry::{Point, Rect, Size};

/// The family name the bundled font registers under.
pub const DEFAULT_FONT_FAMILY: &str = "Inter";

/// macOS's rounded and fixed-width system fonts, read from the system the
/// first time a style needs one. Where they are not, or with the bundled
/// font only, those styles are set in the bundled font.
const ROUNDED_FONT: &str = "/System/Library/Fonts/SFNSRounded.ttf";
const MONOSPACED_FONT: &str = "/System/Library/Fonts/SFNSMono.ttf";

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
    /// The family each system face registered under.
    faces: HashMap<TextFace, String>,
    cache: HashMap<(String, u32, TextFace, u32), Arc<TextLayout>>,
}

impl TextEngine {
    pub fn new(fallback: FontFallback) -> Self {
        let mut db = fontdb::Database::new();
        db.load_font_data(DEFAULT_FONT.to_vec());
        db.set_sans_serif_family(DEFAULT_FONT_FAMILY);
        // A fixed locale: layout must not depend on the machine.
        let locale = "en-US".to_string();
        let fonts = match fallback {
            FontFallback::BundledOnly => {
                FontSystem::new_with_locale_and_db_and_fallback(locale, db, NoFallback)
            }
            FontFallback::System => {
                FontSystem::new_with_locale_and_db_and_fallback(locale, db, PlatformFallback)
            }
        };
        TextEngine {
            fonts,
            swash: SwashCache::new(),
            fallback,
            system_loaded: false,
            faces: HashMap::new(),
            cache: HashMap::new(),
        }
    }

    /// The family `face` is set in.
    fn family(&mut self, face: TextFace) -> String {
        let path = match face {
            TextFace::Rounded => ROUNDED_FONT,
            TextFace::Monospaced => MONOSPACED_FONT,
            TextFace::Standard => return DEFAULT_FONT_FAMILY.to_string(),
        };
        if self.fallback == FontFallback::BundledOnly {
            return DEFAULT_FONT_FAMILY.to_string();
        }
        if let Some(found) = self.faces.get(&face) {
            return found.clone();
        }
        let db = self.fonts.db_mut();
        let before: Vec<fontdb::ID> = db.faces().map(|f| f.id).collect();
        let family = db
            .load_font_file(path)
            .ok()
            .and_then(|()| db.faces().find(|f| !before.contains(&f.id)))
            .and_then(|f| f.families.first())
            .map_or_else(|| DEFAULT_FONT_FAMILY.to_string(), |(name, _)| name.clone());
        self.faces.insert(face, family.clone());
        family
    }

    /// Lays out `text` at `font_px` pixels in `face`, breaking at the typed
    /// line breaks and, when `wrap` is given, between words to fit it.
    pub fn layout(
        &mut self,
        text: &str,
        font_px: f32,
        face: TextFace,
        wrap: Option<f32>,
    ) -> Arc<TextLayout> {
        let font_px = if font_px.is_finite() {
            font_px.clamp(1.0, 4096.0)
        } else {
            18.0
        };
        let wrap = wrap.filter(|w| w.is_finite() && *w >= 1.0);
        let key = (
            text.to_string(),
            font_px.to_bits(),
            face,
            wrap.map_or(0, f32::to_bits),
        );
        if let Some(found) = self.cache.get(&key) {
            return found.clone();
        }
        let (mut layout, missing) = self.shape(text, font_px, face, wrap);
        if missing && self.fallback == FontFallback::System && !self.system_loaded {
            // First text with a character Inter lacks: load the OS fonts now,
            // so Latin-only sessions never pay for it.
            self.system_loaded = true;
            self.fonts.db_mut().load_system_fonts();
            self.cache.clear();
            layout = self.shape(text, font_px, face, wrap).0;
        }
        let layout = Arc::new(layout);
        if self.cache.len() >= LAYOUT_CACHE_LIMIT {
            self.cache.clear();
        }
        self.cache.insert(key, layout.clone());
        layout
    }

    /// The layout and whether any visible character had no glyph.
    fn shape(
        &mut self,
        text: &str,
        font_px: f32,
        face: TextFace,
        wrap: Option<f32>,
    ) -> (TextLayout, bool) {
        let line_height = font_px * metrics::LINE_HEIGHT;
        let family = self.family(face);
        let mut buffer = Buffer::new(&mut self.fonts, Metrics::new(font_px, line_height));
        buffer.set_size(wrap, None);
        let attrs = Attrs::new()
            .family(Family::Name(&family))
            .weight(Weight::SEMIBOLD);
        buffer.set_text(text, &attrs, Shaping::Advanced, None);
        if wrap.is_some() {
            // Paragraphs are left-aligned whatever their script.
            buffer.lines.iter_mut().for_each(|line| {
                line.set_align(Some(Align::Left));
            });
        }
        buffer.shape_until_scroll(&mut self.fonts, false);

        let mut pb = PathBuilder::new();
        let mut width: f32 = 0.0;
        let mut missing = false;
        let mut runs = 0;
        for run in buffer.layout_runs() {
            runs += 1;
            width = width.max(run.line_w);
            for glyph in run.glyphs.iter() {
                if glyph.glyph_id == 0 {
                    let visible = run
                        .text
                        .get(glyph.start..glyph.end)
                        .is_some_and(|s| s.chars().any(|c| !c.is_whitespace()));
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
        let lines = text.split('\n').count().max(runs) as f32;
        let size = Size::new(width, lines * line_height);
        (
            TextLayout {
                size,
                path: pb.finish(),
            },
            missing,
        )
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
                let ((c1x, c1y), (c2x, c2y), (ax, ay)) =
                    (p(c1.x, c1.y), p(c2.x, c2.y), p(a.x, a.y));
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
        TextStyle::Plain | TextStyle::Rounded | TextStyle::Monospaced => {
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
        TextStyle::Boxed | TextStyle::RoundedBoxed | TextStyle::MonospacedBoxed => {
            let radius = style.text_style.box_radius(style.font_size) * scale;
            let Some(block) = rounded_rect(bounds, radius) else {
                return;
            };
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

/// A filled circle with its label centred (a capsule when the label is
/// longer than two characters), and a white ring when it has no size of its
/// own (format 1); with a soft shadow when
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
    let size = match a.shape {
        Shape::Counter { size, .. } => size,
        _ => None,
    };
    let (width, diameter) = metrics::counter_size_px(&style, size, scale, label.chars().count());
    let ring = metrics::COUNTER_RING_POINTS * scale;
    let (disc, ring_path) = if width > diameter {
        let body = Rect::new(
            center.x - width / 2.0,
            center.y - diameter / 2.0,
            width,
            diameter,
        );
        let Some(disc) = rounded_rect(body, diameter / 2.0) else {
            return;
        };
        let Some(ring_path) = rounded_rect(body.inset(-ring / 2.0), diameter / 2.0 + ring / 2.0)
        else {
            return;
        };
        (disc, ring_path)
    } else {
        let Some(disc) = PathBuilder::from_circle(center.x, center.y, diameter / 2.0) else {
            return;
        };
        let Some(ring_path) =
            PathBuilder::from_circle(center.x, center.y, diameter / 2.0 + ring / 2.0)
        else {
            return;
        };
        (disc, ring_path)
    };

    // The label, shrunk if it would not fit, centred on its ink bounds.
    let mut font_px = metrics::counter_font_px(&style, size, scale);
    let mut layout = engine.layout(label, font_px, TextFace::Standard, None);
    let limit = width - diameter * 0.28;
    if layout.size.w > limit && layout.size.w > 0.0 {
        font_px *= limit / layout.size.w;
        layout = engine.layout(label, font_px, TextFace::Standard, None);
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
        if size.is_none() {
            layer.stroke_path(&ring_path, &white, &ring_stroke, t, None);
        }
        layer.fill_path(&disc, &fill, FillRule::Winding, t, None);
        if let Some(path) = &label_path {
            layer.fill_path(path, &ink, FillRule::Winding, t, None);
        }
    });
}

/// The system faces exist on the Mac only.
#[cfg(all(test, target_os = "macos"))]
mod tests {
    use super::*;

    fn layout(engine: &mut TextEngine, text: &str, face: TextFace) -> (f32, String) {
        let laid = engine.layout(text, 40.0, face, None);
        (laid.size.w, format!("{:?}", laid.path))
    }

    #[test]
    fn the_rounded_and_fixed_width_styles_use_the_system_fonts() {
        let mut engine = TextEngine::new(FontFallback::System);
        let (narrow, _) = layout(&mut engine, "iiii", TextFace::Monospaced);
        let (wide, _) = layout(&mut engine, "MMMM", TextFace::Monospaced);
        assert_eq!(
            narrow, wide,
            "every letter of the fixed-width font is as wide"
        );
        let standard = layout(&mut engine, "Rag", TextFace::Standard).1;
        let rounded = layout(&mut engine, "Rag", TextFace::Rounded).1;
        let mono = layout(&mut engine, "Rag", TextFace::Monospaced).1;
        assert!(rounded != standard && rounded != mono);
    }
}
