//! The icon in the panel and its menu, over the desktop's own protocol for
//! it (StatusNotifierItem).

use ksni::blocking::{Handle, TrayMethods};
use ksni::menu::{CheckmarkItem, MenuItem, StandardItem, Submenu};
use openshot_shared::menus::{self, Entry};
use openshot_shared::shell::AppHandle;
use std::sync::Mutex;

static TRAY: Mutex<Option<Handle<Tray>>> = Mutex::new(None);

/// The menu's pictures, by the name of the action they stand for.
macro_rules! pictures {
    ($($name:literal),* $(,)?) => {
        &[$(($name, include_bytes!(concat!("../../../core/crates/openshot-shared/menu/", $name, ".png")) as &[u8])),*]
    };
}
const PICTURES: &[(&str, &[u8])] = pictures!(
    "allInOne", "captureArea", "capturePreviousArea", "captureFullscreen", "captureWindow", "scrollingCapture", "selfTimer", "captureText", "recordScreen", "stopRecording", "annotateOpenFile", "annotateFromClipboard", "pinImageFromFile", "openCaptureHistory", "overlays", "restoreLastCapture", "closeAllOverlays", "toggleHidden", "unlockPins", "closeAllPins",
);

struct Tray(AppHandle);

fn picture(name: &str) -> Vec<u8> {
    let name = if name == "togglePins" { "toggleHidden" } else { name };
    PICTURES.iter().find(|(known, _)| *known == name).map(|(_, bytes)| bytes.to_vec()).unwrap_or_default()
}

/// "Alt+Shift+4" as the menu wants it.
fn keys(shortcut: &str) -> Vec<Vec<String>> {
    if shortcut.is_empty() {
        return vec![];
    }
    vec![shortcut.split('+').map(|key| if key == "Ctrl" { "Control".into() } else { key.into() }).collect()]
}

fn items(entries: Vec<Entry>) -> Vec<MenuItem<Tray>> {
    entries.into_iter().map(|entry| match entry {
        Entry::Line => MenuItem::Separator,
        Entry::List { title, icon, entries } => Submenu { label: title, icon_data: picture(icon), submenu: items(entries), ..Default::default() }.into(),
        Entry::Item(item) => {
            let id = item.id;
            let (label, enabled, shortcut) = (item.title.replace('_', "__"), item.is_enabled, keys(&item.keys));
            let activate = Box::new(move |tray: &mut Tray, _: Option<String>| menus::chosen(&tray.0, &id));
            match item.is_on {
                Some(checked) => CheckmarkItem { label, enabled, shortcut, checked, activate, ..Default::default() }.into(),
                None => StandardItem { label, enabled, shortcut, icon_data: picture(item.icon), activate, ..Default::default() }.into(),
            }
        }
    }).collect()
}

impl ksni::Tray for Tray {
    const MENU_ON_ACTIVATE: bool = true;

    fn id(&self) -> String {
        "openshot".into()
    }

    fn title(&self) -> String {
        "Openshot".into()
    }

    fn icon_pixmap(&self) -> Vec<ksni::Icon> {
        let shot = openshot_shared::shot::Shot::decode(include_bytes!("../../../core/crates/openshot-shared/icons/64x64.png"));
        shot.into_iter().map(|shot| {
            let data = shot.rgba.chunks_exact(4).flat_map(|p| [p[3], p[0], p[1], p[2]]).collect();
            ksni::Icon { width: shot.width as i32, height: shot.height as i32, data }
        }).collect()
    }

    fn menu(&self) -> Vec<MenuItem<Tray>> {
        items(menus::tray(&self.0))
    }
}

pub fn start(app: &AppHandle) {
    let app = app.clone();
    // The bus may be slow to answer, and a desktop may have no tray at all.
    std::thread::spawn(move || match Tray(app).assume_sni_available(true).spawn() {
        Ok(handle) => *TRAY.lock().unwrap_or_else(|e| e.into_inner()) = Some(handle),
        Err(error) => eprintln!("no tray: {error}"),
    });
}

pub fn refresh() {
    // Never from inside the tray's own thread, which it would wait for.
    std::thread::spawn(|| {
        let handle = TRAY.lock().unwrap_or_else(|e| e.into_inner()).clone();
        if let Some(handle) = handle {
            handle.update(|_| {});
        }
    });
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn shortcuts_are_written_for_the_menu() {
        assert_eq!(keys("Ctrl+Shift+4"), vec![vec!["Control".to_string(), "Shift".into(), "4".into()]]);
        assert!(keys("").is_empty());
        assert!(!picture("captureArea").is_empty());
    }
}
