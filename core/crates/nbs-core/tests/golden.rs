//! Golden-image tests for the renderer. Goldens live in `tests/golden/`;
//! regenerate them with `NBS_UPDATE_GOLDENS=1 cargo test`. On a mismatch the
//! test writes `<name>.actual.png` and `<name>.diff.png` beside the golden.

use std::path::PathBuf;

use nbs_core::document::COUNTER_SIZES;
use nbs_core::render::{FontFallback, Image, RenderError, RenderOptions, Renderer, Viewport};
use nbs_core::stage::{Alignment, Background, Fill, FrameRatio, Place, Tone};
use nbs_core::{ArrowStyle, Color, Document, Point, Rect, Shape, Size, Style, TextStyle};

// MARK: Harness

const TOLERANCE: u8 = 2;

fn golden_dir() -> PathBuf {
    PathBuf::from(env!("CARGO_MANIFEST_DIR"))
        .join("tests")
        .join("golden")
}

fn write_png(path: &PathBuf, rgba: &[u8], w: u32, h: u32) {
    let file = std::fs::File::create(path).unwrap();
    let mut encoder = png::Encoder::new(std::io::BufWriter::new(file), w, h);
    encoder.set_color(png::ColorType::Rgba);
    encoder.set_depth(png::BitDepth::Eight);
    encoder
        .write_header()
        .unwrap()
        .write_image_data(rgba)
        .unwrap();
}

fn read_png(path: &PathBuf) -> Option<(Vec<u8>, u32, u32)> {
    let file = std::fs::File::open(path).ok()?;
    let decoder = png::Decoder::new(std::io::BufReader::new(file));
    let mut reader = decoder.read_info().ok()?;
    let mut buf = vec![0; reader.output_buffer_size()?];
    let info = reader.next_frame(&mut buf).ok()?;
    assert_eq!(info.color_type, png::ColorType::Rgba, "goldens are RGBA8");
    buf.truncate(info.buffer_size());
    Some((buf, info.width, info.height))
}

/// Compares straight-alpha RGBA8 (the images here are opaque, so
/// premultiplied and straight are the same) against `tests/golden/<name>.png`.
fn assert_golden(name: &str, rgba: &[u8], w: u32, h: u32) {
    assert_golden_with(name, rgba, w, h, TOLERANCE, true);
}

/// Compares against another test's golden with a looser tolerance; never
/// rewrites it.
fn assert_matches_golden(name: &str, rgba: &[u8], w: u32, h: u32, tolerance: u8) {
    assert_golden_with(name, rgba, w, h, tolerance, false);
}

fn assert_golden_with(name: &str, rgba: &[u8], w: u32, h: u32, tolerance: u8, owns_golden: bool) {
    let dir = golden_dir();
    let golden = dir.join(format!("{name}.png"));
    let suffix = if owns_golden {
        String::new()
    } else {
        format!(".tol{tolerance}")
    };
    let actual_path = dir.join(format!("{name}{suffix}.actual.png"));
    let diff_path = dir.join(format!("{name}{suffix}.diff.png"));
    if owns_golden && std::env::var("NBS_UPDATE_GOLDENS").as_deref() == Ok("1") {
        write_png(&golden, rgba, w, h);
        let _ = std::fs::remove_file(&actual_path);
        let _ = std::fs::remove_file(&diff_path);
        return;
    }
    let Some((expected, ew, eh)) = read_png(&golden) else {
        write_png(&actual_path, rgba, w, h);
        panic!("missing golden {name}.png; run with NBS_UPDATE_GOLDENS=1 to create it");
    };
    assert_eq!((ew, eh), (w, h), "golden {name} has a different size");
    let (count, diff) = diff_images(rgba, &expected, w, h, tolerance);
    if count > 0 {
        write_png(&actual_path, rgba, w, h);
        write_png(&diff_path, &diff, w, h);
        panic!("{name}: {count} pixels differ by more than {tolerance}; see {name}.diff.png");
    }
    let _ = std::fs::remove_file(&actual_path);
    let _ = std::fs::remove_file(&diff_path);
}

/// Pixels over tolerance in red, the rest as a faded copy of `expected`.
fn diff_images(a: &[u8], b: &[u8], w: u32, h: u32, tolerance: u8) -> (usize, Vec<u8>) {
    let mut diff = vec![0u8; (w * h * 4) as usize];
    let mut count = 0;
    for i in 0..(w * h) as usize {
        let pa = &a[i * 4..i * 4 + 4];
        let pb = &b[i * 4..i * 4 + 4];
        let over = pa.iter().zip(pb).any(|(x, y)| x.abs_diff(*y) > tolerance);
        let out = &mut diff[i * 4..i * 4 + 4];
        if over {
            count += 1;
            out.copy_from_slice(&[255, 0, 0, 255]);
        } else {
            let grey = (pb[0] as u16 + pb[1] as u16 + pb[2] as u16) / 3;
            let faded = (128 + grey / 2) as u8;
            out.copy_from_slice(&[faded, faded, faded, 255]);
        }
    }
    (count, diff)
}

// MARK: Fixtures

/// A 400x300 logical base at `scale`: a horizontal grey gradient with rows of
/// black text-like bars. At scale 2 it is the same picture at 800x600.
fn base(scale: u32) -> (Vec<u8>, u32, u32) {
    let (w, h) = (400 * scale, 300 * scale);
    let mut data = vec![0u8; (w * h * 4) as usize];
    let widths = [40.0, 25.0, 60.0, 30.0, 50.0, 20.0, 45.0];
    for y in 0..h {
        for x in 0..w {
            let lx = (x as f32 + 0.5) / scale as f32;
            let ly = (y as f32 + 0.5) / scale as f32;
            let mut v = (60.0 + 160.0 * lx / 400.0) as u8;
            if in_bar(lx, ly, &widths) {
                v = 0;
            }
            let i = ((y * w + x) * 4) as usize;
            data[i..i + 4].copy_from_slice(&[v, v, v, 255]);
        }
    }
    (data, w, h)
}

fn in_bar(x: f32, y: f32, widths: &[f32]) -> bool {
    for row in 0..6 {
        let top = 30.0 + row as f32 * 45.0;
        if y < top || y >= top + 10.0 {
            continue;
        }
        let mut left = 30.0 + (row % 3) as f32 * 7.0;
        let mut k = row;
        while left < 370.0 {
            let width = widths[k % widths.len()];
            if x >= left && x < (left + width).min(370.0) {
                return true;
            }
            left += width + 12.0;
            k += 1;
        }
    }
    false
}

/// Thin, medium and thick: the three widths format 1 had, in points.
const THIN: f32 = 2.0;
const MEDIUM: f32 = 4.0;
const THICK: f32 = 8.0;

/// A style the existing goldens were drawn with: arrows straight, as they
/// were before arrow styles (the default is now tapered).
/// The style the pictures were first made with.
fn plain() -> Style {
    Style {
        stroke_width: 4.0,
        font_size: 18.0,
        ..Style::default()
    }
}

fn style(color: Color, stroke_width: f32) -> Style {
    Style {
        color,
        stroke_width,
        arrow_style: ArrowStyle::Straight,
        ..plain()
    }
}

const RED: Color = Color::rgb(230, 40, 40);
const BLUE: Color = Color::rgb(30, 110, 240);
const GREEN: Color = Color::rgb(30, 170, 80);

fn p(x: f32, y: f32, s: f32) -> Point {
    Point::new(x * s, y * s)
}

fn r(x: f32, y: f32, w: f32, h: f32, s: f32) -> Rect {
    Rect::new(x * s, y * s, w * s, h * s)
}

fn arrow_line_doc(s: f32) -> Document {
    let mut doc = Document::new(Size::new(400. * s, 300. * s), s).unwrap();
    doc.add(
        Shape::Arrow {
            from: p(40., 40., s),
            to: p(300., 200., s),
            via: None,
        },
        style(RED, MEDIUM),
    );
    doc.add(
        Shape::Line {
            from: p(40., 260., s),
            to: p(360., 260., s),
        },
        style(BLUE, THICK),
    );
    doc
}

/// The overlay for the whole image, composited over the base: opaque RGBA.
fn render_on_base(renderer: &mut Renderer, doc: &Document, base: &(Vec<u8>, u32, u32)) -> Vec<u8> {
    let (data, w, h) = base;
    let image = Image {
        data,
        width: *w,
        height: *h,
    };
    let viewport = Viewport {
        source: Rect::new(0., 0., *w as f32, *h as f32),
        out_width: *w,
        out_height: *h,
    };
    let mut out = vec![0u8; (w * h * 4) as usize];
    renderer
        .render_overlay(&image, doc, &viewport, &mut out)
        .unwrap();
    composite(&out, data)
}

/// Premultiplied source-over.
fn composite(over: &[u8], under: &[u8]) -> Vec<u8> {
    over.chunks_exact(4)
        .zip(under.chunks_exact(4))
        .flat_map(|(o, u)| {
            let inv = 255 - o[3] as u32;
            let mut px = [0u8; 4];
            for c in 0..4 {
                px[c] = (o[c] as u32 + (u[c] as u32 * inv + 127) / 255).min(255) as u8;
            }
            px
        })
        .collect()
}

fn downsample2(data: &[u8], w: u32, h: u32) -> Vec<u8> {
    let (ow, oh) = (w / 2, h / 2);
    let mut out = vec![0u8; (ow * oh * 4) as usize];
    for y in 0..oh {
        for x in 0..ow {
            for c in 0..4 {
                let mut sum = 0u32;
                for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                    sum += data[(((y * 2 + dy) * w + x * 2 + dx) * 4 + c) as usize] as u32;
                }
                out[((y * ow + x) * 4 + c) as usize] = ((sum + 2) / 4) as u8;
            }
        }
    }
    out
}

fn renderer() -> Renderer {
    Renderer::new(FontFallback::BundledOnly)
}

// MARK: Vector shapes

#[test]
fn golden_arrow_line() {
    let b = base(1);
    let out = render_on_base(&mut renderer(), &arrow_line_doc(1.), &b);
    assert_golden("arrow_line", &out, b.1, b.2);
}

#[test]
fn golden_rect_ellipse() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Rectangle {
            rect: r(30., 40., 150., 90., 1.),
        },
        style(RED, MEDIUM),
    );
    doc.add(
        Shape::Rectangle {
            rect: r(220., 40., 150., 90., 1.),
        },
        Style {
            filled: true,
            ..style(BLUE, MEDIUM)
        },
    );
    doc.add(
        Shape::Ellipse {
            rect: r(30., 170., 150., 100., 1.),
        },
        style(GREEN, THICK),
    );
    doc.add(
        Shape::Ellipse {
            rect: r(220., 170., 150., 100., 1.),
        },
        Style {
            filled: true,
            ..style(RED, THIN)
        },
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("rect_ellipse", &out, b.1, b.2);
}

#[test]
fn golden_pencil() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let points = (0..12)
        .map(|i| Point::new(40. + i as f32 * 30., if i % 2 == 0 { 80. } else { 220. }))
        .collect();
    doc.add(Shape::Pencil { points }, style(GREEN, THIN));
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("pencil", &out, b.1, b.2);
}

#[test]
fn default_options_reproduce_existing_goldens() {
    let defaults = RenderOptions::default();
    assert!(defaults.object_shadow && defaults.smooth_pencil);
    assert_eq!(renderer().options(), defaults);
    let b = base(1);
    let mut doc = arrow_line_doc(1.);
    let points = (0..12)
        .map(|i| Point::new(40. + i as f32 * 30., if i % 2 == 0 { 80. } else { 220. }))
        .collect();
    doc.add(Shape::Pencil { points }, style(GREEN, THIN));
    // Another set of options first, then the defaults again, explicitly.
    let mut r = renderer();
    r.set_options(RenderOptions {
        object_shadow: false,
        smooth_pencil: false,
    });
    let other = render_on_base(&mut r, &doc, &b);
    r.set_options(defaults);
    let again = render_on_base(&mut r, &doc, &b);
    assert!(other != again);
    assert!(again == render_on_base(&mut renderer(), &doc, &b));
    assert_matches_golden(
        "arrow_line",
        &render_on_base(&mut r, &arrow_line_doc(1.), &b),
        b.1,
        b.2,
        TOLERANCE,
    );
}

#[test]
fn golden_scale2_matches_scale1_geometry() {
    let b2 = base(2);
    let out = render_on_base(&mut renderer(), &arrow_line_doc(2.), &b2);
    let down = downsample2(&out, b2.1, b2.2);
    assert_matches_golden("arrow_line", &down, 400, 300, 24);
}

#[test]
fn overlay_is_transparent_where_nothing_is_drawn() {
    let (data, w, h) = base(1);
    let doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let mut out = vec![9u8; (w * h * 4) as usize];
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: w,
        out_height: h,
    };
    renderer()
        .render_overlay(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &viewport,
            &mut out,
        )
        .unwrap();
    assert!(out.iter().all(|&b| b == 0));
}

#[test]
fn viewport_crops_and_zooms() {
    let (data, w, h) = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Arrow {
            from: Point::new(120., 125.),
            to: Point::new(200., 125.),
            via: None,
        },
        style(RED, MEDIUM),
    );
    let viewport = Viewport {
        source: Rect::new(100., 50., 200., 150.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    renderer()
        .render_overlay(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &viewport,
            &mut out,
        )
        .unwrap();
    let alpha = |x: usize, y: usize| out[(y * 400 + x) * 4 + 3];
    // The tip: the right edge of the rightmost column clearly covered by the
    // shape (the shadow alone stays under 0.25 alpha, about 64).
    let tip_x = (0..400)
        .rev()
        .find(|&x| (148..=152).any(|y| alpha(x, y) >= 72))
        .unwrap()
        + 1;
    assert!((tip_x as i32 - 200).abs() <= 1, "tip at x {tip_x}");
    // The shaft is centred on y 150: rows 149 and 150 are equally covered.
    let a149 = alpha(150, 149) as i32;
    let a150 = alpha(150, 150) as i32;
    assert!(a149 > 200 && a150 > 200, "shaft rows {a149} {a150}");
    assert!(alpha(150, 140) < 72 && alpha(150, 160) < 72);
}

#[test]
fn buffer_size_mismatch_is_an_error() {
    let (data, w, h) = base(1);
    let doc = arrow_line_doc(1.);
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![7u8; 400 * 300 * 4 - 4];
    let result = renderer().render_overlay(
        &Image {
            data: &data,
            width: w,
            height: h,
        },
        &doc,
        &viewport,
        &mut out,
    );
    assert_eq!(
        result,
        Err(RenderError::BufferSizeMismatch {
            expected: 400 * 300 * 4,
            actual: 400 * 300 * 4 - 4
        })
    );
    assert!(out.iter().all(|&b| b == 7));
    let empty = Viewport {
        source: Rect::new(0., 0., 0., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![7u8; 400 * 300 * 4];
    let result = renderer().render_overlay(
        &Image {
            data: &data,
            width: w,
            height: h,
        },
        &doc,
        &empty,
        &mut out,
    );
    assert_eq!(result, Err(RenderError::EmptyViewport));
}

#[test]
fn degenerate_shapes_from_a_loaded_document_render_without_panic() {
    let (data, w, h) = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let s = plain();
    let pt = Point::new(50., 50.);
    for shape in [
        Shape::Arrow {
            from: pt,
            to: pt,
            via: None,
        },
        Shape::Line { from: pt, to: pt },
        Shape::Rectangle {
            rect: Rect::new(50., 50., 0., 0.),
        },
        Shape::Ellipse {
            rect: Rect::new(50., 50., 0., -1.),
        },
        Shape::Pencil { points: vec![] },
        Shape::Pencil { points: vec![pt] },
        Shape::Highlighter {
            rect: Rect::new(50., 50., 0., 0.),
        },
        Shape::Text {
            origin: pt,
            text: String::new(),
            wrap: None,
        },
        Shape::Blur {
            rect: Rect::new(50., 50., 0., 0.),
            seed: None,
        },
        Shape::Pixelate {
            rect: Rect::new(50., 50., 0., 0.),
            seed: 3,
        },
        Shape::Rectangle {
            rect: Rect::new(f32::NAN, 50., 10., 10.),
        },
        Shape::Line {
            from: Point::new(f32::INFINITY, 0.),
            to: pt,
        },
    ] {
        assert!(
            shape.is_degenerate() || matches!(shape, Shape::Line { .. } | Shape::Rectangle { .. })
        );
        doc.add(shape, s);
    }
    for arrow_style in [
        ArrowStyle::Tapered,
        ArrowStyle::Straight,
        ArrowStyle::Double,
    ] {
        let s = Style { arrow_style, ..s };
        doc.add(
            Shape::Arrow {
                from: pt,
                to: pt,
                via: None,
            },
            s,
        );
        doc.add(
            Shape::Arrow {
                from: pt,
                to: Point::new(50.01, 50.),
                via: None,
            },
            s,
        );
        doc.add(
            Shape::Arrow {
                from: Point::new(f32::NAN, 0.),
                to: pt,
                via: None,
            },
            s,
        );
    }
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    renderer()
        .render_overlay(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &viewport,
            &mut out,
        )
        .unwrap();
}

#[test]
fn shapes_outside_the_image_do_not_panic() {
    let (data, w, h) = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Rectangle {
            rect: Rect::new(-500., -500., 100., 100.),
        },
        plain(),
    );
    doc.add(
        Shape::Rectangle {
            rect: Rect::new(10000., 10000., 50., 50.),
        },
        plain(),
    );
    doc.add(
        Shape::Ellipse {
            rect: Rect::new(-50., -50., 100., 100.),
        },
        Style {
            filled: true,
            ..plain()
        },
    );
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    renderer()
        .render_overlay(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &viewport,
            &mut out,
        )
        .unwrap();
    assert!(
        out.iter().any(|&b| b != 0),
        "the partly visible ellipse is drawn"
    );
}

// MARK: Effects, text, counters, crop and export

const YELLOW: Color = Color::rgb(255, 214, 10);

fn full_viewport() -> Viewport {
    Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    }
}

fn overlay(renderer: &mut Renderer, doc: &Document, base: &(Vec<u8>, u32, u32)) -> Vec<u8> {
    let (data, w, h) = base;
    let mut out = vec![0u8; (w * h * 4) as usize];
    let viewport = Viewport {
        source: Rect::new(0., 0., *w as f32, *h as f32),
        out_width: *w,
        out_height: *h,
    };
    renderer
        .render_overlay(
            &Image {
                data,
                width: *w,
                height: *h,
            },
            doc,
            &viewport,
            &mut out,
        )
        .unwrap();
    out
}

#[test]
fn golden_text_plain_and_boxed() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Text {
            origin: Point::new(30., 40.),
            text: "Hello\nworld".into(),
            wrap: None,
        },
        style(RED, MEDIUM),
    );
    let boxed = |color| Style {
        color,
        text_style: nbs_core::TextStyle::Boxed,
        ..plain()
    };
    doc.add(
        Shape::Text {
            origin: Point::new(220., 60.),
            text: "Note".into(),
            wrap: None,
        },
        boxed(YELLOW),
    );
    doc.add(
        Shape::Text {
            origin: Point::new(220., 160.),
            text: "Note".into(),
            wrap: None,
        },
        boxed(BLUE),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("text_plain_boxed", &out, b.1, b.2);
}

#[test]
fn golden_counters() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    for (i, x) in [80., 200., 320.].into_iter().enumerate() {
        let color = [RED, YELLOW, BLUE][i];
        doc.add(
            Shape::Counter {
                center: Point::new(x, 150.),
                restart: false,
                first: None,
                size: None,
            },
            style(color, MEDIUM),
        );
    }
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("counters", &out, b.1, b.2);
}

#[test]
fn golden_arrow_tapered() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let tapered = |color, stroke_width| Style {
        color,
        stroke_width,
        ..plain()
    };
    assert_eq!(
        plain().arrow_style,
        ArrowStyle::Tapered,
        "new arrows are tapered"
    );
    for (i, w) in [2., 3., 4., 6., 8., 12.].into_iter().enumerate() {
        let y = 30. + i as f32 * 40.;
        doc.add(
            Shape::Arrow {
                from: Point::new(30., y),
                to: Point::new(250., y + 20.),
                via: None,
            },
            tapered(RED, w),
        );
    }
    // Diagonal, and two short ones whose head shrinks to fit.
    doc.add(
        Shape::Arrow {
            from: Point::new(370., 270.),
            to: Point::new(290., 40.),
            via: None,
        },
        tapered(BLUE, 6.),
    );
    doc.add(
        Shape::Arrow {
            from: Point::new(300., 270.),
            to: Point::new(330., 250.),
            via: None,
        },
        tapered(GREEN, 8.),
    );
    doc.add(
        Shape::Arrow {
            from: Point::new(270., 120.),
            to: Point::new(280., 120.),
            via: None,
        },
        tapered(GREEN, 4.),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("arrow_tapered", &out, b.1, b.2);
}

#[test]
fn golden_arrow_double() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let double = |color, stroke_width| Style {
        color,
        stroke_width,
        arrow_style: ArrowStyle::Double,
        ..plain()
    };
    doc.add(
        Shape::Arrow {
            from: Point::new(40., 40.),
            to: Point::new(300., 200.),
            via: None,
        },
        double(RED, MEDIUM),
    );
    doc.add(
        Shape::Arrow {
            from: Point::new(40., 260.),
            to: Point::new(360., 260.),
            via: None,
        },
        double(BLUE, THICK),
    );
    doc.add(
        Shape::Arrow {
            from: Point::new(330., 40.),
            to: Point::new(360., 70.),
            via: None,
        },
        double(GREEN, MEDIUM),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("arrow_double", &out, b.1, b.2);
}

#[test]
fn golden_text_outlined() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let outlined = |color, font_size| Style {
        color,
        font_size,
        text_style: nbs_core::TextStyle::Outlined,
        ..plain()
    };
    doc.add(
        Shape::Text {
            origin: Point::new(30., 30.),
            text: "Outlined\ntext".into(),
            wrap: None,
        },
        outlined(RED, 24.),
    );
    doc.add(
        Shape::Text {
            origin: Point::new(30., 150.),
            text: "Yellow".into(),
            wrap: None,
        },
        outlined(YELLOW, 32.),
    );
    doc.add(
        Shape::Text {
            origin: Point::new(220., 60.),
            text: "White".into(),
            wrap: None,
        },
        outlined(Color::WHITE, 18.),
    );
    doc.add(
        Shape::Text {
            origin: Point::new(220., 160.),
            text: "Black".into(),
            wrap: None,
        },
        outlined(Color::BLACK, 18.),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("text_outlined", &out, b.1, b.2);
}

#[test]
fn golden_counter_letters() {
    use nbs_core::CounterStyle;
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let counter = |color, counter_style| Style {
        color,
        counter_style,
        ..plain()
    };
    // A, B; then a run of Roman numerals from I, the eighth "VIII" wider.
    doc.add(
        Shape::Counter {
            center: Point::new(50., 50.),
            restart: false,
            first: None,
            size: None,
        },
        counter(RED, CounterStyle::UpperLetters),
    );
    doc.add(
        Shape::Counter {
            center: Point::new(110., 50.),
            restart: false,
            first: None,
            size: None,
        },
        counter(RED, CounterStyle::LowerLetters),
    );
    for i in 0..8 {
        let at = Point::new(50. + (i % 4) as f32 * 80., 130. + (i / 4) as f32 * 60.);
        doc.add(
            Shape::Counter {
                center: at,
                restart: i == 0,
                first: None,
                size: None,
            },
            counter(BLUE, CounterStyle::Roman),
        );
    }
    doc.add(
        Shape::Counter {
            center: Point::new(330., 50.),
            restart: false,
            first: None,
            size: None,
        },
        Style {
            stroke_width: THICK,
            ..counter(YELLOW, CounterStyle::Numbers)
        },
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("counter_letters", &out, b.1, b.2);
}

#[test]
fn a_format_1_document_draws_as_it_always_did() {
    // The scenes of two goldens drawn before format 2, as format 1 saved them.
    let style = |c: Color, stroke: &str| {
        format!(
            r#"{{"color":{{"r":{},"g":{},"b":{},"a":255}},"stroke":"{stroke}","filled":false,"text_style":"plain","font_size":18.0}}"#,
            c.r, c.g, c.b
        )
    };
    let arrows = format!(
        r#"{{"format":1,"image_size":{{"w":400.0,"h":300.0}},"scale":1.0,"annotations":[
        {{"id":1,"shape":{{"type":"arrow","from":{{"x":40.0,"y":40.0}},"to":{{"x":300.0,"y":200.0}}}},"style":{}}},
        {{"id":2,"shape":{{"type":"line","from":{{"x":40.0,"y":260.0}},"to":{{"x":360.0,"y":260.0}}}},"style":{}}}
        ],"crop":null,"next_id":3}}"#,
        style(RED, "medium"),
        style(BLUE, "large"),
    );
    let counters = format!(
        r#"{{"format":1,"image_size":{{"w":400.0,"h":300.0}},"scale":1.0,"annotations":[
        {{"id":1,"shape":{{"type":"counter","center":{{"x":80.0,"y":150.0}}}},"style":{}}},
        {{"id":2,"shape":{{"type":"counter","center":{{"x":200.0,"y":150.0}}}},"style":{}}},
        {{"id":3,"shape":{{"type":"counter","center":{{"x":320.0,"y":150.0}}}},"style":{}}}
        ],"crop":null,"next_id":4}}"#,
        style(RED, "large"),
        style(YELLOW, "small"),
        style(BLUE, "medium"),
    );
    let b = base(1);
    let doc = Document::from_json(&arrows).unwrap();
    assert_matches_golden(
        "arrow_line",
        &render_on_base(&mut renderer(), &doc, &b),
        b.1,
        b.2,
        TOLERANCE,
    );
    let doc = Document::from_json(&counters).unwrap();
    assert_matches_golden(
        "counters",
        &render_on_base(&mut renderer(), &doc, &b),
        b.1,
        b.2,
        TOLERANCE,
    );
}

#[test]
fn golden_spotlight_rounded() {
    use nbs_core::document::SpotlightForm;
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    // A rectangle beneath is dimmed with the rest.
    doc.add(
        Shape::Rectangle {
            rect: Rect::new(20., 200., 120., 70.),
        },
        style(RED, MEDIUM),
    );
    doc.add(
        Shape::Spotlight {
            rect: Rect::new(110., 60., 180., 110.),
            form: SpotlightForm::RoundedRect,
            strength: 0.5,
        },
        plain(),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    let px = |x: usize, y: usize| out[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4].to_vec();
    let base_px = |x: usize, y: usize| b.0[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4].to_vec();
    assert_eq!(px(200, 110), base_px(200, 110), "inside: untouched");
    assert!(
        px(111, 61)[0] < base_px(111, 61)[0],
        "the rounded corner is dimmed"
    );
    assert!(px(30, 150)[0] < base_px(30, 150)[0], "outside is dimmed");
    assert_golden("spotlight_rounded", &out, b.1, b.2);
}

#[test]
fn golden_spotlight_ellipse_over_arrow() {
    use nbs_core::document::SpotlightForm;
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Spotlight {
            rect: Rect::new(150., 80., 200., 140.),
            form: SpotlightForm::Ellipse,
            strength: 0.7,
        },
        plain(),
    );
    // Drawn above the spotlight: not dimmed.
    doc.add(
        Shape::Arrow {
            from: Point::new(40., 260.),
            to: Point::new(170., 160.),
            via: None,
        },
        Style {
            color: YELLOW,
            stroke_width: 6.,
            ..plain()
        },
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("spotlight_ellipse_over_arrow", &out, b.1, b.2);
}

#[test]
fn golden_highlighter() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Highlighter {
            rect: Rect::new(25., 22., 300., 26.),
        },
        style(YELLOW, MEDIUM),
    );
    doc.add(
        Shape::Highlighter {
            rect: Rect::new(60., 112., 280., 26.),
        },
        style(Color::rgb(120, 230, 90), MEDIUM),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    // The bars stay black; the grey becomes tinted.
    let px = |x: usize, y: usize| &out[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4];
    assert_eq!(px(35, 35)[..3], [0, 0, 0]);
    let grey = &b.0[(26 * 400 + 200) * 4..(26 * 400 + 200) * 4 + 4];
    let tinted = px(200, 26);
    assert!(
        tinted[0] <= grey[0] && tinted[2] < grey[2] - 30,
        "{tinted:?} vs {grey:?}"
    );
    assert_golden("highlighter", &out, b.1, b.2);
}

#[test]
fn golden_marker() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let at = |points: &[(f32, f32)]| Shape::Marker {
        points: points.iter().map(|(x, y)| Point::new(*x, *y)).collect(),
    };
    doc.add(
        at(&[(30., 40.), (180., 40.), (360., 40.)]),
        style(YELLOW, 10.),
    );
    doc.add(
        at(&[(60., 220.), (120., 120.), (200., 220.), (300., 120.)]),
        style(RED, 15.),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("marker", &out, b.1, b.2);
}

#[test]
fn golden_fancy_and_bent_double_arrows() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let mut add = |from: (f32, f32), via: Option<(f32, f32)>, to: (f32, f32), arrow_style| {
        doc.add(
            Shape::Arrow {
                from: Point::new(from.0, from.1),
                to: Point::new(to.0, to.1),
                via: via.map(|(x, y)| Point::new(x, y)),
            },
            Style {
                arrow_style,
                ..style(RED, 7.)
            },
        );
    };
    add((40., 60.), None, (200., 60.), ArrowStyle::Fancy);
    add((240., 30.), None, (360., 120.), ArrowStyle::Fancy);
    add(
        (40., 220.),
        Some((120., 130.)),
        (200., 220.),
        ArrowStyle::Double,
    );
    add(
        (240., 200.),
        Some((300., 200.)),
        (360., 200.),
        ArrowStyle::Double,
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("fancy_and_bent_double_arrows", &out, b.1, b.2);
}

#[test]
fn golden_counter_sizes() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let mut x = 30.;
    for (i, size) in COUNTER_SIZES.into_iter().enumerate() {
        doc.add(
            Shape::Counter {
                center: Point::new(x, 150.),
                restart: i == 0,
                first: (i == 0).then_some(7),
                size: Some(size),
            },
            plain(),
        );
        x += 40. + size;
    }
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("counter_sizes", &out, b.1, b.2);
}

fn blur_pixelate_doc() -> Document {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Blur {
            rect: Rect::new(20., 20., 170., 120.),
            seed: None,
        },
        plain(),
    );
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(210., 20., 170., 120.),
            seed: 7,
        },
        plain(),
    );
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(100., 160., 200., 110.),
            seed: 8,
        },
        plain(),
    );
    doc
}

#[test]
fn golden_blur_and_pixelate() {
    let b = base(1);
    let out = render_on_base(&mut renderer(), &blur_pixelate_doc(), &b);
    assert_golden("blur_pixelate", &out, b.1, b.2);
}

#[test]
fn golden_secure_blur() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Blur {
            rect: Rect::new(20., 20., 170., 120.),
            seed: Some(7),
        },
        plain(),
    );
    doc.add(
        Shape::Blur {
            rect: Rect::new(100., 160., 200., 110.),
            seed: Some(8),
        },
        plain(),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    assert_golden("secure_blur", &out, b.1, b.2);
}

#[test]
fn golden_black_out() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::BlackOut {
            rect: Rect::new(30.4, 25.6, 160.2, 70.),
        },
        plain(),
    );
    doc.add(
        Shape::BlackOut {
            rect: Rect::new(240., 170., 130., 60.),
        },
        plain(),
    );
    // A blur half over the second black-out reads the black beneath it.
    doc.add(
        Shape::Blur {
            rect: Rect::new(200., 150., 100., 100.),
            seed: None,
        },
        plain(),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    let px = |x: usize, y: usize| &out[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4];
    assert_eq!(px(30, 25), [0, 0, 0, 255], "snapped outward");
    assert_eq!(px(190, 95), [0, 0, 0, 255]);
    assert_ne!(px(29, 50), [0, 0, 0, 255]);
    assert_ne!(px(191, 50), [0, 0, 0, 255]);
    assert_golden("black_out", &out, b.1, b.2);
}

#[test]
fn old_documents_with_blur_and_pixelate_still_load() {
    // A document as an earlier version saved it, before black-out existed.
    let json = r#"{"format":1,"image_size":{"w":400.0,"h":300.0},"scale":1.0,"annotations":[
        {"id":1,"shape":{"type":"blur","rect":{"x":20.0,"y":20.0,"w":170.0,"h":120.0}},
         "style":{"color":{"r":242,"g":61,"b":61,"a":255},"stroke":"medium","filled":false,"text_style":"plain","font_size":18.0}},
        {"id":2,"shape":{"type":"pixelate","rect":{"x":210.0,"y":20.0,"w":170.0,"h":120.0},"seed":7},
         "style":{"color":{"r":242,"g":61,"b":61,"a":255},"stroke":"medium","filled":false,"text_style":"plain","font_size":18.0}}
        ],"crop":null,"next_id":3}"#;
    let doc = Document::from_json(json).unwrap();
    assert_eq!(
        doc.annotations[0].shape,
        Shape::Blur {
            rect: Rect::new(20., 20., 170., 120.),
            seed: None
        }
    );
    assert_eq!(
        doc.annotations[1].shape,
        Shape::Pixelate {
            rect: Rect::new(210., 20., 170., 120.),
            seed: 7
        }
    );
    assert_eq!(nbs_core::render::redaction_rects(&doc).len(), 2);
    let (data, w, h) = base(1);
    let mut out = vec![0u8; (w * h * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &mut out,
        )
        .unwrap();
    let mut expected = Document::new(Size::new(400., 300.), 1.).unwrap();
    expected.add(
        Shape::Blur {
            rect: Rect::new(20., 20., 170., 120.),
            seed: None,
        },
        plain(),
    );
    expected.add(
        Shape::Pixelate {
            rect: Rect::new(210., 20., 170., 120.),
            seed: 7,
        },
        plain(),
    );
    let mut same = vec![0u8; (w * h * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &expected,
            &mut same,
        )
        .unwrap();
    assert!(out == same, "renders as it always did");
    assert!(out != data, "the redactions are drawn");
}

#[test]
fn pixelate_is_deterministic_for_a_seed_and_differs_between_seeds() {
    let b = base(1);
    let doc = blur_pixelate_doc();
    let first = overlay(&mut renderer(), &doc, &b);
    let second = overlay(&mut renderer(), &doc, &b);
    assert_eq!(first, second);
    let mut other = doc.clone();
    if let Shape::Pixelate { seed, .. } = &mut other.annotations[1].shape {
        *seed += 1;
    }
    assert_ne!(first, overlay(&mut renderer(), &other, &b));
}

#[test]
fn pixelate_block_does_not_equal_plain_mean() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    // 10-point blocks at scale 1: 10 px, aligned to the rect's origin.
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(100., 100., 100., 60.),
            seed: 1,
        },
        plain(),
    );
    let out = overlay(&mut renderer(), &doc, &b);
    let mut differing = 0;
    for by in 0..6 {
        for bx in 0..10 {
            let (x0, y0) = (100 + bx * 10, 100 + by * 10);
            let mut mean = 0u32;
            for y in y0..y0 + 10 {
                for x in x0..x0 + 10 {
                    mean += b.0[(y * 400 + x) * 4] as u32;
                }
            }
            let mean = (mean as f32 / 100.0).round() as i32;
            let got = out[((y0 + 5) * 400 + x0 + 5) * 4] as i32;
            if (got - mean).abs() >= 1 {
                differing += 1;
            }
        }
    }
    assert!(differing >= 1, "every block equals its plain mean");
}

#[test]
fn blur_region_partly_outside_image_is_clamped() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Blur {
            rect: Rect::new(350., 250., 200., 200.),
            seed: None,
        },
        plain(),
    );
    let out = overlay(&mut renderer(), &doc, &b);
    for y in 0..300 {
        for x in 0..400 {
            let a = out[(y * 400 + x) * 4 + 3];
            if x < 350 || y < 250 {
                assert_eq!(a, 0, "pixel ({x},{y}) outside the blur was touched");
            } else {
                assert_eq!(a, 255);
            }
        }
    }
}

#[test]
fn final_size_rounds_crop_outward_and_clamps() {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    assert_eq!(Renderer::final_size(&doc), (400, 300));
    doc.stage.canvas = Some(Rect {
        x: 10.4,
        y: 10.4,
        w: 100.2,
        h: 50.2,
    });
    assert_eq!(Renderer::final_size(&doc), (101, 51));
    // A canvas reaching past the capture now extends the image (crop
    // outward); one wholly clear of it is still ignored.
    doc.stage.canvas = Some(Rect {
        x: 350.,
        y: 250.,
        w: 500.,
        h: 500.,
    });
    assert_eq!(Renderer::final_size(&doc), (500, 500));
    doc.stage.canvas = Some(Rect {
        x: 900.,
        y: 900.,
        w: 10.,
        h: 10.,
    });
    assert_eq!(Renderer::final_size(&doc), (400, 300));
}

#[test]
fn golden_final_with_crop() {
    let (data, w, h) = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Arrow {
            from: Point::new(60., 60.),
            to: Point::new(260., 180.),
            via: None,
        },
        style(RED, THICK),
    );
    doc.add(
        Shape::Rectangle {
            rect: Rect::new(300., 20., 80., 80.),
        },
        style(BLUE, MEDIUM),
    );
    doc.stage.canvas = Some(Rect::new(40., 40., 240., 160.));
    let (fw, fh) = Renderer::final_size(&doc);
    assert_eq!((fw, fh), (240, 160));
    let mut out = vec![0u8; (fw * fh * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &mut out,
        )
        .unwrap();
    assert_golden("final_with_crop", &out, fw, fh);
    let mut wrong = vec![0u8; 16];
    assert!(matches!(
        renderer().render_final(
            &Image {
                data: &data,
                width: w,
                height: h
            },
            &doc,
            &mut wrong
        ),
        Err(RenderError::BufferSizeMismatch { .. })
    ));
}

#[test]
fn trivial_stage_exports_the_same_pixels_as_before() {
    // The document of `golden_final_with_crop` as format 2 saved it, with a
    // crop: it loads with a trivial stage and exports its golden exactly.
    let (data, w, h) = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Arrow {
            from: Point::new(60., 60.),
            to: Point::new(260., 180.),
            via: None,
        },
        style(RED, THICK),
    );
    doc.add(
        Shape::Rectangle {
            rect: Rect::new(300., 20., 80., 80.),
        },
        style(BLUE, MEDIUM),
    );
    let mut v: serde_json::Value = serde_json::from_str(&doc.to_json()).unwrap();
    v["format"] = 2.into();
    v.as_object_mut().unwrap().remove("stage");
    v["crop"] = serde_json::json!({"x": 40.0, "y": 40.0, "w": 240.0, "h": 160.0});
    let loaded = Document::from_json(&v.to_string()).unwrap();
    assert!(loaded.stage.is_trivial(Size::new(400., 300.)));
    let (fw, fh) = Renderer::final_size(&loaded);
    assert_eq!((fw, fh), (240, 160));
    let mut out = vec![0u8; (fw * fh * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &loaded,
            &mut out,
        )
        .unwrap();
    assert_matches_golden("final_with_crop", &out, fw, fh, 0);
}

#[test]
fn final_without_annotations_equals_base() {
    let (data, w, h) = base(1);
    let doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let mut out = vec![0u8; (w * h * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &mut out,
        )
        .unwrap();
    assert!(out == data);
}

#[test]
fn final_render_of_a_6k_retina_image_completes() {
    // Slow in debug builds: runs only with NBS_SLOW_TESTS=1.
    if std::env::var("NBS_SLOW_TESTS").as_deref() != Ok("1") {
        eprintln!("skipped: set NBS_SLOW_TESTS=1 to run");
        return;
    }
    let (w, h) = (6016u32, 3384u32);
    let data: Vec<u8> = (0..w * h)
        .flat_map(|i| {
            let v = (i % 251) as u8;
            [v, v, v, 255]
        })
        .collect();
    let mut doc = Document::new(Size::new(w as f32, h as f32), 2.).unwrap();
    doc.add(
        Shape::Blur {
            rect: Rect::new(1000., 800., 2400., 1400.),
            seed: None,
        },
        plain(),
    );
    doc.add(
        Shape::Arrow {
            from: Point::new(200., 200.),
            to: Point::new(5000., 3000.),
            via: None,
        },
        plain(),
    );
    let start = std::time::Instant::now();
    let mut out = vec![0u8; (w * h * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &mut out,
        )
        .unwrap();
    eprintln!("6K final render: {:?}", start.elapsed());
    assert!(out.iter().any(|&b| b != 0));
}

#[test]
fn measure_text_grows_with_content() {
    let mut r = renderer();
    let one = r.measure_text("a", 18.);
    let two = r.measure_text("aa", 18.);
    let lines = r.measure_text("a\na", 18.);
    assert!(two.w > one.w, "{two:?} vs {one:?}");
    assert!(lines.h > one.h);
    assert!(
        (one.h - 18. * 1.25).abs() < 0.01,
        "line height 1.25: {one:?}"
    );
    assert_eq!(r.measure_text("", 18.).w, 0.);
}

#[test]
fn bundled_only_renders_uncovered_text_without_panic() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Text {
            origin: Point::new(50., 50.),
            text: "你好".into(),
            wrap: None,
        },
        style(RED, MEDIUM),
    );
    let out = overlay(&mut renderer(), &doc, &b);
    assert!(out.iter().any(|&b| b != 0));
}

#[test]
#[ignore = "macOS only, run by hand: needs the system's CJK fonts"]
fn system_fallback_draws_cjk_differently_from_notdef() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Text {
            origin: Point::new(50., 50.),
            text: "你好".into(),
            wrap: None,
        },
        style(RED, MEDIUM),
    );
    let bundled = overlay(&mut renderer(), &doc, &b);
    let system = overlay(&mut Renderer::new(FontFallback::System), &doc, &b);
    assert_ne!(bundled, system);
}

#[test]
fn default_font_is_inter() {
    assert_eq!(nbs_core::render::DEFAULT_FONT_FAMILY, "Inter");
    let data = nbs_core::render::default_font_data();
    assert!(data.len() > 100_000);
    assert_eq!(&data[..4], &[0, 1, 0, 0], "a TrueType font");
}

#[test]
fn crop_dims_the_outside_in_the_overlay() {
    let b = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.stage.canvas = Some(Rect::new(100., 100., 100., 100.));
    let out = overlay(&mut renderer(), &doc, &b);
    let alpha = |x: usize, y: usize| out[(y * 400 + x) * 4 + 3];
    assert_eq!(alpha(10, 10), 128);
    assert_eq!(alpha(150, 150), 0);
    let _ = full_viewport();
}

// MARK: Redaction: effects sample the composite and replace pixels

/// A 400x300 opaque base with a high-contrast "secret": a fine checkerboard
/// of pure red and pure green, 2-pixel cells.
fn secret_base() -> (Vec<u8>, u32, u32) {
    let (w, h) = (400u32, 300u32);
    let data = (0..w * h)
        .flat_map(|i| {
            let (x, y) = (i % w, i / w);
            if (x / 2 + y / 2) % 2 == 0 {
                [255, 0, 0, 255]
            } else {
                [0, 255, 0, 255]
            }
        })
        .collect();
    (data, w, h)
}

fn multiply(px: &[u8], c: Color) -> [u8; 3] {
    let f = |v: u8, k: u8| (v as f32 * (0.7 + 0.3 * k as f32 / 255.0)).round() as u8;
    [f(px[0], c.r), f(px[1], c.g), f(px[2], c.b)]
}

fn near(a: &[u8], b: &[u8], tol: u8) -> bool {
    a.iter().zip(b).all(|(x, y)| x.abs_diff(*y) <= tol)
}

#[test]
fn highlighter_over_pixelate_multiplies_the_pixelated_pixels() {
    let b = secret_base();
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(100., 100., 100., 100.),
            seed: 5,
        },
        plain(),
    );
    let pixelated = render_on_base(&mut renderer(), &doc, &b);
    doc.add(
        Shape::Highlighter {
            rect: Rect::new(120., 120., 60., 60.),
        },
        style(YELLOW, MEDIUM),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    let mut differs_from_original = 0;
    for y in 125..175 {
        for x in 125..175 {
            let i = (y * 400 + x) * 4;
            let expected = multiply(&pixelated[i..i + 4], YELLOW);
            assert!(
                near(&out[i..i + 3], &expected, 3),
                "({x},{y}): {:?} vs {:?}",
                &out[i..i + 3],
                expected
            );
            if !near(&out[i..i + 3], &multiply(&b.0[i..i + 4], YELLOW), 20) {
                differs_from_original += 1;
            }
        }
    }
    assert!(
        differs_from_original > 2000,
        "only {differs_from_original} pixels differ from the original"
    );
}

#[test]
fn blur_above_pixelate_samples_the_pixelated_pixels() {
    let b = secret_base();
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(50., 50., 300., 200.),
            seed: 9,
        },
        plain(),
    );
    let pixelated = render_on_base(&mut renderer(), &doc, &b);
    let mut blur_only = Document::new(Size::new(400., 300.), 1.).unwrap();
    blur_only.add(
        Shape::Blur {
            rect: Rect::new(150., 100., 100., 100.),
            seed: None,
        },
        plain(),
    );
    let expected = render_on_base(&mut renderer(), &blur_only, &(pixelated, 400, 300));
    doc.add(
        Shape::Blur {
            rect: Rect::new(150., 100., 100., 100.),
            seed: None,
        },
        plain(),
    );
    let out = render_on_base(&mut renderer(), &doc, &b);
    for y in 100..200 {
        for x in 150..250 {
            let i = (y * 400 + x) * 4;
            assert!(near(&out[i..i + 4], &expected[i..i + 4], 2), "({x},{y})");
        }
    }
}

#[test]
fn an_arrow_under_a_highlighter_stays_visible_and_tinted() {
    let (data, w, h) = base(1);
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Line {
            from: Point::new(60., 200.),
            to: Point::new(340., 200.),
        },
        style(BLUE, THICK),
    );
    let before = render_on_base(&mut renderer(), &doc, &(data.clone(), w, h));
    doc.add(
        Shape::Highlighter {
            rect: Rect::new(40., 185., 320., 30.),
        },
        style(YELLOW, MEDIUM),
    );
    let out = render_on_base(&mut renderer(), &doc, &(data, w, h));
    let i = (200 * 400 + 200) * 4;
    let expected = multiply(&before[i..i + 4], YELLOW);
    assert!(
        near(&out[i..i + 3], &expected, 3),
        "{:?} vs {:?}",
        &out[i..i + 3],
        expected
    );
    assert!(
        out[i + 2] > 0 && out[i + 2] < before[i + 2],
        "the line is still there, tinted"
    );
}

#[test]
fn changing_a_lower_pixelate_invalidates_the_cached_highlighter() {
    let b = secret_base();
    let mut r = renderer();
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let pix = doc.add(
        Shape::Pixelate {
            rect: Rect::new(100., 100., 100., 100.),
            seed: 5,
        },
        plain(),
    );
    doc.add(
        Shape::Highlighter {
            rect: Rect::new(120., 120., 60., 60.),
        },
        style(YELLOW, MEDIUM),
    );
    let _ = overlay(&mut r, &doc, &b);
    // Move the pixelate away: the highlighter must now show the original.
    doc.get_mut(pix).unwrap().shape.translate(200., 0.);
    let moved = overlay(&mut r, &doc, &b);
    assert_eq!(
        moved,
        overlay(&mut renderer(), &doc, &b),
        "stale highlighter patch after a move"
    );
    doc.remove(pix);
    let deleted = overlay(&mut r, &doc, &b);
    assert_eq!(
        deleted,
        overlay(&mut renderer(), &doc, &b),
        "stale highlighter patch after a delete"
    );
}

#[test]
fn pixelate_replaces_translucent_pixels_in_the_export() {
    // Transparent except a 50%-alpha secret checkerboard.
    let (w, h) = (400u32, 300u32);
    let data: Vec<u8> = (0..w * h)
        .flat_map(|i| {
            let (x, y) = (i % w, i / w);
            let inside = (100..200).contains(&x) && (100..200).contains(&y);
            if !inside {
                [0, 0, 0, 0]
            } else if (x / 2 + y / 2) % 2 == 0 {
                [128, 0, 0, 128]
            } else {
                [0, 128, 0, 128]
            }
        })
        .collect();
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(100., 100., 100., 100.),
            seed: 2,
        },
        plain(),
    );
    let mut out = vec![0u8; (w * h * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            &doc,
            &mut out,
        )
        .unwrap();
    let patch_alone = overlay(&mut renderer(), &doc, &(data.clone(), w, h));
    for y in 100..200usize {
        for x in 100..200usize {
            let i = (y * 400 + x) * 4;
            assert_eq!(
                &out[i..i + 4],
                &patch_alone[i..i + 4],
                "({x},{y}) blends the original"
            );
            // Uniform inside each 10-pixel block: no original detail left.
            let (bx, by) = (100 + (x - 100) / 10 * 10, 100 + (y - 100) / 10 * 10);
            let j = (by * 400 + bx) * 4;
            assert_eq!(
                &out[i..i + 4],
                &out[j..j + 4],
                "({x},{y}) is not uniform in its block"
            );
        }
    }
}

/// The overlay and the export of `doc` on the golden base.
fn overlay_and_final(doc: &Document) -> (Vec<u8>, Vec<u8>) {
    let (data, w, h) = base(1);
    let over = overlay(&mut renderer(), doc, &(data.clone(), w, h));
    let mut fin = vec![0u8; (w * h * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            doc,
            &mut fin,
        )
        .unwrap();
    (over, fin)
}

fn one(shape: Shape) -> Document {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.add(shape, plain());
    doc
}

#[test]
fn a_pixelate_far_larger_than_the_image_renders_like_one_cut_at_its_edge() {
    // Built directly, bypassing the bounds that paste and loading apply. The block grid stays anchored at the rectangle's corner, so
    // the comparison keeps that corner and cuts the far sides at the image.
    for (huge, cut) in [
        (
            Rect::new(100., 50., 1e9, 150.),
            Rect::new(100., 50., 300., 150.),
        ),
        (
            Rect::new(100., 50., 150., 1e9),
            Rect::new(100., 50., 150., 250.),
        ),
        (
            Rect::new(100.5, 50., 1e9, 1e9),
            Rect::new(100.5, 50., 299.5, 250.),
        ),
    ] {
        let start = std::time::Instant::now();
        let big = overlay_and_final(&one(Shape::Pixelate {
            rect: huge,
            seed: 11,
        }));
        eprintln!("{huge:?}: {:?}", start.elapsed());
        let small = overlay_and_final(&one(Shape::Pixelate {
            rect: cut,
            seed: 11,
        }));
        assert!(big.0 == small.0, "overlay of {huge:?}");
        assert!(big.1 == small.1, "export of {huge:?}");
    }
}

#[test]
fn redactions_far_larger_than_the_image_render_within_it() {
    let shapes = [
        Shape::Pixelate {
            rect: Rect::new(-1e9, -1e9, 2e9, 2e9),
            seed: 3,
        },
        Shape::Pixelate {
            rect: Rect::new(-3e38, 10., f32::MAX, 20.),
            seed: 3,
        },
        Shape::Blur {
            rect: Rect::new(-1e9, -1e9, 2e9, 2e9),
            seed: None,
        },
        Shape::BlackOut {
            rect: Rect::new(-1e9, -1e9, 2e9, 2e9),
        },
    ];
    for shape in shapes {
        let (over, fin) = overlay_and_final(&one(shape.clone()));
        let covered = if matches!(shape, Shape::Pixelate { rect, .. } if rect.h == 20.) {
            10..30
        } else {
            0..300
        };
        for y in covered {
            for x in 0..400 {
                assert_eq!(
                    over[(y * 400 + x) * 4 + 3],
                    255,
                    "{shape:?} replaces {x},{y}"
                );
                assert_eq!(fin[(y * 400 + x) * 4 + 3], 255);
            }
        }
    }
}

#[test]
fn redaction_rects_are_snapped_clamped_and_follow_the_annotation() {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    let blur = doc.add(
        Shape::Blur {
            rect: Rect::new(10.4, 20.6, 50.2, 30.),
            seed: None,
        },
        plain(),
    );
    doc.add(
        Shape::Pixelate {
            rect: Rect::new(350.5, 250., 100., -60.),
            seed: 1,
        },
        plain(),
    );
    doc.add(
        Shape::Highlighter {
            rect: Rect::new(0., 0., 50., 50.),
        },
        plain(),
    );
    doc.add(
        Shape::Blur {
            rect: Rect::new(900., 900., 10., 10.),
            seed: None,
        },
        plain(),
    );
    let rects = nbs_core::render::redaction_rects(&doc);
    assert_eq!(
        rects,
        vec![
            Rect::new(10., 20., 51., 31.),
            Rect::new(350., 190., 50., 60.)
        ]
    );
    doc.get_mut(blur).unwrap().shape.translate(5., 0.);
    assert_eq!(
        nbs_core::render::redaction_rects(&doc)[0],
        Rect::new(15., 20., 51., 31.)
    );
}

// MARK: Backgrounds

/// The final render of `doc` on the 400x300 fixture.
fn final_of(doc: &Document) -> (Vec<u8>, u32, u32) {
    let (data, w, h) = base(1);
    let (fw, fh) = Renderer::final_size(doc);
    let mut out = vec![0u8; (fw * fh * 4) as usize];
    renderer()
        .render_final(
            &Image {
                data: &data,
                width: w,
                height: h,
            },
            doc,
            &mut out,
        )
        .unwrap();
    (out, fw, fh)
}

#[test]
fn golden_background_gradient_3() {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.stage.background = Some(Background::default());
    // An arrow from the capture out over the padding.
    doc.add(
        Shape::Arrow {
            from: Point::new(200., 150.),
            to: Point::new(430., 320.),
            via: None,
        },
        style(RED, THICK),
    );
    let (out, w, h) = final_of(&doc);
    assert_eq!((w, h), (560, 460));
    assert_golden("background_gradient_3", &out, w, h);
}

#[test]
fn golden_background_plain_inset() {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.stage.canvas = Some(Rect::new(20., 20., 300., 200.));
    doc.stage.background = Some(Background {
        fill: Fill::Color(Color::rgb(0xF2, 0xEE, 0xE6)),
        padding: 40.,
        inset: 24.,
        shadow: 0.2,
        corners: 8.,
        ..Background::default()
    });
    let (out, w, h) = final_of(&doc);
    assert_eq!((w, h), (300 + 48 + 80, 200 + 48 + 80));
    assert_golden("background_plain_inset", &out, w, h);
}

#[test]
fn golden_background_transparent_aligned_end() {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.stage.background = Some(Background {
        fill: Fill::Transparent,
        padding: 32.,
        shadow: 0.6,
        corners: 16.,
        alignment: Alignment {
            h: Place::End,
            v: Place::End,
        },
        ratio: FrameRatio::Ratio { w: 1, h: 1 },
        ..Background::default()
    });
    let (out, w, h) = final_of(&doc);
    assert_eq!((w, h), (432, 432));
    assert_eq!(out[3], 0, "the top-left corner is clear");
    let alpha = |x: u32, y: u32| out[(y * w + x) as usize * 4 + 3];
    assert_eq!(alpha(w - 1, h - 1), 255, "square on the frame's corner");
    assert!(
        alpha(w - 400, h - 300) < 128,
        "the corner inside the frame is rounded off, only shadow there"
    );
    assert_golden("background_transparent_aligned_end", &out, w, h);
}

#[test]
fn golden_background_blurred_dark() {
    let mut doc = Document::new(Size::new(400., 300.), 1.).unwrap();
    doc.stage.background = Some(Background {
        fill: Fill::Blurred { tone: Tone::Dark },
        padding: 48.,
        ..Background::default()
    });
    doc.add(
        Shape::BlackOut {
            rect: Rect::new(40., 40., 120., 40.),
        },
        plain(),
    );
    let (out, w, h) = final_of(&doc);
    assert_eq!((w, h), (496, 396));
    assert_golden("background_blurred_dark", &out, w, h);
}

/// Curved arrows bent three ways, one of them sharply and one short.
#[test]
fn golden_curved_arrows() {
    let base = base(1);
    let mut doc = Document::new(Size::new(base.1 as f32, base.2 as f32), 1.0).unwrap();
    let curved = |color, stroke_width| Style {
        color,
        stroke_width,
        arrow_style: ArrowStyle::Curved,
        ..plain()
    };
    let arrow = |from: (f32, f32), via: (f32, f32), to: (f32, f32)| Shape::Arrow {
        from: Point::new(from.0, from.1),
        to: Point::new(to.0, to.1),
        via: Some(Point::new(via.0, via.1)),
    };
    doc.add(
        arrow((40., 220.), (180., 80.), (340., 200.)),
        curved(RED, MEDIUM),
    );
    doc.add(
        arrow((60., 270.), (200., 285.), (360., 250.)),
        curved(BLUE, THICK),
    );
    doc.add(
        arrow((230., 40.), (330., 60.), (240., 90.)),
        curved(GREEN, MEDIUM),
    );
    let mut r = renderer();
    let out = render_on_base(&mut r, &doc, &base);
    assert_golden("curved_arrows", &out, base.1, base.2);
}

/// The blocks of the three boxed styles, and a paragraph wrapped to a column.
#[test]
fn golden_text_styles_and_a_paragraph() {
    let base = base(1);
    let mut doc = Document::new(Size::new(base.1 as f32, base.2 as f32), 1.0).unwrap();
    let text = |x: f32, y: f32, text: &str, wrap| Shape::Text {
        origin: Point::new(x, y),
        text: text.into(),
        wrap,
    };
    let styled = |color, text_style| Style {
        color,
        text_style,
        font_size: 24.0,
        ..plain()
    };
    doc.add(text(30., 30., "Boxed", None), styled(RED, TextStyle::Boxed));
    doc.add(
        text(30., 90., "Rounded", None),
        styled(BLUE, TextStyle::RoundedBoxed),
    );
    doc.add(
        text(30., 150., "Square", None),
        styled(GREEN, TextStyle::MonospacedBoxed),
    );
    doc.add(
        text(
            190.,
            30.,
            "A long label wraps between words and stays on the left.",
            Some(180.),
        ),
        styled(RED, TextStyle::Plain),
    );
    let mut r = renderer();
    let out = render_on_base(&mut r, &doc, &base);
    assert_golden("text_styles", &out, base.1, base.2);
}
