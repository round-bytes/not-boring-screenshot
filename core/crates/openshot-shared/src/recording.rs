//! Screen recordings, as an MP4 or a GIF. This version records no sound.

use crate::app::{lock, state};
use crate::movie::{MovieWriter, even};
use crate::names::{Kind, Source};
use crate::screen::{Display, Grabber};
use crate::settings::Settings;
use crate::shot::{Area, Shot};
use crate::strings::text;
use crate::windows::{self, Frame, Panel};
use nbs_core::gif::{GifOptions, GifWriter};
use serde_json::{Value, json};
use std::path::PathBuf;
use std::sync::mpsc::{Receiver, sync_channel};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};
use crate::shell::{AppHandle, Page};

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Wish {
    Go,
    Pause,
    Restart,
    Stop,
    Discard,
}

#[derive(Clone)]
pub struct Running {
    wish: Arc<Mutex<Wish>>,
    seconds: Arc<Mutex<f64>>,
    is_gif: bool,
}

/// Counts the time that is recorded: pauses are left out.
#[derive(Default)]
struct Clock {
    before: Duration,
    since: Option<Instant>,
}

impl Clock {
    fn start(&mut self, now: Instant) {
        self.since.get_or_insert(now);
    }

    fn pause(&mut self, now: Instant) {
        if let Some(since) = self.since.take() {
            self.before += now - since;
        }
    }

    fn seconds(&self, now: Instant) -> f64 {
        (self.before + self.since.map_or(Duration::ZERO, |since| now - since)).as_secs_f64()
    }
}

const CONTROLS: (f64, f64) = (250.0, 56.0);

pub fn is_running(app: &AppHandle) -> bool {
    lock(&state(app).recording).is_some()
}

/// The size a recording has: no higher than the setting, or no wider for a
/// GIF, and never larger than the area.
fn size(area: Area, settings: &Settings, is_gif: bool) -> (u32, u32) {
    let (w, h) = (area.w as f64, area.h as f64);
    let fit = if is_gif {
        settings.gif_width as f64 / w
    } else if settings.max_video_height > 0 {
        settings.max_video_height as f64 / h
    } else {
        1.0
    };
    let fit = fit.min(1.0);
    let (w, h) = (((w * fit).round() as u32).max(1), ((h * fit).round() as u32).max(1));
    if is_gif { (w, h) } else { (even(w), even(h)) }
}

pub fn start(app: &AppHandle, display: Display, area: Area, is_gif: bool) -> Result<(), String> {
    if is_running(app) {
        return Ok(());
    }
    let settings = state(app).settings();
    if settings.show_recording_countdown {
        crate::flow::countdown(app, &display, 3)?;
    }
    let running = Running { wish: Arc::new(Mutex::new(Wish::Go)), seconds: Arc::default(), is_gif };
    *lock(&state(app).recording) = Some(running.clone());
    app.shell().refresh_tray();
    let whole = area.w == display.width && area.h == display.height;
    if !whole {
        windows::dim(app, &display, area, if settings.dim_screen_while_recording { "recording" } else { "outline" });
    }
    if settings.show_recording_controls {
        let scale = display.scale as f64;
        let (w, h) = (CONTROLS.0 * scale, CONTROLS.1 * scale);
        let (x, y) = below(&display, area, w, h, 10.0 * scale);
        // Over the area it would be in the picture, but on Windows it is left out.
        let fits = y >= (display.y as f64 + (area.y + area.h) as f64) || y + h <= display.y as f64 + area.y as f64;
        if fits || cfg!(windows) {
            windows::panel(app, Panel { label: "controls", page: Page::Controls, frame: Frame { x, y, w, h }, takes_keys: false, is_private: true });
        }
    }
    let icons = crate::desktop::without_icons(app);
    std::thread::sleep(Duration::from_millis(350));
    let result = record(&display, area, &settings, &running, &state(app).outbox);
    drop(icons);
    for label in ["controls", "dim"] {
        windows::close(app, label);
    }
    *lock(&state(app).recording) = None;
    app.shell().refresh_tray();
    let Some(Recorded { path, poster, seconds }) = result.map_err(|e| crate::strings::filled("error.recordingNotKept", &[("error", &e)]))? else {
        return Ok(());
    };
    let kind = if is_gif { Kind::Gif } else { Kind::Recording };
    let name = crate::files::next_name(app, kind, &Source::default());
    let item = state(app).store.add_recording(&path, &poster, kind, name, seconds)?;
    crate::flow::deliver_recording(app, &item)
}

/// Under the area, or above it, or at its bottom inside.
fn below(display: &Display, area: Area, w: f64, h: f64, gap: f64) -> (f64, f64) {
    let (top, bottom) = (area.y as f64, (area.y + area.h) as f64);
    let x = (area.x as f64 + (area.w as f64 - w) / 2.0).clamp(0.0, (display.width as f64 - w).max(0.0));
    let y = if bottom + gap + h <= display.height as f64 {
        bottom + gap
    } else if top - gap - h >= 0.0 {
        top - gap - h
    } else {
        bottom - gap - h
    };
    (display.x as f64 + x, display.y as f64 + y)
}

struct Recorded {
    path: PathBuf,
    poster: Shot,
    seconds: f64,
}

enum Step {
    Frame(Shot, f64),
    /// Begin again from nothing.
    Again,
    End(f64),
}

/// Takes pictures until told to stop. Another thread writes them, so that a
/// slow one does not hold up the next.
fn record(display: &Display, area: Area, settings: &Settings, running: &Running, folder: &std::path::Path) -> Result<Option<Recorded>, String> {
    let fps = if running.is_gif { settings.gif_fps } else { settings.video_fps };
    let (sender, receiver) = sync_channel::<Step>(3);
    let writing = {
        let (settings, is_gif) = (settings.clone(), running.is_gif);
        let path = folder.join(format!("recording.{}", if is_gif { "gif" } else { "mp4" }));
        let size = size(area, &settings, is_gif);
        std::thread::spawn(move || write(receiver, path, size, &settings, is_gif))
    };
    let grabber = Grabber::new(display, area)?;
    let mut pointer = crate::pointer::Pointer::new(display, area, settings);
    let mut clock = Clock::default();
    let every = Duration::from_secs_f64(1.0 / fps as f64);
    let mut next = Instant::now();
    let mut discarded = false;
    loop {
        let now = Instant::now();
        let wish = *lock(&running.wish);
        match wish {
            Wish::Go => clock.start(now),
            Wish::Pause => clock.pause(now),
            Wish::Restart => {
                clock = Clock::default();
                sender.send(Step::Again).ok();
                *lock(&running.wish) = Wish::Go;
                continue;
            }
            Wish::Stop => break,
            Wish::Discard => {
                discarded = true;
                break;
            }
        }
        let seconds = clock.seconds(now);
        *lock(&running.seconds) = seconds;
        if wish == Wish::Go {
            let mut shot = grabber.grab()?;
            pointer.draw(&mut shot);
            if sender.send(Step::Frame(shot, seconds)).is_err() {
                break;
            }
        }
        next += every;
        match next.checked_duration_since(Instant::now()) {
            Some(rest) => std::thread::sleep(rest),
            None => next = Instant::now(),
        }
    }
    let seconds = clock.seconds(Instant::now());
    sender.send(Step::End(seconds)).ok();
    drop(sender);
    let written = writing.join().map_err(|_| "the writer stopped".to_string())?;
    if discarded {
        return Ok(None);
    }
    let (path, poster) = written?;
    Ok(Some(Recorded { path, poster, seconds }))
}

enum Writer {
    Movie(Box<MovieWriter>),
    Gif(Box<GifWriter>, std::fs::File),
}

fn write(steps: Receiver<Step>, path: PathBuf, (w, h): (u32, u32), settings: &Settings, is_gif: bool) -> Result<(PathBuf, Shot), String> {
    use std::io::Write;
    let quality = settings.gif_quality;
    let options = GifOptions { fps: settings.gif_fps, colors: 64 + (quality * 192.0).round() as u32, dithers: quality > 0.5, optimizes: settings.optimize_gifs };
    let open = || -> Result<Writer, String> {
        if is_gif {
            let file = std::fs::File::create(&path).map_err(|e| e.to_string())?;
            return Ok(Writer::Gif(Box::new(GifWriter::new(w, h, options).map_err(|e| e.to_string())?), file));
        }
        Ok(Writer::Movie(Box::new(MovieWriter::new(&path, w, h, settings.video_fps, 1.0)?)))
    };
    let mut writer = open()?;
    let mut poster = None;
    let mut end = 0.0;
    for step in steps {
        match step {
            Step::Again => {
                poster = None;
                writer = open()?;
            }
            Step::End(seconds) => end = seconds,
            Step::Frame(shot, seconds) => {
                let shot = shot.sized(w, h);
                match &mut writer {
                    Writer::Movie(movie) => movie.push(&shot, seconds)?,
                    Writer::Gif(gif, file) => {
                        let mut bgra = shot.rgba.clone();
                        bgra.chunks_exact_mut(4).for_each(|p| p.swap(0, 2));
                        let bytes = gif.push(&bgra, seconds).map_err(|e| e.to_string())?;
                        file.write_all(&bytes).map_err(|e| e.to_string())?;
                    }
                }
                poster.get_or_insert(shot);
            }
        }
    }
    let poster = poster.ok_or_else(|| text("error.noPictureRecorded"))?;
    match writer {
        Writer::Movie(movie) => movie.finish()?,
        Writer::Gif(gif, mut file) => {
            let bytes = gif.finish(end).map_err(|e| e.to_string())?;
            file.write_all(&bytes).map_err(|e| e.to_string())?;
        }
    }
    Ok((path, poster))
}

fn wish(app: &AppHandle, change: impl FnOnce(Wish) -> Wish) {
    if let Some(running) = lock(&state(app).recording).as_ref() {
        let mut wish = lock(&running.wish);
        *wish = change(*wish);
    }
}

pub fn pause_or_resume(app: &AppHandle) {
    wish(app, |wish| if wish == Wish::Pause { Wish::Go } else { Wish::Pause });
}

pub fn restart(app: &AppHandle) {
    wish(app, |_| Wish::Restart);
}

pub fn stop(app: &AppHandle) {
    wish(app, |_| Wish::Stop);
}

pub fn recording_state(app: &AppHandle) -> Value {
    match lock(&state(app).recording).as_ref() {
        Some(running) => json!({ "seconds": *lock(&running.seconds), "paused": *lock(&running.wish) == Wish::Pause, "gif": running.is_gif }),
        None => Value::Null,
    }
}

pub fn recording_do(app: &AppHandle, action: &str) {
    match action {
        "pause" => pause_or_resume(app),
        "restart" => restart(app),
        "discard" => wish(app, |_| Wish::Discard),
        _ => stop(app),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn pauses_do_not_count() {
        let mut clock = Clock::default();
        let start = Instant::now();
        let at = |s| start + Duration::from_secs(s);
        clock.start(at(0));
        clock.pause(at(3));
        assert_eq!(clock.seconds(at(9)), 3.0);
        clock.start(at(10));
        assert_eq!(clock.seconds(at(12)), 5.0);
    }

    #[test]
    fn sizes_follow_the_settings() {
        let mut settings = Settings::default();
        let area = Area { x: 0, y: 0, w: 1921, h: 1081 };
        assert_eq!(size(area, &settings, false), (1920, 1080));
        settings.max_video_height = 720;
        assert_eq!(size(area, &settings, false), (1278, 720));
        assert_eq!(size(area, &settings, true), (800, 450));
        assert_eq!(size(Area { x: 0, y: 0, w: 301, h: 201 }, &settings, true), (301, 201));
    }

    #[test]
    fn frames_become_a_gif_and_a_movie_that_can_restart() {
        let folder = tempfile::tempdir().unwrap();
        for is_gif in [true, false] {
            let (sender, receiver) = sync_channel(20);
            let shot = |v: u8| Shot { rgba: [v, 80, 160, 255].repeat(40 * 30), width: 40, height: 30, scale: 1.0 };
            sender.send(Step::Frame(shot(1), 0.0)).unwrap();
            sender.send(Step::Again).unwrap();
            for i in 0..5 {
                sender.send(Step::Frame(shot(200 + i), i as f64 / 10.0)).unwrap();
            }
            sender.send(Step::End(0.5)).unwrap();
            drop(sender);
            let path = folder.path().join(if is_gif { "a.gif" } else { "a.mp4" });
            let (path, poster) = write(receiver, path, (40, 30), &Settings::default(), is_gif).unwrap();
            assert_eq!(poster.rgba[0], 200);
            let bytes = std::fs::read(&path).unwrap();
            if is_gif {
                assert_eq!((&bytes[..6], bytes.last()), (&b"GIF89a"[..], Some(&0x3B)));
            } else {
                assert!((crate::movie::Movie::open(&path).unwrap().duration - 0.5).abs() < 0.15);
            }
        }
    }
}
