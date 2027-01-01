//! The desktop's own way to let an app take a picture of a Wayland screen. It
//! works on every desktop, but may ask the user and knows no single display, so
//! it is for when the faster ways do not work.

use crate::shot::Shot;
use ashpd::desktop::screenshot::Screenshot;

/// All displays in one picture.
pub fn picture() -> Result<Shot, String> {
    let asked = async { Screenshot::request().interactive(false).modal(false).send().await?.response() };
    let answer: Result<Screenshot, ashpd::Error> = ashpd::zbus::block_on(asked);
    let file = crate::desktop::file_in(answer.map_err(|e| e.to_string())?.uri().as_str()).ok_or("the desktop gave no picture")?;
    let shot = std::fs::read(&file).map_err(|e| e.to_string()).and_then(|bytes| Shot::decode(&bytes));
    // The desktop leaves its file behind.
    std::fs::remove_file(&file).ok();
    shot
}
