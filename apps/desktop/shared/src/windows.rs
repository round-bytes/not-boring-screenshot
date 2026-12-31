//! Opening the app's windows, and where they go.

use crate::shell::{AppHandle, Kind, NewWindow, Page, Window};

/// What every panel is called; the ordinary windows have other titles.
pub const PANEL_TITLE: &str = "Openshot";

/// A place on the desktop, in pixels.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

impl Frame {
    pub fn holds(&self, x: f64, y: f64) -> bool {
        x >= self.x && y >= self.y && x < self.x + self.w && y < self.y + self.h
    }
}

/// A window without a title bar that floats over the others.
pub struct Panel<'a> {
    pub label: &'a str,
    pub page: Page,
    pub frame: Frame,
    pub takes_keys: bool,
    /// Left out of captures, where the system can do that.
    pub is_private: bool,
}

pub fn panel(app: &AppHandle, panel: Panel) -> Window {
    let Panel { label, page, frame, takes_keys, is_private } = panel;
    app.open(NewWindow { label: label.into(), page, kind: Kind::Panel { frame, takes_keys, is_private } })
}

/// An ordinary window, `size` in points, in the middle of the screen. An open
/// one comes to the front instead.
pub fn ordinary(app: &AppHandle, label: &str, page: Page, title: &str, size: (f64, f64), resizable: bool) -> Window {
    if let Some(window) = app.window(label) {
        window.show();
        rise_over_editors(app);
        window.focus();
        return window;
    }
    let window = app.open(NewWindow { label: label.into(), page, kind: Kind::Ordinary { title: title.into(), size, resizable } });
    rise_over_editors(app);
    window
}

/// Editors may be kept over every other window. What the user opens while
/// there is one has to be over it as well, or would not be seen.
pub fn rise_over_editors(app: &AppHandle) {
    let is_over = app.app().settings().editor_always_on_top && !labels(app, "editor-").is_empty();
    for window in ["settings", "welcome", "trim-"].iter().flat_map(|name| labels(app, name)).filter_map(|label| app.window(&label)) {
        window.set_always_on_top(is_over);
    }
}

/// The screen under the pointer, or the first: its frame without the taskbar,
/// in pixels, and its pixels per point.
pub fn active_screen(app: &AppHandle) -> (Frame, f64) {
    let screens = app.shell().screens();
    let (x, y) = app.pointer();
    let screen = screens.iter().find(|s| s.frame.holds(x, y)).or(screens.first());
    screen.map_or((Frame { x: 0.0, y: 0.0, w: 1280.0, h: 720.0 }, 1.0), |s| (s.work, s.scale))
}

/// The same for the main screen, which is where the desktop's places begin.
pub fn main_screen(app: &AppHandle) -> (Frame, f64) {
    let screens = app.shell().screens();
    let screen = screens.iter().find(|s| s.frame.holds(0.0, 0.0)).or(screens.first());
    screen.map_or((Frame { x: 0.0, y: 0.0, w: 1280.0, h: 720.0 }, 1.0), |s| (s.work, s.scale))
}

pub fn close(app: &AppHandle, label: &str) {
    if let Some(window) = app.window(label) {
        window.close();
    }
}

pub fn labels(app: &AppHandle, prefix: &str) -> Vec<String> {
    app.labels(prefix)
}

/// Darkens, or outlines, what is around `area` while something runs there.
/// Clicks go through it. Left out where windows cannot be see-through.
pub fn dim(app: &AppHandle, display: &crate::screen::Display, area: crate::shot::Area, look: &'static str) {
    if !app.shell().is_composited() {
        return;
    }
    close(app, "dim");
    let frame = Frame { x: display.x as f64, y: display.y as f64, w: display.width as f64, h: display.height as f64 };
    let window = panel(app, Panel { label: "dim", page: Page::Dim { area, look }, frame, takes_keys: false, is_private: true });
    window.set_click_through(true);
}
