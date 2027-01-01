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
use crate::shell::{AppHandle, Page};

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
        let icons = crate::desktop::without_icons(app);
        if hidden || icons.is_some() {
            std::thread::sleep(Duration::from_millis(180));
        }
        let frozen = screen::freeze();
        drop(icons);
        let frozen = match frozen {
            Ok(frozen) => frozen,
            Err(error) => {
                show_own(app);
                return Err(error);
            }
        };
        let pointer = app.pointer();
        let active = frozen.index_at(pointer.0 as i32, pointer.1 as i32);
        match purpose {
            Purpose::Fullscreen => {
                show_own(app);
                let (display, shot) = &frozen.displays[active];
                let shot = with_pointer(app, shot.clone(), display, Area::default(), pointer);
                return deliver(app, shot, Source::default(), purpose, false);
            }
            Purpose::PreviousArea => {
                show_own(app);
                let (display, shot) = &frozen.displays[active];
                let Some([x, y, w, h]) = state(app).settings().last_selections.get(&display.name).copied() else { return begin_area(app, frozen, active, Purpose::Area) };
                let Some(shot) = shot.crop(Area { x, y, w, h }) else { return begin_area(app, frozen, active, Purpose::Area) };
                return deliver(app, shot, Source::default(), Purpose::Area, false);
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
        let panel = Panel { label: &format!("overlay-{index}"), page: Page::Overlay { display: index }, frame, takes_keys: index == active, is_private: true };
        windows::panel(app, panel);
    }
    Ok(())
}

/// `shot`, which shows `area` of `display`, with the pointer where the
/// settings want it.
fn with_pointer(app: &AppHandle, mut shot: Shot, display: &Display, area: Area, (x, y): (f64, f64)) -> Shot {
    if state(app).settings().show_cursor_in_fullscreen {
        crate::pointer::mark(&mut shot, x as i32 - display.x - area.x as i32, y as i32 - display.y - area.y as i32);
    }
    shot
}

/// Hides the cards and notices; true when there were any.
fn hide_own(app: &AppHandle) -> bool {
    windows::close(app, "history");
    let mut labels = windows::labels(app, "card-");
    labels.extend(windows::labels(app, "notice"));
    for label in &labels {
        if let Some(window) = app.window(label) {
            window.hide();
        }
    }
    !labels.is_empty() && !*lock(&state(app).cards_hidden)
}

fn show_own(app: &AppHandle) {
    if *lock(&state(app).cards_hidden) {
        return;
    }
    for label in windows::labels(app, "card-") {
        if let Some(window) = app.window(&label) {
            window.show();
        }
    }
}

/// Pins float over everything but a capture.
fn raise_pins(app: &AppHandle, on: bool) {
    for label in windows::labels(app, "pin-") {
        if let Some(window) = app.window(&label) {
            window.set_always_on_top(on);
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

pub fn overlay_state(app: &AppHandle, display: usize) -> Result<Value, String> {
    let app_state = state(app);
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
    let pointer = app.pointer();
    let remembers = settings.remember_all_in_one_selection || purpose == Purpose::Record;
    let last = remembers.then(|| settings.last_selections.get(&shown.name).copied()).flatten();
    Ok(json!({
        "display": shown, "windows": windows, "purpose": purpose, "last": last,
        "active": frozen.index_at(pointer.0 as i32, pointer.1 as i32) == display,
        "pointer": [pointer.0 - shown.x as f64, pointer.1 - shown.y as f64],
    }))
}

pub fn overlay_cancel(app: &AppHandle) {
    cancel(app);
}

pub fn overlay_finish(app: &AppHandle, display: usize, choice: Choice, area: Option<Area>, window: Option<usize>, plain: bool) {
    run(app, move |app| finish(app, display, choice, area, window, plain));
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
        app.shell().refresh_tray();
    }
    match choice {
        Choice::Area | Choice::Fullscreen => {
            let area = if choice == Choice::Fullscreen { everything } else { area };
            let shot = whole.crop(area).ok_or("empty area")?;
            let shot = if choice == Choice::Fullscreen { with_pointer(app, shot, shown, area, app.pointer()) } else { shot };
            deliver(app, shot, Source::default(), purpose, plain)
        }
        Choice::Text => crate::text::read(app, &whole.crop(area).ok_or("empty area")?, purpose),
        Choice::Window => {
            let info = window.and_then(|index| frozen.windows.get(index)).ok_or_else(|| text("error.windowNotFound"))?;
            let shot = screen::window(info.id).or_else(|| frozen.crop_window(info)).ok_or_else(|| text("error.windowNotFound"))?;
            if purpose == Purpose::Text {
                return crate::text::read(app, &shot, purpose);
            }
            let shot = window_look(app, shot, screen::corners(info.id), plain)?;
            deliver(app, shot, info.source(), purpose, plain)
        }
        Choice::Timer => {
            let seconds = state(app).settings().self_timer_seconds;
            countdown(app, shown, seconds)?;
            let icons = crate::desktop::without_icons(app);
            if icons.is_some() {
                std::thread::sleep(Duration::from_millis(180));
            }
            let shot = screen::area(shown, area)?;
            drop(icons);
            deliver(app, with_pointer(app, shot, shown, area, app.pointer()), Source::default(), purpose, plain)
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
    windows::panel(app, Panel { label: "countdown", page: Page::Countdown { seconds }, frame, takes_keys: false, is_private: true });
    std::thread::sleep(Duration::from_secs(seconds as u64));
    let stopped = app.window("countdown").is_none();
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

/// Room for the shadow of a window without a background, in points.
const SHADOW_ROOM: f32 = 40.0;

/// A window as the settings want it. `plain` leaves out all that is around
/// it, and so does a preset, which is put around it later.
fn window_look(app: &AppHandle, shot: Shot, corners: f32, plain: bool) -> Result<Shot, String> {
    let settings = state(app).settings();
    let plain = plain || preset(&settings).is_some();
    if settings.window_background == "wallpaper" && !plain {
        return on_wallpaper(app, &shot);
    }
    see_through(shot, corners, settings.window_shadow && !plain)
}

/// `shot` with round corners and nothing behind them but its shadow.
fn see_through(shot: Shot, corners: f32, has_shadow: bool) -> Result<Shot, String> {
    if corners == 0.0 && !has_shadow {
        return Ok(shot);
    }
    let (padding, shadow) = if has_shadow { (SHADOW_ROOM, 0.35) } else { (0.0, 0.0) };
    on_background(&shot, Background { fill: Fill::Transparent, padding, shadow, corners, ..Background::default() }, None)
}

fn on_wallpaper(app: &AppHandle, shot: &Shot) -> Result<Shot, String> {
    let settings = state(app).settings();
    let wallpaper = crate::desktop::wallpaper(app);
    let fill = if wallpaper.is_some() { Fill::Image { id: "00000000-0000-4000-8000-000000000001".into() } } else { Background::default().fill };
    let shadow = if settings.window_shadow { 0.35 } else { 0.0 };
    let background = Background { fill, padding: settings.window_padding_points(), shadow, corners: 10.0, ..Background::default() };
    on_background(shot, background, wallpaper.as_ref())
}

/// The background every screenshot is placed on, if there is one.
fn preset(settings: &crate::settings::Settings) -> Option<Background> {
    let id = settings.screenshot_background_preset.as_ref()?;
    Background::from_json(&settings.background_presets.iter().find(|preset| preset.id == *id)?.background.to_string())
}

/// The changes the settings make to every screenshot; `plain` skips the
/// preset.
fn processed(app: &AppHandle, shot: Shot, plain: bool) -> Result<Shot, String> {
    let settings = state(app).settings();
    let shot = if settings.scale_retina_to1x { shot.at_1x() } else { shot };
    let shot = if settings.add_border { shot.bordered() } else { shot };
    match preset(&settings).filter(|_| !plain) {
        Some(background) => on_background(&shot, background, None),
        None => Ok(shot),
    }
}

/// Keeps `shot` and does what the settings, or the shortcut, say with it.
/// `plain` leaves the background preset out.
pub fn deliver(app: &AppHandle, shot: Shot, source: Source, purpose: Purpose, plain: bool) -> Result<(), String> {
    crate::desktop::shutter(app);
    let shot = processed(app, shot, plain)?;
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

/// What a notice says was done with a capture that opened nothing.
fn done(kind: Kind, copied: bool, saved: bool) -> &'static str {
    match (kind.is_recording(), copied, saved) {
        (false, true, _) => "desktop.screenshotCopied",
        (false, _, true) => "desktop.screenshotSaved",
        (false, ..) => "desktop.screenshotKept",
        (true, true, _) => "desktop.recordingCopied",
        (true, _, true) => "desktop.recordingSaved",
        (true, ..) => "desktop.recordingKept",
    }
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
        let title = done(item.kind, wants("copy"), wants("save"));
        crate::notice::show(app, Notice { icon: "done", title: text(title), detail: item.name.clone(), ..Default::default() });
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Delivers a small capture and counts the cards and the saved files.
    fn delivered(purpose: Purpose, change: impl FnOnce(&mut crate::settings::Settings)) -> (usize, usize, Option<String>) {
        let folder = tempfile::tempdir().unwrap();
        let app = crate::shell::unseen(folder.path());
        state(&app).change(&app, change);
        let shot = Shot { rgba: vec![200; 8 * 6 * 4], width: 8, height: 6, scale: 1.0 };
        deliver(&app, shot, Source::default(), purpose, false).unwrap();
        assert_eq!(state(&app).store.items().len(), 1);
        let saved = std::fs::read_dir(folder.path().join("pictures")).map_or(0, |files| files.count());
        (windows::labels(&app, "card-").len(), saved, crate::notice::notice_state(&app).map(|notice| notice.title))
    }

    #[test]
    fn the_settings_say_what_follows_a_capture() {
        assert_eq!(delivered(Purpose::Fullscreen, |_| ()), (1, 0, None));
        let quiet = |s: &mut crate::settings::Settings| (s.show_overlay_after_capture, s.save_after_capture) = (false, true);
        assert_eq!(delivered(Purpose::Fullscreen, quiet), (0, 1, Some(text("desktop.screenshotSaved"))));
    }

    #[test]
    fn a_shortcut_that_saves_does_only_that() {
        assert_eq!(delivered(Purpose::AreaSave, |_| ()).0, 0);
        assert_eq!(delivered(Purpose::AreaSave, |s| s.ignore_after_capture_in_action_shortcuts = false).0, 1);
        assert_eq!(delivered(Purpose::AreaSave, |_| ()).1, 1);
    }

    #[test]
    fn a_card_saves_and_closes_and_can_come_back() {
        let folder = tempfile::tempdir().unwrap();
        let app = crate::shell::unseen(folder.path());
        let shot = Shot { rgba: vec![200; 8 * 6 * 4], width: 8, height: 6, scale: 1.0 };
        deliver(&app, shot, Source::default(), Purpose::Fullscreen, false).unwrap();
        let item = state(&app).store.items().remove(0);
        crate::card::act(&app, &item, "save").unwrap();
        assert_eq!(std::fs::read_dir(folder.path().join("pictures")).unwrap().count(), 1);
        assert!(windows::labels(&app, "card-").is_empty());
        crate::card::restore(&app).unwrap();
        assert_eq!(windows::labels(&app, "card-").len(), 1);
        crate::card::act(&app, &item, "delete").unwrap();
        assert!(windows::labels(&app, "card-").is_empty());
        assert_eq!(crate::card::open(&app, &item.id), Err(text("error.historyGone")));
    }

    #[test]
    fn a_window_has_round_corners_and_a_shadow_around_it() {
        let shot = Shot { rgba: [200, 100, 50, 255].repeat(120 * 80), width: 120, height: 80, scale: 1.0 };
        let alpha = |shot: &Shot, x: u32, y: u32| shot.rgba[((y * shot.width + x) * 4 + 3) as usize];
        let bare = see_through(shot.clone(), 8.0, false).unwrap();
        assert_eq!((bare.width, bare.height), (120, 80));
        assert_eq!((alpha(&bare, 0, 0), alpha(&bare, 119, 79), alpha(&bare, 60, 0), alpha(&bare, 60, 40)), (0, 0, 255, 255));
        let shaded = see_through(shot.clone(), 8.0, true).unwrap();
        assert_eq!((shaded.width, shaded.height), (200, 160));
        assert_eq!((alpha(&shaded, 0, 0), alpha(&shaded, 100, 80)), (0, 255));
        // Just under the window.
        assert!((1..255).contains(&alpha(&shaded, 100, 124)));
        assert_eq!(see_through(shot.clone(), 0.0, false).unwrap(), shot);
    }

    #[test]
    fn a_notice_says_what_was_done() {
        for (is_copied, is_saved) in [(false, false), (true, false), (false, true), (true, true)] {
            for kind in [Kind::Screenshot, Kind::Recording] {
                let key = done(kind, is_copied, is_saved);
                assert_ne!(text(key), key);
            }
        }
        assert_eq!(done(Kind::Screenshot, false, true), "desktop.screenshotSaved");
    }
}
