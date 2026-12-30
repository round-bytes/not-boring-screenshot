//! Captures pinned over every other window.

use crate::app::{lock, state};
use crate::strings::text;
use crate::windows::{self, Panel, Frame};
use serde::Serialize;
use tauri::{AppHandle, Manager, WebviewWindow};

#[derive(Clone, Debug, PartialEq, Serialize)]
pub struct Pin {
    pub id: String,
    /// Against the capture's own size.
    pub zoom: f64,
    pub opacity: f64,
    pub locked: bool,
    /// The size at `zoom` 1, in pixels.
    #[serde(skip)]
    size: (f64, f64),
}

/// Room for the shadow around the picture, in points.
pub const ROOM: f64 = 24.0;
const SMALLEST: f64 = 40.0;

/// `zoom` kept so that the pin can still be taken hold of and still fits.
fn sane_zoom(size: (f64, f64), zoom: f64, scale: f64) -> f64 {
    let smallest = SMALLEST * scale / size.0.min(size.1).max(1.0);
    zoom.clamp(smallest.min(1.0), 5.0)
}

pub fn open(app: &AppHandle, id: &str) -> Result<(), String> {
    let item = state(app).store.item(id).ok_or_else(|| text("error.historyGone"))?;
    let (screen, scale) = windows::active_screen(app);
    let points = scale / item.scale as f64;
    let size = (item.width as f64 * points, item.height as f64 * points);
    let fit = (screen.w * 0.8 / size.0).min(screen.h * 0.8 / size.1).min(1.0);
    let pin = Pin { id: id.into(), zoom: sane_zoom(size, fit, scale), opacity: 1.0, locked: false, size };
    let label = {
        let app_state = state(app);
        let mut pins = lock(&app_state.pins);
        let label = (1..).map(|n| format!("pin-{n}")).find(|label| !pins.contains_key(label)).expect("numbers do not run out");
        pins.insert(label.clone(), pin.clone());
        label
    };
    let (w, h) = (size.0 * pin.zoom + 2.0 * ROOM * scale, size.1 * pin.zoom + 2.0 * ROOM * scale);
    let shift = (lock(&state(app).pins).len() as f64 - 1.0) * 24.0 * scale;
    let frame = Frame { x: screen.x + (screen.w - w) / 2.0 + shift, y: screen.y + (screen.h - h) / 2.0 + shift, w, h };
    windows::panel(app, Panel { label: &label, page: "pin.html", frame, takes_keys: false, is_private: false })?;
    Ok(())
}

#[tauri::command]
pub async fn pin_state(app: AppHandle, window: WebviewWindow) -> Option<Pin> {
    lock(&state(&app).pins).get(window.label()).cloned()
}

#[tauri::command]
pub async fn pin_change(app: AppHandle, window: WebviewWindow, zoom: Option<f64>, opacity: Option<f64>, locked: Option<bool>) -> Option<Pin> {
    change(&app, &window, zoom, opacity, locked)
}

/// Zooms about the pin's middle.
pub fn change(app: &AppHandle, window: &WebviewWindow, zoom: Option<f64>, opacity: Option<f64>, locked: Option<bool>) -> Option<Pin> {
    let scale = window.scale_factor().unwrap_or(1.0);
    let pin = {
        let app_state = state(app);
        let mut pins = lock(&app_state.pins);
        let pin = pins.get_mut(window.label())?;
        pin.zoom = zoom.map_or(pin.zoom, |zoom| sane_zoom(pin.size, zoom, scale));
        pin.opacity = opacity.map_or(pin.opacity, |value| value.clamp(0.2, 1.0));
        pin.locked = locked.unwrap_or(pin.locked);
        pin.clone()
    };
    if zoom.is_some()
        && let (Ok(place), Ok(size)) = (window.outer_position(), window.outer_size())
    {
        let (w, h) = (pin.size.0 * pin.zoom + 2.0 * ROOM * scale, pin.size.1 * pin.zoom + 2.0 * ROOM * scale);
        let (x, y) = (place.x as f64 + (size.width as f64 - w) / 2.0, place.y as f64 + (size.height as f64 - h) / 2.0);
        windows::place(window, x, y, w, h);
    }
    if locked.is_some() {
        window.set_ignore_cursor_events(pin.locked).ok();
    }
    Some(pin)
}

#[tauri::command]
pub async fn pin_close(app: AppHandle, window: WebviewWindow) {
    lock(&state(&app).pins).remove(window.label());
    windows::close(&app, window.label());
}

pub fn close_of(app: &AppHandle, id: &str) {
    let labels: Vec<String> = lock(&state(app).pins).iter().filter(|(_, pin)| pin.id == id).map(|(label, _)| label.clone()).collect();
    for label in labels {
        lock(&state(app).pins).remove(&label);
        windows::close(app, &label);
    }
}

pub fn close_all(app: &AppHandle) {
    lock(&state(app).pins).clear();
    for label in windows::labels(app, "pin-") {
        windows::close(app, &label);
    }
}

pub fn unlock_all(app: &AppHandle) {
    for (label, pin) in lock(&state(app).pins).iter_mut() {
        pin.locked = false;
        if let Some(window) = app.get_webview_window(label) {
            window.set_ignore_cursor_events(false).ok();
        }
    }
    crate::app::tell(app, "pins", ());
}

pub fn toggle_all(app: &AppHandle) {
    let windows: Vec<WebviewWindow> = windows::labels(app, "pin-").iter().filter_map(|label| app.get_webview_window(label)).collect();
    let any_shown = windows.iter().any(|window| window.is_visible().unwrap_or(true));
    for window in windows {
        if any_shown { drop(window.hide()) } else { windows::show(&window) };
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_pin_stays_large_enough_to_hold() {
        assert_eq!(sane_zoom((400.0, 200.0), 0.01, 1.0), 0.2);
        assert_eq!(sane_zoom((400.0, 200.0), 9.0, 1.0), 5.0);
        assert_eq!(sane_zoom((10.0, 10.0), 0.5, 1.0), 1.0);
    }
}
