//! What the app needs from the desktop it runs on. The Linux and the Windows
//! app each have one `Shell`; everything else is the same for both.

use crate::app::{App, lock};
use crate::menus::Entry;
use crate::windows::Frame;
use serde_json::Value;
use std::collections::BTreeMap;
use std::ops::Deref;
use std::path::{Path, PathBuf};
use std::sync::{Arc, Mutex};

/// What a window shows.
#[derive(Clone, Debug, PartialEq)]
pub enum Page {
    Card { id: String },
    Controls,
    Countdown { seconds: u32 },
    Dim { area: crate::shot::Area, look: &'static str },
    Editor,
    History,
    Notice,
    Overlay { display: usize },
    Pin,
    Preview { id: String },
    Scrolling,
    Settings { tab: String },
    Trim,
    Welcome,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Kind {
    /// Without a title bar, over the others, at a place in pixels.
    Panel { frame: Frame, takes_keys: bool, is_private: bool },
    /// With a title bar, in the middle of the screen, its size in points.
    Ordinary { title: String, size: (f64, f64), resizable: bool },
}

#[derive(Clone, Debug, PartialEq)]
pub struct NewWindow {
    pub label: String,
    pub page: Page,
    pub kind: Kind,
}

/// A display, in pixels.
#[derive(Clone, Copy, Debug)]
pub struct Screen {
    pub frame: Frame,
    /// Without the taskbar and the panels.
    pub work: Frame,
    /// Pixels in a point.
    pub scale: f64,
}

/// A file kind for a dialog: its name and its endings.
pub type Filter<'a> = (&'a str, &'a [&'a str]);

/// Called from any thread. What touches a window is done later on the
/// thread the windows live on, in the order it was asked for.
pub trait Shell: Send + Sync + 'static {
    fn open(&self, app: &AppHandle, window: NewWindow);
    fn close(&self, label: &str);
    fn place(&self, label: &str, frame: Frame);
    fn set_shown(&self, label: &str, shown: bool);
    fn set_on_top(&self, label: &str, on: bool);
    fn set_click_through(&self, label: &str, on: bool);
    /// To the front, with the keys.
    fn focus(&self, label: &str);
    /// Where the user has moved a panel; None before it is shown.
    fn frame(&self, label: &str) -> Option<Frame>;
    /// Something the windows show has changed.
    fn tell(&self, event: &str, payload: Value);

    fn screens(&self) -> Vec<Screen>;
    fn pointer(&self) -> (f64, f64);
    /// Whether windows can be see-through.
    fn is_composited(&self) -> bool;

    /// The dialogs wait for the user and are not for the windows' thread.
    fn pick_file(&self, filter: Filter) -> Option<PathBuf>;
    fn pick_folder(&self) -> Option<PathBuf>;
    fn pick_new_file(&self, folder: &Path, name: &str, filter: Filter) -> Option<PathBuf>;

    /// The tray's menu has to be made again.
    fn refresh_tray(&self);
    /// Drags `file` out of a window, with `picture` as a PNG by the pointer.
    fn drag(&self, label: &str, file: PathBuf, picture: Vec<u8>, dropped: Box<dyn Fn() + Send>);

    /// Takes these shortcuts, by action, for the whole desktop, in place of
    /// the ones before. Gives back the actions another app holds the keys of.
    fn set_shortcuts(&self, app: &AppHandle, shortcuts: &BTreeMap<String, String>) -> Vec<String>;
    fn starts_at_login(&self) -> bool;
    fn set_starts_at_login(&self, on: bool) -> Result<(), String>;
    /// Opens a web address, a file or a folder with the user's app for it.
    fn open_with_system(&self, target: &str) -> Result<(), String>;
    /// Shows a file in the file manager.
    fn reveal(&self, path: &Path);
    fn show_menu(&self, app: &AppHandle, label: &str, entries: Vec<Entry>);
    /// The file with the other projects' licences.
    fn notices_file(&self) -> Option<PathBuf>;
    fn quit(&self);
}

struct Held {
    app: App,
    shell: Box<dyn Shell>,
    /// The open windows, and whether each is shown.
    windows: Mutex<BTreeMap<String, bool>>,
}

/// The running app, to hand around.
#[derive(Clone)]
pub struct AppHandle(Arc<Held>);

impl AppHandle {
    pub fn new(shell: impl Shell) -> AppHandle {
        AppHandle(Arc::new(Held { app: App::new(), shell: Box::new(shell), windows: Mutex::default() }))
    }

    pub fn shell(&self) -> &dyn Shell {
        self.0.shell.as_ref()
    }

    pub fn open(&self, window: NewWindow) -> Window {
        let label = window.label.clone();
        lock(&self.0.windows).insert(label.clone(), true);
        self.shell().open(self, window);
        Window { app: self.clone(), label }
    }

    pub fn window(&self, label: &str) -> Option<Window> {
        lock(&self.0.windows).contains_key(label).then(|| Window { app: self.clone(), label: label.into() })
    }

    pub fn labels(&self, prefix: &str) -> Vec<String> {
        lock(&self.0.windows).keys().filter(|label| label.starts_with(prefix)).cloned().collect()
    }

    /// The user closed a window, or it could not be made.
    pub fn is_closed(&self, label: &str) {
        lock(&self.0.windows).remove(label);
        if label.starts_with("trim-") {
            lock(&self.app().trims).remove(label);
        }
        if label.starts_with("editor-") {
            lock(&self.app().editors).remove(label);
            crate::windows::rise_over_editors(self);
        }
        if label == "settings" {
            crate::settings_window::register(self);
        }
    }

    pub fn app(&self) -> &App {
        &self.0.app
    }

    pub fn pointer(&self) -> (f64, f64) {
        self.shell().pointer()
    }
}

impl Deref for AppHandle {
    type Target = App;

    fn deref(&self) -> &App {
        self.app()
    }
}

/// One of the app's windows, by its name.
#[derive(Clone)]
pub struct Window {
    app: AppHandle,
    label: String,
}

impl Window {
    pub fn label(&self) -> &str {
        &self.label
    }

    fn set_shown(&self, shown: bool) {
        if let Some(held) = lock(&self.app.0.windows).get_mut(&self.label) {
            *held = shown;
        }
        self.app.shell().set_shown(&self.label, shown);
    }

    pub fn hide(&self) {
        self.set_shown(false);
    }

    pub fn show(&self) {
        self.set_shown(true);
    }

    pub fn is_visible(&self) -> bool {
        lock(&self.app.0.windows).get(&self.label).copied().unwrap_or(false)
    }

    pub fn close(&self) {
        // Told apart from the user's own closing: nothing follows from it.
        if lock(&self.app.0.windows).remove(&self.label).is_some() {
            self.app.shell().close(&self.label);
        }
    }

    pub fn place(&self, frame: Frame) {
        self.app.shell().place(&self.label, frame);
    }

    pub fn frame(&self) -> Option<Frame> {
        self.app.shell().frame(&self.label)
    }

    pub fn set_always_on_top(&self, on: bool) {
        self.app.shell().set_on_top(&self.label, on);
    }

    pub fn set_click_through(&self, on: bool) {
        self.app.shell().set_click_through(&self.label, on);
    }

    pub fn focus(&self) {
        self.app.shell().focus(&self.label);
    }

    /// Pixels in a point, on the screen the window is on.
    pub fn scale_factor(&self) -> f64 {
        let screens = self.app.shell().screens();
        let middle = self.frame().map(|f| (f.x + f.w / 2.0, f.y + f.h / 2.0));
        let on = middle.and_then(|(x, y)| screens.iter().find(|s| s.frame.holds(x, y)));
        on.or(screens.first()).map_or(1.0, |s| s.scale)
    }
}

/// An app in `folder` whose windows nobody sees, to test what it does.
#[cfg(test)]
pub fn unseen(folder: &Path) -> AppHandle {
    let app = App::at(folder.join("data"), folder.join("settings"), folder.join("pictures"));
    AppHandle(Arc::new(Held { app, shell: Box::new(Unseen), windows: Mutex::default() }))
}

#[cfg(test)]
struct Unseen;

#[cfg(test)]
impl Shell for Unseen {
    fn open(&self, _: &AppHandle, _: NewWindow) {}
    fn close(&self, _: &str) {}
    fn place(&self, _: &str, _: Frame) {}
    fn set_shown(&self, _: &str, _: bool) {}
    fn set_on_top(&self, _: &str, _: bool) {}
    fn set_click_through(&self, _: &str, _: bool) {}
    fn focus(&self, _: &str) {}
    fn frame(&self, _: &str) -> Option<Frame> {
        None
    }
    fn tell(&self, _: &str, _: Value) {}
    fn screens(&self) -> Vec<Screen> {
        vec![]
    }
    fn pointer(&self) -> (f64, f64) {
        (0.0, 0.0)
    }
    fn is_composited(&self) -> bool {
        true
    }
    fn pick_file(&self, _: Filter) -> Option<PathBuf> {
        None
    }
    fn pick_folder(&self) -> Option<PathBuf> {
        None
    }
    fn pick_new_file(&self, _: &Path, _: &str, _: Filter) -> Option<PathBuf> {
        None
    }
    fn refresh_tray(&self) {}
    fn drag(&self, _: &str, _: PathBuf, _: Vec<u8>, _: Box<dyn Fn() + Send>) {}
    fn set_shortcuts(&self, _: &AppHandle, _: &BTreeMap<String, String>) -> Vec<String> {
        vec![]
    }
    fn starts_at_login(&self) -> bool {
        false
    }
    fn set_starts_at_login(&self, _: bool) -> Result<(), String> {
        Ok(())
    }
    fn open_with_system(&self, _: &str) -> Result<(), String> {
        Ok(())
    }
    fn reveal(&self, _: &Path) {}
    fn show_menu(&self, _: &AppHandle, _: &str, _: Vec<Entry>) {}
    fn notices_file(&self) -> Option<PathBuf> {
        None
    }
    fn quit(&self) {}
}
