//! The window that trims a recording. Its pictures are decoded here, so it
//! needs no video player of the system's.

use crate::app::{lock, state, tell};
use crate::movie::{Movie, even};
use crate::store::Item;
use crate::strings::filled;
use crate::windows;
use serde_json::{Value, json};
use std::sync::{Arc, Mutex};
use tauri::{AppHandle, WebviewWindow};

pub struct Trimming {
    item: Item,
    movie: Movie,
}

pub fn open(app: &AppHandle, item: &Item) -> Result<(), String> {
    if item.kind != crate::names::Kind::Recording {
        return crate::card::preview(app, item);
    }
    let failed = |e: String| filled("error.recordingNotTrimmable", &[("error", &e)]);
    let movie = Movie::open(&state(app).store.file(item)).map_err(failed)?;
    let label = format!("trim-{}", item.id);
    lock(&state(app).trims).insert(label.clone(), Arc::new(Mutex::new(Trimming { item: item.clone(), movie })));
    windows::ordinary(app, &label, "trim.html", &item.name, (820.0, 600.0), true)?;
    Ok(())
}

fn trimming(app: &AppHandle, label: &str) -> Result<Arc<Mutex<Trimming>>, String> {
    lock(&state(app).trims).get(label).cloned().ok_or_else(|| "this window is closed".into())
}

#[tauri::command]
pub async fn trim_state(app: AppHandle, window: WebviewWindow) -> Result<Value, String> {
    let trimming = trimming(&app, window.label())?;
    let t = lock(&trimming);
    let size = std::fs::metadata(&t.movie.path).map(|m| m.len()).unwrap_or(0);
    Ok(json!({ "label": window.label(), "width": t.movie.width, "height": t.movie.height, "duration": t.movie.duration, "size": size, "name": t.item.name }))
}

/// One picture of the movie, no larger than `side`.
pub fn picture(app: &AppHandle, label: &str, time: f64, side: u32) -> Option<Vec<u8>> {
    let trimming = trimming(app, label).ok()?;
    let shot = lock(&trimming).movie.frame(time).ok()?;
    let fit = (side as f64 / shot.width.max(shot.height) as f64).min(1.0);
    let sized = |v: u32| ((v as f64 * fit).round() as u32).max(1);
    Some(shot.sized(sized(shot.width), sized(shot.height)).bmp())
}

/// Writes the chosen part over the recording, or beside it as a new file.
#[tauri::command]
pub async fn trim_save(app: AppHandle, window: WebviewWindow, start: f64, end: f64, width: u32, height: u32, quality: f64, elsewhere: bool) -> Result<bool, String> {
    let label = window.label().to_string();
    let trimming = trimming(&app, &label)?;
    let failed = |e: String| filled("error.trimNotWritten", &[("error", &e)]);
    let made = {
        let mut t = lock(&trimming);
        let end = end.min(t.movie.duration);
        let whole = start <= 0.0 && end >= t.movie.duration - 0.01 && (width, height) == (t.movie.width, t.movie.height) && quality >= 1.0;
        if whole {
            None
        } else {
            let path = state(&app).outbox.join(format!("{label}.mp4"));
            let (width, height) = (even(width.clamp(16, 7680)), even(height.clamp(16, 7680)));
            let handle = app.clone();
            let seconds = t.movie.export(&path, (start.max(0.0), end), (width, height), quality.clamp(0.05, 1.0), |part| tell(&handle, "trim", (part * 100.0) as u32)).map_err(failed)?;
            Some((path, seconds))
        }
    };
    let item = lock(&trimming).item.clone();
    if elsewhere {
        let mut shown = item.clone();
        shown.name = format!("{} (2)", item.name);
        if let Some((path, seconds)) = made {
            let poster = Movie::open(&path).and_then(|mut movie| movie.frame(0.0)).map_err(failed)?;
            shown = state(&app).store.add_recording(&path, &poster, item.kind, shown.name, seconds)?;
        } else {
            shown = item;
        }
        return Ok(crate::files::save_as(&app, &shown)?.is_some());
    }
    if let Some((path, seconds)) = made {
        let poster = Movie::open(&path).and_then(|mut movie| movie.frame(0.0)).map_err(failed)?;
        state(&app).store.replace_recording(&item, &path, &poster, seconds)?;
        tell(&app, "item", &item.id);
    }
    close(&app, &label);
    crate::app::run(&app, move |app| crate::card::open(app, &item.id));
    Ok(true)
}

pub fn close(app: &AppHandle, label: &str) {
    lock(&state(app).trims).remove(label);
    windows::close(app, label);
}
