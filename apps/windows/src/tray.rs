//! The icon in the taskbar's corner and its menu.

use crate::later::main_window;
use crate::ui::menu;
use openshot_shared::menus;
use openshot_shared::shell::AppHandle;
use windows::Win32::Foundation::LPARAM;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::UI::Shell::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::PCWSTR;

pub const WM_TRAY: u32 = WM_APP + 3;

fn data() -> NOTIFYICONDATAW {
    NOTIFYICONDATAW { cbSize: size_of::<NOTIFYICONDATAW>() as u32, hWnd: main_window(), uID: 1, ..Default::default() }
}

/// The app's icon, as large as Windows wants it.
pub fn icon(size: SYSTEM_METRICS_INDEX) -> HICON {
    // SAFETY: the icon is in the program under the number 1, and is shared.
    unsafe {
        let side = GetSystemMetrics(size);
        let own = GetModuleHandleW(None).map(Into::into).ok();
        LoadImageW(own, PCWSTR(1 as *const u16), IMAGE_ICON, side, side, LR_SHARED).map(|handle| HICON(handle.0)).unwrap_or_default()
    }
}

/// Puts the icon there; also when the taskbar was started again.
pub fn show() {
    let mut data = data();
    data.uFlags = NIF_ICON | NIF_MESSAGE | NIF_TIP;
    data.uCallbackMessage = WM_TRAY;
    data.hIcon = icon(SM_CXSMICON);
    for (to, from) in data.szTip.iter_mut().zip("Openshot".encode_utf16()) {
        *to = from;
    }
    // SAFETY: Windows copies all of it.
    unsafe { let _ = Shell_NotifyIconW(NIM_ADD, &data); }
}

pub fn hide() {
    // SAFETY: as above.
    unsafe { let _ = Shell_NotifyIconW(NIM_DELETE, &data()); }
}

/// The pointer did something on the icon.
pub fn heard(app: &AppHandle, l: LPARAM) {
    if matches!(l.0 as u32, WM_LBUTTONUP | WM_RBUTTONUP) {
        menu::context(app, main_window(), &menus::tray(app));
    }
}
