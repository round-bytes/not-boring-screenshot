//! The icon in the system tray and its menu.

use crate::actions;
use crate::app::state;
use crate::strings::{filled, text};
use tauri::image::Image;
use tauri::menu::{CheckMenuItem, IconMenuItem, IsMenuItem, Menu, MenuItem, PredefinedMenuItem, Submenu};
use tauri::tray::{MouseButton, MouseButtonState, TrayIconBuilder, TrayIconEvent};
use tauri::{AppHandle, Runtime};

const ID: &str = "main";

/// The menu's lines: a command and its text, or "" for a line between.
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
const OVERLAYS: [(&str, &str); 5] = [
    ("restoreLastCapture", "menu.restoreRecentlyClosed"),
    ("closeAllOverlays", "menu.closeAllOverlays"),
    ("togglePins", "menu.togglePinned"),
    ("unlockPins", "menu.unlockAllPinned"),
    ("closeAllPins", "menu.closeAllPinned"),
];

/// Drawn by scripts/menu-icons.py.
macro_rules! icons {
    ($($name:literal),* $(,)?) => {
        /// The icon of a command; None where the menu shows none.
        fn icon(name: &str) -> Option<Image<'static>> {
            let bytes: &[u8] = match name {
                $($name => include_bytes!(concat!("../icons/menu/", $name, ".png")),)*
                "togglePins" => include_bytes!("../icons/menu/toggleHidden.png"),
                _ => return None,
            };
            Image::from_bytes(bytes).ok()
        }
    };
}
icons!(
    "allInOne",
    "captureArea",
    "capturePreviousArea",
    "captureFullscreen",
    "captureWindow",
    "scrollingCapture",
    "selfTimer",
    "captureText",
    "recordScreen",
    "stopRecording",
    "annotateOpenFile",
    "annotateFromClipboard",
    "pinImageFromFile",
    "openCaptureHistory",
    "overlays",
    "restoreLastCapture",
    "closeAllOverlays",
    "unlockPins",
    "closeAllPins",
);

fn with_icon<R: Runtime>(app: &impl tauri::Manager<R>, action: &str, picture: &str, title: String, keys: Option<&str>) -> tauri::Result<IconMenuItem<R>> {
    let title = title.replace('&', "&&");
    IconMenuItem::with_id(app, action, &title, true, icon(picture), keys).or_else(|_| IconMenuItem::with_id(app, action, &title, true, icon(picture), None::<&str>))
}

fn item<R: Runtime>(app: &impl tauri::Manager<R>, action: &str, title: String, keys: Option<&str>) -> tauri::Result<MenuItem<R>> {
    // Windows reads & as "underline the next letter".
    let title = title.replace('&', "&&");
    MenuItem::with_id(app, action, &title, true, keys).or_else(|_| MenuItem::with_id(app, action, &title, true, None::<&str>))
}

fn menu(app: &AppHandle) -> tauri::Result<Menu<tauri::Wry>> {
    let settings = state(app).settings();
    let keys = |action: &str| settings.shortcuts.get(action).map(String::as_str).filter(|keys| !keys.is_empty());
    let line = || PredefinedMenuItem::separator(app);
    let menu = Menu::new(app)?;
    for (action, key) in CAPTURES {
        let is_stop = action == "recordScreen" && crate::recording::is_running(app);
        let title = text(if is_stop { "menu.stopRecording" } else { key });
        let entry = with_icon(app, action, if is_stop { "stopRecording" } else { action }, title, keys(action))?;
        entry.set_enabled(action != "capturePreviousArea" || !settings.last_selections.is_empty())?;
        menu.append(&entry)?;
    }
    menu.append(&line()?)?;
    if crate::desktop::HAS_ICONS {
        let hidden = !crate::desktop::icons_shown();
        menu.append(&CheckMenuItem::with_id(app, "toggleDesktopIcons", text("menu.hideDesktopIcons"), true, hidden, keys("toggleDesktopIcons"))?)?;
        menu.append(&line()?)?;
    }
    for (action, key) in [("annotateOpenFile", "menu.open"), ("annotateFromClipboard", "menu.openFromClipboard"), ("pinImageFromFile", "menu.pinImage")] {
        menu.append(&with_icon(app, action, action, text(key), keys(action))?)?;
    }
    menu.append(&line()?)?;
    menu.append(&with_icon(app, "openCaptureHistory", "openCaptureHistory", text("menu.captureHistory"), keys("openCaptureHistory"))?)?;
    if settings.show_recent_uploads && !settings.recent_uploads.is_empty() {
        let uploads = Submenu::new(app, text("menu.recentUploads"), true)?;
        for (index, upload) in settings.recent_uploads.iter().enumerate() {
            uploads.append(&item(app, &format!("link-{index}"), filled("menu.openLink", &[("name", &upload.name)]), None)?)?;
        }
        uploads.append(&line()?)?;
        uploads.append(&item(app, "clearUploads", text("menu.clearUploads"), None)?)?;
        menu.append(&uploads)?;
    }
    menu.append(&line()?)?;
    let overlays = Submenu::new(app, text("menu.overlays"), true)?;
    overlays.set_icon(icon("overlays"))?;
    for (action, key) in OVERLAYS {
        overlays.append(&with_icon(app, action, action, text(key), keys(action))?)?;
    }
    menu.append(&overlays)?;
    menu.append(&line()?)?;
    for (action, key) in [("about", "menu.about"), ("welcome", "menu.welcomeGuide"), ("", ""), ("settings", "menu.settings"), ("", ""), ("quit", "menu.quit")] {
        let entry: Box<dyn IsMenuItem<tauri::Wry>> = if action.is_empty() { Box::new(line()?) } else { Box::new(item(app, action, text(key), None)?) };
        menu.append(entry.as_ref())?;
    }
    Ok(menu)
}

fn chosen(app: &AppHandle, id: &str) {
    if let Some(index) = id.strip_prefix("link-").and_then(|index| index.parse::<usize>().ok()) {
        if let Some(upload) = state(app).settings().recent_uploads.get(index) {
            crate::files::copy_text(app, &upload.link).ok();
            crate::files::open_link(app, &upload.link);
        }
    } else if id == "clearUploads" {
        state(app).change(app, |s| s.recent_uploads.clear());
        refresh(app);
    } else {
        // The menu has to be gone from the picture.
        let (app, id) = (app.clone(), id.to_string());
        std::thread::spawn(move || {
            std::thread::sleep(std::time::Duration::from_millis(200));
            actions::act(&app, &id);
        });
    }
}

pub fn build(app: &AppHandle) -> tauri::Result<()> {
    let mut tray = TrayIconBuilder::with_id(ID)
        .menu(&menu(app)?)
        .tooltip("Not Boring Screenshot")
        .show_menu_on_left_click(true)
        .on_menu_event(|app, event| chosen(app, event.id().as_ref()))
        .on_tray_icon_event(|tray, event| {
            // A middle click takes an area at once.
            if let TrayIconEvent::Click { button: MouseButton::Middle, button_state: MouseButtonState::Up, .. } = event {
                actions::act(tray.app_handle(), "captureArea");
            }
        });
    if let Some(icon) = app.default_window_icon() {
        tray = tray.icon(icon.clone());
    }
    tray.build(app).map(|_| ())
}

/// Makes the menu again after something in it changed.
pub fn refresh(app: &AppHandle) {
    let handle = app.clone();
    app.run_on_main_thread(move || {
        if let Some(tray) = handle.tray_by_id(ID)
            && let Ok(menu) = menu(&handle)
        {
            tray.set_menu(Some(menu)).ok();
        }
    })
    .ok();
}
