//! The `nbs:` addresses the pages take their pictures from.

use crate::app::{lock, state};
use crate::shot::Shot;
use tauri::AppHandle;
use tauri::http::{Response, StatusCode, header};

const SWATCH: u32 = 96;

/// The bytes and their kind for a path such as `item/<id>` or `frozen/0`.
fn bytes(app: &AppHandle, path: &str) -> Option<(Vec<u8>, &'static str)> {
    let mut parts = path.trim_matches('/').split('/');
    let (kind, name) = (parts.next()?, parts.next().unwrap_or(""));
    let app_state = state(app);
    let store = &app_state.store;
    let png = |bytes| Some((bytes, "image/png"));
    let bmp = |bytes| Some((bytes, "image/bmp"));
    match kind {
        "frozen" => bmp(lock(&app_state.frozen).as_ref()?.displays.get(name.parse::<usize>().ok()?)?.1.bmp()),
        "item" => {
            let item = store.item(name)?;
            Some((std::fs::read(store.file(&item)).ok()?, if item.ending == "gif" { "image/gif" } else { "image/png" }))
        }
        "thumbnail" => png(std::fs::read(store.thumbnail(&store.item(name)?.id)).ok()?),
        "gradient" => {
            let mut pixels = vec![0; (SWATCH * SWATCH * 4) as usize];
            nbs_core::render::gradient_swatch(name.parse().ok()?, SWATCH, &mut pixels);
            png(Shot::from_premultiplied(pixels, SWATCH, SWATCH, 1.0).png().ok()?)
        }
        "blurred" => png(crate::editor::blurred_swatch(app, name, parts.next()?)?),
        "wallpaper" => png(crate::desktop::wallpaper(app)?.fitted(200).png().ok()?),
        "scrolling" => bmp(crate::scrolling::preview(app)?),
        "frame" => bmp(crate::trim::picture(app, name, parts.next()?.parse().ok()?, parts.next()?.parse().ok()?)?),
        "font" => Some((nbs_core::render::default_font_data().to_vec(), "font/ttf")),
        _ => None,
    }
}

pub fn answer(app: &AppHandle, path: &str) -> Response<Vec<u8>> {
    let (status, body, kind) = match bytes(app, path) {
        Some((body, kind)) => (StatusCode::OK, body, kind),
        None => (StatusCode::NOT_FOUND, vec![], "text/plain"),
    };
    Response::builder()
        .status(status)
        .header(header::CONTENT_TYPE, kind)
        .header(header::CACHE_CONTROL, "no-store")
        .header(header::ACCESS_CONTROL_ALLOW_ORIGIN, "*")
        .body(body)
        .expect("these headers are valid")
}
