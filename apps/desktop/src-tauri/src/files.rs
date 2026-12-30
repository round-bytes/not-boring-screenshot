//! What leaves the app: saved files, the clipboard, drags and links.

use crate::app::{lock, state};
use crate::names::{self, Kind, Moment, Source};
use crate::shot::Shot;
use crate::store::Item;
use crate::strings::filled;
use std::path::{Path, PathBuf};
use tauri::{AppHandle, WebviewWindow};
use tauri_plugin_dialog::DialogExt;
use tauri_plugin_opener::OpenerExt;
use time::OffsetDateTime;

/// The next name the user's template gives.
pub fn next_name(app: &AppHandle, kind: Kind, source: &Source) -> String {
    let settings = state(app).settings();
    let date = date(&settings);
    let moment = Moment { date, kind, counter: settings.name_counter, source, removes_illegal: settings.removes_illegal_characters };
    let name = names::name(&settings.name_template, &moment);
    if settings.name_template.contains("{counter}") {
        state(app).change(app, |s| s.name_counter += 1);
    }
    name
}

/// Now, in the time zone names are to use.
pub fn date(settings: &crate::settings::Settings) -> OffsetDateTime {
    let now = OffsetDateTime::now_utc();
    if settings.uses_utc_in_names { now } else { local(now) }
}

fn local(now: OffsetDateTime) -> OffsetDateTime {
    now.to_offset(*crate::LOCAL_OFFSET)
}

/// `item` as the file the user wants: its bytes and its ending.
fn exported(app: &AppHandle, item: &Item) -> Result<(Vec<u8>, String), String> {
    let store = &state(app).store;
    let format = state(app).settings().file_format;
    if item.kind.is_recording() || format == "png" {
        return Ok((std::fs::read(store.file(item)).map_err(|e| e.to_string())?, item.ending.clone()));
    }
    Ok((store.picture(item)?.encoded(&format)?, format))
}

fn export_name(app: &AppHandle, item: &Item) -> String {
    let suffixed = item.scale >= 2.0 && !item.kind.is_recording() && state(app).settings().retina_suffix;
    if suffixed { format!("{}@2x", item.name) } else { item.name.clone() }
}

pub fn write_to(app: &AppHandle, item: &Item, folder: &Path) -> Result<PathBuf, String> {
    let (bytes, ending) = exported(app, item)?;
    let refused = || filled("error.exportLocationMissing", &[("folder", &folder.display().to_string())]);
    std::fs::create_dir_all(folder).map_err(|_| refused())?;
    let path = names::free_path(folder, &export_name(app, item), &ending);
    std::fs::write(&path, bytes).map_err(|_| refused())?;
    Ok(path)
}

/// Into the export folder.
pub fn save(app: &AppHandle, item: &Item) -> Result<PathBuf, String> {
    let app_state = state(app);
    write_to(app, item, &app_state.settings().export_folder(&app_state.pictures))
}

/// Where the user says; None when they change their mind.
pub fn save_as(app: &AppHandle, item: &Item) -> Result<Option<PathBuf>, String> {
    let (bytes, ending) = exported(app, item)?;
    let app_state = state(app);
    let chosen = app
        .dialog()
        .file()
        .set_directory(app_state.settings().export_folder(&app_state.pictures))
        .set_file_name(format!("{}.{ending}", export_name(app, item)))
        .add_filter(ending.to_uppercase(), &[ending.as_str()])
        .blocking_save_file();
    let Some(path) = chosen.and_then(|path| path.into_path().ok()) else { return Ok(None) };
    let chosen_ending = path.extension().and_then(|e| e.to_str()).unwrap_or("").to_lowercase();
    // Another ending typed by the user is another format.
    let bytes = match chosen_ending.as_str() {
        "png" | "jpg" | "jpeg" | "webp" if !item.kind.is_recording() && chosen_ending != ending => app_state.store.picture(item)?.encoded(&chosen_ending)?,
        _ => bytes,
    };
    std::fs::write(&path, bytes).map_err(|e| e.to_string())?;
    Ok(Some(path))
}

/// A copy with its proper name, for other apps to take.
pub fn outgoing(app: &AppHandle, item: &Item) -> Result<PathBuf, String> {
    let folder = state(app).outbox.join(&item.id);
    std::fs::remove_dir_all(&folder).ok();
    write_to(app, item, &folder)
}

fn with_clipboard(app: &AppHandle, use_it: impl FnOnce(&mut arboard::Clipboard) -> Result<(), arboard::Error>) -> Result<(), String> {
    let app_state = state(app);
    let mut held = lock(&app_state.clipboard);
    // Kept open: on Linux what was copied goes with the clipboard that has it.
    if held.is_none() {
        *held = Some(arboard::Clipboard::new().map_err(|e| e.to_string())?);
    }
    use_it(held.as_mut().expect("just opened")).map_err(|e| e.to_string())
}

pub fn copy_text(app: &AppHandle, text: &str) -> Result<(), String> {
    with_clipboard(app, |clipboard| clipboard.set_text(text))
}

pub fn copy_picture(app: &AppHandle, shot: Shot) -> Result<(), String> {
    let image = arboard::ImageData { width: shot.width as usize, height: shot.height as usize, bytes: shot.rgba.into() };
    with_clipboard(app, |clipboard| clipboard.set_image(image))
}

pub fn copy(app: &AppHandle, item: &Item) -> Result<(), String> {
    if item.kind.is_recording() || state(app).settings().clipboard_mode == "fileOnly" {
        let file = outgoing(app, item)?;
        return with_clipboard(app, |clipboard| clipboard.set().file_list(&[file]));
    }
    copy_picture(app, state(app).store.picture(item)?)
}

/// The picture on the clipboard, if there is one.
pub fn pasted(app: &AppHandle) -> Option<Shot> {
    let mut found = None;
    with_clipboard(app, |clipboard| {
        found = Some(clipboard.get_image()?);
        Ok(())
    })
    .ok()?;
    let image = found?;
    Some(Shot { width: image.width as u32, height: image.height as u32, rgba: image.bytes.into_owned(), scale: 1.0 })
}

/// Starts dragging `item`'s file out of `window`; `dropped` runs when
/// another app took it.
pub fn drag(app: &AppHandle, window: WebviewWindow, item: &Item, dropped: impl Fn(&AppHandle) + Send + 'static) -> Result<(), String> {
    let file = outgoing(app, item)?;
    let small = std::fs::read(state(app).store.thumbnail(&item.id)).ok().and_then(|bytes| Shot::decode(&bytes).ok());
    let icon = small.and_then(|shot| shot.fitted(160).png().ok()).unwrap_or_default();
    let (handle, target) = (app.clone(), window.clone());
    window
        .run_on_main_thread(move || {
            #[cfg(target_os = "linux")]
            let Ok(target) = target.gtk_window() else { return };
            let done = move |result, _| {
                if matches!(result, drag::DragResult::Dropped) {
                    dropped(&handle);
                }
            };
            let items = drag::DragItem::Files(vec![file]);
            if let Err(error) = drag::start_drag(&target, items, drag::Image::Raw(icon), done, drag::Options::default()) {
                eprintln!("the drag did not start: {error}");
            }
        })
        .map_err(|e| e.to_string())
}

/// Opens a web address in the browser; anything else is left alone.
pub fn open_link(app: &AppHandle, link: &str) {
    if link.starts_with("https://") || link.starts_with("http://") {
        app.opener().open_url(link, None::<&str>).ok();
    }
}

pub fn show_in_folder(app: &AppHandle, path: &Path) {
    app.opener().reveal_item_in_dir(path).ok();
}
