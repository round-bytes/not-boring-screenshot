//! The pointer and its clicks, drawn into recordings: the system's pictures
//! of the screen come without it.

use crate::screen::Display;
use crate::settings::Settings;
use crate::shot::{Area, Shot};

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

pub struct Pointer {
    left: i32,
    top: i32,
    scale: f32,
    shows: bool,
    rings: bool,
    #[cfg(not(target_os = "macos"))]
    device: device_query::DeviceState,
}

impl Pointer {
    pub fn new(display: &Display, area: Area, settings: &Settings) -> Pointer {
        Pointer {
            left: display.x + area.x as i32,
            top: display.y + area.y as i32,
            scale: display.scale,
            shows: settings.show_cursor_in_recordings,
            rings: settings.highlight_clicks,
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
        if self.rings && is_down {
            ring(shot, x, y, RING * self.scale);
        }
        if self.shows {
            arrow(shot, x, y, self.scale.round().max(1.0) as i32);
        }
    }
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

fn ring(shot: &mut Shot, x: i32, y: i32, radius: f32) {
    let reach = radius.ceil() as i32 + 1;
    for dy in -reach..=reach {
        for dx in -reach..=reach {
            let distance = ((dx * dx + dy * dy) as f32).sqrt();
            let inside = (radius + 0.5 - distance).clamp(0.0, 1.0);
            let on_edge = (1.5 - (distance - radius + 1.5).abs()).clamp(0.0, 1.0);
            blend(shot, x + dx, y + dy, CLICK, (inside * 0.3).max(on_edge * 0.9));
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
        ring(&mut shot, -4, 25, 18.0);
        assert_eq!(shot.rgba.len(), 20 * 20 * 4);
    }
}
