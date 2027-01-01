//! The keys: their names in the shortcuts and in the pages, and the
//! shortcuts that work in every app.

use crate::later::main_window;
use crate::ui::window::Held;
use std::cell::RefCell;
use std::collections::BTreeMap;
use std::sync::Once;
use std::sync::atomic::{AtomicBool, AtomicIsize, Ordering};
use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::{CallNextHookEx, GetMessageW, HC_ACTION, KBDLLHOOKSTRUCT, LLKHF_UP, MSG, PostMessageW, SetWindowsHookExW, WH_KEYBOARD_LL, WM_HOTKEY};

/// A key's name in the shortcuts, and its number.
const WORDS: [(&str, VIRTUAL_KEY); 28] = [
    ("PrintScreen", VK_SNAPSHOT), ("Pause", VK_PAUSE), ("Space", VK_SPACE), ("ArrowLeft", VK_LEFT), ("ArrowRight", VK_RIGHT), ("ArrowUp", VK_UP), ("ArrowDown", VK_DOWN),
    ("Enter", VK_RETURN), ("Tab", VK_TAB), ("Home", VK_HOME), ("End", VK_END), ("PageUp", VK_PRIOR), ("PageDown", VK_NEXT), ("Insert", VK_INSERT), ("Delete", VK_DELETE),
    ("Minus", VK_OEM_MINUS), ("Equal", VK_OEM_PLUS), ("Comma", VK_OEM_COMMA), ("Period", VK_OEM_PERIOD), ("Slash", VK_OEM_2), ("Semicolon", VK_OEM_1), ("Quote", VK_OEM_7),
    ("Backquote", VK_OEM_3), ("BracketLeft", VK_OEM_4), ("BracketRight", VK_OEM_6), ("Backslash", VK_OEM_5), ("Backspace", VK_BACK), ("CapsLock", VK_CAPITAL),
];

fn word(code: u16) -> Option<String> {
    match code {
        0x30..=0x39 | 0x41..=0x5a => Some((code as u8 as char).to_string()),
        0x70..=0x87 => Some(format!("F{}", code - 0x6f)),
        _ => WORDS.iter().find(|(_, key)| key.0 == code).map(|(word, _)| word.to_string()),
    }
}

fn code(word: &str) -> Option<u16> {
    if let [letter @ (b'0'..=b'9' | b'A'..=b'Z')] = word.as_bytes() {
        return Some(*letter as u16);
    }
    if let Some(number) = word.strip_prefix('F').and_then(|number| number.parse::<u16>().ok()).filter(|n| (1..=24).contains(n)) {
        return Some(0x6f + number);
    }
    WORDS.iter().find(|(known, _)| *known == word).map(|(_, key)| key.0)
}

/// A key with what is held, as the settings write it. None for a modifier
/// alone, and for a key that would be taken from every app.
pub fn shortcut(key: u16, held: Held, windows: bool) -> Option<String> {
    let word = word(key)?;
    let mut parts: Vec<&str> = [(held.ctrl, "Ctrl"), (windows, "Super"), (held.alt, "Alt"), (held.shift, "Shift")].into_iter().filter(|(on, _)| *on).map(|(_, name)| name).collect();
    let alone = word == "PrintScreen" || word == "Pause" || (word.len() > 1 && word.starts_with('F'));
    if parts.is_empty() && !alone {
        return None;
    }
    parts.push(&word);
    Some(parts.join("+"))
}

fn parse(shortcut: &str) -> Option<(HOT_KEY_MODIFIERS, u16)> {
    let mut held = MOD_NOREPEAT;
    let mut parts = shortcut.split('+').rev();
    let key = code(parts.next()?)?;
    for part in parts {
        held |= match part {
            "Ctrl" => MOD_CONTROL,
            "Alt" => MOD_ALT,
            "Shift" => MOD_SHIFT,
            "Super" => MOD_WIN,
            _ => return None,
        };
    }
    Some((held, key))
}

thread_local! {
    /// The actions of the shortcuts that are taken; the place is the number.
    static TAKEN: RefCell<Vec<String>> = RefCell::default();
}

/// The number of the action that Print Screen alone starts, or -1.
static PRINT: AtomicIsize = AtomicIsize::new(-1);

/// Windows 11 opens its Snipping Tool with Print Screen. It still says the
/// key is taken, but no press arrives. So the app looks at the key before
/// Windows does. Nothing else that is typed is kept or held back.
unsafe extern "system" fn before_windows(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
    static IS_DOWN: AtomicBool = AtomicBool::new(false);
    // SAFETY: with this code, Windows hands over the key that was pressed.
    unsafe {
        if code == HC_ACTION as i32 {
            let key = &*(l.0 as *const KBDLLHOOKSTRUCT);
            if key.vkCode == VK_SNAPSHOT.0 as u32 {
                if key.flags.contains(LLKHF_UP) {
                    if IS_DOWN.swap(false, Ordering::Relaxed) {
                        return LRESULT(1);
                    }
                } else if IS_DOWN.load(Ordering::Relaxed) {
                    return LRESULT(1);
                } else {
                    let action = PRINT.load(Ordering::Relaxed);
                    let alone = [VK_CONTROL, VK_SHIFT, VK_MENU, VK_LWIN, VK_RWIN].iter().all(|held| GetAsyncKeyState(held.0 as i32) >= 0);
                    if action >= 0 && alone && PostMessageW(Some(main_window()), WM_HOTKEY, WPARAM(action as usize), LPARAM(0)).is_ok() {
                        IS_DOWN.store(true, Ordering::Relaxed);
                        return LRESULT(1);
                    }
                }
            }
        }
        CallNextHookEx(None, code, w, l)
    }
}

/// A thread of its own, so a busy app never makes typing slow.
fn look_before_windows() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        std::thread::spawn(|| {
            // SAFETY: the thread that asked hears of the keys as long as it
            // waits for messages.
            unsafe {
                if SetWindowsHookExW(WH_KEYBOARD_LL, Some(before_windows), None, 0).is_ok() {
                    let mut message = MSG::default();
                    while GetMessageW(&mut message, None, 0, 0).0 > 0 {}
                }
            }
        });
    });
}

/// On the main thread. Gives back the actions another app holds the keys of.
pub fn take(shortcuts: &BTreeMap<String, String>) -> Vec<String> {
    let mut refused = vec![];
    TAKEN.with_borrow_mut(|taken| {
        // SAFETY: the hidden window hears of them, as long as the app runs.
        unsafe {
            for id in 0..taken.len() {
                UnregisterHotKey(Some(main_window()), id as i32).ok();
            }
            taken.clear();
            PRINT.store(-1, Ordering::Relaxed);
            for (action, keys) in shortcuts.iter().filter(|(_, keys)| !keys.is_empty()) {
                match parse(keys) {
                    Some((held, key)) if RegisterHotKey(Some(main_window()), taken.len() as i32, held, key as u32).is_ok() => {
                        if (held, key) == (MOD_NOREPEAT, VK_SNAPSHOT.0) {
                            PRINT.store(taken.len() as isize, Ordering::Relaxed);
                            look_before_windows();
                        }
                        taken.push(action.clone());
                    }
                    _ => refused.push(action.clone()),
                }
            }
        }
    });
    refused
}

pub fn action(id: usize) -> Option<String> {
    TAKEN.with_borrow(|taken| taken.get(id).cloned())
}

/// The key as the pages know it: a letter or sign in lower case, or a name.
pub fn name_of(key: u16, scan: u32, shift: bool) -> Option<String> {
    let name = match VIRTUAL_KEY(key) {
        VK_RETURN => "enter",
        VK_SPACE => " ",
        VK_ESCAPE => "escape",
        VK_TAB => "tab",
        VK_BACK => "backspace",
        VK_DELETE => "delete",
        VK_LEFT => "left",
        VK_RIGHT => "right",
        VK_UP => "up",
        VK_DOWN => "down",
        VK_HOME => "home",
        VK_END => "end",
        VK_PRIOR => "pageup",
        VK_NEXT => "pagedown",
        VK_ADD => "+",
        VK_SUBTRACT => "-",
        VK_CONTROL | VK_SHIFT | VK_MENU | VK_LWIN | VK_RWIN | VK_CAPITAL => return None,
        _ => {
            // What the key writes, without Ctrl and Alt.
            let mut held = [0u8; 256];
            held[VK_SHIFT.0 as usize] = if shift { 0x80 } else { 0 };
            let mut letters = [0u16; 8];
            // SAFETY: both are as long as Windows wants them. 4 leaves the
            // keyboard's own state alone.
            let count = unsafe { ToUnicode(key as u32, scan, Some(&held), &mut letters, 4) };
            let text = String::from_utf16_lossy(&letters[..count.max(0) as usize]).to_lowercase();
            return (!text.is_empty() && !text.chars().any(char::is_control)).then_some(text);
        }
    };
    Some(name.into())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_written_as_the_shortcuts_have_them() {
        let held = |ctrl, alt, shift| Held { ctrl, alt, shift };
        assert_eq!(shortcut(b'4' as u16, held(false, true, true), false).as_deref(), Some("Alt+Shift+4"));
        assert_eq!(shortcut(VK_SNAPSHOT.0, Held::default(), false).as_deref(), Some("PrintScreen"));
        assert_eq!(shortcut(VK_F5.0, Held::default(), true).as_deref(), Some("Super+F5"));
        // A letter alone would be taken from every app.
        assert_eq!(shortcut(b'A' as u16, Held::default(), false), None);
        assert_eq!(shortcut(VK_SHIFT.0, held(false, false, true), false), None);
    }

    #[test]
    fn every_shortcut_can_be_registered() {
        for keys in ["Alt+Shift+4", "PrintScreen", "Ctrl+ArrowLeft", "Super+F5", "Ctrl+Minus", "Alt+Space", "Ctrl+Backquote", "Alt+PageUp", "F24"] {
            assert!(parse(keys).is_some(), "{keys}");
        }
        assert_eq!(parse("Ctrl+Shift+A"), Some((MOD_NOREPEAT | MOD_CONTROL | MOD_SHIFT, 0x41)));
        assert_eq!(parse("Ctrl+Nothing"), None);
    }
}
