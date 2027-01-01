//! Scrolling captures: one area is taken again and again while it scrolls,
//! and the core lines the pictures up.

use crate::app::{lock, state, tell};
use crate::names::Source;
use crate::screen::{Display, Grabber};
use crate::shot::{Area, Shot};
use crate::strings::text;
use crate::windows::{self, Frame, Panel};
use nbs_core::stitch::{MAX_SCROLL_LENGTH, Push, Stitcher};
use serde_json::json;
use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};
use std::time::Duration;
use crate::shell::{AppHandle, Page};

const PAUSE: Duration = Duration::from_millis(25);
const PREVIEW: u32 = 600;
const PANEL: (f64, f64) = (220.0, 380.0);

/// What the page asks of a running capture.
#[derive(Clone, Default)]
pub struct Running {
    done: Arc<AtomicBool>,
    cancelled: Arc<AtomicBool>,
    preview: Arc<std::sync::Mutex<Option<Shot>>>,
}

fn bgra(shot: &Shot) -> Vec<u8> {
    let mut pixels = shot.rgba.clone();
    pixels.chunks_exact_mut(4).for_each(|p| p.swap(0, 2));
    pixels
}

/// Beside `area`, where there is most room, so as not to be in the pictures.
pub fn beside(display: &Display, area: Area, w: f64, h: f64, gap: f64) -> (f64, f64) {
    let (dw, dh) = (display.width as f64, display.height as f64);
    let (left, top) = (area.x as f64, area.y as f64);
    let (right, bottom) = (left + area.w as f64, top + area.h as f64);
    let y = (top + (area.h as f64 - h) / 2.0).clamp(0.0, (dh - h).max(0.0));
    let x = (left + (area.w as f64 - w) / 2.0).clamp(0.0, (dw - w).max(0.0));
    let (x, y) = if dw - right >= w + gap {
        (right + gap, y)
    } else if left >= w + gap {
        (left - gap - w, y)
    } else if dh - bottom >= h + gap {
        (x, bottom + gap)
    } else if top >= h + gap {
        (x, top - gap - h)
    } else {
        (dw - w, dh - h)
    };
    (display.x as f64 + x, display.y as f64 + y)
}

pub fn start(app: &AppHandle, display: Display, area: Area, scrolls: bool) -> Result<(), String> {
    let mut stitcher = Stitcher::new(area.w, area.h, MAX_SCROLL_LENGTH).map_err(|_| text("error.scrollingAreaTooLarge"))?;
    let running = Running::default();
    *lock(&state(app).scrolling) = Some(running.clone());
    let scale = display.scale as f64;
    let (w, h) = (PANEL.0 * scale, PANEL.1 * scale);
    let (x, y) = beside(&display, area, w, h, 12.0 * scale);
    windows::dim(app, &display, area, "brackets");
    let panel = Panel { label: "scrolling", page: Page::Scrolling, frame: Frame { x, y, w, h }, takes_keys: false, is_private: true };
    windows::panel(app, panel);
    let icons = crate::desktop::without_icons(app);
    // The overlay has to be gone from the first picture.
    std::thread::sleep(Duration::from_millis(350));
    let grabber = Grabber::new(&display, area)?;
    let mut wheel = scrolls.then(|| Wheel::new(&display, area)).flatten();
    let mut still = 0;
    // The page would not scroll on: said until it moves again.
    let mut has_ended = false;
    let mut failure = None;
    while !running.done.load(Ordering::SeqCst) && !running.cancelled.load(Ordering::SeqCst) {
        let result = grabber.grab().and_then(|shot| stitcher.push(&bgra(&shot)).map_err(|e| e.to_string()));
        let push = match result {
            Ok(push) => push,
            Err(error) => {
                failure = Some(error);
                break;
            }
        };
        let hint = match push {
            Push::Lost => "scrolling.hintLost",
            Push::Ambiguous => "scrolling.hintUncertain",
            Push::Full => "scrolling.hintFull",
            _ if wheel.is_some() => "scrolling.auto",
            _ => "scrolling.hintScroll",
        };
        still = if push == Push::NoMotion { still + 1 } else { 0 };
        if matches!(push, Push::First | Push::Appended { .. }) {
            let small = stitcher.preview(PREVIEW);
            let small = Shot { rgba: small.rgba, width: small.width, height: small.height, scale: 1.0 };
            *lock(&running.preview) = Some(small);
        }
        if wheel.is_some() && still > 40 {
            wheel = None;
            has_ended = true;
        }
        has_ended &= push == Push::NoMotion;
        tell(app, "scrolling", json!({ "hint": if has_ended { "scrolling.ended" } else { hint }, "length": stitcher.length() }));
        if let Some(wheel) = &mut wheel {
            wheel.turn();
        }
        std::thread::sleep(PAUSE);
    }
    drop(icons);
    windows::close(app, "scrolling");
    windows::close(app, "dim");
    *lock(&state(app).scrolling) = None;
    if running.cancelled.load(Ordering::SeqCst) {
        return Ok(());
    }
    if let Some(error) = failure {
        crate::notice::error(app, &error);
    }
    let whole = stitcher.finish();
    if whole.width == 0 || whole.height == 0 {
        return Err(text("scrolling.nothingCaptured"));
    }
    let shot = Shot { rgba: whole.rgba, width: whole.width, height: whole.height, scale: display.scale };
    crate::flow::deliver(app, shot, Source::default(), crate::flow::Purpose::Scrolling, false)
}

/// Turns the mouse wheel over the area.
struct Wheel {
    input: enigo::Enigo,
    turn: u32,
}

impl Wheel {
    fn new(display: &Display, area: Area) -> Option<Wheel> {
        use enigo::Mouse;
        let mut input = enigo::Enigo::new(&enigo::Settings::default()).ok()?;
        let (x, y) = (display.x + (area.x + area.w / 2) as i32, display.y + (area.y + area.h / 2) as i32);
        input.move_mouse(x, y, enigo::Coordinate::Abs).ok()?;
        Some(Wheel { input, turn: 0 })
    }

    /// One notch in every few pictures: each has to overlap the one before.
    fn turn(&mut self) {
        use enigo::Mouse;
        self.turn += 1;
        if self.turn % 4 == 0 {
            self.input.scroll(1, enigo::Axis::Vertical).ok();
        }
    }
}

pub fn preview(app: &AppHandle) -> Option<Shot> {
    let running = lock(&state(app).scrolling).clone()?;
    lock(&running.preview).clone()
}

pub fn scrolling_end(app: &AppHandle, keep: bool) {
    if let Some(running) = lock(&state(app).scrolling).as_ref() {
        if keep { running.done.store(true, Ordering::SeqCst) } else { running.cancelled.store(true, Ordering::SeqCst) }
    }
}

/// The shortcut starts a capture, or ends the one that runs.
pub fn toggle(app: &AppHandle) {
    let running = lock(&state(app).scrolling).clone();
    match running {
        Some(running) => running.done.store(true, Ordering::SeqCst),
        None => crate::flow::begin(app, crate::flow::Purpose::Scrolling),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_panel_stays_out_of_the_area() {
        let display = Display { name: "a".into(), x: 0, y: 0, width: 1000, height: 800, scale: 1.0 };
        let at = |x, y, w, h| beside(&display, Area { x, y, w, h }, 200.0, 300.0, 10.0);
        assert_eq!(at(100, 100, 400, 500), (510.0, 200.0));
        assert_eq!(at(500, 100, 480, 500), (290.0, 200.0));
        assert_eq!(at(0, 0, 1000, 400), (400.0, 410.0));
        assert_eq!(at(0, 0, 1000, 800), (800.0, 500.0));
    }
}
