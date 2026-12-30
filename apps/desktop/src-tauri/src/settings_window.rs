//! The Settings window and the welcome guide: what their pages ask for.

use crate::app::state;
use crate::settings::Settings;
use crate::strings::{filled, text};
use crate::windows;
use serde_json::{Map, Value, json};
use tauri::{AppHandle, Emitter, Manager};
use tauri_plugin_autostart::ManagerExt;
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_opener::OpenerExt;
use tauri_plugin_global_shortcut::{GlobalShortcutExt, ShortcutState};

pub fn open(app: &AppHandle, tab: &str) -> Result<(), String> {
    windows::ordinary(app, "settings", &format!("settings.html?tab={tab}"), &text("menu.settings").replace('…', ""), (670.0, 640.0), false)?;
    if !tab.is_empty() {
        app.emit("tab", tab).ok();
    }
    Ok(())
}

pub fn welcome(app: &AppHandle) -> Result<(), String> {
    windows::ordinary(app, "welcome", "welcome.html", &text("onboarding.windowTitle"), (500.0, 530.0), false)?;
    Ok(())
}

#[tauri::command]
pub fn settings(app: AppHandle) -> Settings {
    state(&app).settings()
}

/// Facts about this computer that decide what the pages offer.
#[tauri::command]
pub fn about_here(app: AppHandle) -> Value {
    json!({
        "version": app.package_info().version.to_string(),
        "windows": cfg!(target_os = "windows"),
        "wayland": crate::desktop::is_wayland(),
        "icons": crate::desktop::HAS_ICONS,
        "login": app.autolaunch().is_enabled().unwrap_or(false),
        "folder": state(&app).settings().export_folder(&state(&app).pictures).display().to_string(),
        "shortcuts": crate::actions::SHORTCUTS,
    })
}

#[tauri::command]
pub async fn change_settings(app: AppHandle, values: Map<String, Value>) -> Settings {
    let cards = ["overlaySide", "overlaySize"].iter().any(|key| values.contains_key(*key));
    let tray = values.contains_key("showRecentUploads");
    state(&app).change(&app, |s| *s = s.merged(&values));
    if cards {
        crate::card::arrange(&app);
    }
    if tray {
        crate::tray::refresh(&app);
    }
    if values.contains_key("historyDays") {
        crate::history::prune(&app);
    }
    state(&app).settings()
}

/// Sets, or with "" clears, a shortcut for the whole desktop.
#[tauri::command]
pub async fn change_shortcut(app: AppHandle, action: String, keys: String) -> Result<(), String> {
    if !crate::actions::SHORTCUTS.contains(&action.as_str()) {
        return Err("no such action".into());
    }
    let old = state(&app).settings().shortcuts;
    let is_ours = old.iter().any(|(name, held)| *held == keys && *name != action);
    if !keys.is_empty() && old.get(&action) != Some(&keys) {
        let taken = || filled("desktop.shortcutTaken", &[("shortcut", &keys)]);
        // Tried on its own first, so that a refusal costs nothing.
        if !is_ours {
            app.global_shortcut().register(keys.as_str()).map_err(|_| taken())?;
            app.global_shortcut().unregister(keys.as_str()).ok();
        }
    }
    state(&app).change(&app, |s| {
        s.shortcuts.retain(|name, held| *name != action && *held != keys);
        if !keys.is_empty() {
            s.shortcuts.insert(action, keys);
        }
    });
    register(&app);
    crate::tray::refresh(&app);
    Ok(())
}

/// Gives the shortcuts back while the user records a new one.
#[tauri::command]
pub async fn listen_for_shortcuts(app: AppHandle, on: bool) {
    if on { register(&app) } else { app.global_shortcut().unregister_all().ok().unwrap_or_default() }
}

#[tauri::command]
pub async fn restore_shortcuts(app: AppHandle) {
    state(&app).change(&app, |s| s.shortcuts = Settings::default().shortcuts);
    register(&app);
    crate::tray::refresh(&app);
}

/// Takes every shortcut from the settings; those another app holds are left.
pub fn register(app: &AppHandle) {
    let shortcuts = app.global_shortcut();
    shortcuts.unregister_all().ok();
    for (action, keys) in state(app).settings().shortcuts {
        let result = shortcuts.on_shortcut(keys.as_str(), move |app, _, event| {
            if event.state == ShortcutState::Pressed {
                crate::actions::act(app, &action);
            }
        });
        if let Err(error) = result {
            eprintln!("the shortcut {keys} was not taken: {error}");
        }
    }
}

#[tauri::command]
pub async fn start_at_login(app: AppHandle, on: bool) -> Result<(), String> {
    let login = app.autolaunch();
    if on { login.enable() } else { login.disable() }.map_err(|e| e.to_string())
}

#[tauri::command]
pub async fn choose_folder(app: AppHandle) -> Option<String> {
    let folder = app.dialog().file().blocking_pick_folder()?.into_path().ok()?.display().to_string();
    state(&app).change(&app, |s| s.save_folder = folder.clone());
    Some(folder)
}

#[tauri::command]
pub async fn run_action(app: AppHandle, action: String) {
    crate::actions::act(&app, &action);
}

#[tauri::command]
pub async fn open_page(app: AppHandle, page: String) {
    const REPOSITORY: &str = "https://github.com/round-bytes/not-boring-screenshot";
    let link = match page.as_str() {
        "source" => REPOSITORY.to_string(),
        "issue" => format!("{REPOSITORY}/issues/new"),
        "drive" => format!("{REPOSITORY}/blob/main/docs/google-drive-setup.md"),
        "notices" => {
            if let Ok(file) = app.path().resolve("THIRD-PARTY-NOTICES.md", tauri::path::BaseDirectory::Resource) {
                app.opener().open_path(file.display().to_string(), None::<&str>).ok();
            }
            return;
        }
        _ => return,
    };
    crate::files::open_link(&app, &link);
}

/// What `pattern` names a screenshot taken now.
#[tauri::command]
pub fn name_example(app: AppHandle, pattern: String) -> String {
    let settings = state(&app).settings();
    let date = crate::files::date(&settings);
    let source = crate::names::Source { window: "Quarterly notes".into(), app: "Not Boring Screenshot".into() };
    crate::names::name(&pattern, &crate::names::Moment {
        date,
        kind: crate::names::Kind::Screenshot,
        counter: settings.name_counter,
        source: &source,
        removes_illegal: settings.removes_illegal_characters,
    })
}
