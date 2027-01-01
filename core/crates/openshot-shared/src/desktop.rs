//! What differs between desktops: the wallpaper, the icons on it, the sound.

use crate::app::{lock, state};
use crate::shot::Shot;
use std::path::PathBuf;
use std::sync::atomic::{AtomicBool, Ordering};
use crate::shell::AppHandle;

/// The desktop's picture, read once; None where it has none.
pub fn wallpaper(app: &AppHandle) -> Option<Shot> {
    let app_state = state(app);
    let mut held = lock(&app_state.wallpaper);
    held.get_or_insert_with(|| Some(Shot::decode(&std::fs::read(wallpaper_file()?).ok()?).ok()?.fitted(2560))).clone()
}

pub fn shutter(app: &AppHandle) {
    if state(app).settings().play_sounds {
        play();
    }
}

#[cfg(target_os = "windows")]
fn wallpaper_file() -> Option<PathBuf> {
    use windows::Win32::UI::WindowsAndMessaging::{SPI_GETDESKWALLPAPER, SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS, SystemParametersInfoW};
    let mut path = [0u16; 1024];
    unsafe { SystemParametersInfoW(SPI_GETDESKWALLPAPER, path.len() as u32, Some(path.as_mut_ptr().cast()), SYSTEM_PARAMETERS_INFO_UPDATE_FLAGS(0)) }.ok()?;
    let length = path.iter().position(|c| *c == 0)?;
    (length > 0).then(|| PathBuf::from(String::from_utf16_lossy(&path[..length])))
}

/// GNOME, Cinnamon, Xfce and KDE each say it in their own way.
#[cfg(not(target_os = "windows"))]
fn wallpaper_file() -> Option<PathBuf> {
    let said = |command: &str, arguments: &[&str]| {
        let output = std::process::Command::new(command).args(arguments).output().ok()?;
        Some(String::from_utf8_lossy(&output.stdout).into_owned())
    };
    let xfce = || {
        let keys = said("xfconf-query", &["-c", "xfce4-desktop", "-l"])?;
        let key = keys.lines().find(|key| key.ends_with("/workspace0/last-image"))?;
        let path = PathBuf::from(said("xfconf-query", &["-c", "xfce4-desktop", "-p", key])?.trim());
        path.is_file().then_some(path)
    };
    let kde = || {
        let file = PathBuf::from(std::env::var_os("HOME")?).join(".config/plasma-org.kde.plasma.desktop-appletsrc");
        std::fs::read_to_string(file).ok()?.lines().find_map(|line| file_in(line.strip_prefix("Image=")?))
    };
    let gnome = || ["org.gnome.desktop.background", "org.cinnamon.desktop.background"].iter().find_map(|schema| file_in(&said("gsettings", &["get", schema, "picture-uri"])?));
    match std::env::var("XDG_CURRENT_DESKTOP").unwrap_or_default().to_uppercase() {
        desktop if desktop.contains("XFCE") => xfce(),
        desktop if desktop.contains("KDE") => kde(),
        _ => gnome(),
    }
}

#[cfg(any(not(target_os = "windows"), test))]
pub(crate) fn file_in(setting: &str) -> Option<PathBuf> {
    let path = setting.trim().trim_matches('\'').strip_prefix("file://")?;
    let mut bytes = Vec::new();
    let mut rest = path.bytes();
    while let Some(byte) = rest.next() {
        if byte == b'%' {
            let digits = [rest.next()?, rest.next()?];
            bytes.push(u8::from_str_radix(std::str::from_utf8(&digits).ok()?, 16).ok()?);
        } else {
            bytes.push(byte);
        }
    }
    let path = PathBuf::from(String::from_utf8(bytes).ok()?);
    path.is_file().then_some(path)
}

#[cfg(target_os = "windows")]
fn play() {
    use windows::Win32::Media::Audio::{PlaySoundW, SND_ASYNC, SND_FILENAME, SND_NODEFAULT};
    let folder = std::env::var("SystemRoot").unwrap_or_else(|_| "C:\\Windows".into());
    let sound = windows::core::HSTRING::from(format!("{folder}\\Media\\Windows Navigation Start.wav"));
    unsafe { PlaySoundW(&sound, None, SND_ASYNC | SND_FILENAME | SND_NODEFAULT) }.ok().ok();
}

/// The camera's click of the user's sound theme.
#[cfg(not(target_os = "windows"))]
fn play() {
    std::thread::spawn(|| std::process::Command::new("canberra-gtk-play").args(["-i", "camera-shutter"]).status().ok());
}

pub const HAS_ICONS: bool = cfg!(target_os = "windows");

/// The window that holds the desktop's icons.
#[cfg(target_os = "windows")]
fn icons() -> Option<windows::Win32::Foundation::HWND> {
    use windows::Win32::UI::WindowsAndMessaging::FindWindowExW;
    use windows::core::w;
    let child = |parent, name| unsafe { FindWindowExW(parent, None, name, None) }.ok();
    let mut view = child(None, w!("Progman")).and_then(|window| child(Some(window), w!("SHELLDLL_DefView")));
    // With a slide show the icons move to another window.
    let mut worker = None;
    while view.is_none() {
        worker = Some(unsafe { FindWindowExW(None, worker, w!("WorkerW"), None) }.ok()?);
        view = child(worker, w!("SHELLDLL_DefView"));
    }
    child(view, w!("SysListView32"))
}

#[cfg(target_os = "windows")]
pub fn icons_shown() -> bool {
    use windows::Win32::UI::WindowsAndMessaging::IsWindowVisible;
    icons().is_none_or(|window| unsafe { IsWindowVisible(window) }.as_bool())
}

/// Whether the app has the icons hidden, and not the user in Windows itself.
static HAS_HIDDEN: AtomicBool = AtomicBool::new(false);

/// Shows the icons if this app hid them.
pub fn give_icons_back() {
    if HAS_HIDDEN.load(Ordering::SeqCst) {
        show_icons(true);
    }
}

/// While it is held the desktop has no icons.
pub struct WithoutIcons(());

impl Drop for WithoutIcons {
    fn drop(&mut self) {
        show_icons(true);
    }
}

/// For a capture, if the user wants that. None when no icons are shown.
pub fn without_icons(app: &AppHandle) -> Option<WithoutIcons> {
    if !HAS_ICONS || !state(app).settings().hide_desktop_icons_while_capturing || !icons_shown() {
        return None;
    }
    show_icons(false);
    Some(WithoutIcons(()))
}

#[cfg(target_os = "windows")]
pub fn show_icons(shown: bool) {
    use windows::Win32::UI::WindowsAndMessaging::{SW_HIDE, SW_SHOW, ShowWindow};
    if let Some(window) = icons() {
        let _ = unsafe { ShowWindow(window, if shown { SW_SHOW } else { SW_HIDE }) };
        HAS_HIDDEN.store(!shown, Ordering::SeqCst);
    }
}

#[cfg(not(target_os = "windows"))]
pub fn icons_shown() -> bool {
    true
}

#[cfg(not(target_os = "windows"))]
pub fn show_icons(_: bool) {}

/// A Wayland session keeps shortcuts for the whole desktop to itself.
pub fn is_wayland() -> bool {
    cfg!(target_os = "linux") && std::env::var("XDG_SESSION_TYPE").is_ok_and(|kind| kind == "wayland")
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_wallpaper_setting_is_read() {
        let folder = tempfile::tempdir().unwrap();
        let file = folder.path().join("a b.png");
        std::fs::write(&file, "x").unwrap();
        let setting = format!("'file://{}'\n", file.display().to_string().replace(' ', "%20"));
        assert_eq!(file_in(&setting), Some(file));
        assert_eq!(file_in("''"), None);
    }
}
