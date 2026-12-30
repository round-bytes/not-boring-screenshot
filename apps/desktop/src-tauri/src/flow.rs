//! From a shortcut to a finished capture: freeze the screen, let the user
//! choose, then do what the settings say with the result.

use crate::app::{lock, run, state};
use crate::names::{Kind, Source};
use crate::notice::Notice;
use crate::screen::{self, Display, Frozen};
use crate::shot::{Area, Shot};
use crate::store::Item;
use crate::strings::text;
use crate::windows::{self, Frame, Panel};
use nbs_core::editor::EditorSession;
use nbs_core::render::FontFallback;
use nbs_core::stage::{Background, Fill};
use serde::{Deserialize, Serialize};
use serde_json::{Value, json};
use std::time::Duration;
use tauri::{AppHandle, Manager, WebviewWindow};

#[derive(Clone, Copy, Debug, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Purpose {
    AllInOne,
    Area,
    PreviousArea,
    Fullscreen,
    Window,
    Scrolling,
    SelfTimer,
    Text,
    TextWithLineBreaks,
    TextWithoutLineBreaks,
    Record,
    AreaCopy,
    AreaSave,
    AreaUpload,
    AreaAnnotate,
    AreaPin,
}

/// What the user chose on the overlay.
#[derive(Clone, Copy, Debug, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub enum Choice {
    Area,
    Fullscreen,
    Window,
    Scrolling,
    ScrollingAuto,
    Timer,
    Text,
    RecordVideo,
    RecordGif,
}

pub fn begin(app: &AppHandle, purpose: Purpose) {
    run(app, move |app| {
        if !windows::labels(app, "overlay-").is_empty() {
            cancel(app);
            return Ok(());
        }
        // Our own cards are not part of the picture.
        let hidden = hide_own(app);
        if hidden {
            std::thread::sleep(Duration::from_millis(180));
        }
        let frozen = screen::freeze();
        let frozen = match frozen {
            Ok(frozen) => frozen,
            Err(error) => {
                show_own(app);
                return Err(error);
            }
        };
        let pointer = app.cursor_position().unwrap_or_default();
        let active = frozen.index_at(pointer.x as i32, pointer.y as i32);
        match purpose {
            Purpose::Fullscreen => {
                show_own(app);
                let shot = frozen.displays[active].1.clone();
                return deliver(app, shot, Source::default(), purpose);
            }
            Purpose::PreviousArea => {
                show_own(app);
                let (display, shot) = &frozen.displays[active];
                let Some([x, y, w, h]) = state(app).settings().last_selections.get(&display.name).copied() else { return begin_area(app, frozen, active, Purpose::Area) };
                let Some(shot) = shot.crop(Area { x, y, w, h }) else { return begin_area(app, frozen, active, Purpose::Area) };
                return deliver(app, shot, Source::default(), Purpose::Area);
            }
            _ => {}
        }
        begin_area(app, frozen, active, purpose)
    });
}

fn begin_area(app: &AppHandle, frozen: Frozen, active: usize, purpose: Purpose) -> Result<(), String> {
    let displays: Vec<Display> = frozen.displays.iter().map(|(display, _)| display.clone()).collect();
    *lock(&state(app).purpose) = purpose;
    *lock(&state(app).frozen) = Some(frozen);
    raise_pins(app, false);
    for (index, d) in displays.iter().enumerate() {
        let frame = Frame { x: d.x as f64, y: d.y as f64, w: d.width as f64, h: d.height as f64 };
        let page = format!("overlay.html?display={index}");
        let panel = Panel { label: &format!("overlay-{index}"), page: &page, frame, takes_keys: index == active, is_private: true };
        if let Err(error) = windows::panel(app, panel) {
            cancel(app);
            return Err(error);
        }
    }
    Ok(())
}

/// Hides the cards and notices; true when there were any.
fn hide_own(app: &AppHandle) -> bool {
    windows::close(app, "history");
    let mut labels = windows::labels(app, "card-");
    labels.extend(windows::labels(app, "notice"));
    for label in &labels {
        if let Some(window) = app.get_webview_window(label) {
            window.hide().ok();
        }
    }
    !labels.is_empty() && !*lock(&state(app).cards_hidden)
}

fn show_own(app: &AppHandle) {
    if *lock(&state(app).cards_hidden) {
        return;
    }
    for label in windows::labels(app, "card-") {
        if let Some(window) = app.get_webview_window(&label) {
            windows::show(&window);
        }
    }
}

/// Pins float over everything but a capture.
fn raise_pins(app: &AppHandle, on: bool) {
    for label in windows::labels(app, "pin-") {
        if let Some(window) = app.get_webview_window(&label) {
            window.set_always_on_top(on).ok();
        }
    }
}

fn close_overlays(app: &AppHandle) {
    raise_pins(app, true);
    for label in windows::labels(app, "overlay-") {
        windows::close(app, &label);
    }
}

pub fn cancel(app: &AppHandle) {
    close_overlays(app);
    *lock(&state(app).frozen) = None;
    show_own(app);
}

#[tauri::command]
pub async fn overlay_state(app: AppHandle, display: usize) -> Result<Value, String> {
    let app_state = state(&app);
    let settings = app_state.settings();
    let purpose = *lock(&app_state.purpose);
    let frozen = lock(&app_state.frozen);
    let frozen = frozen.as_ref().ok_or("no capture in progress")?;
    let (shown, _) = frozen.displays.get(display).ok_or("no such display")?;
    let windows: Vec<Value> = frozen
        .windows
        .iter()
        .enumerate()
        .filter_map(|(index, w)| screen::on_display(shown, w).map(|area| json!({ "index": index, "area": area, "title": w.title, "app": w.app })))
        .collect();
    let pointer = app.cursor_position().unwrap_or_default();
    let remembers = settings.remember_all_in_one_selection || purpose == Purpose::Record;
    let last = remembers.then(|| settings.last_selections.get(&shown.name).copied()).flatten();
    Ok(json!({
        "display": shown, "windows": windows, "purpose": purpose, "last": last,
        "active": frozen.index_at(pointer.x as i32, pointer.y as i32) == display,
        "pointer": [pointer.x - shown.x as f64, pointer.y - shown.y as f64],
    }))
}

#[tauri::command]
pub async fn overlay_cancel(app: AppHandle) {
    cancel(&app);
}

#[tauri::command]
pub async fn overlay_finish(app: AppHandle, display: usize, choice: Choice, area: Option<Area>, window: Option<usize>, plain: bool) {
    run(&app, move |app| finish(app, display, choice, area, window, plain));
}

fn finish(app: &AppHandle, display: usize, choice: Choice, area: Option<Area>, window: Option<usize>, plain: bool) -> Result<(), String> {
    let purpose = *lock(&state(app).purpose);
    let frozen = lock(&state(app).frozen).take().ok_or("no capture in progress")?;
    close_overlays(app);
    show_own(app);
    let (shown, whole) = frozen.displays.get(display).ok_or("no such display")?;
    let everything = Area { x: 0, y: 0, w: shown.width, h: shown.height };
    let area = area.unwrap_or(everything).within(shown.width, shown.height).unwrap_or(everything);
    if choice != Choice::Window && area != everything {
        state(app).change(app, |s| {
            s.last_selections.insert(shown.name.clone(), [area.x, area.y, area.w, area.h]);
        });
        crate::tray::refresh(app);
    }
    match choice {
        Choice::Area | Choice::Fullscreen => {
            let area = if choice == Choice::Fullscreen { everything } else { area };
            deliver(app, whole.crop(area).ok_or("empty area")?, Source::default(), purpose)
        }
        Choice::Text => crate::text::read(app, &whole.crop(area).ok_or("empty area")?, purpose),
        Choice::Window => {
            let info = window.and_then(|index| frozen.windows.get(index)).ok_or_else(|| text("error.windowNotFound"))?;
            let shot = screen::window(info.id).or_else(|| frozen.crop_window(info)).ok_or_else(|| text("error.windowNotFound"))?;
            if purpose == Purpose::Text {
                return crate::text::read(app, &shot, purpose);
            }
            let settings = state(app).settings();
            let shot = if settings.window_background == "wallpaper" && !plain { on_wallpaper(app, &shot)? } else { shot };
            deliver(app, shot, info.source(), purpose)
        }
        Choice::Timer => {
            let seconds = state(app).settings().self_timer_seconds;
            countdown(app, shown, seconds)?;
            let shot = screen::Grabber::new(shown, area)?.grab()?;
            deliver(app, shot, Source::default(), purpose)
        }
        Choice::Scrolling | Choice::ScrollingAuto => crate::scrolling::start(app, shown.clone(), area, choice == Choice::ScrollingAuto),
        Choice::RecordVideo | Choice::RecordGif => crate::recording::start(app, shown.clone(), area, choice == Choice::RecordGif),
    }
}

/// Shows the red countdown at the top of `display` and waits for its end.
pub fn countdown(app: &AppHandle, display: &Display, seconds: u32) -> Result<(), String> {
    let scale = display.scale as f64;
    let (w, h) = (180.0 * scale, 90.0 * scale);
    let frame = Frame { x: display.x as f64 + (display.width as f64 - w) / 2.0, y: display.y as f64 + 45.0 * scale, w, h };
    let page = format!("countdown.html?seconds={seconds}");
    windows::panel(app, Panel { label: "countdown", page: &page, frame, takes_keys: false, is_private: true })?;
    std::thread::sleep(Duration::from_secs(seconds as u64));
    let stopped = app.get_webview_window("countdown").is_none();
    windows::close(app, "countdown");
    std::thread::sleep(Duration::from_millis(150));
    if stopped { Err(String::new()) } else { Ok(()) }
}

/// `shot` with `background` around it.
pub fn on_background(shot: &Shot, background: Background, image: Option<&Shot>) -> Result<Shot, String> {
    let failed = |error: String| crate::strings::filled("error.pictureNotChanged", &[("error", &error)]);
    let mut session = EditorSession::new(shot.premultiplied(), shot.width, shot.height, shot.scale, FontFallback::System).map_err(|e| failed(format!("{e:?}")))?;
    if let (Fill::Image { id }, Some(image)) = (&background.fill, image) {
        session.set_background_image(id.clone(), image.premultiplied(), image.width, image.height).map_err(|e| failed(format!("{e:?}")))?;
    }
    session.set_background(Some(background));
    crate::editor::flattened(&mut session, shot.scale)
}

fn on_wallpaper(app: &AppHandle, shot: &Shot) -> Result<Shot, String> {
    let settings = state(app).settings();
    let wallpaper = crate::desktop::wallpaper(app);
    let fill = if wallpaper.is_some() { Fill::Image { id: "00000000-0000-4000-8000-000000000001".into() } } else { Background::default().fill };
    let shadow = if settings.window_shadow { 0.35 } else { 0.0 };
    let background = Background { fill, padding: settings.window_padding_points(), shadow, corners: 10.0, ..Background::default() };
    on_background(shot, background, wallpaper.as_ref())
}

/// The changes the settings make to every screenshot.
fn processed(app: &AppHandle, shot: Shot) -> Result<Shot, String> {
    let settings = state(app).settings();
    let shot = if settings.scale_retina_to1x { shot.at_1x() } else { shot };
    let shot = if settings.add_border { shot.bordered() } else { shot };
    let preset = settings.screenshot_background_preset.and_then(|id| settings.background_presets.into_iter().find(|p| p.id == id));
    match preset.and_then(|p| Background::from_json(&p.background.to_string())) {
        Some(background) => on_background(&shot, background, None),
        None => Ok(shot),
    }
}

/// Keeps `shot` and does what the settings, or the shortcut, say with it.
pub fn deliver(app: &AppHandle, shot: Shot, source: Source, purpose: Purpose) -> Result<(), String> {
    crate::desktop::shutter(app);
    let shot = processed(app, shot)?;
    let name = crate::files::next_name(app, Kind::Screenshot, &source);
    let app_state = state(app);
    let item = app_state.store.add_picture(&shot, Kind::Screenshot, name, source)?;
    let settings = app_state.settings();
    let action = match purpose {
        Purpose::AreaCopy => Some("copy"),
        Purpose::AreaSave => Some("save"),
        Purpose::AreaUpload => Some("upload"),
        Purpose::AreaAnnotate => Some("annotate"),
        Purpose::AreaPin => Some("pin"),
        _ => None,
    };
    let alone = action.is_some() && settings.ignore_after_capture_in_action_shortcuts;
    let wants = |name: &str, setting: bool| action == Some(name) || (setting && !alone);
    after(app, &item, |name| match name {
        "card" => !alone && settings.show_overlay_after_capture,
        "copy" => wants(name, settings.copy_after_capture),
        "save" => wants(name, settings.save_after_capture),
        "upload" => wants(name, settings.upload_after_capture),
        "annotate" => wants(name, settings.annotate_after_capture),
        _ => wants(name, settings.pin_after_capture),
    })
}

/// The same for a finished recording.
pub fn deliver_recording(app: &AppHandle, item: &Item) -> Result<(), String> {
    let settings = state(app).settings();
    after(app, item, |name| match name {
        "card" => settings.show_overlay_after_recording,
        "copy" => settings.copy_after_recording,
        "save" => settings.save_after_recording,
        "upload" => settings.upload_after_recording,
        "annotate" => settings.open_video_editor_after_recording,
        _ => false,
    })
}

fn after(app: &AppHandle, item: &Item, wants: impl Fn(&str) -> bool) -> Result<(), String> {
    if wants("card") {
        crate::card::open(app, &item.id)?;
    }
    if wants("copy") {
        crate::files::copy(app, item)?;
    }
    if wants("save") {
        crate::files::save(app, item)?;
    }
    if wants("upload") {
        crate::drive::upload(app, &item.id);
    }
    if wants("annotate") {
        crate::card::annotate(app, &item.id)?;
    }
    if wants("pin") {
        crate::pin::open(app, &item.id)?;
    }
    if !wants("card") && !wants("annotate") && !wants("pin") && !wants("upload") {
        let copied = wants("copy");
        let title = if copied { text("desktop.screenshotCopied") } else { text("desktop.screenshotKept") };
        crate::notice::show(app, Notice { icon: "done", title, detail: item.name.clone(), ..Default::default() });
    }
    Ok(())
}

/// Called by each page once it is drawn.
#[tauri::command]
pub async fn ready(app: AppHandle, window: WebviewWindow, focus: bool) {
    let label = window.label();
    if label.starts_with("card-") && *lock(&state(&app).cards_hidden) {
        return;
    }
    crate::windows::show(&window);
    if label.starts_with("overlay-") && cfg!(target_os = "linux") {
        // Over the panels of the desktop too.
        window.set_fullscreen(true).ok();
    }
    if label == "dim" {
        window.set_ignore_cursor_events(true).ok();
        for name in ["controls", "scrolling", "countdown"] {
            if let Some(window) = app.get_webview_window(name) {
                windows::raise(&window);
            }
        }
    }
    if focus {
        window.set_focus().ok();
    }
}
