//! Windows' own menus: lists under a button, right-click menus, the tray's.

use super::window::Ui;
use openshot_shared::menus::{self, Entry};
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::views::Choice;
use std::rc::Rc;
use windows::Win32::Foundation::{HWND, POINT};
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::PWSTR;

/// The menu's pictures, by the name of the action they stand for.
macro_rules! pictures {
    ($($name:literal),* $(,)?) => {
        &[$(($name, include_bytes!(concat!("../../../../core/crates/openshot-shared/menu/", $name, ".png")) as &[u8])),*]
    };
}
const PICTURES: &[(&str, &[u8])] = pictures!(
    "allInOne", "captureArea", "capturePreviousArea", "captureFullscreen", "captureWindow", "scrollingCapture", "selfTimer", "captureText", "recordScreen", "stopRecording", "annotateOpenFile", "annotateFromClipboard", "pinImageFromFile", "openCaptureHistory", "overlays", "restoreLastCapture", "closeAllOverlays", "toggleHidden", "unlockPins", "closeAllPins",
);

/// A bitmap that is freed with the menu.
struct Bitmap(HBITMAP);

impl Drop for Bitmap {
    fn drop(&mut self) {
        // SAFETY: made by `bitmap`, and nobody else has it.
        unsafe { let _ = DeleteObject(self.0.into()); }
    }
}

/// `shot` as Windows wants it in a menu.
fn bitmap(shot: &Shot) -> Option<Bitmap> {
    let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: shot.width as i32, biHeight: -(shot.height as i32), biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
    let mut bits = std::ptr::null_mut();
    // SAFETY: the bitmap has four bytes for each pixel, and the picture too.
    unsafe {
        let made = CreateDIBSection(None, &info, DIB_RGB_COLORS, &mut bits, None, 0).ok()?;
        let to = std::slice::from_raw_parts_mut(bits.cast::<u8>(), shot.rgba.len());
        for (to, from) in to.chunks_exact_mut(4).zip(shot.rgba.chunks_exact(4)) {
            let part = |v: u8| (v as u32 * from[3] as u32 / 255) as u8;
            to.copy_from_slice(&[part(from[2]), part(from[1]), part(from[0]), from[3]]);
        }
        Some(Bitmap(made))
    }
}

struct Menu {
    menu: HMENU,
    /// The menus in it, and what they show.
    inner: Vec<Menu>,
    pictures: Vec<Bitmap>,
}

impl Drop for Menu {
    fn drop(&mut self) {
        // The menus in it go with it.
        self.inner.drain(..).for_each(std::mem::forget);
        // SAFETY: made below.
        unsafe { DestroyMenu(self.menu) }.ok();
    }
}

impl Menu {
    fn new() -> Option<Menu> {
        // SAFETY: a menu of the app's own.
        Some(Menu { menu: unsafe { CreatePopupMenu() }.ok()?, inner: vec![], pictures: vec![] })
    }

    fn line(&self) {
        // SAFETY: as above.
        unsafe { AppendMenuW(self.menu, MF_SEPARATOR, 0, None) }.ok();
    }

    /// `id` 0 cannot be chosen.
    fn add(&mut self, id: usize, title: &str, keys: &str, state: (bool, bool), picture: Option<Bitmap>, inner: Option<Menu>) {
        let title = title.replace('&', "&&");
        let mut title: Vec<u16> = if keys.is_empty() { title } else { format!("{title}\t{keys}") }.encode_utf16().chain([0]).collect();
        let (is_enabled, is_on) = state;
        let mut info = MENUITEMINFOW {
            cbSize: size_of::<MENUITEMINFOW>() as u32,
            fMask: MIIM_ID | MIIM_STRING | MIIM_STATE,
            wID: id as u32,
            fState: if is_enabled { MFS_ENABLED } else { MFS_DISABLED } | if is_on { MFS_CHECKED } else { MFS_UNCHECKED },
            dwTypeData: PWSTR(title.as_mut_ptr()),
            ..Default::default()
        };
        if let Some(picture) = &picture {
            info.fMask |= MIIM_BITMAP;
            info.hbmpItem = picture.0;
        }
        if let Some(inner) = &inner {
            info.fMask |= MIIM_SUBMENU;
            info.hSubMenu = inner.menu;
        }
        // SAFETY: Windows copies the text; the bitmap and the inner menu are
        // kept as long as this menu.
        unsafe { InsertMenuItemW(self.menu, u32::MAX, true, &info) }.ok();
        self.pictures.extend(picture);
        self.inner.extend(inner);
    }

    /// Opens it and waits. The chosen line's id, or 0.
    fn open(&self, window: HWND, (x, y): (i32, i32)) -> usize {
        // SAFETY: Windows runs the menu until it is closed. The window in
        // front makes a click elsewhere close it.
        unsafe {
            let _ = SetForegroundWindow(window);
            let chosen = TrackPopupMenuEx(self.menu, (TPM_RETURNCMD | TPM_RIGHTBUTTON).0, x, y, window, None);
            PostMessageW(Some(window), WM_NULL, Default::default(), Default::default()).ok();
            chosen.0 as usize
        }
    }
}

/// Opens a list under the button that was pressed. What the chosen line does.
pub fn list<T: Clone>(ui: &Rc<Ui>, entries: Vec<Option<Choice<T>>>) -> Option<T> {
    drawn_list(ui, entries.into_iter().map(|entry| entry.map(|entry| (entry, None))).collect())
}

/// The same with a picture on each line.
pub fn drawn_list<T: Clone>(ui: &Rc<Ui>, entries: Vec<Option<(Choice<T>, Option<Shot>)>>) -> Option<T> {
    let mut menu = Menu::new()?;
    for (index, entry) in entries.iter().enumerate() {
        match entry {
            None => menu.line(),
            Some((choice, picture)) => menu.add(index + 1, &choice.text, choice.keys, (true, choice.is_on), picture.as_ref().and_then(bitmap), None),
        }
    }
    let at = ui.under_node();
    let chosen = menu.open(ui.hwnd, at);
    ui.let_go();
    ui.again();
    entries.get(chosen.checked_sub(1)?)?.as_ref().map(|(choice, _)| choice.does.clone())
}

fn picture(name: &str) -> Option<Bitmap> {
    let name = if name == "togglePins" { "toggleHidden" } else { name };
    let (_, bytes) = PICTURES.iter().find(|(known, _)| *known == name)?;
    // SAFETY: it only reads.
    let side = unsafe { GetSystemMetrics(SM_CXSMICON) }.max(16) as u32;
    bitmap(&Shot::decode(bytes).ok()?.fitted(side))
}

fn made(entries: &[Entry], ids: &mut Vec<String>) -> Option<Menu> {
    let mut menu = Menu::new()?;
    for entry in entries {
        match entry {
            Entry::Line => menu.line(),
            Entry::List { title, icon, entries } => {
                let inner = made(entries, ids);
                menu.add(0, title, "", (true, false), picture(icon), inner);
            }
            Entry::Item(item) => {
                ids.push(item.id.clone());
                menu.add(ids.len(), &item.title, &item.keys, (item.is_enabled, item.is_on == Some(true)), picture(item.icon), None);
            }
        }
    }
    Some(menu)
}

/// Opens a menu at the pointer and does what is chosen.
pub fn context(app: &AppHandle, window: HWND, entries: &[Entry]) {
    let mut ids = vec![];
    let Some(menu) = made(entries, &mut ids) else { return };
    let mut at = POINT::default();
    // SAFETY: it only writes the point.
    unsafe { GetCursorPos(&mut at) }.ok();
    let chosen = menu.open(window, (at.x, at.y));
    if let Some(id) = chosen.checked_sub(1).and_then(|index| ids.get(index)) {
        menus::chosen(app, id);
    }
}
