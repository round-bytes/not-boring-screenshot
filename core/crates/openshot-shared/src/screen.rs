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
    let monitors = Monitor::all().map_err(text);
    let displays: Vec<_> = monitors.iter().flatten().filter_map(|m| picture(m).ok()).collect();
    #[cfg(target_os = "linux")]
    let displays = if displays.is_empty() && crate::desktop::is_wayland() { from_portal(monitors.as_deref().unwrap_or_default()) } else { displays };
    if displays.is_empty() {
        return Err(monitors.err().unwrap_or_else(|| crate::strings::text("error.displayNotFound")));
    }
    Ok(Frozen { windows: windows(&displays), displays })
}

#[cfg(target_os = "linux")]
fn from_portal(monitors: &[Monitor]) -> Vec<(Display, Shot)> {
    let place = |m: &Monitor| Some((m.name().ok()?, m.x().ok()?, m.y().ok()?, m.width().ok()?, m.height().ok()?));
    match crate::portal::picture() {
        Ok(whole) => split(whole, &monitors.iter().filter_map(place).collect::<Vec<_>>()),
        Err(error) => {
            eprintln!("the desktop's own screenshot failed: {error}");
            vec![]
        }
    }
}

/// The displays out of one picture of them all. `places` are their names and
/// where they are, in the system's units.
#[cfg(any(target_os = "linux", test))]
fn split(whole: Shot, places: &[(String, i32, i32, u32, u32)]) -> Vec<(Display, Shot)> {
    let left = places.iter().map(|p| p.1).min().unwrap_or(0);
    let top = places.iter().map(|p| p.2).min().unwrap_or(0);
    let right = places.iter().map(|p| p.1 + p.3 as i32).max().unwrap_or(0);
    if right <= left {
        let display = Display { name: String::new(), x: 0, y: 0, width: whole.width, height: whole.height, scale: 1.0 };
        return vec![(display, whole)];
    }
    let unit = whole.width as f64 / (right - left) as f64;
    let pixels = |value: i32| (value as f64 * unit).round() as i32;
    let cut = |(name, x, y, w, h): &(String, i32, i32, u32, u32)| {
        let area = Area { x: pixels(x - left) as u32, y: pixels(y - top) as u32, w: pixels(*w as i32) as u32, h: pixels(*h as i32) as u32 };
        let shot = Shot { scale: unit as f32, ..opaque(whole.crop(area)?) };
        Some((Display { name: name.clone(), x: pixels(*x), y: pixels(*y), width: shot.width, height: shot.height, scale: shot.scale }, shot))
    };
    places.iter().filter_map(cut).collect()
}

/// `area` of a display as it is now.
pub fn area(display: &Display, area: Area) -> Result<Shot, String> {
    Grabber::new(display, area).and_then(|grabber| grabber.grab()).or_else(|error| {
        let now = freeze()?.displays.into_iter().find(|(d, _)| d.name == display.name);
        now.and_then(|(_, shot)| shot.crop(area)).ok_or(error)
    })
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
        // Clicks go through some, such as another app's outline of the
        // screen: the user means the window below.
        .filter(|w| !lets_clicks_through(w.id().unwrap_or(0)))
        // Of ours only the ordinary ones, not the cards and panels.
        .filter(|w| (w.pid().unwrap_or(0) != own || w.title().is_ok_and(|title| title != crate::windows::PANEL_TITLE)) && !w.is_minimized().unwrap_or(false))
        .filter_map(|w| {
            let unit = unit(w);
            let pixels = |value: f64| (value * unit).round();
            let info = WindowInfo {
                id: w.id().ok()?,
                title: w.title().unwrap_or_default(),
                app: app_name(&w.app_name().unwrap_or_default()),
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

/// Windows has no name for some apps but the path of their program.
fn app_name(name: &str) -> String {
    if !name.to_lowercase().ends_with(".exe") {
        return name.to_string();
    }
    let file = name.rsplit(['\\', '/']).next().unwrap_or(name);
    file[..file.len() - 4].to_string()
}

#[cfg(target_os = "windows")]
fn lets_clicks_through(id: u32) -> bool {
    use windows::Win32::Foundation::HWND;
    use windows::Win32::UI::WindowsAndMessaging::{GWL_EXSTYLE, GetWindowLongPtrW, WS_EX_TRANSPARENT};
    // SAFETY: it only reads; for a window that is gone it gives 0.
    let style = unsafe { GetWindowLongPtrW(HWND(id as usize as *mut _), GWL_EXSTYLE) };
    style as u32 & WS_EX_TRANSPARENT.0 != 0
}

#[cfg(not(target_os = "windows"))]
fn lets_clicks_through(_: u32) -> bool {
    false
}

/// How round the system makes a window's corners, in points: Windows does it
/// from version 11 on, and not for a window that fills the screen.
#[cfg(target_os = "windows")]
pub fn corners(id: u32) -> f32 {
    use windows::Win32::System::Registry::{HKEY_LOCAL_MACHINE, RRF_RT_REG_SZ, RegGetValueW};
    use windows::core::w;
    let mut build = [0u16; 16];
    let mut size = size_of_val(&build) as u32;
    // SAFETY: Windows writes no more than `size` bytes.
    let found = unsafe { RegGetValueW(HKEY_LOCAL_MACHINE, w!("SOFTWARE\\Microsoft\\Windows NT\\CurrentVersion"), w!("CurrentBuildNumber"), RRF_RT_REG_SZ, None, Some(build.as_mut_ptr().cast()), Some(&mut size)) };
    let build: u32 = String::from_utf16_lossy(&build).trim_end_matches('\0').parse().unwrap_or(0);
    let fills = || Window::all().unwrap_or_default().iter().any(|w| w.id().ok() == Some(id) && w.is_maximized().unwrap_or(false));
    if found.is_ok() && build >= 22000 && !fills() { 8.0 } else { 0.0 }
}

#[cfg(not(target_os = "windows"))]
pub fn corners(_: u32) -> f32 {
    0.0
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
    fn one_picture_of_all_displays_is_cut_into_them() {
        // Two pixels to a unit, and the second display left of the first.
        let mut whole = Shot { rgba: vec![0; 300 * 100 * 4], width: 300, height: 100, scale: 1.0 };
        whole.rgba.chunks_exact_mut(4).enumerate().for_each(|(at, pixel)| pixel[0] = if at % 300 < 100 { 1 } else { 2 });
        let places = [("a".to_string(), 0, 0, 100, 50), ("b".to_string(), -50, 10, 50, 40)];
        let displays = split(whole.clone(), &places);
        let found: Vec<_> = displays.iter().map(|(d, shot)| (d.name.as_str(), d.x, d.y, d.width, d.height, d.scale, shot.rgba[0], shot.rgba[3])).collect();
        assert_eq!(found, [("a", 0, 0, 200, 100, 2.0, 2, 255), ("b", -100, 20, 100, 80, 2.0, 1, 255)]);
        assert_eq!(split(whole, &[])[0].0.width, 300);
    }

    #[test]
    fn an_app_is_not_called_by_its_path() {
        assert_eq!(app_name("C:\\Program Files\\WindowsApps\\Notes_1.0\\Notepad.exe"), "Notepad");
        assert_eq!(app_name("Code.EXE"), "Code");
        assert_eq!(app_name("Paint / 3D"), "Paint / 3D");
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
