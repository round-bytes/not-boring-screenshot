//! The strip of past captures at the bottom of the screen.

use crate::app::state;
use crate::store::Item;
use crate::windows::{self, Frame, Panel};
use serde_json::{Value, json};
use tauri::AppHandle;

const HEIGHT: f64 = 240.0;

pub fn open(app: &AppHandle) -> Result<(), String> {
    if !windows::labels(app, "history").is_empty() {
        windows::close(app, "history");
        return Ok(());
    }
    prune(app);
    let (screen, scale) = windows::active_screen(app);
    let h = HEIGHT * scale;
    let frame = Frame { x: screen.x, y: screen.y + screen.h - h, w: screen.w, h };
    windows::panel(app, Panel { label: "history", page: "history.html", frame, takes_keys: true, is_private: true })?;
    Ok(())
}

pub fn prune(app: &AppHandle) {
    let app_state = state(app);
    let mut kept = crate::app::lock(&app_state.cards).clone();
    kept.extend(crate::app::lock(&app_state.pins).values().map(|pin| pin.id.clone()));
    kept.extend(windows::labels(app, "editor-").iter().map(|label| label["editor-".len()..].to_string()));
    app_state.store.prune(app_state.settings().history_days, time::OffsetDateTime::now_utc().unix_timestamp(), &kept);
}

#[tauri::command]
pub async fn history_items(app: AppHandle) -> Value {
    let items: Vec<Item> = state(&app).store.items();
    json!({ "items": items, "days": state(&app).settings().history_days })
}

#[tauri::command]
pub async fn history_clear(app: AppHandle) -> Result<(), String> {
    for item in state(&app).store.items() {
        crate::card::close(&app, &item.id);
        crate::pin::close_of(&app, &item.id);
        state(&app).store.remove(&item.id)?;
    }
    crate::app::lock(&state(&app).closed_cards).clear();
    crate::app::tell(&app, "history", ());
    Ok(())
}

/// Closes the window that asks: panels have no title bar of their own.
#[tauri::command]
pub async fn close_me(app: AppHandle, window: tauri::WebviewWindow) {
    windows::close(&app, window.label());
}
