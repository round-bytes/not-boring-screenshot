//! What the app holds while it runs.

use crate::screen::Frozen;
use crate::settings::Settings;
use crate::shot::Shot;
use crate::store::Store;
use nbs_cloud::CancelToken;
use serde::Serialize;
use std::collections::HashMap;
use std::path::PathBuf;
use std::sync::{Arc, Mutex, MutexGuard};
use tauri::{AppHandle, Emitter, Manager, State};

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

impl App {
    pub fn new(handle: &AppHandle) -> App {
        let paths = handle.path();
        let data = paths.app_local_data_dir().unwrap_or_else(|_| std::env::temp_dir().join("not-boring-screenshot"));
        let settings_file = paths.app_config_dir().unwrap_or_else(|_| data.clone()).join("settings.json");
        let outbox = data.join("outbox");
        std::fs::remove_dir_all(&outbox).ok();
        std::fs::create_dir_all(&outbox).ok();
        let pictures = paths.picture_dir().or_else(|_| paths.home_dir()).unwrap_or_else(|_| data.clone());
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
        handle.emit("settings", &new).ok();
    }
}

pub fn state(handle: &AppHandle) -> State<'_, App> {
    handle.state::<App>()
}

/// Runs `work` on a thread of its own: opening a window from a command would
/// wait for itself on Windows. An error is shown as a notice.
pub fn run(handle: &AppHandle, work: impl FnOnce(&AppHandle) -> Result<(), String> + Send + 'static) {
    let handle = handle.clone();
    std::thread::spawn(move || {
        if let Err(message) = work(&handle) {
            crate::notice::error(&handle, &message);
        }
    });
}

pub fn tell(handle: &AppHandle, event: &str, payload: impl Serialize + Clone) {
    handle.emit(event, payload).ok();
}
