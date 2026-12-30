//! The right-click menus of cards, pins and the history: the system's own, as
//! those windows are too small for one of ours.

use crate::app::{lock, run, state};
use crate::strings::text;
use tauri::menu::{CheckMenuItem, Menu, MenuItem, PredefinedMenuItem, Submenu};
use tauri::{AppHandle, Manager, WebviewWindow};

const SEPARATOR: (&str, &str) = ("", "");
const OF_PICTURE: [(&str, &str); 13] = [
    ("copy", "common.copy"),
    ("save", "common.save"),
    ("saveAs", "common.saveAs"),
    SEPARATOR,
    ("annotate", "common.openAnnotationTool"),
    ("pin", "common.pinToScreen"),
    ("text", "pin.extractText"),
    ("upload", "common.upload"),
    ("preview", "card.preview"),
    ("show", "card.showInFinder"),
    SEPARATOR,
    ("delete", "common.delete"),
    ("close", "common.close"),
];
const OF_RECORDING: [(&str, &str); 11] = [
    ("copy", "common.copy"),
    ("save", "common.save"),
    ("saveAs", "common.saveAs"),
    SEPARATOR,
    ("annotate", "card.trimEllipsis"),
    ("upload", "common.upload"),
    ("preview", "card.preview"),
    ("show", "card.showInFinder"),
    SEPARATOR,
    ("delete", "common.delete"),
    ("close", "common.close"),
];

fn shown(error: tauri::Error) -> String {
    error.to_string()
}

fn pop(app: &AppHandle, window: WebviewWindow, make: impl FnOnce(&AppHandle) -> tauri::Result<Menu<tauri::Wry>> + Send + 'static) -> Result<(), String> {
    let handle = app.clone();
    app.run_on_main_thread(move || {
        if let Err(error) = make(&handle).and_then(|menu| window.popup_menu(&menu)) {
            eprintln!("a menu was not shown: {error}");
        }
    })
    .map_err(shown)
}

#[tauri::command]
pub async fn item_menu(app: AppHandle, window: WebviewWindow, id: String) -> Result<(), String> {
    let item = state(&app).store.item(&id).ok_or_else(|| text("error.historyGone"))?;
    let on_card = window.label().starts_with("card-");
    pop(&app, window, move |app| {
        let menu = Menu::new(app)?;
        let entries: &[(&str, &str)] = if item.kind.is_recording() { &OF_RECORDING } else { &OF_PICTURE };
        for (action, key) in entries {
            if action.is_empty() {
                menu.append(&PredefinedMenuItem::separator(app)?)?;
            } else if (*action != "close" || on_card) && !(*action == "annotate" && item.ending == "gif") {
                menu.append(&MenuItem::with_id(app, format!("item|{action}|{}", item.id), text(key), true, None::<&str>)?)?;
            }
        }
        if on_card && lock(&state(app).cards).len() > 1 {
            for (action, key) in [("closeAll", "card.closeAll"), ("saveAll", "card.saveAll")] {
                menu.append(&MenuItem::with_id(app, format!("item|{action}|{}", item.id), text(key), true, None::<&str>)?)?;
            }
        }
        Ok(menu)
    })
}

#[tauri::command]
pub async fn pin_menu(app: AppHandle, window: WebviewWindow) -> Result<(), String> {
    let label = window.label().to_string();
    let pin = lock(&state(&app).pins).get(&label).cloned().ok_or("no such pin")?;
    pop(&app, window, move |app| {
        let menu = Menu::new(app)?;
        let line = |action: &str, title: String| MenuItem::with_id(app, format!("pin|{action}|{label}"), title, true, None::<&str>);
        let of_item = |action: &str, key: &str| MenuItem::with_id(app, format!("item|{action}|{}", pin.id), text(key), true, None::<&str>);
        let choices = |title: String, name: &str, values: [f64; 3], now: f64| -> tauri::Result<Submenu<tauri::Wry>> {
            let list = Submenu::new(app, title, true)?;
            for value in values {
                let id = format!("pin|{name}{value}|{label}");
                list.append(&CheckMenuItem::with_id(app, id, format!("{:.0}%", value * 100.0), true, (now - value).abs() < 0.005, None::<&str>)?)?;
            }
            Ok(list)
        };
        menu.append(&of_item("copy", "pin.copyToClipboard")?)?;
        menu.append(&of_item("save", "common.save")?)?;
        menu.append(&of_item("saveAs", "common.saveAs")?)?;
        menu.append(&of_item("annotate", "common.openAnnotationTool")?)?;
        menu.append(&of_item("text", "pin.extractText")?)?;
        menu.append(&PredefinedMenuItem::separator(app)?)?;
        menu.append(&choices(text("common.size"), "zoom", [0.5, 1.0, 2.0], pin.zoom)?)?;
        menu.append(&choices(text("pin.opacity"), "opacity", [0.2, 0.5, 1.0], pin.opacity)?)?;
        menu.append(&line("lock", text("pin.lock"))?)?;
        menu.append(&PredefinedMenuItem::separator(app)?)?;
        menu.append(&line("close", text("common.close"))?)?;
        Ok(menu)
    })
}

/// Runs what was chosen, if it is from one of these menus.
pub fn chosen(app: &AppHandle, id: &str) {
    let parts: Vec<&str> = id.split('|').collect();
    let [kind, action, of] = parts[..] else { return };
    let (action, of) = (action.to_string(), of.to_string());
    if kind == "item" {
        run(app, move |app| {
            let item = state(app).store.item(&of).ok_or_else(|| text("error.historyGone"))?;
            crate::card::act(app, &item, &action)
        });
    } else if kind == "pin"
        && let Some(window) = app.get_webview_window(&of)
    {
        let value = |name: &str| action.strip_prefix(name).and_then(|value| value.parse::<f64>().ok());
        if action == "close" {
            lock(&state(app).pins).remove(&of);
            crate::windows::close(app, &of);
            return;
        }
        crate::pin::change(app, &window, value("zoom"), value("opacity"), (action == "lock").then_some(true));
        crate::app::tell(app, "pins", ());
    }
}
