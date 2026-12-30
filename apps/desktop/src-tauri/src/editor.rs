//! The annotation editor's windows. The core holds each document and draws
//! it; the page shows the pixels and sends what the user does.

use crate::app::{App, lock, run, state, tell};
use crate::names::{Kind, Source};
use crate::shot::Shot;
use crate::store::Item;
use crate::strings::text;
use crate::windows;
use nbs_core::editor::{CropAspect, CursorKind, EditorEvent, EditorSession, Modifiers, RedactionStyle, ShapeKind, Tool};
use nbs_core::render::{FontFallback, RenderOptions, Viewport};
use nbs_core::stage::{Background, Tone};
use nbs_core::{Color, Point, Rect, Style};
use serde::Deserialize;
use serde_json::{Value, json};
use std::sync::{Arc, Mutex};
use tauri::ipc::Response;
use tauri::{AppHandle, Manager, WebviewWindow};

pub struct Editing {
    session: EditorSession,
    item: String,
    scale: f32,
    /// The document as it was opened or last kept.
    kept: String,
}

const TOOLS: [(Tool, &str); 13] = [
    (Tool::Select, "select"),
    (Tool::Arrow, "arrow"),
    (Tool::Line, "line"),
    (Tool::Rectangle, "rectangle"),
    (Tool::FilledRectangle, "filledRectangle"),
    (Tool::Ellipse, "ellipse"),
    (Tool::Pencil, "pencil"),
    (Tool::Highlighter, "highlighter"),
    (Tool::Text, "text"),
    (Tool::Counter, "counter"),
    (Tool::Redaction, "redaction"),
    (Tool::Spotlight, "spotlight"),
    (Tool::Crop, "crop"),
];

const REDACTIONS: [(RedactionStyle, &str); 4] = [
    (RedactionStyle::Pixelate, "pixelate"),
    (RedactionStyle::SecureBlur, "secureBlur"),
    (RedactionStyle::Blur, "blur"),
    (RedactionStyle::BlackOut, "blackOut"),
];

fn name_of<T: PartialEq + Copy>(table: &[(T, &'static str)], value: T) -> &'static str {
    table.iter().find(|(v, _)| *v == value).map_or("", |(_, name)| name)
}

fn named<T: Copy>(table: &[(T, &'static str)], name: &str) -> Option<T> {
    table.iter().find(|(_, n)| *n == name).map(|(v, _)| *v)
}

/// What the page asks for. Points and rectangles are in the capture's pixels.
#[derive(Debug, Deserialize)]
#[serde(tag = "op", rename_all = "camelCase", rename_all_fields = "camelCase")]
pub enum Op {
    /// Only the state.
    Look,
    Down { x: f32, y: f32, mods: Mods, zoom: f32, clicks: u32 },
    Drag { x: f32, y: f32, mods: Mods, zoom: f32 },
    Up { x: f32, y: f32, mods: Mods, zoom: f32 },
    Tool { tool: String },
    Style { style: Value },
    StepSize { up: bool },
    Redaction { style: String },
    SpotlightForm { form: Value },
    SpotlightStrength { strength: f32 },
    DrawsOver { on: bool },
    CounterNumber { number: u32 },
    CommitText { id: Option<u64>, x: f32, y: f32, text: String },
    ClearSelection,
    Delete,
    Duplicate,
    Nudge { dx: f32, dy: f32 },
    Copy,
    Paste { json: String },
    Undo,
    Redo,
    ApplyCrop,
    CancelCrop,
    CropAspect { aspect: String, w: u32, h: u32 },
    CropSize { w: u32, h: u32 },
    Snapping { on: bool },
    Revert,
    Rotate,
    Flip { vertical: bool },
    OutputScale { scale: f32 },
    CanvasFill { color: Color },
    Background { background: Option<Value> },
    BeginAdjust,
    Adjust { background: Value },
    EndAdjust,
}

#[derive(Clone, Copy, Debug, Default, Deserialize)]
#[serde(default)]
pub struct Mods {
    shift: bool,
    alt: bool,
    ctrl: bool,
}

impl From<Mods> for Modifiers {
    fn from(m: Mods) -> Modifiers {
        Modifiers { shift: m.shift, option: m.alt, command: m.ctrl }
    }
}

impl Editing {
    fn new(shot: &Shot, item: String, document: Option<&str>, held: impl Fn(&str) -> Option<Shot>) -> Result<Editing, String> {
        let failed = |e: nbs_core::editor::EditorError| crate::strings::filled("error.captureNotEditable", &[("error", &format!("{e:?}"))]);
        let mut session = EditorSession::new(shot.premultiplied(), shot.width, shot.height, shot.scale, FontFallback::System).map_err(failed)?;
        if let Some(document) = document {
            session.load_document(document).map_err(failed)?;
            for id in session.missing_images() {
                if let Some(image) = held(&id) {
                    session.set_image_pixels(id, image.premultiplied(), image.width, image.height).map_err(failed)?;
                }
            }
            if let Some(nbs_core::stage::Fill::Image { id }) = session.stage().background.map(|b| b.fill)
                && let Some(image) = held(&id)
            {
                session.set_background_image(id, image.premultiplied(), image.width, image.height).map_err(failed)?;
            }
        }
        let kept = session.document_json();
        Ok(Editing { session, item, scale: shot.scale, kept })
    }

    fn apply(&mut self, op: Op) -> (EditorEvent, Option<String>) {
        let s = &mut self.session;
        let mut copied = None;
        let nothing = EditorEvent::None;
        let background = |value: &Value| Background::from_json(&value.to_string());
        let event = match op {
            Op::Look => nothing,
            Op::Down { x, y, mods, zoom, clicks } => s.pointer_down(Point::new(x, y), mods.into(), zoom, clicks),
            Op::Drag { x, y, mods, zoom } => s.pointer_drag(Point::new(x, y), mods.into(), zoom),
            Op::Up { x, y, mods, zoom } => s.pointer_up(Point::new(x, y), mods.into(), zoom),
            Op::Tool { tool } => named(&TOOLS, &tool).map_or(nothing, |tool| s.set_tool(tool)),
            Op::Style { style } => serde_json::from_value::<Style>(style).map_or(nothing, |style| s.set_style(style)),
            Op::StepSize { up } => s.step_tool_size(up),
            Op::Redaction { style } => named(&REDACTIONS, &style).map_or(nothing, |style| s.set_redaction_style(style)),
            Op::SpotlightForm { form } => serde_json::from_value(form).map_or(nothing, |form| s.set_spotlight_form(form)),
            Op::SpotlightStrength { strength } => s.set_spotlight_strength(strength),
            Op::DrawsOver { on } => {
                s.set_draws_over(on);
                nothing
            }
            Op::CounterNumber { number } => {
                s.set_next_counter_number(number);
                nothing
            }
            Op::CommitText { id, x, y, text } => s.commit_text(id, Point::new(x, y), text),
            Op::ClearSelection => s.clear_selection(),
            Op::Delete => s.delete_selection(),
            Op::Duplicate => s.duplicate_selection(),
            Op::Nudge { dx, dy } => s.nudge_selection(dx, dy),
            Op::Copy => {
                copied = s.copy_selection();
                nothing
            }
            Op::Paste { json } => s.paste(&json),
            Op::Undo => s.undo(),
            Op::Redo => s.redo(),
            Op::ApplyCrop => s.apply_crop(),
            Op::CancelCrop => s.cancel_crop(),
            Op::CropAspect { aspect, w, h } => s.set_crop_aspect(match aspect.as_str() {
                "original" => CropAspect::Original,
                "ratio" => CropAspect::Ratio { w, h },
                _ => CropAspect::Freeform,
            }),
            Op::CropSize { w, h } => s.set_crop_size(w, h),
            Op::Snapping { on } => {
                s.set_crop_snapping(on);
                nothing
            }
            Op::Revert => s.revert_to_original(),
            Op::Rotate => s.rotate_left(),
            Op::Flip { vertical } => s.flip(vertical),
            Op::OutputScale { scale } => s.set_output_scale(scale),
            Op::CanvasFill { color } => s.set_canvas_fill(color),
            Op::Background { background: None } => s.set_background(None),
            Op::Background { background: Some(value) } => background(&value).map_or(nothing, |b| s.set_background(Some(b))),
            Op::BeginAdjust => {
                s.begin_background_adjust();
                nothing
            }
            Op::Adjust { background: value } => background(&value).map_or(nothing, |b| s.adjust_background(b)),
            Op::EndAdjust => {
                s.end_background_adjust();
                nothing
            }
        };
        (event, copied)
    }

    fn state(&self) -> Value {
        let s = &self.session;
        let stage = s.stage();
        let options_tool = s.options_tool().map(|tool| name_of(&TOOLS, tool));
        let (w, h) = s.final_size();
        let (aspect, ratio) = match s.crop_aspect() {
            CropAspect::Freeform => ("freeform", (0, 0)),
            CropAspect::Original => ("original", (0, 0)),
            CropAspect::Ratio { w, h } => ("ratio", (w, h)),
        };
        json!({
            "tool": name_of(&TOOLS, s.tool()),
            "optionsTool": options_tool,
            "style": s.style(),
            "redaction": name_of(&REDACTIONS, s.redaction_style()),
            "spotlightForm": s.spotlight_form(),
            "spotlightStrength": s.spotlight_strength(),
            "drawsOver": s.draws_over(),
            "counterNumber": s.next_counter_number(),
            "selected": s.selection().is_some(),
            "selectedText": s.selected_shape_kind() == Some(ShapeKind::Text),
            "editingText": s.editing_text(),
            "canUndo": s.can_undo(),
            "canRedo": s.can_redo(),
            "changed": s.document_json() != self.kept,
            "crop": s.crop_draft(),
            "cropAspect": { "aspect": aspect, "w": ratio.0, "h": ratio.1 },
            "snapping": s.crop_snapping(),
            "canRevert": s.is_modified_from_original(),
            "outputScale": stage.output_scale,
            "canvasFill": stage.canvas_fill,
            "background": stage.background,
            "finalSize": [w, h],
            "frame": s.frame_rect(),
            "stage": s.stage_rect(),
            "stageRevision": s.stage_revision(),
            "masks": s.base_mask_rects(),
            "scale": self.scale,
        })
    }
}

/// The picture with everything on it.
pub fn flattened(session: &mut EditorSession, scale: f32) -> Result<Shot, String> {
    let (width, height) = session.final_size();
    let mut pixels = vec![0; width as usize * height as usize * 4];
    session.render_final(&mut pixels).map_err(|e| crate::strings::filled("error.annotatedNotWritten", &[("error", &format!("{e:?}"))]))?;
    Ok(Shot::from_premultiplied(pixels, width, height, scale))
}

pub fn open(app: &AppHandle, item: &Item) -> Result<(), String> {
    let label = format!("editor-{}", item.id);
    if app.get_webview_window(&label).is_none() {
        let app_state = state(app);
        let bytes = std::fs::read(app_state.store.original(item)).map_err(|_| text("error.captureFileUnreadable"))?;
        let mut shot = Shot::decode(&bytes)?;
        shot.scale = item.scale;
        let document = app_state.store.document(&item.id);
        let mut editing = Editing::new(&shot, item.id.clone(), document.as_deref(), |id| app_state.store.held_image(&item.id, id))?;
        let settings = app_state.settings();
        let s = &mut editing.session;
        s.set_render_options(RenderOptions { object_shadow: settings.shadow_on_objects, smooth_pencil: settings.smooth_drawing });
        s.set_inverse_arrows(settings.inverse_arrow_direction);
        s.set_auto_expand(settings.canvas_auto_expand);
        s.set_tool(Tool::Arrow);
        if let Ok(style) = serde_json::from_value::<Style>(settings.editor_style.clone()) {
            s.set_style(style);
        }
        lock(&app_state.editors).insert(label.clone(), Arc::new(Mutex::new(editing)));
    }
    let title = if item.name.is_empty() { text("editor.annotate") } else { item.name.clone() };
    let (screen, scale) = windows::active_screen(app);
    let size = (1100f64.min(screen.w / scale * 0.85), 720f64.min(screen.h / scale * 0.85));
    let window = windows::ordinary(app, &label, "editor.html", &title, size, true)?;
    window.set_always_on_top(state(app).settings().editor_always_on_top).ok();
    Ok(())
}

/// Brings a picture from elsewhere into the history and opens it.
pub fn open_picture(app: &AppHandle, shot: &Shot, name: Option<String>) -> Result<(), String> {
    let name = name.unwrap_or_else(|| crate::files::next_name(app, Kind::Imported, &Source::default()));
    let item = state(app).store.add_picture(shot, Kind::Imported, name, Source::default())?;
    open(app, &item)
}

fn editing(app: &App, label: &str) -> Result<Arc<Mutex<Editing>>, String> {
    lock(&app.editors).get(label).cloned().ok_or_else(|| "this editor is closed".into())
}

#[tauri::command]
pub async fn editor_do(app: AppHandle, window: WebviewWindow, op: Op) -> Result<Value, String> {
    let is_style = matches!(op, Op::Style { .. } | Op::StepSize { .. });
    let editing = editing(&state(&app), window.label())?;
    let mut editing = lock(&editing);
    let (event, copied) = editing.apply(op);
    if is_style {
        let style = serde_json::to_value(editing.session.style()).unwrap_or_default();
        state(&app).change(&app, |s| s.editor_style = style);
    }
    let text_edit = match &event {
        EditorEvent::BeginTextEdit(request) => json!({
            "id": request.id, "x": request.origin.x, "y": request.origin.y, "text": request.text,
            "style": request.style, "wrap": request.wrap_width,
        }),
        _ => Value::Null,
    };
    Ok(json!({ "changed": event != EditorEvent::None, "state": editing.state(), "textEdit": text_edit, "copied": copied }))
}

#[tauri::command]
pub fn editor_cursor(app: AppHandle, window: WebviewWindow, x: f32, y: f32, zoom: f32) -> Result<&'static str, String> {
    let editing = editing(&state(&app), window.label())?;
    let kind = lock(&editing).session.cursor_at(Point::new(x, y), zoom);
    Ok(match kind {
        CursorKind::Arrow => "default",
        CursorKind::Crosshair => "crosshair",
        CursorKind::Move => "move",
        CursorKind::ResizeNwse => "nwse-resize",
        CursorKind::ResizeNesw => "nesw-resize",
        CursorKind::ResizeEw => "ew-resize",
        CursorKind::ResizeNs => "ns-resize",
        CursorKind::Text => "text",
    })
}

/// Width and height as two 32-bit numbers, then straight RGBA.
fn bitmap(mut pixels: Vec<u8>, width: u32, height: u32) -> Response {
    crate::shot::straighten(&mut pixels);
    let mut bytes = Vec::with_capacity(8 + pixels.len());
    bytes.extend_from_slice(&width.to_le_bytes());
    bytes.extend_from_slice(&height.to_le_bytes());
    bytes.append(&mut pixels);
    Response::new(bytes)
}

/// What lies under the annotations: the capture, or the stage it is on.
#[tauri::command]
pub async fn editor_stage(app: AppHandle, window: WebviewWindow) -> Result<Response, String> {
    let editing = editing(&state(&app), window.label())?;
    let mut editing = lock(&editing);
    let (w, h) = editing.session.stage_size();
    let mut pixels = vec![0; w as usize * h as usize * 4];
    editing.session.render_stage(&mut pixels).map_err(|e| format!("{e:?}"))?;
    Ok(bitmap(pixels, w, h))
}

/// The annotations and handles over the part of the picture in view.
#[tauri::command]
pub async fn editor_overlay(app: AppHandle, window: WebviewWindow, source: Rect, width: u32, height: u32, density: f32) -> Result<Response, String> {
    const MOST: u32 = 8192;
    if width == 0 || height == 0 || width > MOST || height > MOST {
        return Err("the view is empty or too large".into());
    }
    let editing = editing(&state(&app), window.label())?;
    let mut editing = lock(&editing);
    editing.session.set_chrome_scale(density);
    let mut pixels = vec![0; width as usize * height as usize * 4];
    let viewport = Viewport { source, out_width: width, out_height: height };
    editing.session.render_overlay(&viewport, &mut pixels).map_err(|e| format!("{e:?}"))?;
    Ok(bitmap(pixels, width, height))
}

/// The Blurred background's swatch, as a PNG.
pub fn blurred_swatch(app: &AppHandle, label: &str, tone: &str) -> Option<Vec<u8>> {
    const SIDE: u32 = 105;
    let tone = match tone {
        "light" => Tone::Light,
        "mid" => Tone::Mid,
        _ => Tone::Dark,
    };
    let editing = editing(&state(app), label).ok()?;
    let mut pixels = vec![0; (SIDE * SIDE * 4) as usize];
    lock(&editing).session.render_blurred_swatch(tone, SIDE, SIDE, &mut pixels).ok()?;
    Shot::from_premultiplied(pixels, SIDE, SIDE, 1.0).png().ok()
}

fn uuid() -> String {
    let mut b = [0u8; 16];
    getrandom::fill(&mut b).ok();
    (b[6], b[8]) = (b[6] & 0x0F | 0x40, b[8] & 0x3F | 0x80);
    let hex: String = b.iter().map(|b| format!("{b:02x}")).collect();
    format!("{}-{}-{}-{}-{}", &hex[..8], &hex[8..12], &hex[12..16], &hex[16..20], &hex[20..])
}

fn chosen_picture(app: &AppHandle) -> Option<(Shot, String)> {
    use tauri_plugin_dialog::DialogExt;
    let path = app.dialog().file().add_filter("PNG, JPEG, WebP", &["png", "jpg", "jpeg", "webp"]).blocking_pick_file()?.into_path().ok()?;
    let name = path.file_stem().map(|s| s.to_string_lossy().into_owned()).unwrap_or_default();
    match std::fs::read(&path).map_err(|e| e.to_string()).and_then(|bytes| Shot::decode(&bytes)) {
        Ok(shot) => Some((shot, name)),
        Err(_) => {
            crate::notice::error(app, &crate::strings::filled("error.imageUnreadable", &[("name", &name)]));
            None
        }
    }
}

pub fn open_file(app: &AppHandle) -> Result<(), String> {
    match chosen_picture(app) {
        Some((shot, name)) => open_picture(app, &shot, crate::names::file_name(&name)),
        None => Ok(()),
    }
}

pub fn pin_file(app: &AppHandle) -> Result<(), String> {
    let Some((shot, name)) = chosen_picture(app) else { return Ok(()) };
    let item = state(app).store.add_picture(&shot, Kind::Imported, crate::names::file_name(&name).unwrap_or_default(), Source::default())?;
    crate::pin::open(app, &item.id)
}

/// Adds a picture from a file ("object"), the clipboard ("paste") or the
/// history (its id) to the canvas, or makes a file the background.
#[tauri::command]
pub async fn editor_add(app: AppHandle, window: WebviewWindow, from: String) -> Result<bool, String> {
    let shot = match from.as_str() {
        "object" | "background" => chosen_picture(&app).map(|(shot, _)| shot),
        "wallpaper" => crate::desktop::wallpaper(&app),
        "paste" => crate::files::pasted(&app),
        id => {
            let store = &state(&app).store;
            store.item(id).and_then(|item| store.picture(&item).ok())
        }
    };
    let Some(shot) = shot else { return Ok(false) };
    let editing = editing(&state(&app), window.label())?;
    let mut editing = lock(&editing);
    let s = &mut editing.session;
    let id = uuid();
    if from == "background" || from == "wallpaper" {
        let shot = shot.fitted(4096);
        s.set_background_image(id.clone(), shot.premultiplied(), shot.width, shot.height).map_err(|_| text("error.cannotAddBackgrounds"))?;
        let mut background = s.stage().background.unwrap_or_default();
        background.fill = nbs_core::stage::Fill::Image { id };
        s.set_background(Some(background));
    } else {
        s.add_image(id, shot.premultiplied(), shot.width, shot.height, shot.scale).map_err(|_| text("error.noRoomBesideCanvas"))?;
    }
    Ok(true)
}

/// Writes the annotations into the history.
fn keep(app: &AppHandle, label: &str) -> Result<Item, String> {
    let app_state = state(app);
    let editing = editing(&app_state, label)?;
    let mut editing = lock(&editing);
    let mut item = app_state.store.item(&editing.item).ok_or_else(|| text("error.historyGone"))?;
    let document = editing.session.document_json();
    if document != editing.kept {
        let scale = editing.scale;
        let picture = flattened(&mut editing.session, scale)?;
        let s = &editing.session;
        let mut images: Vec<(String, Shot)> = vec![];
        let straight = |(w, h, pixels): (u32, u32, &[u8])| Shot::from_premultiplied(pixels.to_vec(), w, h, 1.0);
        for id in s.image_ids() {
            if let Some(pixels) = s.image_pixels(&id) {
                images.push((id.clone(), straight(pixels)));
            }
        }
        if let Some(nbs_core::stage::Fill::Image { id }) = s.stage().background.map(|b| b.fill)
            && let Some(pixels) = s.background_pixels(&id)
        {
            images.push((id.clone(), straight(pixels)));
        }
        app_state.store.annotate(&mut item, &document, &picture, &images)?;
        editing.kept = document;
        tell(app, "item", &item.id);
    }
    Ok(item)
}

/// The buttons that leave the editor: done, copy, save, saveAs, pin, upload,
/// discard.
#[tauri::command]
pub async fn editor_leave(app: AppHandle, window: WebviewWindow, action: String) -> Result<bool, String> {
    let label = window.label().to_string();
    if action == "discard" {
        close(&app, &label);
        return Ok(true);
    }
    let item = keep(&app, &label)?;
    match action.as_str() {
        "copy" => crate::files::copy(&app, &item)?,
        "save" => {
            crate::files::save(&app, &item)?;
        }
        "saveAs" => {
            if crate::files::save_as(&app, &item)?.is_none() {
                return Ok(false);
            }
        }
        "pin" => run(&app, move |app| crate::pin::open(app, &item.id)),
        "upload" => crate::drive::upload(&app, &item.id),
        "done" => {
            close(&app, &label);
            run(&app, move |app| crate::card::open(app, &item.id));
        }
        _ => {}
    }
    Ok(true)
}

/// The annotated picture as a file under the pointer.
#[tauri::command]
pub async fn editor_drag(app: AppHandle, window: WebviewWindow) -> Result<(), String> {
    let item = keep(&app, window.label())?;
    crate::files::drag(&app, window, &item, |_| {})
}

pub fn close(app: &AppHandle, label: &str) {
    lock(&state(app).editors).remove(label);
    windows::close(app, label);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn editing() -> Editing {
        let shot = Shot { rgba: vec![255; 200 * 100 * 4], width: 200, height: 100, scale: 1.0 };
        Editing::new(&shot, "1".into(), None, |_| None).unwrap()
    }

    fn op(json: Value) -> Op {
        serde_json::from_value(json).unwrap()
    }

    #[test]
    fn an_arrow_is_drawn_undone_and_kept() {
        let mut e = editing();
        for json in [
            json!({"op": "tool", "tool": "arrow"}),
            json!({"op": "down", "x": 20, "y": 20, "mods": {}, "zoom": 1, "clicks": 1}),
            json!({"op": "drag", "x": 120, "y": 70, "mods": {"shift": false}, "zoom": 1}),
            json!({"op": "up", "x": 120, "y": 70, "mods": {}, "zoom": 1}),
        ] {
            e.apply(op(json));
        }
        assert_eq!(e.state()["changed"], true);
        let picture = flattened(&mut e.session, 1.0).unwrap();
        assert!(picture.rgba.chunks_exact(4).any(|p| p[0] > 200 && p[1] < 90), "the arrow is red");
        e.apply(op(json!({"op": "undo"})));
        assert_eq!(e.state()["canUndo"], false);
        assert!(flattened(&mut e.session, 1.0).unwrap().rgba.iter().all(|v| *v == 255));
    }

    #[test]
    fn a_background_goes_on_and_the_document_comes_back() {
        let mut e = editing();
        e.apply(op(json!({"op": "background", "background": {"fill": {"type": "gradient", "id": 5}, "padding": 40}})));
        assert_eq!(e.state()["finalSize"], json!([280, 180]));
        let shot = Shot { rgba: vec![255; 200 * 100 * 4], width: 200, height: 100, scale: 1.0 };
        let back = Editing::new(&shot, "1".into(), Some(&e.session.document_json()), |_| None).unwrap();
        assert_eq!(back.state()["background"], e.state()["background"]);
        assert_eq!(back.state()["changed"], false);
    }

    #[test]
    fn every_tool_has_a_name() {
        let mut e = editing();
        for (_, name) in TOOLS {
            e.apply(op(json!({"op": "tool", "tool": name})));
            assert_eq!(e.state()["tool"], name);
        }
        assert_eq!(uuid().len(), 36);
    }
}
