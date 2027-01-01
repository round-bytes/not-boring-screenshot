//! Openshot for Windows and Linux without its windows: the `Shell` of each
//! system draws them.

pub mod actions;
pub mod app;
pub mod card;
pub mod desktop;
pub mod drive;
pub mod editor;
pub mod files;
pub mod flow;
pub mod history;
pub mod menus;
pub mod movie;
pub mod names;
pub mod notice;
pub mod pin;
pub mod pointer;
#[cfg(target_os = "linux")]
mod portal;
pub mod recording;
pub mod screen;
pub mod scrolling;
pub mod settings;
pub mod settings_window;
pub mod shell;
pub mod shot;
pub mod store;
pub mod strings;
pub mod text;
pub mod trim;
pub mod views;
pub mod windows;
#[cfg(target_os = "linux")]
pub mod x11;

pub use arboard;
pub use kurbo;
pub use nbs_core as core;

use shell::AppHandle;
use std::sync::LazyLock;

/// Read before any other thread starts: Linux does not tell it later.
pub static LOCAL_OFFSET: LazyLock<time::UtcOffset> = LazyLock::new(|| time::UtcOffset::current_local_offset().unwrap_or(time::UtcOffset::UTC));

/// Called once, when the shell can open windows.
pub fn start(app: &AppHandle, arguments: Vec<String>) {
    settings_window::register(app);
    drive::wake(app);
    app::run(app, move |app| {
        history::prune(app);
        if !app::state(app).settings().has_completed_onboarding {
            settings_window::welcome(app)?;
        }
        actions::command_line(app, &arguments);
        Ok(())
    });
}

/// The app was started again while it runs.
pub fn started_again(app: &AppHandle, arguments: &[String]) {
    if arguments.len() > 1 {
        actions::command_line(app, arguments);
    } else {
        actions::act(app, "settings");
    }
}
