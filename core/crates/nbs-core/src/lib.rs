//! Platform-independent logic shared by every Not Boring Screenshot app.

pub mod content_bounds;
pub mod document;
pub mod editor;
pub mod geometry;
pub mod gif;
pub mod history;
pub mod render;
pub mod stage;
pub mod stitch;
pub mod webp;

pub use document::{
    Annotation, AnnotationId, ArrowStyle, Color, CounterStyle, DOCUMENT_FORMAT, Document,
    DocumentError, FONT_SIZES, STROKE_WIDTHS, Shape, Style, TextStyle, counter_label,
};
pub use geometry::{Point, Rect, Size};
pub use history::History;

/// The version of the core library, from the workspace manifest.
pub fn core_version() -> String {
    env!("CARGO_PKG_VERSION").to_string()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn core_version_is_workspace_version() {
        assert_eq!(core_version(), "0.1.0");
    }
}
