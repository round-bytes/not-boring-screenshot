//! What is on the screen: pictures of the displays, and where the windows are.
//! All positions here are pixels, whatever units the system reports.

use crate::names::Source;
use crate::shot::{Area, Shot};
use xcap::{Monitor, Window};

#[derive(Clone, Debug, serde::Serialize)]
pub struct Display {
    pub name: String,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
    pub scale: f32,
}

#[derive(Clone, Debug, serde::Serialize)]
pub struct WindowInfo {
    pub id: u32,
    pub title: String,
    pub app: String,
    pub x: i32,
    pub y: i32,
    pub width: u32,
    pub height: u32,
}

/// The displays as they looked when a capture began, and the windows on
/// them, the front one first.
pub struct Frozen {
    pub displays: Vec<(Display, Shot)>,
    pub windows: Vec<WindowInfo>,
}

/// What a display shows. Nothing of it is see-through, though Windows leaves
/// that open where an old program drew.
fn picture_of(monitor: &Monitor, scale: f32) -> Result<Shot, String> {
    Ok(opaque(Shot::new(monitor.capture_image().map_err(text)?, scale)))
}

fn opaque(mut shot: Shot) -> Shot {
    shot.rgba.chunks_exact_mut(4).for_each(|pixel| pixel[3] = 255);
    shot
}

fn text(error: xcap::XCapError) -> String {
    error.to_string()
}

/// A display with a picture of it. The picture's size against the size the
/// system names gives the pixels in one of its units.
fn picture(monitor: &Monitor) -> Result<(Display, Shot), String> {
    let scale = monitor.scale_factor().unwrap_or(1.0);
    let shot = picture_of(monitor, scale)?;
    let unit = shot.width as f64 / monitor.width().map_err(text)?.max(1) as f64;
    let pixels = |value: i32| (value as f64 * unit).round() as i32;
    let display = Display {
        name: monitor.name().unwrap_or_default(),
        x: pixels(monitor.x().map_err(text)?),
        y: pixels(monitor.y().map_err(text)?),
        width: shot.width,
        height: shot.height,
        scale,
    };
    Ok((display, shot))
}

pub fn freeze() -> Result<Frozen, String> {
    let displays: Vec<_> = Monitor::all().map_err(text)?.iter().filter_map(|m| picture(m).ok()).collect();
    if displays.is_empty() {
        return Err(crate::strings::text("error.displayNotFound"));
    }
    Ok(Frozen { windows: windows(&displays), displays })
}

fn windows(displays: &[(Display, Shot)]) -> Vec<WindowInfo> {
    let own = std::process::id();
    let unit = |window: &Window| -> f64 {
        // Only where the system's units are not pixels.
        let monitor = window.current_monitor().ok();
        let name = monitor.as_ref().and_then(|m| m.name().ok()).unwrap_or_default();
        let width = monitor.and_then(|m| m.width().ok()).unwrap_or(0);
        displays.iter().find(|(d, _)| d.name == name).filter(|_| width > 0).map_or(1.0, |(d, _)| d.width as f64 / width as f64)
    };
    #[cfg(target_os = "linux")]
    let x11 = crate::x11::Screen::open();
    let mut found: Vec<(i32, WindowInfo)> = Window::all()
        .unwrap_or_default()
        .iter()
        // Of ours only the ordinary ones, not the cards and panels.
        .filter(|w| (w.pid().unwrap_or(0) != own || w.title().is_ok_and(|title| title != crate::windows::PANEL_TITLE)) && !w.is_minimized().unwrap_or(false))
        .filter_map(|w| {
            let unit = unit(w);
            let pixels = |value: f64| (value * unit).round();
            let info = WindowInfo {
                id: w.id().ok()?,
                title: w.title().unwrap_or_default(),
                app: w.app_name().unwrap_or_default(),
                x: pixels(w.x().ok()? as f64) as i32,
                y: pixels(w.y().ok()? as f64) as i32,
                width: pixels(w.width().ok()? as f64) as u32,
                height: pixels(w.height().ok()? as f64) as u32,
            };
            #[cfg(target_os = "linux")]
            let info = info.with_edges(x11.as_ref().map(|x11| x11.edges(w.id().unwrap_or(0))).unwrap_or_default());
            let is_desktop = matches!(info.title.as_str(), "Program Manager" | "Desktop" | "");
            (!is_desktop && info.width >= 40 && info.height >= 40).then_some((w.z().unwrap_or(0), info))
        })
        .collect();
    found.sort_by_key(|(z, _)| -z);
    found.into_iter().map(|(_, info)| info).collect()
}

/// The window itself, also where others cover it; None when the system does
/// not give it.
pub fn window(id: u32) -> Option<Shot> {
    let window = Window::all().ok()?.into_iter().find(|w| w.id().ok() == Some(id))?;
    let scale = window.current_monitor().and_then(|m| m.scale_factor()).unwrap_or(1.0);
    #[cfg(target_os = "linux")]
    if let Some(shot) = crate::x11::Screen::open().and_then(|x11| x11.picture(id, scale)) {
        return Some(shot);
    }
    let shot = Shot::new(window.capture_image().ok()?, scale);
    let shot = if cfg!(windows) { opaque(shot) } else { shot };
    let is_blank = shot.rgba.chunks_exact(4).all(|p| p[..3] == [0, 0, 0]);
    (!is_blank).then_some(shot)
}

impl Frozen {
    pub fn index_at(&self, x: i32, y: i32) -> usize {
        let holds = |d: &Display| x >= d.x && y >= d.y && x < d.x + d.width as i32 && y < d.y + d.height as i32;
        self.displays.iter().position(|(d, _)| holds(d)).unwrap_or(0)
    }

    /// The part of the frozen screen where `window` is.
    pub fn crop_window(&self, window: &WindowInfo) -> Option<Shot> {
        let (display, shot) = &self.displays[self.index_at(window.x + window.width as i32 / 2, window.y + window.height as i32 / 2)];
        shot.crop(on_display(display, window)?)
    }
}

pub fn on_display(display: &Display, window: &WindowInfo) -> Option<Area> {
    let (left, top) = ((window.x - display.x).max(0), (window.y - display.y).max(0));
    let right = (window.x - display.x + window.width as i32).min(display.width as i32);
    let bottom = (window.y - display.y + window.height as i32).min(display.height as i32);
    (right > left && bottom > top).then(|| Area { x: left as u32, y: top as u32, w: (right - left) as u32, h: (bottom - top) as u32 })
}

impl WindowInfo {
    #[cfg(target_os = "linux")]
    fn with_edges(self, edges: crate::x11::Edges) -> WindowInfo {
        let width = (self.width as i32 + edges.left + edges.right).max(0) as u32;
        let height = (self.height as i32 + edges.top + edges.bottom).max(0) as u32;
        WindowInfo { x: self.x - edges.left, y: self.y - edges.top, width, height, ..self }
    }

    pub fn source(&self) -> Source {
        Source { window: self.title.clone(), app: self.app.clone() }
    }
}

/// Takes one area again and again, for scrolling captures and recordings.
pub struct Grabber {
    monitor: Monitor,
    area: Area,
    /// Whether the system's units are pixels, so that it can be asked for
    /// the area alone.
    direct: bool,
    scale: f32,
}

impl Grabber {
    pub fn new(display: &Display, area: Area) -> Result<Grabber, String> {
        let area = area.within(display.width, display.height).ok_or("empty area")?;
        let monitors = Monitor::all().map_err(text)?;
        let monitor = monitors.into_iter().find(|m| m.name().is_ok_and(|name| name == display.name));
        let monitor = monitor.ok_or_else(|| crate::strings::text("error.displayNotFound"))?;
        let direct = monitor.width().map_err(text)? == display.width;
        Ok(Grabber { monitor, area, direct, scale: display.scale })
    }

    pub fn grab(&self) -> Result<Shot, String> {
        let Area { x, y, w, h } = self.area;
        if self.direct {
            let shot = Shot::new(self.monitor.capture_region(x, y, w, h).map_err(text)?, self.scale);
            if (shot.width, shot.height) == (w, h) {
                return Ok(shot);
            }
        }
        let whole = picture_of(&self.monitor, self.scale)?;
        whole.crop(self.area).ok_or_else(|| crate::strings::text("error.displayNotFound"))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn frozen() -> Frozen {
        let display = |name: &str, x| Display { name: name.into(), x, y: 0, width: 100, height: 50, scale: 1.0 };
        let shot = Shot { rgba: vec![255; 100 * 50 * 4], width: 100, height: 50, scale: 1.0 };
        Frozen { displays: vec![(display("a", 0), shot.clone()), (display("b", 100), shot)], windows: vec![] }
    }

    #[test]
    fn a_window_past_the_edge_is_cut_there() {
        let window = WindowInfo { id: 1, title: "t".into(), app: "a".into(), x: 130, y: -10, width: 200, height: 40 };
        let frozen = frozen();
        assert_eq!(frozen.index_at(120, 5), 1);
        assert_eq!(on_display(&frozen.displays[1].0, &window), Some(Area { x: 30, y: 0, w: 70, h: 30 }));
        assert_eq!(on_display(&frozen.displays[0].0, &window), None);
    }
}
