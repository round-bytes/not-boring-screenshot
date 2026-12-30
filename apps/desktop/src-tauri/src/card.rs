//! The quick-access cards: one small window for each capture, stacked in a
//! corner of the screen.

use crate::app::{lock, run, state, tell};
use crate::store::Item;
use crate::strings::text;
use crate::windows::{self, Frame, Panel};
use serde_json::{Value, json};
use std::time::Duration;
use tauri::{AppHandle, Manager, WebviewWindow};

const SIZE: (f64, f64) = (210.0, 150.0);
const SCALES: [f64; 5] = [0.7, 0.85, 1.0, 1.2, 1.4];
/// Room around a card for its shadow, inside its window.
pub const ROOM: f64 = 30.0;
const MARGIN: f64 = 40.0;
const GAP: f64 = 10.0;

/// Where card `index` of the stack is, its window's room included.
fn frame(screen: Frame, scale: f64, size: f64, side: &str, index: usize) -> Frame {
    let (w, h) = (SIZE.0 * size, SIZE.1 * size);
    let x = if side == "right" { screen.x + screen.w - (MARGIN + w) * scale } else { screen.x + MARGIN * scale };
    let y = screen.y + screen.h - (MARGIN + h + index as f64 * (h + GAP)) * scale;
    Frame { x: x - ROOM * scale, y: y - ROOM * scale, w: (w + 2.0 * ROOM) * scale, h: (h + 2.0 * ROOM) * scale }
}

fn frame_of(app: &AppHandle, index: usize) -> Frame {
    let settings = state(app).settings();
    let (screen, scale) = windows::active_screen(app);
    frame(screen, scale, SCALES[settings.overlay_size as usize], &settings.overlay_side, index)
}

pub fn open(app: &AppHandle, id: &str) -> Result<(), String> {
    let app_state = state(app);
    app_state.store.item(id).ok_or_else(|| text("error.historyGone"))?;
    *lock(&app_state.cards_hidden) = false;
    let index = {
        let mut cards = lock(&app_state.cards);
        lock(&app_state.closed_cards).retain(|closed| closed != id);
        if cards.iter().any(|card| card == id) {
            return Ok(());
        }
        cards.push(id.into());
        cards.len() - 1
    };
    let page = format!("card.html?id={id}");
    let panel = Panel { label: &format!("card-{id}"), page: &page, frame: frame_of(app, index), takes_keys: false, is_private: true };
    windows::panel(app, panel)?;
    close_later(app, id);
    Ok(())
}

pub fn arrange(app: &AppHandle) {
    let cards = lock(&state(app).cards).clone();
    for (index, id) in cards.iter().enumerate() {
        if let Some(window) = app.get_webview_window(&format!("card-{id}")) {
            let Frame { x, y, w, h } = frame_of(app, index);
            windows::place(&window, x, y, w, h);
        }
    }
}

fn close_later(app: &AppHandle, id: &str) {
    let settings = state(app).settings();
    if !settings.auto_close_enabled {
        return;
    }
    let (app, id) = (app.clone(), id.to_string());
    std::thread::spawn(move || {
        std::thread::sleep(Duration::from_secs(settings.auto_close_seconds as u64));
        let is_open = lock(&state(&app).cards).contains(&id);
        let is_busy = lock(&state(&app).uploads).contains_key(&id) || app.get_webview_window(&format!("editor-{id}")).is_some();
        if !is_open || is_busy {
            return;
        }
        if settings.auto_close_action == "saveAndClose"
            && let Some(item) = state(&app).store.item(&id)
            && let Err(error) = crate::files::save(&app, &item)
        {
            return crate::notice::error(&app, &error);
        }
        close(&app, &id);
    });
}

pub fn close(app: &AppHandle, id: &str) {
    let app_state = state(app);
    lock(&app_state.cards).retain(|card| card != id);
    {
        let mut closed = lock(&app_state.closed_cards);
        closed.retain(|c| c != id);
        closed.push(id.into());
    }
    windows::close(app, &format!("card-{id}"));
    arrange(app);
}

pub fn close_all(app: &AppHandle) {
    for id in lock(&state(app).cards).clone() {
        close(app, &id);
    }
}

pub fn save_all(app: &AppHandle) -> Result<(), String> {
    for id in lock(&state(app).cards).clone() {
        if let Some(item) = state(app).store.item(&id) {
            crate::files::save(app, &item)?;
        }
        close(app, &id);
    }
    Ok(())
}

/// Brings back the card closed last.
pub fn restore(app: &AppHandle) -> Result<(), String> {
    loop {
        let Some(id) = lock(&state(app).closed_cards).pop() else {
            // None since the app started: the newest in the history.
            let newest = state(app).store.items().into_iter().find(|item| !lock(&state(app).cards).contains(&item.id));
            return newest.map_or(Ok(()), |item| open(app, &item.id));
        };
        if state(app).store.item(&id).is_some() {
            return open(app, &id);
        }
    }
}

pub fn toggle_all(app: &AppHandle) {
    let hidden = {
        let app_state = state(app);
        let mut hidden = lock(&app_state.cards_hidden);
        *hidden = !*hidden;
        *hidden
    };
    for label in windows::labels(app, "card-") {
        if let Some(window) = app.get_webview_window(&label) {
            if hidden { drop(window.hide()) } else { windows::show(&window) };
        }
    }
}

/// The editor, or for a recording the trimmer.
pub fn annotate(app: &AppHandle, id: &str) -> Result<(), String> {
    let item = state(app).store.item(id).ok_or_else(|| text("error.historyGone"))?;
    if item.kind.is_recording() { crate::trim::open(app, &item) } else { crate::editor::open(app, &item) }
}

#[tauri::command]
pub async fn item_state(app: AppHandle, id: String) -> Result<Value, String> {
    let app_state = state(&app);
    let item = app_state.store.item(&id).ok_or_else(|| text("error.historyGone"))?;
    let is_uploading = lock(&app_state.uploads).contains_key(&id);
    let revision = std::fs::metadata(app_state.store.file(&item)).and_then(|m| m.modified()).ok();
    let revision = revision.and_then(|t| t.duration_since(std::time::UNIX_EPOCH).ok()).map_or(0, |d| d.as_millis() as u64);
    Ok(json!({ "item": item, "uploading": is_uploading, "revision": revision, "drive": app_state.drive.is_connected() }))
}

/// Everything a card, the history and a pin can do with a capture. A value
/// comes back only for the ones that open nothing.
#[tauri::command]
pub async fn item_action(app: AppHandle, window: WebviewWindow, id: String, action: String, keep: bool) -> Result<(), String> {
    let item = state(&app).store.item(&id).ok_or_else(|| text("error.historyGone"))?;
    // A drag has to start while the button is still down.
    if action == "drag" {
        let closes = state(&app).settings().close_after_dragging && !keep && window.label().starts_with("card-");
        let dragged = id.clone();
        return crate::files::drag(&app, window, &item, move |app| {
            if closes {
                let id = dragged.clone();
                run(app, move |app| {
                    close(app, &id);
                    Ok(())
                });
            }
        });
    }
    run(&app, move |app| act(app, &item, &action));
    Ok(())
}

pub fn act(app: &AppHandle, item: &Item, action: &str) -> Result<(), String> {
    let id = item.id.as_str();
    let asks = state(app).settings().save_button_behavior == "askEveryTime";
    match action {
        "copy" => crate::files::copy(app, item)?,
        "save" | "saveOther" => {
            if asks != (action == "saveOther") {
                if crate::files::save_as(app, item)?.is_none() {
                    return Ok(());
                }
            } else {
                crate::files::save(app, item)?;
            }
            close(app, id);
        }
        "saveAs" => {
            crate::files::save_as(app, item)?;
        }
        "annotate" => annotate(app, id)?,
        "pin" => {
            crate::pin::open(app, id)?;
            close(app, id);
        }
        "upload" => crate::drive::upload(app, id),
        "cancelUpload" => crate::drive::cancel(app, id),
        "close" => close(app, id),
        "closeAll" => close_all(app),
        "saveAll" => save_all(app)?,
        "text" => crate::text::read(app, &state(app).store.picture(item)?, crate::flow::Purpose::Text)?,
        "show" => crate::files::show_in_folder(app, &state(app).store.file(item)),
        "preview" => preview(app, item)?,
        "restore" => {
            windows::close(app, "history");
            open(app, id)?;
        }
        "delete" => {
            close(app, id);
            lock(&state(app).closed_cards).retain(|closed| closed != id);
            crate::pin::close_of(app, id);
            state(app).store.remove(id)?;
            tell(app, "history", ());
        }
        _ => return Err(format!("unknown action {action}")),
    }
    Ok(())
}

/// The capture large, in the middle of the screen, until a click or a key.
pub fn preview(app: &AppHandle, item: &Item) -> Result<(), String> {
    windows::close(app, "preview");
    let (screen, scale) = windows::active_screen(app);
    let (w, h) = (item.width as f64 / item.scale as f64 * scale, item.height as f64 / item.scale as f64 * scale);
    let fit = (screen.w * 0.7 / w).min(screen.h * 0.7 / h).min(1.0);
    let (w, h) = (w * fit, h * fit);
    let frame = Frame { x: screen.x + (screen.w - w) / 2.0, y: screen.y + (screen.h - h) / 2.0, w, h };
    let page = format!("preview.html?id={}", item.id);
    windows::panel(app, Panel { label: "preview", page: &page, frame, takes_keys: true, is_private: true })?;
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cards_stack_upwards_from_the_corner() {
        let screen = Frame { x: 0.0, y: 0.0, w: 1000.0, h: 800.0 };
        let first = frame(screen, 1.0, 1.0, "left", 0);
        assert_eq!((first.x + ROOM, first.y + ROOM), (40.0, 800.0 - 40.0 - 150.0));
        let second = frame(screen, 1.0, 1.0, "left", 1);
        assert_eq!(first.y - second.y, 160.0);
        let right = frame(screen, 2.0, 1.0, "right", 0);
        assert_eq!(right.x + ROOM * 2.0, 1000.0 - (40.0 + 210.0) * 2.0);
    }
}
