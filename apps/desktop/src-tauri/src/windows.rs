//! Opening the app's windows. Each is built hidden and shows itself once its
//! page is drawn, so none flashes white.

use crate::app::lock;
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};
use tauri::{AppHandle, Manager, PhysicalPosition, PhysicalSize, WebviewUrl, WebviewWindow, WebviewWindowBuilder};

/// What every panel is called; the ordinary windows have other titles.
pub const PANEL_TITLE: &str = "Not Boring Screenshot";

#[derive(Clone, Copy, Debug, PartialEq)]
pub struct Frame {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

/// A window without a title bar that floats over the others. Its frame is in
/// pixels.
pub struct Panel<'a> {
    pub label: &'a str,
    pub page: &'a str,
    pub frame: Frame,
    pub takes_keys: bool,
    /// Left out of captures, where the system can do that.
    pub is_private: bool,
}

pub fn panel(app: &AppHandle, panel: Panel) -> Result<WebviewWindow, String> {
    let Frame { x, y, w, h } = panel.frame;
    let window = WebviewWindowBuilder::new(app, panel.label, WebviewUrl::App(panel.page.into()))
        .title(PANEL_TITLE)
        .decorations(false)
        .transparent(true)
        .shadow(false)
        .resizable(false)
        .always_on_top(true)
        .skip_taskbar(true)
        .focused(panel.takes_keys)
        .content_protected(panel.is_private && cfg!(windows))
        .visible(false)
        .build()
        .map_err(|e| e.to_string())?;
    place(&window, x, y, w, h);
    Ok(window)
}

/// Where each panel was last put, by label.
static PLACES: LazyLock<Mutex<HashMap<String, Frame>>> = LazyLock::new(Mutex::default);

pub fn place(window: &WebviewWindow, x: f64, y: f64, w: f64, h: f64) {
    lock(&PLACES).insert(window.label().into(), Frame { x, y, w, h });
    #[cfg(target_os = "linux")]
    ask_size(window, w, h);
    window.set_size(PhysicalSize::new(w.round().max(1.0) as u32, h.round().max(1.0) as u32)).ok();
    window.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32)).ok();
}

/// Shows a panel where it was put: some window managers forget the place of
/// a window that is not shown.
pub fn show(window: &WebviewWindow) {
    window.show().ok();
    let place = lock(&PLACES).get(window.label()).copied();
    if let Some(Frame { x, y, .. }) = place {
        window.set_position(PhysicalPosition::new(x.round() as i32, y.round() as i32)).ok();
    }
}

/// Puts a floating window over the other floating ones.
pub fn raise(window: &WebviewWindow) {
    #[cfg(target_os = "linux")]
    {
        use gtk::prelude::WidgetExt;
        let raised = window.clone();
        window.run_on_main_thread(move || {
            if let Some(window) = raised.gtk_window().ok().and_then(|window| window.window()) {
                window.raise();
            }
        })
        .ok();
    }
    #[cfg(not(target_os = "linux"))]
    window.set_always_on_top(true).ok();
}

/// GTK takes the size of a window the user cannot resize from its contents'
/// request alone.
#[cfg(target_os = "linux")]
fn ask_size(window: &WebviewWindow, w: f64, h: f64) {
    use gtk::prelude::{GtkWindowExt, WidgetExt};
    let window = window.clone();
    let scale = window.scale_factor().unwrap_or(1.0);
    let size = move |pixels: f64| (pixels / scale).round().max(1.0) as i32;
    let handle = window.app_handle().clone();
    handle
        .run_on_main_thread(move || {
            if let Ok(window) = window.gtk_window() {
                window.set_default_size(size(w), size(h));
                window.set_size_request(size(w), size(h));
                window.resize(size(w), size(h));
            }
        })
        .ok();
}

/// An ordinary window, `w` x `h` points, in the middle of the screen. An
/// open one comes to the front instead.
pub fn ordinary(app: &AppHandle, label: &str, page: &str, title: &str, (w, h): (f64, f64), resizable: bool) -> Result<WebviewWindow, String> {
    if let Some(window) = app.get_webview_window(label) {
        window.unminimize().ok();
        window.show().ok();
        window.set_focus().ok();
        return Ok(window);
    }
    WebviewWindowBuilder::new(app, label, WebviewUrl::App(page.into()))
        .title(title)
        .inner_size(w, h)
        .resizable(resizable)
        .maximizable(resizable)
        .center()
        .visible(false)
        .build()
        .map_err(|e| e.to_string())
}

/// The screen under the pointer, or the first: its frame without the taskbar,
/// in pixels, and its pixels per point.
pub fn active_screen(app: &AppHandle) -> (Frame, f64) {
    let monitors = app.available_monitors().unwrap_or_default();
    let pointer = app.cursor_position().unwrap_or_default();
    let holds = |m: &&tauri::Monitor| {
        let (p, s) = (m.position(), m.size());
        pointer.x >= p.x as f64 && pointer.y >= p.y as f64 && pointer.x < p.x as f64 + s.width as f64 && pointer.y < p.y as f64 + s.height as f64
    };
    let Some(monitor) = monitors.iter().find(holds).or(monitors.first()) else {
        return (Frame { x: 0.0, y: 0.0, w: 1280.0, h: 720.0 }, 1.0);
    };
    let area = monitor.work_area();
    let frame = Frame { x: area.position.x as f64, y: area.position.y as f64, w: area.size.width as f64, h: area.size.height as f64 };
    (frame, monitor.scale_factor())
}

pub fn close(app: &AppHandle, label: &str) {
    lock(&PLACES).remove(label);
    if let Some(window) = app.get_webview_window(label) {
        window.destroy().ok();
    }
}

pub fn labels(app: &AppHandle, prefix: &str) -> Vec<String> {
    app.webview_windows().into_keys().filter(|label| label.starts_with(prefix)).collect()
}

/// Darkens, or outlines, what is around `area` while something runs there.
/// Clicks go through it. Left out where windows cannot be see-through.
pub fn dim(app: &AppHandle, display: &crate::screen::Display, area: crate::shot::Area, look: &str) -> Result<(), String> {
    if !is_composited(app) {
        return Ok(());
    }
    close(app, "dim");
    let frame = Frame { x: display.x as f64, y: display.y as f64, w: display.width as f64, h: display.height as f64 };
    let page = format!("dim.html?look={look}&x={}&y={}&w={}&h={}", area.x, area.y, area.w, area.h);
    panel(app, Panel { label: "dim", page: &page, frame, takes_keys: false, is_private: true }).map(|_| ())
}

#[cfg(target_os = "linux")]
pub fn is_composited(app: &AppHandle) -> bool {
    let (sender, receiver) = std::sync::mpsc::channel();
    app.run_on_main_thread(move || {
        sender.send(gtk::gdk::Screen::default().is_some_and(|screen| screen.is_composited())).ok();
    })
    .ok();
    receiver.recv_timeout(std::time::Duration::from_secs(2)).unwrap_or(false)
}

#[cfg(not(target_os = "linux"))]
pub fn is_composited(_: &AppHandle) -> bool {
    true
}

#[tauri::command]
pub fn page_failed(window: WebviewWindow, message: String) {
    eprintln!("{}: {message}", window.label());
}
