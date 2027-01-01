//! What the window that trims a recording works out.

use crate::strings::{filled, text};

/// The names of the qualities, and the share of the data each keeps.
pub const QUALITIES: [(&str, f64); 6] = [("VeryLow", 0.12), ("Low", 0.25), ("Medium", 0.45), ("High", 0.65), ("VeryHigh", 0.85), ("Maximum", 1.0)];
const SIZES: [f64; 4] = [1.0, 0.75, 0.5, 0.25];
/// The least that is kept, in seconds.
const LEAST: f64 = 0.2;

#[derive(Clone, Debug)]
pub struct Trim {
    pub duration: f64,
    pub start: f64,
    pub end: f64,
    pub now: f64,
    pub width: u32,
    pub height: u32,
    pub quality: usize,
    whole: (u32, u32),
    /// The recording's file, in bytes.
    size: u64,
}

fn even(value: f64) -> u32 {
    ((value / 2.0).round() as u32 * 2).max(16)
}

fn clock(seconds: f64) -> String {
    format!("{}:{:04.1}", (seconds / 60.0) as u32, seconds % 60.0)
}

impl Trim {
    pub fn new(duration: f64, width: u32, height: u32, size: u64) -> Trim {
        Trim { duration, start: 0.0, end: duration, now: 0.0, width, height, quality: QUALITIES.len() - 1, whole: (width, height), size }
    }

    pub fn set_start(&mut self, seconds: f64) {
        self.start = seconds.min(self.end - LEAST.min(self.duration)).max(0.0);
        self.now = self.start;
    }

    pub fn set_end(&mut self, seconds: f64) {
        self.end = seconds.max(self.start + LEAST.min(self.duration)).min(self.duration);
        self.now = self.end;
    }

    /// Goes to a moment in what is kept.
    pub fn seek(&mut self, seconds: f64) {
        self.now = seconds.clamp(self.start, self.end);
    }

    /// The sizes on offer; what follows them is the user's own.
    pub fn sizes(&self) -> Vec<String> {
        let (w, h) = self.whole;
        let part = |p: f64| format!("{} x {}", even(w as f64 * p), even(h as f64 * p));
        let whole = filled("video.sizeNamed", &[("width", &w.to_string()), ("height", &h.to_string()), ("name", &text("video.shapeOriginal"))]);
        std::iter::once(whole).chain(SIZES[1..].iter().map(|p| part(*p))).chain([text("video.sizeCustom")]).collect()
    }

    pub fn choose_size(&mut self, index: usize) {
        let (w, h) = self.whole;
        match SIZES.get(index) {
            Some(1.0) => (self.width, self.height) = self.whole,
            Some(p) => (self.width, self.height) = (even(w as f64 * p), even(h as f64 * p)),
            None => {}
        }
    }

    /// The other side follows, so that nothing is stretched.
    pub fn set_width(&mut self, width: u32) {
        self.width = width.clamp(16, self.whole.0);
        self.height = even(self.width as f64 * self.whole.1 as f64 / self.whole.0 as f64);
    }

    pub fn set_height(&mut self, height: u32) {
        self.height = height.clamp(16, self.whole.1);
        self.width = even(self.height as f64 * self.whole.0 as f64 / self.whole.1 as f64);
    }

    pub fn quality_name(&self) -> String {
        text(&format!("video.quality{}", QUALITIES[self.quality].0))
    }

    pub fn length(&self) -> String {
        filled("trim.lengthOf", &[("kept", &clock(self.end - self.start)), ("total", &clock(self.duration))])
    }

    pub fn estimate(&self) -> String {
        let picture = self.width as f64 * self.height as f64 / (self.whole.0 as f64 * self.whole.1 as f64);
        let bytes = self.size as f64 * (self.end - self.start) / self.duration * picture * QUALITIES[self.quality].1;
        let size = if bytes >= 1e6 { format!("{:.1} MB", bytes / 1e6) } else { format!("{} KB", (bytes / 1e3).round().max(1.0)) };
        filled("video.estimatedSize", &[("size", &filled("video.aboutSize", &[("size", &size)]))])
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_ends_do_not_cross() {
        let mut t = Trim::new(10.0, 1280, 720, 4_000_000);
        t.set_end(4.0);
        t.set_start(9.0);
        assert_eq!((t.start, t.end, t.now), (3.8, 4.0, 3.8));
        t.seek(9.0);
        assert_eq!(t.now, 4.0);
        t.set_start(-1.0);
        assert!(t.length().contains("0:04.0"), "{}", t.length());
    }

    #[test]
    fn the_shape_and_the_estimate_follow_the_size() {
        let mut t = Trim::new(10.0, 1280, 720, 4_000_000);
        assert!(t.estimate().contains("4.0 MB"));
        t.choose_size(2);
        assert_eq!((t.width, t.height), (640, 360));
        assert!(t.estimate().contains("1.0 MB"));
        t.set_width(320);
        assert_eq!(t.height, 180);
        assert_eq!(t.sizes().len(), 5);
    }
}
