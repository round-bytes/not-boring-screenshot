//! What the tray's menu and the right-click menus hold. Each desktop draws
//! them its own way.

use crate::actions;
use crate::app::{lock, run, state};
use crate::shell::AppHandle;
use crate::strings::{filled, text};

#[derive(Clone, Debug, PartialEq)]
pub enum Entry {
    Line,
    Item(Item),
    List { title: String, icon: &'static str, entries: Vec<Entry> },
}

#[derive(Clone, Debug, PartialEq)]
pub struct Item {
    /// What `chosen` is told.
    pub id: String,
    pub title: String,
    /// The name of its picture, or "".
    pub icon: &'static str,
    /// Its shortcut, as in the settings, or "".
    pub keys: String,
    pub is_enabled: bool,
    /// None where it cannot be ticked.
    pub is_on: Option<bool>,
}

fn item(id: impl Into<String>, title: String) -> Item {
    Item { id: id.into(), title, icon: "", keys: String::new(), is_enabled: true, is_on: None }
}

/// The menu's lines: a command and its text.
const CAPTURES: [(&str, &str); 9] = [
    ("allInOne", "menu.allInOne"),
    ("captureArea", "menu.captureArea"),
    ("capturePreviousArea", "menu.capturePreviousArea"),
    ("captureFullscreen", "menu.captureFullscreen"),
    ("captureWindow", "menu.captureWindow"),
    ("scrollingCapture", "menu.scrollingCapture"),
    ("selfTimer", "menu.selfTimer"),
    ("captureText", "menu.captureText"),
    ("recordScreen", "menu.recordScreen"),
];
const FILES: [(&str, &str); 3] = [("annotateOpenFile", "menu.open"), ("annotateFromClipboard", "menu.openFromClipboard"), ("pinImageFromFile", "menu.pinImage")];
const OVERLAYS: [(&str, &str); 5] = [
    ("restoreLastCapture", "menu.restoreRecentlyClosed"),
    ("closeAllOverlays", "menu.closeAllOverlays"),
    ("togglePins", "menu.togglePinned"),
    ("unlockPins", "menu.unlockAllPinned"),
    ("closeAllPins", "menu.closeAllPinned"),
];
const APP: [(&str, &str); 6] = [("about", "menu.about"), ("welcome", "menu.welcomeGuide"), ("", ""), ("settings", "menu.settings"), ("", ""), ("quit", "menu.quit")];

pub fn tray(app: &AppHandle) -> Vec<Entry> {
    let settings = state(app).settings();
    let command = |action: &'static str, key: &str| Item { icon: action, keys: settings.shortcuts.get(action).cloned().unwrap_or_default(), ..item(action, text(key)) };
    let mut menu = vec![];
    for (action, key) in CAPTURES {
        let mut entry = command(action, key);
        if action == "recordScreen" && crate::recording::is_running(app) {
            (entry.title, entry.icon) = (text("menu.stopRecording"), "stopRecording");
        }
        entry.is_enabled = action != "capturePreviousArea" || !settings.last_selections.is_empty();
        menu.push(Entry::Item(entry));
    }
    menu.push(Entry::Line);
    if crate::desktop::HAS_ICONS {
        let is_on = Some(!crate::desktop::icons_shown());
        menu.push(Entry::Item(Item { icon: "", is_on, ..command("toggleDesktopIcons", "menu.hideDesktopIcons") }));
        menu.push(Entry::Line);
    }
    menu.extend(FILES.map(|(action, key)| Entry::Item(command(action, key))));
    menu.push(Entry::Line);
    menu.push(Entry::Item(command("openCaptureHistory", "menu.captureHistory")));
    if settings.show_recent_uploads && !settings.recent_uploads.is_empty() {
        let links = settings.recent_uploads.iter().enumerate();
        let mut entries: Vec<Entry> = links.map(|(index, upload)| Entry::Item(item(format!("link-{index}"), filled("menu.openLink", &[("name", &upload.name)])))).collect();
        entries.extend([Entry::Line, Entry::Item(item("clearUploads", text("menu.clearUploads")))]);
        menu.push(Entry::List { title: text("menu.recentUploads"), icon: "", entries });
    }
    menu.push(Entry::Line);
    menu.push(Entry::List { title: text("menu.overlays"), icon: "overlays", entries: OVERLAYS.map(|(action, key)| Entry::Item(command(action, key))).to_vec() });
    menu.push(Entry::Line);
    menu.extend(APP.map(|(action, key)| if action.is_empty() { Entry::Line } else { Entry::Item(item(action, text(key))) }));
    menu
}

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

/// The right-click menu of a card or of a capture in the history.
pub fn of_item(app: &AppHandle, id: &str, on_card: bool) -> Vec<Entry> {
    let Some(capture) = state(app).store.item(id) else { return vec![] };
    let entries: &[(&str, &str)] = if capture.kind.is_recording() { &OF_RECORDING } else { &OF_PICTURE };
    let line = |action: &str, key: &str| Entry::Item(item(format!("item|{action}|{id}"), text(key)));
    let is_wanted = |action: &str| (action != "close" || on_card) && !(action == "annotate" && capture.ending == "gif");
    let mut menu: Vec<Entry> = entries.iter().filter(|(action, _)| is_wanted(action)).map(|(action, key)| if action.is_empty() { Entry::Line } else { line(action, key) }).collect();
    if on_card && lock(&state(app).cards).len() > 1 {
        menu.extend([line("closeAll", "card.closeAll"), line("saveAll", "card.saveAll")]);
    }
    menu
}

pub fn of_pin(app: &AppHandle, label: &str) -> Vec<Entry> {
    let Some(pin) = lock(&state(app).pins).get(label).cloned() else { return vec![] };
    let of_pin = |action: &str, title: String| item(format!("pin|{action}|{label}"), title);
    let of_item = |action: &str, key: &str| Entry::Item(item(format!("item|{action}|{}", pin.id), text(key)));
    let choices = |title: &str, name: &str, values: [f64; 3], now: f64| Entry::List {
        title: text(title),
        icon: "",
        entries: values.map(|value| Entry::Item(Item { is_on: Some((now - value).abs() < 0.005), ..of_pin(&format!("{name}{value}"), format!("{:.0}%", value * 100.0)) })).to_vec(),
    };
    vec![
        of_item("copy", "pin.copyToClipboard"),
        of_item("save", "common.save"),
        of_item("saveAs", "common.saveAs"),
        of_item("annotate", "common.openAnnotationTool"),
        of_item("text", "pin.extractText"),
        Entry::Line,
        choices("common.size", "zoom", [0.5, 1.0, 2.0], pin.zoom),
        choices("pin.opacity", "opacity", [0.2, 0.5, 1.0], pin.opacity),
        Entry::Item(of_pin("lock", text("pin.lock"))),
        Entry::Line,
        Entry::Item(of_pin("close", text("common.close"))),
    ]
}

/// Runs what was chosen in any of these menus.
pub fn chosen(app: &AppHandle, id: &str) {
    if let Some(index) = id.strip_prefix("link-").and_then(|index| index.parse::<usize>().ok()) {
        if let Some(upload) = state(app).settings().recent_uploads.get(index) {
            crate::files::copy_text(app, &upload.link).ok();
            crate::files::open_link(app, &upload.link);
        }
        return;
    }
    if id == "clearUploads" {
        state(app).change(app, |s| s.recent_uploads.clear());
        return app.shell().refresh_tray();
    }
    let parts: Vec<String> = id.split('|').map(String::from).collect();
    match &parts[..] {
        [kind, action, of] if kind == "item" => {
            let (action, of) = (action.clone(), of.clone());
            run(app, move |app| {
                let item = state(app).store.item(&of).ok_or_else(|| text("error.historyGone"))?;
                crate::card::act(app, &item, &action)
            });
        }
        [kind, action, of] if kind == "pin" => {
            let Some(window) = app.window(of) else { return };
            let value = |name: &str| action.strip_prefix(name).and_then(|value| value.parse::<f64>().ok());
            if action == "close" {
                return crate::pin::pin_close(app, &window);
            }
            crate::pin::change(app, &window, value("zoom"), value("opacity"), (action == "lock").then_some(true));
            crate::app::tell(app, "pins", ());
        }
        _ => {
            // The menu has to be gone from the picture.
            let (app, id) = (app.clone(), id.to_string());
            std::thread::spawn(move || {
                std::thread::sleep(std::time::Duration::from_millis(200));
                actions::act(&app, &id);
            });
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_line_has_a_text() {
        let lines = CAPTURES.iter().chain(&FILES).chain(&OVERLAYS).chain(&APP).chain(&OF_PICTURE).chain(&OF_RECORDING);
        for (_, key) in lines.filter(|(action, _)| !action.is_empty()) {
            assert_ne!(text(key), *key);
        }
    }
}
