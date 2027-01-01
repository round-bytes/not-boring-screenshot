//! Draws with Direct2D and DirectWrite.

use super::node::{Align, Words};
use openshot_shared::shot::Shot;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::DirectWrite::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::core::{HSTRING, w};
use windows_numerics::{Matrix3x2, Vector2};

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Color {
    pub r: f32,
    pub g: f32,
    pub b: f32,
    pub a: f32,
}

pub const fn rgb(hex: u32) -> Color {
    Color { r: ((hex >> 16) & 255) as f32 / 255.0, g: ((hex >> 8) & 255) as f32 / 255.0, b: (hex & 255) as f32 / 255.0, a: 1.0 }
}

pub const WHITE: Color = rgb(0xffffff);
pub const BLACK: Color = rgb(0);
pub const AZURE: Color = rgb(0x1e88ff);

impl Color {
    pub const fn alpha(self, a: f32) -> Color {
        Color { a, ..self }
    }

    fn d2d(self) -> D2D1_COLOR_F {
        D2D1_COLOR_F { r: self.r, g: self.g, b: self.b, a: self.a }
    }
}

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub h: f32,
}

pub fn rect(x: f64, y: f64, w: f64, h: f64) -> Rect {
    Rect { x: x as f32, y: y as f32, w: w as f32, h: h as f32 }
}

impl Rect {
    pub fn holds(&self, x: f32, y: f32) -> bool {
        x >= self.x && y >= self.y && x < self.x + self.w && y < self.y + self.h
    }

    /// Larger on every side.
    pub fn grown(self, by: f32) -> Rect {
        Rect { x: self.x - by, y: self.y - by, w: self.w + 2.0 * by, h: self.h + 2.0 * by }
    }

    pub fn moved(self, x: f32, y: f32) -> Rect {
        Rect { x: self.x + x, y: self.y + y, ..self }
    }

    /// `w` by `h` made to cover this, in the middle.
    pub fn covered(self, w: f32, h: f32) -> Rect {
        self.scaled(w, h, (self.w / w).max(self.h / h))
    }

    /// `w` by `h` made to fit into this, never larger than it is.
    pub fn fitted(self, w: f32, h: f32) -> Rect {
        self.scaled(w, h, (self.w / w).min(self.h / h).min(1.0))
    }

    fn scaled(self, w: f32, h: f32, by: f32) -> Rect {
        let (w, h) = (w * by, h * by);
        Rect { x: self.x + (self.w - w) / 2.0, y: self.y + (self.h - h) / 2.0, w, h }
    }

    fn d2d(self) -> D2D_RECT_F {
        D2D_RECT_F { left: self.x, top: self.y, right: self.x + self.w, bottom: self.y + self.h }
    }
}

struct Tools {
    draw: ID2D1Factory,
    write: IDWriteFactory,
    family: HSTRING,
    round: ID2D1StrokeStyle,
}

fn make_tools() -> windows::core::Result<Tools> {
    // SAFETY: plain calls that make objects; each is checked.
    unsafe {
        let draw: ID2D1Factory = D2D1CreateFactory(D2D1_FACTORY_TYPE_SINGLE_THREADED, None)?;
        let write: IDWriteFactory = DWriteCreateFactory(DWRITE_FACTORY_TYPE_SHARED)?;
        let mut fonts = None;
        write.GetSystemFontCollection(&mut fonts, false)?;
        let has = |name: &HSTRING| {
            let (mut at, mut exists) = (0, Default::default());
            fonts.as_ref().is_some_and(|fonts| fonts.FindFamilyName(name, &mut at, &mut exists).is_ok() && exists.as_bool())
        };
        let family = ["Segoe UI Variable Text", "Segoe UI", "Tahoma"].map(HSTRING::from).into_iter().find(has).unwrap_or_else(|| "Segoe UI".into());
        let round = draw.CreateStrokeStyle(&D2D1_STROKE_STYLE_PROPERTIES { startCap: D2D1_CAP_STYLE_ROUND, endCap: D2D1_CAP_STYLE_ROUND, dashCap: D2D1_CAP_STYLE_ROUND, lineJoin: D2D1_LINE_JOIN_ROUND, miterLimit: 10.0, ..Default::default() }, None)?;
        Ok(Tools { draw, write, family, round })
    }
}

thread_local! {
    static TOOLS: Tools = make_tools().expect("Windows 10 has Direct2D and DirectWrite");
    /// Shadows by their size and blur, in pixels.
    static SHADOWS: RefCell<HashMap<[u32; 4], Picture>> = RefCell::default();
}

pub fn factory() -> ID2D1Factory {
    TOOLS.with(|tools| tools.draw.clone())
}

pub fn text_layout(words: &Words, width: f32) -> Option<IDWriteTextLayout> {
    TOOLS.with(|tools| {
        let family = if words.mono { &HSTRING::from("Consolas") } else { &tools.family };
        let text: Vec<u16> = words.text.encode_utf16().collect();
        // SAFETY: the text lives until the layout has copied it.
        unsafe {
            let format = tools.write.CreateTextFormat(family, None, DWRITE_FONT_WEIGHT(words.weight), DWRITE_FONT_STYLE_NORMAL, DWRITE_FONT_STRETCH_NORMAL, words.size, w!("en-us")).ok()?;
            let layout = tools.write.CreateTextLayout(&text, &format, width.clamp(1.0, 1e6), 1e6).ok()?;
            if words.lines == Some(1) {
                layout.SetWordWrapping(DWRITE_WORD_WRAPPING_NO_WRAP).ok()?;
            }
            if words.lines.is_some() {
                let sign = tools.write.CreateEllipsisTrimmingSign(&format).ok()?;
                layout.SetTrimming(&DWRITE_TRIMMING { granularity: DWRITE_TRIMMING_GRANULARITY_CHARACTER, ..Default::default() }, &sign).ok()?;
            }
            Some(layout)
        }
    })
}

fn metrics(layout: &IDWriteTextLayout) -> DWRITE_TEXT_METRICS {
    let mut metrics = DWRITE_TEXT_METRICS::default();
    // SAFETY: it only writes the metrics.
    unsafe { layout.GetMetrics(&mut metrics) }.ok();
    metrics
}

pub fn measure_words(words: &Words, width: f32) -> (f32, f32) {
    let Some(layout) = text_layout(words, width) else { return (0.0, 0.0) };
    let metrics = metrics(&layout);
    let lines = metrics.lineCount.max(1);
    let shown = words.lines.map_or(lines, |most| lines.min(most));
    // A little more, or rounding would break the line.
    (metrics.widthIncludingTrailingWhitespace.min(width).ceil() + 0.5, (metrics.height / lines as f32 * shown as f32).ceil())
}

/// How far `text` goes in one line of `words`, and how high the line is.
pub fn line_size(words: &Words, text: &str) -> (f32, f32) {
    let line = |text: &str| text_layout(&Words { text: text.into(), lines: None, ..words.clone() }, 1e6).map(|layout| metrics(&layout)).unwrap_or_default();
    (if text.is_empty() { 0.0 } else { line(text).widthIncludingTrailingWhitespace }, line("A").height)
}

/// Pixels to draw, premultiplied, with what the graphics card holds of them.
pub struct Pixels {
    pub width: u32,
    pub height: u32,
    bgra: Vec<u8>,
    held: RefCell<Option<(usize, Vec<Tile>)>>,
}

struct Tile {
    y: u32,
    x: u32,
    w: u32,
    h: u32,
    bitmap: ID2D1Bitmap,
}

pub type Picture = Rc<Pixels>;

/// The longest side a tile has: every graphics card takes it.
const TILE: u32 = 4096;

pub fn picture_of(width: u32, height: u32, bgra: Vec<u8>) -> Picture {
    Rc::new(Pixels { width, height, bgra, held: RefCell::default() })
}

/// From pixels that are premultiplied already.
pub fn premultiplied(width: u32, height: u32, rgba: &[u8]) -> Picture {
    picture_of(width, height, rgba.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0], p[3]]).collect())
}

pub fn picture(shot: &Shot) -> Picture {
    premultiplied(shot.width, shot.height, &shot.premultiplied())
}

/// One frame of a window. Everything is in points.
pub struct Paint {
    pub target: ID2D1RenderTarget,
    /// Which target the pictures were given to.
    pub generation: usize,
    pub dots: f32,
    opacity: Cell<f32>,
    /// The round frame that everything is cut to.
    frame: Cell<Option<(Rect, f32)>>,
}

impl Paint {
    pub fn new(target: ID2D1RenderTarget, generation: usize, dots: f32) -> Paint {
        Paint { target, generation, dots, opacity: Cell::new(1.0), frame: Cell::new(None) }
    }

    fn brush(&self, color: Color) -> Option<ID2D1SolidColorBrush> {
        let color = color.alpha(color.a * self.opacity.get());
        // SAFETY: the target is being drawn on, as in every call below.
        unsafe { self.target.CreateSolidColorBrush(&color.d2d(), None) }.ok()
    }

    /// Draws `inside` this much fainter.
    pub fn faint(&self, opacity: f32, inside: impl FnOnce()) {
        let before = self.opacity.replace(self.opacity.get() * opacity);
        inside();
        self.opacity.set(before);
    }

    pub fn fill(&self, rect: Rect, color: Color) {
        let Some(brush) = self.brush(color) else { return };
        match self.frame.get() {
            Some((frame, radius)) => self.within(rect, || unsafe { self.target.FillRoundedRectangle(&rounded(frame, radius), &brush) }),
            None => unsafe { self.target.FillRectangle(&rect.d2d(), &brush) },
        }
    }

    pub fn round(&self, rect: Rect, radius: f32, color: Color) {
        if radius <= 0.0 {
            return self.fill(rect, color);
        }
        if let Some(brush) = self.brush(color) {
            unsafe { self.target.FillRoundedRectangle(&rounded(rect, radius), &brush) };
        }
    }

    /// A line `width` wide just inside `rect`.
    pub fn border(&self, rect: Rect, radius: f32, width: f32, color: Color) {
        if let Some(brush) = self.brush(color) {
            let inner = rect.grown(-width / 2.0);
            unsafe { self.target.DrawRoundedRectangle(&rounded(inner, (radius - width / 2.0).max(0.0)), &brush, width, None) };
        }
    }

    pub fn arc(&self, (x, y): (f32, f32), radius: f32, part: f32, width: f32, color: Color) {
        let Some(brush) = self.brush(color) else { return };
        TOOLS.with(|tools| unsafe {
            if part >= 1.0 {
                self.target.DrawEllipse(&D2D1_ELLIPSE { point: Vector2 { X: x, Y: y }, radiusX: radius, radiusY: radius }, &brush, width, None);
                return;
            }
            let Ok(path) = tools.draw.CreatePathGeometry() else { return };
            let Ok(sink) = path.Open() else { return };
            let angle = part * std::f32::consts::TAU;
            sink.BeginFigure(Vector2 { X: x, Y: y - radius }, D2D1_FIGURE_BEGIN_HOLLOW);
            sink.AddArc(&D2D1_ARC_SEGMENT {
                point: Vector2 { X: x + radius * angle.sin(), Y: y - radius * angle.cos() },
                size: D2D_SIZE_F { width: radius, height: radius },
                rotationAngle: 0.0,
                sweepDirection: D2D1_SWEEP_DIRECTION_CLOCKWISE,
                arcSize: if part > 0.5 { D2D1_ARC_SIZE_LARGE } else { D2D1_ARC_SIZE_SMALL },
            });
            sink.EndFigure(D2D1_FIGURE_END_OPEN);
            if sink.Close().is_ok() {
                self.target.DrawGeometry(&path, &brush, width, &tools.round);
            }
        });
    }

    /// A shape in a grid of its own, `scale` points to a unit.
    pub fn path(&self, path: &openshot_shared::kurbo::BezPath, (x, y): (f32, f32), scale: f32, fill: Option<Color>, line: Option<(f32, Color)>) {
        use openshot_shared::kurbo::{PathEl, Point};
        let to = |p: Point| Vector2 { X: x + p.x as f32 * scale, Y: y + p.y as f32 * scale };
        TOOLS.with(|tools| unsafe {
            let Ok(shape) = tools.draw.CreatePathGeometry() else { return };
            let Ok(sink) = shape.Open() else { return };
            sink.SetFillMode(D2D1_FILL_MODE_WINDING);
            let mut is_open = false;
            for part in path.elements() {
                match *part {
                    PathEl::MoveTo(p) => {
                        if is_open {
                            sink.EndFigure(D2D1_FIGURE_END_OPEN);
                        }
                        sink.BeginFigure(to(p), D2D1_FIGURE_BEGIN_FILLED);
                        is_open = true;
                    }
                    PathEl::LineTo(p) => sink.AddLine(to(p)),
                    PathEl::QuadTo(c, p) => sink.AddQuadraticBezier(&D2D1_QUADRATIC_BEZIER_SEGMENT { point1: to(c), point2: to(p) }),
                    PathEl::CurveTo(a, b, p) => sink.AddBezier(&D2D1_BEZIER_SEGMENT { point1: to(a), point2: to(b), point3: to(p) }),
                    PathEl::ClosePath if is_open => {
                        sink.EndFigure(D2D1_FIGURE_END_CLOSED);
                        is_open = false;
                    }
                    PathEl::ClosePath => {}
                }
            }
            if is_open {
                sink.EndFigure(D2D1_FIGURE_END_OPEN);
            }
            if sink.Close().is_err() {
                return;
            }
            if let Some(brush) = fill.and_then(|color| self.brush(color)) {
                self.target.FillGeometry(&shape, &brush, None);
            }
            if let Some((width, color)) = line
                && let Some(brush) = self.brush(color)
            {
                self.target.DrawGeometry(&shape, &brush, width * scale, &tools.round);
            }
        });
    }

    fn give<'a>(&self, picture: &'a Pixels) -> Option<std::cell::Ref<'a, Vec<Tile>>> {
        if picture.held.borrow().as_ref().is_none_or(|(generation, _)| *generation != self.generation) {
            let properties = D2D1_BITMAP_PROPERTIES { pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED }, dpiX: 96.0, dpiY: 96.0 };
            let mut tiles = vec![];
            for y in (0..picture.height).step_by(TILE as usize) {
                for x in (0..picture.width).step_by(TILE as usize) {
                    let (w, h) = (TILE.min(picture.width - x), TILE.min(picture.height - y));
                    let start = (y as usize * picture.width as usize + x as usize) * 4;
                    // SAFETY: rows of the picture's own bytes, from the tile's first to its last.
                    let bitmap = unsafe { self.target.CreateBitmap(D2D_SIZE_U { width: w, height: h }, Some(picture.bgra[start..].as_ptr().cast()), picture.width * 4, &properties) }.ok()?;
                    tiles.push(Tile { x, y, w, h, bitmap });
                }
            }
            picture.held.replace(Some((self.generation, tiles)));
        }
        std::cell::Ref::filter_map(picture.held.borrow(), |held| held.as_ref().map(|(_, tiles)| tiles)).ok()
    }

    fn put(&self, picture: &Pixels, to: Rect, mode: D2D1_BITMAP_INTERPOLATION_MODE) {
        let Some(tiles) = self.give(picture) else { return };
        let (across, down) = (to.w / picture.width as f32, to.h / picture.height as f32);
        for tile in tiles.iter() {
            let place = Rect { x: to.x + tile.x as f32 * across, y: to.y + tile.y as f32 * down, w: tile.w as f32 * across, h: tile.h as f32 * down };
            let Some((frame, radius)) = self.frame.get() else {
                unsafe { self.target.DrawBitmap(&tile.bitmap, Some(&place.d2d()), self.opacity.get(), mode, None) };
                continue;
            };
            let how = D2D1_BITMAP_BRUSH_PROPERTIES { extendModeX: D2D1_EXTEND_MODE_CLAMP, extendModeY: D2D1_EXTEND_MODE_CLAMP, interpolationMode: mode };
            let at = D2D1_BRUSH_PROPERTIES { opacity: self.opacity.get(), transform: Matrix3x2 { M11: across, M12: 0.0, M21: 0.0, M22: down, M31: place.x, M32: place.y } };
            if let Ok(brush) = unsafe { self.target.CreateBitmapBrush(&tile.bitmap, Some(&how), Some(&at)) } {
                self.within(place, || unsafe { self.target.FillRoundedRectangle(&rounded(frame, radius), &brush) });
            }
        }
    }

    pub fn picture(&self, picture: &Pixels, to: Rect) {
        self.put(picture, to, D2D1_BITMAP_INTERPOLATION_MODE_LINEAR);
    }

    /// Each pixel as a square.
    pub fn squares(&self, picture: &Pixels, to: Rect) {
        self.put(picture, to, D2D1_BITMAP_INTERPOLATION_MODE_NEAREST_NEIGHBOR);
    }

    pub fn words(&self, words: &Words, to: Rect, color: Color) {
        let (Some(layout), Some(brush)) = (text_layout(words, to.w), self.brush(color)) else { return };
        unsafe {
            layout.SetTextAlignment(match words.align {
                Align::Center => DWRITE_TEXT_ALIGNMENT_CENTER,
                Align::End => DWRITE_TEXT_ALIGNMENT_TRAILING,
                _ => DWRITE_TEXT_ALIGNMENT_LEADING,
            }).ok();
            let line = metrics(&layout).height / metrics(&layout).lineCount.max(1) as f32;
            if let Some(most) = words.lines.filter(|most| *most > 1) {
                layout.SetMaxHeight(line * most as f32 + 1.0).ok();
            }
            self.target.DrawTextLayout(Vector2 { X: to.x, Y: to.y }, &layout, &brush, D2D1_DRAW_TEXT_OPTIONS_ENABLE_COLOR_FONT);
        }
    }

    fn within(&self, rect: Rect, inside: impl FnOnce()) {
        unsafe { self.target.PushAxisAlignedClip(&rect.d2d(), D2D1_ANTIALIAS_MODE_PER_PRIMITIVE) };
        inside();
        unsafe { self.target.PopAxisAlignedClip() };
    }

    /// Draws `inside` only within `rect`. Pictures and plain fills are also
    /// cut to its round corners; that is quicker than a layer.
    pub fn clipped(&self, rect: Rect, radius: f32, inside: impl FnOnce()) {
        let before = self.frame.get();
        if radius > 0.0 {
            self.frame.set(Some((rect, radius)));
        }
        self.within(rect, inside);
        self.frame.set(before);
    }

    pub fn shadow(&self, rect: Rect, radius: f32, blur: f32, down: f32, color: Color) {
        let dots = |v: f32| (v * self.dots).round().max(0.0) as u32;
        let key = [dots(rect.w), dots(rect.h), dots(radius), dots(blur)];
        let picture = SHADOWS.with_borrow_mut(|known| {
            // Windows of every size come and go.
            if known.len() > 40 {
                known.clear();
            }
            known.entry(key).or_insert_with(|| blurred(key)).clone()
        });
        let place = rect.grown(blur).moved(0.0, down);
        self.faint(color.a, || self.picture(&picture, place));
    }

    /// Everything after this is `zoom` times as large and moved.
    pub fn transform(&self, x: f32, y: f32, zoom: f32, inside: impl FnOnce()) {
        let mut before = Matrix3x2::identity();
        unsafe { self.target.GetTransform(&mut before) };
        let now = Matrix3x2 { M11: zoom, M12: 0.0, M21: 0.0, M22: zoom, M31: x, M32: y };
        let both = Matrix3x2 { M11: now.M11 * before.M11, M12: 0.0, M21: 0.0, M22: now.M22 * before.M22, M31: x * before.M11 + before.M31, M32: y * before.M22 + before.M32 };
        unsafe { self.target.SetTransform(&both) };
        inside();
        unsafe { self.target.SetTransform(&before) };
    }
}

fn rounded(rect: Rect, radius: f32) -> D2D1_ROUNDED_RECT {
    let radius = radius.min(rect.w / 2.0).min(rect.h / 2.0);
    D2D1_ROUNDED_RECT { rect: rect.d2d(), radiusX: radius, radiusY: radius }
}

/// A black shape with soft edges, `blur` larger than `w` by `h` all around.
fn blurred([w, h, radius, blur]: [u32; 4]) -> Picture {
    let (width, height) = (w + 2 * blur, h + 2 * blur);
    let mut bgra = vec![0; width as usize * height as usize * 4];
    let (half_w, half_h) = (w as f32 / 2.0, h as f32 / 2.0);
    let radius = (radius as f32).min(half_w).min(half_h);
    let soft = (blur as f32 / 2.0).max(0.5);
    for (at, pixel) in bgra.chunks_exact_mut(4).enumerate() {
        let x = (at as u32 % width) as f32 + 0.5 - width as f32 / 2.0;
        let y = (at as u32 / width) as f32 + 0.5 - height as f32 / 2.0;
        let (dx, dy) = (x.abs() - half_w + radius, y.abs() - half_h + radius);
        let beyond = dx.max(0.0).hypot(dy.max(0.0)) + dx.max(dy).min(0.0) - radius;
        pixel[3] = (255.0 * bell(beyond / soft)) as u8;
    }
    picture_of(width, height, bgra)
}

/// How much of a bell curve lies beyond `x`.
fn bell(x: f32) -> f32 {
    1.0 / (1.0 + (1.7 * x + 0.07 * x * x * x).exp())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_shadow_fades_away_from_the_shape() {
        let shadow = blurred([40, 30, 8, 10]);
        let at = |x: u32, y: u32| shadow.bgra[((y * shadow.width + x) * 4 + 3) as usize];
        assert_eq!((shadow.width, shadow.height), (60, 50));
        assert!(at(30, 25) > 250 && at(0, 0) < 3);
        // The shape's edge is between these two, and half dark.
        assert!(at(9, 25) < 128 && at(10, 25) > 127 && at(10, 25) - at(9, 25) < 30);
    }

    #[test]
    fn a_picture_covers_its_place_and_keeps_its_shape() {
        assert_eq!(rect(0.0, 0.0, 100.0, 50.0).covered(50.0, 50.0), rect(0.0, -25.0, 100.0, 100.0));
        assert_eq!(rect(0.0, 0.0, 100.0, 50.0).fitted(400.0, 100.0), rect(0.0, 12.5, 100.0, 25.0));
    }
}
