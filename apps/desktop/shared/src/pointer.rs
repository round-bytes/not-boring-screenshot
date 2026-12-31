//! The pointer and its clicks, drawn into recordings: the system's pictures
//! of the screen come without it.

use crate::screen::Display;
use crate::settings::Settings;
use crate::shot::{Area, Shot};
use std::time::{Duration, Instant};

/// The arrow at 16 x 24: # is its edge, o its inside.
const ARROW: [&str; 19] = [
    "#...........",
    "##..........",
    "#o#.........",
    "#oo#........",
    "#ooo#.......",
    "#oooo#......",
    "#ooooo#.....",
    "#oooooo#....",
    "#ooooooo#...",
    "#oooooooo#..",
    "#ooooooooo#.",
    "#oooooo#####",
    "#ooo#oo#....",
    "#oo##oo#....",
    "#o#..#oo#...",
    "##...#oo#...",
    "#.....#oo#..",
    "......#oo#..",
    ".......##...",
];
const RING: f32 = 18.0;
const CLICK: [u8; 3] = [0x1E, 0x88, 0xFF];

/// How long a click is seen after it.
const FADE: Duration = Duration::from_millis(450);

pub struct Pointer {
    /// When and where a button was last down.
    clicked: Option<(Instant, i32, i32)>,
    left: i32,
    top: i32,
    scale: f32,
    shows: bool,
    rings: bool,
    #[cfg(target_os = "windows")]
    clicks: Option<clicks::Clicks>,
    #[cfg(not(target_os = "macos"))]
    device: device_query::DeviceState,
}

impl Pointer {
    pub fn new(display: &Display, area: Area, settings: &Settings) -> Pointer {
        Pointer {
            clicked: None,
            left: display.x + area.x as i32,
            top: display.y + area.y as i32,
            scale: display.scale,
            shows: settings.show_cursor_in_recordings,
            rings: settings.highlight_clicks,
            #[cfg(target_os = "windows")]
            clicks: settings.highlight_clicks.then(clicks::Clicks::listen),
            #[cfg(not(target_os = "macos"))]
            device: device_query::DeviceState::new(),
        }
    }

    #[cfg(not(target_os = "macos"))]
    fn now(&self) -> ((i32, i32), bool) {
        use device_query::DeviceQuery;
        let mouse = self.device.get_mouse();
        (mouse.coords, mouse.button_pressed.iter().any(|pressed| *pressed))
    }

    /// The Mac has its own app; this one runs there for its tests alone.
    #[cfg(target_os = "macos")]
    fn now(&self) -> ((i32, i32), bool) {
        ((i32::MIN / 2, i32::MIN / 2), false)
    }

    pub fn draw(&mut self, shot: &mut Shot) {
        if !self.shows && !self.rings {
            return;
        }
        let ((x, y), is_down) = self.now();
        let (x, y) = (x - self.left, y - self.top);
        #[cfg(target_os = "windows")]
        if let Some((at, x, y)) = self.clicks.as_ref().and_then(clicks::Clicks::newest) {
            self.clicked = Some((at, x - self.left, y - self.top));
        }
        if is_down {
            self.clicked = Some((Instant::now(), x, y));
        }
        if let Some((at, x, y)) = self.clicked.filter(|_| self.rings) {
            let strength = 1.0 - at.elapsed().as_secs_f32() / FADE.as_secs_f32();
            if strength > 0.0 {
                ring(shot, x, y, RING * self.scale, strength);
            }
        }
        if self.shows {
            arrow(shot, x, y, self.scale.round().max(1.0) as i32);
        }
    }
}

/// Hears of every click as it comes: many are shorter than the time between
/// two pictures, and looking at the buttons for each picture misses those.
#[cfg(target_os = "windows")]
mod clicks {
    use crate::app::lock;
    use std::sync::Mutex;
    use std::time::Instant;
    use windows::Win32::Foundation::{LPARAM, LRESULT, WPARAM};
    use windows::Win32::System::Threading::GetCurrentThreadId;
    use windows::Win32::UI::WindowsAndMessaging::*;

    static NEWEST: Mutex<Option<(Instant, i32, i32)>> = Mutex::new(None);

    /// Listens until it is dropped.
    pub struct Clicks {
        thread: Option<u32>,
    }

    impl Clicks {
        pub fn listen() -> Clicks {
            // Clicks from before are none of this recording's.
            *lock(&NEWEST) = None;
            let (tell, told) = std::sync::mpsc::channel();
            std::thread::spawn(move || {
                // SAFETY: the thread that asked hears of the clicks as long
                // as it waits for messages, and gives the hook back at the end.
                unsafe {
                    let mut message = MSG::default();
                    // Makes the queue that the end is sent to.
                    let _ = PeekMessageW(&mut message, None, 0, 0, PM_NOREMOVE);
                    let hook = SetWindowsHookExW(WH_MOUSE_LL, Some(heard), None, 0);
                    tell.send(GetCurrentThreadId()).ok();
                    while GetMessageW(&mut message, None, 0, 0).0 > 0 {}
                    if let Ok(hook) = hook {
                        UnhookWindowsHookEx(hook).ok();
                    }
                }
            });
            Clicks { thread: told.recv().ok() }
        }

        pub fn newest(&self) -> Option<(Instant, i32, i32)> {
            *lock(&NEWEST)
        }
    }

    impl Drop for Clicks {
        fn drop(&mut self) {
            if let Some(thread) = self.thread {
                // SAFETY: it only sends the thread its end.
                unsafe { PostThreadMessageW(thread, WM_QUIT, WPARAM(0), LPARAM(0)) }.ok();
            }
        }
    }

    unsafe extern "system" fn heard(code: i32, w: WPARAM, l: LPARAM) -> LRESULT {
        // SAFETY: with this code, Windows hands over what the mouse did.
        unsafe {
            if code == HC_ACTION as i32 && matches!(w.0 as u32, WM_LBUTTONDOWN | WM_RBUTTONDOWN | WM_MBUTTONDOWN) {
                let mouse = &*(l.0 as *const MSLLHOOKSTRUCT);
                *lock(&NEWEST) = Some((Instant::now(), mouse.pt.x, mouse.pt.y));
            }
            CallNextHookEx(None, code, w, l)
        }
    }
}

/// Draws the pointer into a picture that came without it.
pub fn mark(shot: &mut Shot, x: i32, y: i32) {
    let scale = shot.scale.round().max(1.0) as i32;
    arrow(shot, x, y, scale);
}

fn blend(shot: &mut Shot, x: i32, y: i32, color: [u8; 3], alpha: f32) {
    if x < 0 || y < 0 || x >= shot.width as i32 || y >= shot.height as i32 {
        return;
    }
    let at = (y as usize * shot.width as usize + x as usize) * 4;
    for (pixel, value) in shot.rgba[at..at + 3].iter_mut().zip(color) {
        *pixel = (*pixel as f32 * (1.0 - alpha) + value as f32 * alpha).round() as u8;
    }
}

fn ring(shot: &mut Shot, x: i32, y: i32, radius: f32, strength: f32) {
    let reach = radius.ceil() as i32 + 1;
    for dy in -reach..=reach {
        for dx in -reach..=reach {
            let distance = ((dx * dx + dy * dy) as f32).sqrt();
            let inside = (radius + 0.5 - distance).clamp(0.0, 1.0);
            let on_edge = (1.5 - (distance - radius + 1.5).abs()).clamp(0.0, 1.0);
            blend(shot, x + dx, y + dy, CLICK, (inside * 0.3).max(on_edge * 0.9) * strength);
        }
    }
}

fn arrow(shot: &mut Shot, x: i32, y: i32, scale: i32) {
    for (row, line) in ARROW.iter().enumerate() {
        for (column, dot) in line.bytes().enumerate() {
            let color = match dot {
                b'#' => [255; 3],
                b'o' => [0; 3],
                _ => continue,
            };
            for dy in 0..scale {
                for dx in 0..scale {
                    blend(shot, x + column as i32 * scale + dx, y + row as i32 * scale + dy, color, 1.0);
                }
            }
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_arrow_is_cut_at_the_edge() {
        let mut shot = Shot { rgba: vec![128; 20 * 20 * 4], width: 20, height: 20, scale: 1.0 };
        arrow(&mut shot, 5, 5, 1);
        assert_eq!(shot.rgba[(5 * 20 + 5) * 4], 255);
        assert_eq!(shot.rgba[(8 * 20 + 6) * 4], 0);
        arrow(&mut shot, 18, -3, 2);
        ring(&mut shot, -4, 25, 18.0, 1.0);
        assert_eq!(shot.rgba.len(), 20 * 20 * 4);
    }

    #[test]
    fn a_ring_fades() {
        let blue = |strength| {
            let mut shot = Shot { rgba: vec![0; 60 * 60 * 4], width: 60, height: 60, scale: 1.0 };
            ring(&mut shot, 30, 30, 18.0, strength);
            shot.rgba[(30 * 60 + 13) * 4 + 2]
        };
        assert!(blue(1.0) > 200 && blue(0.3) < 100 && blue(0.3) > 0);
    }
}
