//! One annotation on the app-level clipboard, as JSON. What goes out never
//! carries a pixelate's seed: with it, anyone holding a shared screenshot
//! could subtract the jitter. What comes in is untrusted, since any app can
//! write to the pasteboard, so it is bounded before it reaches the document.

use serde::{Deserialize, Serialize};

use crate::document::limits;
use crate::document::{LegacyStyle, Shape, Style};
use crate::geometry::Size;

/// Longer clipboard JSON is refused before it is parsed.
pub(crate) const MAX_JSON_BYTES: usize = 4 * 1024 * 1024;

#[derive(Serialize)]
struct Entry<'a> {
    shape: &'a Shape,
    style: Style,
}

/// A style as this version writes it, or as the previous one did.
#[derive(Deserialize)]
#[serde(untagged)]
enum AnyStyle {
    Current(Style),
    Legacy(LegacyStyle),
}

#[derive(Deserialize)]
struct Incoming {
    shape: Shape,
    style: AnyStyle,
}

/// `shape` and `style` as clipboard JSON, a pixelate's seed zeroed.
pub(crate) fn encode(shape: &Shape, style: Style) -> Option<String> {
    let mut shape = shape.clone();
    if let Shape::Pixelate { seed, .. }
    | Shape::Blur {
        seed: Some(seed), ..
    } = &mut shape
    {
        *seed = 0;
    }
    serde_json::to_string(&Entry {
        shape: &shape,
        style,
    })
    .ok()
}

/// The shape and style in clipboard JSON (a style from the previous format
/// is migrated); None when it is too long or does not parse. The result is
/// not yet checked: see `acceptable`.
pub(crate) fn decode(json: &str) -> Option<(Shape, Style)> {
    if json.len() > MAX_JSON_BYTES {
        return None;
    }
    let entry = serde_json::from_str::<Incoming>(json).ok()?;
    let style = match entry.style {
        AnyStyle::Current(style) => style,
        AnyStyle::Legacy(old) => old.migrate(&entry.shape),
    };
    Some((entry.shape, style))
}

/// True when a pasted shape may join a document whose image is `image`
/// pixels: every field within a document's limits (see
/// `document::limits`) and not degenerate.
pub(crate) fn acceptable(shape: &Shape, style: &Style, image: Size) -> bool {
    limits::fields_in_range(shape, style, image) && !shape.is_degenerate()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::document::limits::{MAX_PENCIL_POINTS, MAX_TEXT_CHARS};
    use crate::geometry::{Point, Rect};

    const IMAGE: Size = Size::new(400., 300.);

    fn ok(shape: Shape) -> bool {
        acceptable(&shape, &Style::default(), IMAGE)
    }

    #[test]
    fn shapes_may_hang_off_the_image_but_not_far() {
        let p = Point::new;
        assert!(
            ok(Shape::Rectangle {
                rect: Rect::new(-1600., -1600., 3600., 3600.)
            }),
            "4 and 5 image sides"
        );
        assert!(!ok(Shape::Rectangle {
            rect: Rect::new(-1601., 0., 10., 10.)
        }));
        assert!(
            !ok(Shape::Rectangle {
                rect: Rect::new(0., 0., 2001., 10.)
            }),
            "the far corner counts"
        );
        assert!(!ok(Shape::Pixelate {
            rect: Rect::new(0., 0., 1e12, 10.),
            seed: 0
        }));
        assert!(!ok(Shape::BlackOut {
            rect: Rect::new(0., 0., 10., -1e12)
        }));
        assert!(!ok(Shape::Arrow {
            from: p(0., 0.),
            to: p(0., 2001.),
            via: None
        }));
        assert!(!ok(Shape::Counter {
            center: p(f32::INFINITY, 0.),
            restart: false,
            first: None,
            size: None,
        }));
        assert!(!ok(Shape::Text {
            origin: p(f32::NAN, 0.),
            text: "a".into(),
            wrap: None
        }));
        assert!(!ok(Shape::Pencil {
            points: vec![p(0., 0.), p(1e9, 0.)]
        }));
        assert!(!ok(Shape::Blur {
            rect: Rect::new(0., 0., f32::NAN, 10.),
            seed: None
        }));
    }

    #[test]
    fn counts_and_font_size_are_bounded() {
        let p = Point::new;
        assert!(ok(Shape::Pencil {
            points: vec![p(1., 1.); MAX_PENCIL_POINTS]
        }));
        assert!(!ok(Shape::Pencil {
            points: vec![p(1., 1.); MAX_PENCIL_POINTS + 1]
        }));
        assert!(ok(Shape::Text {
            origin: p(1., 1.),
            text: "é".repeat(MAX_TEXT_CHARS),
            wrap: None
        }));
        assert!(!ok(Shape::Text {
            origin: p(1., 1.),
            text: "a".repeat(MAX_TEXT_CHARS + 1),
            wrap: None
        }));
        let counter = Shape::Counter {
            center: p(10., 10.),
            restart: false,
            first: None,
            size: None,
        };
        for (font_size, fine) in [
            (1.0, true),
            (18.0, true),
            (1000.0, true),
            (0.5, false),
            (1000.5, false),
            (f32::NAN, false),
        ] {
            assert_eq!(
                acceptable(
                    &counter,
                    &Style {
                        font_size,
                        ..Style::default()
                    },
                    IMAGE
                ),
                fine,
                "{font_size}"
            );
        }
    }

    #[test]
    fn the_copied_json_has_no_seed() {
        let json = encode(
            &Shape::Pixelate {
                rect: Rect::new(1., 2., 30., 40.),
                seed: 0xDEAD_BEEF_1234_5678,
            },
            Style::default(),
        )
        .unwrap();
        assert!(
            !json.contains(&0xDEAD_BEEF_1234_5678u64.to_string()),
            "{json}"
        );
        let (shape, _) = decode(&json).unwrap();
        assert_eq!(
            shape,
            Shape::Pixelate {
                rect: Rect::new(1., 2., 30., 40.),
                seed: 0
            }
        );
    }

    #[test]
    fn long_json_is_refused_before_parsing() {
        let padded = format!(
            "{}{}",
            encode(
                &Shape::Counter {
                    center: Point::new(1., 1.),
                    restart: false,
                    first: None,
                    size: None,
                },
                Style::default()
            )
            .unwrap(),
            " ".repeat(MAX_JSON_BYTES)
        );
        assert!(decode(&padded).is_none());
    }
}
