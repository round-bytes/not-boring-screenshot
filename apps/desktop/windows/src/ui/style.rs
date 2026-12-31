//! The colours, in the values of docs/design-guide.md.

use super::paint::{BLACK, Color, WHITE, rgb};
use std::cell::Cell;
use windows::Win32::System::Registry::{HKEY_CURRENT_USER, RRF_RT_REG_DWORD, RegGetValueW};
use windows::core::w;

/// On everything that floats, light or dark.
pub const PANEL: Color = rgb(0x2e2f30).alpha(0.94);
pub const PALE: Color = rgb(0xf2f2f2);

#[derive(Clone, Copy)]
pub struct Theme {
    pub is_dark: bool,
    pub ink: Color,
    pub soft: Color,
    pub faint: Color,
    pub ground: Color,
    pub bar: Color,
    pub pill: Color,
    pub pill_over: Color,
    /// Of text fields, which cannot be seen through.
    pub well: Color,
    pub rule: Color,
    pub plate: Color,
    pub segments: Color,
}

pub const DARK: Theme = Theme {
    is_dark: true, ink: PALE, soft: WHITE.alpha(0.55), faint: WHITE.alpha(0.28), ground: rgb(0x1e1e1e), bar: rgb(0x5a5c5b), pill: WHITE.alpha(0.16), pill_over: WHITE.alpha(0.23),
    well: rgb(0x161616), rule: WHITE.alpha(0.1), plate: WHITE.alpha(0.11), segments: rgb(0x323232),
};
const LIGHT: Theme = Theme {
    is_dark: false, ink: rgb(0x1d1d1f), soft: BLACK.alpha(0.55), faint: BLACK.alpha(0.28), ground: rgb(0xf4f4f5), bar: rgb(0xe4e5e6), pill: BLACK.alpha(0.08), pill_over: BLACK.alpha(0.14),
    well: rgb(0xe3e3e4), rule: BLACK.alpha(0.1), plate: BLACK.alpha(0.07), segments: rgb(0xdedede),
};

thread_local! {
    static NOW: Cell<Theme> = const { Cell::new(DARK) };
}

/// Reads whether the user has apps light or dark.
pub fn read() {
    let (mut light, mut size) = (1u32, 4u32);
    // SAFETY: four bytes are written into four.
    let found = unsafe { RegGetValueW(HKEY_CURRENT_USER, w!("Software\\Microsoft\\Windows\\CurrentVersion\\Themes\\Personalize"), w!("AppsUseLightTheme"), RRF_RT_REG_DWORD, None, Some((&raw mut light).cast()), Some(&mut size)) };
    NOW.set(if found.is_ok() && light == 0 { DARK } else { LIGHT });
}

pub fn theme() -> Theme {
    NOW.get()
}
