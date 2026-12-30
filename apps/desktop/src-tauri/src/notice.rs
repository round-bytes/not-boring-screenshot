//! The small notice at the top of the screen.

use crate::app::{lock, state};
use crate::windows::{self, Frame, Panel};
use serde::Serialize;
use tauri::AppHandle;

#[derive(Clone, Debug, Default, Serialize)]
pub struct Notice {
    pub icon: &'static str,
    pub title: String,
    pub detail: String,
    pub button: String,
    /// What the button opens.
    #[serde(skip)]
    pub link: String,
}

const WIDTH: f64 = 460.0;
const HEIGHT: f64 = 110.0;

pub fn show(app: &AppHandle, notice: Notice) {
    *lock(&state(app).notice) = Some(notice);
    windows::close(app, "notice");
    let (screen, scale) = windows::active_screen(app);
    let frame = Frame { x: screen.x + (screen.w - WIDTH * scale) / 2.0, y: screen.y, w: WIDTH * scale, h: HEIGHT * scale };
    let panel = Panel { label: "notice", page: "notice.html", frame, takes_keys: false, is_private: true };
    if let Err(error) = windows::panel(app, panel) {
        eprintln!("a notice could not be shown: {error}");
    }
}

pub fn error(app: &AppHandle, message: &str) {
    let title = crate::strings::text("alert.captureFailed");
    show(app, Notice { icon: "failure", title, detail: message.into(), ..Default::default() });
}

#[tauri::command]
pub fn notice_state(app: AppHandle) -> Option<Notice> {
    lock(&state(&app).notice).clone()
}

#[tauri::command]
pub async fn notice_open(app: AppHandle) {
    let link = lock(&state(&app).notice).take().map(|notice| notice.link).unwrap_or_default();
    windows::close(&app, "notice");
    crate::files::open_link(&app, &link);
}
