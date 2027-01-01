//! What the app holds while it runs.

use crate::screen::Frozen;
use crate::settings::Settings;
use crate::shot::Shot;
use crate::store::Store;
use crate::shell::AppHandle;
use nbs_cloud::CancelToken;
use serde::Serialize;
use std::collections::HashMap;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex, MutexGuard};

/// Kept from when the app had another name, so that nobody loses their
/// settings and captures.
pub const FOLDER: &str = "com.roundbytes.openshot";

pub struct App {
    settings: Mutex<Settings>,
    settings_file: PathBuf,
    pub store: Store,
    /// Files made to be dragged out or pasted; emptied at each start.
    pub outbox: PathBuf,
    pub pictures: PathBuf,
    pub frozen: Mutex<Option<Frozen>>,
    pub purpose: Mutex<crate::flow::Purpose>,
    /// The captures on cards, the lowest first.
    pub cards: Mutex<Vec<String>>,
    pub closed_cards: Mutex<Vec<String>>,
    pub cards_hidden: Mutex<bool>,
    pub editors: Mutex<HashMap<String, Arc<Mutex<crate::editor::Editing>>>>,
    pub trims: Mutex<HashMap<String, Arc<Mutex<crate::trim::Trimming>>>>,
    pub pins: Mutex<HashMap<String, crate::pin::Pin>>,
    pub notice: Mutex<Option<crate::notice::Notice>>,
    pub scrolling: Mutex<Option<crate::scrolling::Running>>,
    pub recording: Mutex<Option<crate::recording::Running>>,
    pub uploads: Mutex<HashMap<String, Arc<CancelToken>>>,
    pub drive: crate::drive::Drive,
    pub clipboard: Mutex<Option<arboard::Clipboard>>,
    pub wallpaper: Mutex<Option<Option<Shot>>>,
}

/// A lock that a panic elsewhere does not take away.
pub fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Captures can show anything, so other users of the computer must not reach
/// them. Nothing inside a closed folder can be read, whatever its own mode.
/// Windows keeps the folders it is used for closed by itself.
fn private_folder(folder: &Path) -> std::io::Result<()> {
    std::fs::create_dir_all(folder)?;
    #[cfg(unix)]
    std::fs::set_permissions(folder, std::os::unix::fs::PermissionsExt::from_mode(0o700))?;
    Ok(())
}

impl App {
    #[allow(clippy::new_without_default)]
    pub fn new() -> App {
        let data = dirs::data_local_dir().unwrap_or_else(std::env::temp_dir).join(FOLDER);
        let settings = dirs::config_dir().map_or_else(|| data.clone(), |config| config.join(FOLDER));
        let pictures = dirs::picture_dir().or_else(dirs::home_dir).unwrap_or_else(|| data.clone());
        App::at(data, settings, pictures)
    }

    /// With its captures in `data`, its settings in `settings` and the user's
    /// own pictures in `pictures`.
    pub fn at(data: PathBuf, settings: PathBuf, pictures: PathBuf) -> App {
        // The settings have links to uploads in them.
        for folder in [&data, &settings] {
            if let Err(error) = private_folder(folder) {
                eprintln!("{} is not closed to other users: {error}", folder.display());
            }
        }
        let settings_file = settings.join("settings.json");
        let outbox = data.join("outbox");
        std::fs::remove_dir_all(&outbox).ok();
        std::fs::create_dir_all(&outbox).ok();
        App {
            settings: Mutex::new(Settings::load(&settings_file)),
            settings_file,
            store: Store::new(data.join("history")),
            outbox,
            pictures,
            frozen: Mutex::default(),
            purpose: Mutex::new(crate::flow::Purpose::Area),
            cards: Mutex::default(),
            closed_cards: Mutex::default(),
            cards_hidden: Mutex::default(),
            editors: Mutex::default(),
            trims: Mutex::default(),
            pins: Mutex::default(),
            notice: Mutex::default(),
            scrolling: Mutex::default(),
            recording: Mutex::default(),
            uploads: Mutex::default(),
            drive: crate::drive::Drive::new(),
            clipboard: Mutex::default(),
            wallpaper: Mutex::default(),
        }
    }

    pub fn settings(&self) -> Settings {
        lock(&self.settings).clone()
    }

    /// Changes the settings, writes them and tells every window.
    pub fn change(&self, handle: &AppHandle, change: impl FnOnce(&mut Settings)) {
        let new = {
            let mut settings = lock(&self.settings);
            change(&mut settings);
            settings.clone()
        };
        if let Err(error) = new.save(&self.settings_file) {
            eprintln!("settings were not saved: {error}");
        }
        tell(handle, "settings", &new);
    }
}

pub fn state(handle: &AppHandle) -> &App {
    handle.app()
}

/// Runs `work` on a thread of its own, so that the windows go on. An error is
/// shown as a notice.
pub fn run(handle: &AppHandle, work: impl FnOnce(&AppHandle) -> Result<(), String> + Send + 'static) {
    let handle = handle.clone();
    std::thread::spawn(move || {
        if let Err(message) = work(&handle) {
            crate::notice::error(&handle, &message);
        }
    });
}

pub fn tell(handle: &AppHandle, event: &str, payload: impl Serialize) {
    handle.shell().tell(event, serde_json::to_value(payload).unwrap_or_default());
}

#[cfg(all(test, unix))]
mod tests {
    use super::*;
    use std::os::unix::fs::PermissionsExt;

    #[test]
    fn other_users_cannot_reach_the_captures() {
        let folder = tempfile::tempdir().unwrap();
        let data = folder.path().join("data");
        // Also when an earlier version left it open.
        std::fs::create_dir(&data).unwrap();
        std::fs::set_permissions(&data, std::fs::Permissions::from_mode(0o755)).unwrap();
        for folder in [data, folder.path().join("new")] {
            private_folder(&folder).unwrap();
            assert_eq!(std::fs::metadata(&folder).unwrap().permissions().mode() & 0o777, 0o700);
        }
    }
}
