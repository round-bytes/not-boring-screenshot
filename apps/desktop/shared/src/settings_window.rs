//! The Settings window and the welcome guide: what their pages ask for.

use crate::app::state;
use crate::settings::Settings;
use crate::strings::{filled, text};
use crate::windows;
use serde_json::{Map, Value, json};
use std::collections::BTreeMap;
use crate::shell::{AppHandle, Page};

pub fn open(app: &AppHandle, tab: &str) -> Result<(), String> {
    windows::ordinary(app, "settings", Page::Settings { tab: tab.into() }, &text("menu.settings").replace('…', ""), (670.0, 640.0), false);
    if !tab.is_empty() {
        crate::app::tell(app, "tab", tab);
    }
    Ok(())
}

pub fn welcome(app: &AppHandle) -> Result<(), String> {
    windows::ordinary(app, "welcome", Page::Welcome, &text("onboarding.windowTitle"), (500.0, 530.0), false);
    Ok(())
}

pub fn settings(app: &AppHandle) -> Settings {
    state(app).settings()
}

/// Facts about this computer that decide what the pages offer.
pub fn about_here(app: &AppHandle) -> Value {
    json!({
        "version": env!("CARGO_PKG_VERSION"),
        "windows": cfg!(target_os = "windows"),
        "wayland": crate::desktop::is_wayland(),
        "icons": crate::desktop::HAS_ICONS,
        "login": app.shell().starts_at_login(),
        "folder": state(app).settings().export_folder(&state(app).pictures).display().to_string(),
        "shortcuts": crate::actions::SHORTCUTS,
    })
}

pub fn change_settings(app: &AppHandle, values: Map<String, Value>) -> Settings {
    let cards = ["overlaySide", "overlaySize"].iter().any(|key| values.contains_key(*key));
    let tray = values.contains_key("showRecentUploads");
    state(app).change(app, |s| *s = s.merged(&values));
    if cards {
        crate::card::arrange(app);
    }
    if values.contains_key("editorAlwaysOnTop") {
        let is_on = state(app).settings().editor_always_on_top;
        for editor in windows::labels(app, "editor-").iter().filter_map(|label| app.window(label)) {
            editor.set_always_on_top(is_on);
        }
        windows::rise_over_editors(app);
    }
    if tray {
        app.shell().refresh_tray();
    }
    if values.contains_key("historyDays") {
        crate::history::prune(app);
    }
    state(app).settings()
}

/// Sets, or with "" clears, a shortcut for the whole desktop.
pub fn change_shortcut(app: &AppHandle, action: &str, keys: &str) -> Result<(), String> {
    if !crate::actions::SHORTCUTS.contains(&action) {
        return Err("no such action".into());
    }
    let old = state(app).settings().shortcuts;
    state(app).change(app, |s| {
        s.shortcuts.retain(|name, held| name != action && held != keys);
        if !keys.is_empty() {
            s.shortcuts.insert(action.into(), keys.into());
        }
    });
    let refused = register(app);
    let is_taken = old.get(action).is_none_or(|held| held != keys) && refused.iter().any(|name| name == action);
    if is_taken {
        state(app).change(app, |s| s.shortcuts = old);
        register(app);
    }
    app.shell().refresh_tray();
    if is_taken { Err(filled("desktop.shortcutTaken", &[("shortcut", keys)])) } else { Ok(()) }
}

/// Gives the shortcuts back while the user records a new one.
pub fn listen_for_shortcuts(app: &AppHandle, on: bool) {
    if on {
        register(app);
    } else {
        app.shell().set_shortcuts(app, &BTreeMap::new());
    }
}

pub fn restore_shortcuts(app: &AppHandle) {
    state(app).change(app, |s| s.shortcuts = Settings::default().shortcuts);
    register(app);
    app.shell().refresh_tray();
}

/// Takes every shortcut from the settings; those another app holds are left,
/// and come back.
pub fn register(app: &AppHandle) -> Vec<String> {
    app.shell().set_shortcuts(app, &state(app).settings().shortcuts)
}

pub fn start_at_login(app: &AppHandle, on: bool) -> Result<(), String> {
    app.shell().set_starts_at_login(on)
}

pub fn choose_folder(app: &AppHandle) -> Option<String> {
    let folder = app.shell().pick_folder()?.display().to_string();
    state(app).change(app, |s| s.save_folder = folder.clone());
    Some(folder)
}

pub fn run_action(app: &AppHandle, action: String) {
    crate::actions::act(app, &action);
}

pub fn open_page(app: &AppHandle, page: &str) {
    const REPOSITORY: &str = "https://github.com/round-bytes/not-boring-screenshot";
    let link = match page {
        "source" => REPOSITORY.to_string(),
        "issue" => format!("{REPOSITORY}/issues/new"),
        "drive" => format!("{REPOSITORY}/blob/main/docs/google-drive-setup.md"),
        "notices" => {
            if let Some(file) = app.shell().notices_file() {
                app.shell().open_with_system(&file.display().to_string()).ok();
            }
            return;
        }
        _ => return,
    };
    crate::files::open_link(app, &link);
}

/// What `pattern` names a screenshot taken now.
pub fn name_example(app: &AppHandle, pattern: String) -> String {
    let settings = state(app).settings();
    let date = crate::files::date(&settings);
    let source = crate::names::Source { window: "Quarterly notes".into(), app: "Openshot".into() };
    crate::names::name(&pattern, &crate::names::Moment {
        date,
        kind: crate::names::Kind::Screenshot,
        counter: settings.name_counter,
        source: &source,
        removes_illegal: settings.removes_illegal_characters,
    })
}
