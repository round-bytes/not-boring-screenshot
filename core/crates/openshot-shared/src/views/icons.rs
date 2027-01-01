//! The app's own icons, drawn on a grid of 24. A name has one meaning.

use kurbo::{BezPath, Circle, RoundedRect, Shape};
use std::collections::HashMap;
use std::sync::LazyLock;

pub const GRID: f64 = 24.0;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Paint {
    /// The colour of the text beside it.
    Ink,
    /// The colour of what the icon lies on.
    Under,
}

#[derive(Clone, Debug)]
pub struct Stroke {
    pub path: BezPath,
    pub fill: Option<Paint>,
    pub line: Option<Paint>,
    pub width: f64,
    pub opacity: f64,
}

static DRAWN: LazyLock<HashMap<&'static str, Vec<Stroke>>> = LazyLock::new(|| {
    include_str!("../../icons.txt").lines().filter_map(|line| line.split_once(' ')).map(|(name, svg)| (name, strokes(svg))).collect()
});

pub fn icon(name: &str) -> &'static [Stroke] {
    DRAWN.get(name).map_or(&[], Vec::as_slice)
}

fn attributes(tag: &str) -> HashMap<&str, &str> {
    let mut parts = tag.split('"');
    let mut found = HashMap::new();
    while let (Some(name), Some(value)) = (parts.next(), parts.next()) {
        let name = name.trim_end_matches('=').rsplit(' ').next().unwrap_or("");
        found.insert(name, value);
    }
    found
}

/// The few parts of SVG the icons are written in.
fn strokes(svg: &'static str) -> Vec<Stroke> {
    let mut group = HashMap::new();
    let mut made = vec![];
    for tag in svg.split('<').filter(|tag| !tag.is_empty()) {
        let own = attributes(tag);
        let number = |name: &str| own.get(name).and_then(|v| v.parse::<f64>().ok()).unwrap_or(0.0);
        let path = match tag.split([' ', '>', '/']).next() {
            Some("g") => {
                group = own;
                continue;
            }
            Some("path") => BezPath::from_svg(own.get("d").copied().unwrap_or("")).unwrap_or_default(),
            Some("rect") => RoundedRect::new(number("x"), number("y"), number("x") + number("width"), number("y") + number("height"), number("rx")).to_path(0.01),
            Some("circle") => Circle::new((number("cx"), number("cy")), number("r")).to_path(0.01),
            _ => {
                group = HashMap::new();
                continue;
            }
        };
        let look = |name: &str| own.get(name).or_else(|| group.get(name)).copied();
        let paint = |value: &str| match value {
            "none" => None,
            "currentColor" => Some(Paint::Ink),
            _ => Some(Paint::Under),
        };
        made.push(Stroke {
            path,
            fill: look("fill").and_then(paint),
            line: look("stroke").map_or(Some(Paint::Ink), paint),
            width: look("stroke-width").and_then(|v| v.parse().ok()).unwrap_or(2.2),
            opacity: look("opacity").and_then(|v| v.parse().ok()).unwrap_or(1.0),
        });
    }
    made
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_icon_can_be_drawn() {
        assert!(DRAWN.len() > 60);
        for (name, strokes) in DRAWN.iter() {
            assert!(!strokes.is_empty(), "{name}");
            for stroke in strokes {
                let area = stroke.path.bounding_box();
                assert!(!stroke.path.elements().is_empty() && area.x0 >= 0.0 && area.y1 <= GRID, "{name}: {area:?}");
            }
        }
        assert_eq!(icon("counter")[1].line, Some(Paint::Under));
        assert_eq!(icon("redaction")[1].opacity, 0.35);
        assert_eq!(icon("redaction")[0].line, None);
    }
}
