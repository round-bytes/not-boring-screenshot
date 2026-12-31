//! Choosing on the frozen screen what to capture. Places are in the
//! display's own pixels.

use crate::flow::{Choice, Purpose};
use crate::shot::{Area, Shot};
use serde_json::Value;

/// The magnifier's side, and how many times it enlarges.
pub const LENS: usize = 133;
const ZOOM: usize = 7;
/// No side of an area is shorter.
const SMALLEST: f64 = 4.0;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Rect {
    pub fn holds(&self, x: f64, y: f64) -> bool {
        x >= self.x && y >= self.y && x < self.x + self.w && y < self.y + self.h
    }

    /// Whether it is large enough to have been meant.
    pub fn is_meant(&self) -> bool {
        self.w >= SMALLEST && self.h >= SMALLEST
    }

    pub fn rounded(self) -> Rect {
        Rect { x: self.x.round(), y: self.y.round(), w: self.w.round().max(1.0), h: self.h.round().max(1.0) }
    }

    pub fn area(self) -> Area {
        Area { x: self.x as u32, y: self.y as u32, w: self.w as u32, h: self.h as u32 }
    }
}

impl From<Area> for Rect {
    fn from(a: Area) -> Rect {
        Rect { x: a.x as f64, y: a.y as f64, w: a.w as f64, h: a.h as f64 }
    }
}

/// An edge or corner of the frame: -1, 0 or 1 on each axis.
#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Edge {
    pub x: i8,
    pub y: i8,
}

impl Edge {
    /// The name of its pointer, as in CSS.
    pub fn cursor(self) -> &'static str {
        match (self.x, self.y) {
            (-1, -1) => "nw-resize",
            (1, -1) => "ne-resize",
            (-1, 1) => "sw-resize",
            (1, 1) => "se-resize",
            (-1, _) => "w-resize",
            (1, _) => "e-resize",
            (_, -1) => "n-resize",
            _ => "s-resize",
        }
    }
}

/// Where a side from `start` to `end` begins and how long it is, wherever its
/// ends were dragged; of a short one the end that was held gives way.
fn side(start: f64, end: f64, holds_start: bool, most: f64) -> (f64, f64) {
    let length = (end - start).abs();
    if length >= SMALLEST {
        return (start.min(end), length);
    }
    let at = if holds_start { end - SMALLEST } else { start };
    (at.clamp(0.0, (most - SMALLEST).max(0.0)), SMALLEST.min(most))
}

/// `area` with one edge moved to `x`, `y`; `ratio` is w / h, or 0.
pub fn resized(area: Rect, edge: Edge, x: f64, y: f64, ratio: f64, width: f64, height: f64) -> Rect {
    let (mut left, mut top, mut right, mut bottom) = (area.x, area.y, area.x + area.w, area.y + area.h);
    let (x, y) = (x.clamp(0.0, width), y.clamp(0.0, height));
    match edge.x {
        -1 => left = x,
        1 => right = x,
        _ => {}
    }
    match edge.y {
        -1 => top = y,
        1 => bottom = y,
        _ => {}
    }
    let (x, w) = side(left, right, edge.x < 0, width);
    let (y, h) = side(top, bottom, edge.y < 0, height);
    let next = Rect { x, y, w, h };
    if ratio == 0.0 {
        return next;
    }
    let (mut w, mut h) = if edge.x == 0 { (next.h * ratio, next.h) } else { (next.w, next.w / ratio) };
    let fixed_x = if edge.x < 0 { area.x + area.w } else { area.x };
    let fixed_y = if edge.y < 0 { area.y + area.h } else { area.y };
    let room_x = if edge.x < 0 { fixed_x } else { width - fixed_x };
    let room_y = if edge.y < 0 { fixed_y } else { height - fixed_y };
    let fit = (room_x / w).min(room_y / h).min(1.0);
    (w, h) = (w * fit, h * fit);
    Rect { x: if edge.x < 0 { fixed_x - w } else { fixed_x }, y: if edge.y < 0 { fixed_y - h } else { fixed_y }, w, h }
}

#[derive(Clone, Debug)]
pub struct Shown {
    pub index: usize,
    pub area: Rect,
    pub title: String,
}

/// The panels that stand by the frame.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Panels {
    AllInOne,
    Record,
    Scrolling,
}

/// How dark the screen is around, or in, what is chosen.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Shade {
    None,
    /// The whole screen.
    All,
    Around(Rect, f64),
    Tint(Rect),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Does {
    Nothing,
    Cancel,
    /// This display has the area now; the others let go of theirs.
    Claim,
    Finish { choice: Choice, area: Option<Area>, window: Option<usize>, plain: bool },
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Key {
    Escape,
    Space,
    Enter,
    Left,
    Right,
    Up,
    Down,
}

#[derive(Clone, Copy)]
struct Hold {
    /// None moves the whole frame.
    edge: Option<Edge>,
    start: (f64, f64),
    area: Rect,
}

pub struct Chooser {
    pub width: f64,
    pub height: f64,
    pub purpose: Purpose,
    pub windows: Vec<Shown>,
    pub picks_window: bool,
    pub pointer: Option<(f64, f64)>,
    /// The area that is being drawn.
    pub drawn: Option<Rect>,
    /// The area that stands, to be moved and sized.
    pub frame: Option<Rect>,
    pub ratio: f64,
    pub panels: Panels,
    from: Option<(f64, f64)>,
    last: (f64, f64),
    moves: bool,
    before: Option<Rect>,
    hold: Option<Hold>,
}

/// How far from an edge it can be taken hold of, in points.
const REACH: f64 = 12.0;

impl Chooser {
    /// `last` is the area chosen the time before, on this display.
    pub fn new(width: f64, height: f64, purpose: Purpose, windows: Vec<Shown>, last: Option<Rect>, is_active: bool) -> Chooser {
        let panels = match purpose {
            Purpose::Record => Panels::Record,
            Purpose::Scrolling => Panels::Scrolling,
            _ => Panels::AllInOne,
        };
        let mut c = Chooser {
            width, height, purpose, windows, panels,
            picks_window: purpose == Purpose::Window,
            pointer: None, drawn: None, frame: None, ratio: 0.0, from: None, last: (0.0, 0.0), moves: false, before: None, hold: None,
        };
        if c.adjusts() && is_active {
            c.frame = last.filter(|r| r.is_meant() && r.x + r.w <= width && r.y + r.h <= height);
            if c.frame.is_none() && purpose == Purpose::AllInOne {
                c.frame = Some(Rect { x: width * 0.3, y: height * 0.3, w: width * 0.4, h: height * 0.35 }.rounded());
            }
        }
        c
    }

    /// Whether an area stands to be changed before it is captured.
    pub fn adjusts(&self) -> bool {
        matches!(self.purpose, Purpose::AllInOne | Purpose::Scrolling | Purpose::Record)
    }

    pub fn is_drawing(&self) -> bool {
        self.from.is_some()
    }

    pub fn shade(&self) -> Shade {
        let around = if self.purpose == Purpose::Scrolling { 0.25 } else { 0.5 };
        match (self.drawn, self.frame) {
            (Some(drawn), _) if self.adjusts() => Shade::Around(drawn, 0.5),
            (Some(drawn), _) => Shade::Tint(drawn),
            (None, Some(frame)) => Shade::Around(frame, around),
            _ if self.adjusts() && !self.picks_window => Shade::All,
            _ => Shade::None,
        }
    }

    /// Whether the lines and the magnifier follow the pointer.
    pub fn aims(&self) -> bool {
        self.frame.is_none() && !self.picks_window
    }

    pub fn window_at(&self, x: f64, y: f64) -> Option<&Shown> {
        self.windows.iter().find(|w| w.area.holds(x, y))
    }

    pub fn pointed(&self) -> Option<&Shown> {
        let (x, y) = self.pointer.filter(|_| self.picks_window)?;
        self.window_at(x, y)
    }

    /// The edge under `x`, `y`; `k` pixels make a point.
    pub fn edge_at(&self, x: f64, y: f64, k: f64) -> Option<Edge> {
        let f = self.frame?;
        let reach = REACH * k;
        if x < f.x - reach || y < f.y - reach || x > f.x + f.w + reach || y > f.y + f.h + reach {
            return None;
        }
        let side = |v: f64, start: f64, end: f64| {
            let (a, b) = ((v - start).abs(), (v - end).abs());
            if a.min(b) > reach { 0 } else if a < b { -1 } else { 1 }
        };
        let edge = Edge { x: side(x, f.x, f.x + f.w), y: side(y, f.y, f.y + f.h) };
        (edge != Edge { x: 0, y: 0 }).then_some(edge)
    }

    pub fn cursor(&self, k: f64) -> &'static str {
        let Some((x, y)) = self.pointer else { return "crosshair" };
        match (self.edge_at(x, y, k), self.frame) {
            (Some(edge), _) => edge.cursor(),
            (_, Some(frame)) if frame.holds(x, y) => "move",
            _ if self.picks_window => "default",
            _ => "crosshair",
        }
    }

    fn finish(choice: Choice, area: Option<Rect>, plain: bool) -> Does {
        Does::Finish { choice, area: area.map(Rect::area), window: None, plain }
    }

    /// What one of the panels' buttons does with the frame; with Shift
    /// nothing is put around the picture.
    pub fn choose(&self, choice: Choice, shift: bool) -> Does {
        Chooser::finish(choice, self.frame, shift)
    }

    pub fn down(&mut self, x: f64, y: f64, k: f64, shift: bool) -> Does {
        self.pointer = Some((x, y));
        if self.picks_window {
            let Some(found) = self.window_at(x, y) else { return Does::Claim };
            if self.purpose == Purpose::Record {
                self.adjust(found.area);
                return Does::Claim;
            }
            return Does::Finish { choice: Choice::Window, area: None, window: Some(found.index), plain: shift };
        }
        if let Some(area) = self.frame {
            let edge = self.edge_at(x, y, k);
            if edge.is_some() || area.holds(x, y) {
                self.hold = Some(Hold { edge, start: (x, y), area });
                return Does::Nothing;
            }
        }
        // Outside the frame a new one is drawn; a click alone keeps the old.
        self.before = self.frame.take();
        self.from = Some((x, y));
        self.last = (x, y);
        Does::Claim
    }

    pub fn moved(&mut self, x: f64, y: f64, shift: bool) {
        let (x, y) = (x.clamp(0.0, self.width), y.clamp(0.0, self.height));
        self.pointer = Some((x, y));
        if let Some(hold) = self.hold {
            let area = hold.area;
            let next = match hold.edge {
                Some(edge) => {
                    let ratio = if self.ratio == 0.0 && shift { area.w / area.h } else { self.ratio };
                    resized(area, edge, x, y, ratio, self.width, self.height)
                }
                None => self.inside(Rect { x: area.x + x - hold.start.0, y: area.y + y - hold.start.1, ..area }),
            };
            self.frame = Some(next.rounded());
            return;
        }
        let Some(mut from) = self.from else { return };
        if self.moves {
            from = (from.0 + x - self.last.0, from.1 + y - self.last.1);
            self.from = Some(from);
        }
        self.last = (x, y);
        let (mut w, mut h) = ((x - from.0).abs(), (y - from.1).abs());
        if shift {
            (w, h) = (w.min(h), w.min(h));
        }
        self.drawn = Some(Rect { x: if x < from.0 { from.0 - w } else { from.0 }, y: if y < from.1 { from.1 - h } else { from.1 }, w, h }.rounded());
    }

    pub fn up(&mut self, shift: bool) -> Does {
        if self.hold.take().is_some() || self.from.take().is_none() {
            return Does::Nothing;
        }
        let drawn = self.drawn.take().filter(Rect::is_meant);
        let Some(drawn) = drawn else {
            self.frame = self.before.take();
            return Does::Nothing;
        };
        if self.adjusts() {
            self.adjust(drawn);
            return Does::Nothing;
        }
        let choice = match self.purpose {
            Purpose::Text | Purpose::TextWithLineBreaks | Purpose::TextWithoutLineBreaks => Choice::Text,
            Purpose::SelfTimer => Choice::Timer,
            _ => Choice::Area,
        };
        Chooser::finish(choice, Some(drawn), shift)
    }

    fn inside(&self, r: Rect) -> Rect {
        Rect { x: r.x.clamp(0.0, (self.width - r.w).max(0.0)), y: r.y.clamp(0.0, (self.height - r.h).max(0.0)), ..r }
    }

    pub fn adjust(&mut self, area: Rect) {
        self.picks_window = false;
        self.frame = Some(area.rounded());
        self.ratio = 0.0;
    }

    pub fn leave_frame(&mut self) {
        (self.frame, self.drawn, self.from, self.hold) = (None, None, None, None);
    }

    pub fn pick_window(&mut self) {
        self.leave_frame();
        self.picks_window = true;
    }

    pub fn whole_screen(&mut self) {
        self.frame = Some(Rect { x: 0.0, y: 0.0, w: self.width, h: self.height });
    }

    /// A size typed by the user, from the frame's middle.
    pub fn resize(&mut self, w: f64, h: f64) {
        let Some(old) = self.frame else { return };
        let (w, h) = (w.clamp(SMALLEST, self.width), h.clamp(SMALLEST, self.height));
        self.frame = Some(self.inside(Rect { x: old.x + (old.w - w) / 2.0, y: old.y + (old.h - h) / 2.0, w, h }).rounded());
    }

    /// The same for one side; the other follows the ratio.
    pub fn resize_side(&mut self, is_width: bool, value: f64) {
        let Some(old) = self.frame else { return };
        let value = value.max(1.0);
        match (is_width, self.ratio) {
            (true, 0.0) => self.resize(value, old.h),
            (true, ratio) => self.resize(value, value / ratio),
            (false, 0.0) => self.resize(old.w, value),
            (false, ratio) => self.resize(value * ratio, value),
        }
    }

    pub fn set_ratio(&mut self, ratio: f64) {
        self.ratio = ratio;
        if let Some(frame) = self.frame.filter(|_| ratio > 0.0) {
            let h = (frame.w / ratio).min(self.height);
            self.resize(h * ratio, h);
        }
    }

    pub fn key(&mut self, key: Key, shift: bool, alt: bool) -> Does {
        let by = if shift { 10.0 } else { 1.0 };
        let step = match key {
            Key::Escape if self.is_drawing() => {
                self.drawn = None;
                self.from = None;
                self.frame = self.before.take();
                return Does::Nothing;
            }
            Key::Escape => return Does::Cancel,
            Key::Space => {
                if self.is_drawing() {
                    self.moves = true;
                } else if self.frame.is_none() && !self.adjusts() {
                    self.picks_window = !self.picks_window;
                } else if self.panels == Panels::Record {
                    self.pick_window();
                }
                return Does::Nothing;
            }
            Key::Enter => {
                let choice = match self.panels {
                    Panels::Record if alt => Choice::RecordGif,
                    Panels::Record => Choice::RecordVideo,
                    Panels::Scrolling => Choice::Scrolling,
                    Panels::AllInOne => Choice::Area,
                };
                return if self.frame.is_some() { self.choose(choice, shift) } else { Does::Nothing };
            }
            Key::Left => (-by, 0.0),
            Key::Right => (by, 0.0),
            Key::Up => (0.0, -by),
            Key::Down => (0.0, by),
        };
        if let Some(f) = self.frame {
            self.frame = Some(self.inside(Rect { x: f.x + step.0, y: f.y + step.1, ..f }));
        }
        Does::Nothing
    }

    pub fn space_up(&mut self) {
        self.moves = false;
    }

    /// Where panels of `size` go, all in points: under the frame, or above
    /// it, or inside at its foot; a recording's are in its middle while there
    /// is room.
    pub fn place_panels(&self, size: (f64, f64), k: f64) -> (f64, f64) {
        let Some(f) = self.frame else { return (0.0, 0.0) };
        let (pw, ph) = size;
        let (w, h) = (self.width / k, self.height / k);
        let gap = if self.panels == Panels::Scrolling { 19.0 } else { 37.0 };
        let (middle, top, foot) = ((f.x + f.w / 2.0) / k, f.y / k, (f.y + f.h) / k);
        let mut y = foot + gap;
        if self.panels == Panels::Record && f.h / k > ph + 60.0 && f.w / k > pw + 40.0 {
            y = (top + foot - ph) / 2.0;
        } else if y + ph > h - 8.0 {
            y = if top - gap - ph >= 8.0 { top - gap - ph } else { foot - ph - 24.0 };
        }
        ((middle - pw / 2.0).min(w - pw - 8.0).max(8.0), y.min(h - ph - 8.0).max(8.0))
    }
}

/// The pixels around `x`, `y`, each as a square, for the magnifier.
pub fn magnified(shot: &Shot, x: f64, y: f64) -> Vec<u8> {
    let side = (LENS / ZOOM) as i64;
    let (left, top) = (x.floor() as i64 - side / 2, y.floor() as i64 - side / 2);
    let mut lens = vec![0; LENS * LENS * 4];
    for (at, pixel) in lens.chunks_exact_mut(4).enumerate() {
        let (px, py) = (left + (at % LENS / ZOOM) as i64, top + (at / LENS / ZOOM) as i64);
        pixel[3] = 255;
        if px >= 0 && py >= 0 && px < shot.width as i64 && py < shot.height as i64 {
            let from = (py as usize * shot.width as usize + px as usize) * 4;
            pixel[..3].copy_from_slice(&shot.rgba[from..from + 3]);
        }
    }
    lens
}

/// What the frozen screen opens with.
pub struct Opening {
    pub purpose: Purpose,
    pub windows: Vec<Shown>,
    pub last: Option<Rect>,
    pub is_active: bool,
    pub pointer: (f64, f64),
}

impl Opening {
    /// Reads what `flow::overlay_state` says.
    pub fn read(state: &Value) -> Option<Opening> {
        let windows = state["windows"].as_array()?.iter().filter_map(|window| {
            let area: Area = serde_json::from_value(window["area"].clone()).ok()?;
            let title = [&window["title"], &window["app"]].into_iter().filter_map(Value::as_str).find(|t| !t.is_empty()).unwrap_or("").to_string();
            Some(Shown { index: window["index"].as_u64()? as usize, area: area.into(), title })
        });
        let last: Option<[f64; 4]> = serde_json::from_value(state["last"].clone()).ok().flatten();
        Some(Opening {
            purpose: serde_json::from_value(state["purpose"].clone()).ok()?,
            windows: windows.collect(),
            last: last.map(|[x, y, w, h]| Rect { x, y, w, h }),
            is_active: state["active"] == true,
            pointer: serde_json::from_value(state["pointer"].clone()).ok()?,
        })
    }
}

/// The shapes a frame can be held to, w and h; None is free.
pub const RATIOS: [Option<(u32, u32)>; 7] = [None, Some((1, 1)), Some((4, 3)), Some((5, 4)), Some((3, 2)), Some((16, 9)), Some((9, 16))];

pub fn ratio_name(ratio: Option<(u32, u32)>) -> String {
    match ratio {
        None => crate::strings::text("editor.freeform"),
        Some((1, 1)) => crate::strings::filled("allInOne.squareRatio", &[("ratio", "1:1")]),
        Some((w, h)) => format!("{w}:{h}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn chooser(purpose: Purpose) -> Chooser {
        let windows = vec![Shown { index: 3, area: Rect { x: 100.0, y: 100.0, w: 200.0, h: 200.0 }, title: "Notes".into() }];
        Chooser::new(1000.0, 800.0, purpose, windows, None, true)
    }

    #[test]
    fn an_area_is_drawn_and_captured() {
        let mut c = chooser(Purpose::Area);
        assert_eq!(c.shade(), Shade::None);
        assert_eq!(c.down(100.0, 100.0, 1.0, false), Does::Claim);
        c.moved(50.0, 160.0, false);
        assert_eq!(c.shade(), Shade::Tint(Rect { x: 50.0, y: 100.0, w: 50.0, h: 60.0 }));
        assert_eq!(c.up(false), Does::Finish { choice: Choice::Area, area: Some(Area { x: 50, y: 100, w: 50, h: 60 }), window: None, plain: false });
    }

    #[test]
    fn shift_leaves_the_background_out() {
        let mut c = chooser(Purpose::Area);
        c.down(100.0, 100.0, 1.0, false);
        c.moved(160.0, 160.0, true);
        assert!(matches!(c.up(true), Does::Finish { choice: Choice::Area, plain: true, .. }));
        let mut c = chooser(Purpose::AllInOne);
        assert!(matches!(c.key(Key::Enter, true, false), Does::Finish { plain: true, .. }));
        assert!(matches!(c.choose(Choice::Timer, false), Does::Finish { plain: false, .. }));
    }

    #[test]
    fn a_frame_does_not_shrink_to_nothing() {
        let area = Rect { x: 990.0, y: 100.0, w: 10.0, h: 100.0 };
        for (edge, x, y) in [(Edge { x: 1, y: 0 }, 990.0, 150.0), (Edge { x: -1, y: 1 }, 1000.0, 100.0), (Edge { x: 1, y: -1 }, 988.0, 201.0)] {
            for ratio in [0.0, 1.0] {
                let small = resized(area, edge, x, y, ratio, 1000.0, 800.0).rounded();
                assert!(small.w >= 1.0 && small.h >= 1.0 && (ratio > 0.0 || small.is_meant()), "{edge:?} {small:?}");
                assert!(small.x >= 0.0 && small.x + small.w <= 1000.0 && small.y + small.h <= 800.0, "{edge:?} {small:?}");
            }
        }
        // One from an older version is not used.
        let c = Chooser::new(1000.0, 800.0, Purpose::Record, vec![], Some(Rect { x: 5.0, y: 5.0, w: 1.0, h: 1.0 }), true);
        assert!(c.frame.is_none());
    }

    #[test]
    fn space_moves_the_area_and_escape_leaves_it() {
        let mut c = chooser(Purpose::Area);
        c.down(100.0, 100.0, 1.0, false);
        c.moved(200.0, 200.0, false);
        c.key(Key::Space, false, false);
        c.moved(210.0, 220.0, false);
        assert_eq!(c.drawn, Some(Rect { x: 110.0, y: 120.0, w: 100.0, h: 100.0 }));
        assert_eq!(c.key(Key::Escape, false, false), Does::Nothing);
        assert!(c.drawn.is_none());
        assert_eq!(c.key(Key::Escape, false, false), Does::Cancel);
    }

    #[test]
    fn a_window_is_picked() {
        let mut c = chooser(Purpose::Area);
        c.key(Key::Space, false, false);
        c.moved(150.0, 150.0, false);
        assert_eq!(c.pointed().unwrap().title, "Notes");
        assert_eq!(c.down(150.0, 150.0, 1.0, true), Does::Finish { choice: Choice::Window, area: None, window: Some(3), plain: true });
    }

    #[test]
    fn a_frame_stands_moves_and_grows() {
        let mut c = chooser(Purpose::Record);
        assert_eq!(c.shade(), Shade::All);
        c.down(100.0, 100.0, 1.0, false);
        c.moved(300.0, 200.0, false);
        assert_eq!(c.up(false), Does::Nothing);
        c.down(200.0, 150.0, 1.0, false);
        c.moved(0.0, 150.0, false);
        c.up(false);
        assert_eq!(c.frame, Some(Rect { x: 0.0, y: 100.0, w: 200.0, h: 100.0 }));
        c.down(200.0, 200.0, 1.0, false);
        c.moved(260.0, 240.0, false);
        c.up(false);
        assert_eq!(c.frame, Some(Rect { x: 0.0, y: 100.0, w: 260.0, h: 140.0 }));
        // A click beside it keeps it.
        c.down(700.0, 700.0, 1.0, false);
        c.up(false);
        assert!(c.frame.is_some());
        assert!(matches!(c.key(Key::Enter, false, true), Does::Finish { choice: Choice::RecordGif, .. }));
    }

    #[test]
    fn a_ratio_is_kept() {
        let mut c = chooser(Purpose::AllInOne);
        c.set_ratio(1.0);
        let f = c.frame.unwrap();
        assert_eq!(f.w, f.h);
        c.resize_side(true, 90.0);
        assert_eq!((c.frame.unwrap().w, c.frame.unwrap().h), (90.0, 90.0));
        let grown = resized(Rect { x: 10.0, y: 10.0, w: 100.0, h: 100.0 }, Edge { x: 1, y: 1 }, 1000.0, 50.0, 1.0, 1000.0, 400.0);
        assert_eq!((grown.w, grown.h), (390.0, 390.0));
    }

    #[test]
    fn panels_stay_on_the_screen() {
        let mut c = chooser(Purpose::AllInOne);
        c.adjust(Rect { x: 0.0, y: 700.0, w: 100.0, h: 90.0 });
        assert_eq!(c.place_panels((400.0, 54.0), 1.0), (8.0, 609.0));
        c.whole_screen();
        assert_eq!(c.place_panels((400.0, 54.0), 1.0), (300.0, 722.0));
    }

    #[test]
    fn the_magnifier_has_the_pointed_pixel_in_its_middle() {
        let mut shot = Shot { width: 40, height: 30, rgba: vec![10; 40 * 30 * 4], scale: 1.0 };
        let at = (20 * 40 + 12) * 4;
        shot.rgba[at..at + 3].copy_from_slice(&[255, 0, 0]);
        let lens = magnified(&shot, 12.4, 20.9);
        let pixel = |x: usize, y: usize| &lens[(y * LENS + x) * 4..][..3];
        assert_eq!(pixel(63, 63), [255, 0, 0]);
        assert_eq!(pixel(69, 69), [255, 0, 0]);
        assert_eq!(pixel(62, 63), [10, 10, 10]);
        // Beyond the screen it is black.
        assert_eq!(&magnified(&shot, 0.0, 0.0)[..4], [0, 0, 0, 255]);
    }
}
