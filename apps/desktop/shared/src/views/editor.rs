//! The annotation editor's bars, lists and keys.

use super::Choice;
use crate::app::state;
use crate::settings::Preset;
use crate::shell::AppHandle;
use crate::strings::{filled, text};
use serde_json::{Value, json};

pub const COLORS: [(&str, &str); 10] = [
    ("000000", "black"), ("F83442", "red"), ("FE8C00", "orange"), ("FCE00C", "yellow"), ("3ED651", "green"),
    ("31CEBF", "teal"), ("007AFF", "blue"), ("8A50FE", "purple"), ("FB3169", "pink"), ("FFFFFF", "white"),
];
const WIDTHS: [u32; 6] = [1, 3, 7, 10, 15, 25];
const FONTS: [u32; 13] = [10, 13, 16, 20, 24, 30, 36, 48, 72, 96, 144, 216, 288];
/// A tool, its icon, the end of its text's key, and its key on the keyboard.
pub const TOOLS: [(&str, &str, &str, &str); 12] = [
    ("select", "move", "move", "v"), ("rectangle", "rectangle", "rectangle", "r"), ("filledRectangle", "filledRectangle", "filledRectangle", "f"), ("ellipse", "ellipse", "ellipse", "e"),
    ("line", "line", "line", "l"), ("arrow", "arrow", "arrow", "a"), ("text", "text", "text", "t"), ("redaction", "redaction", "redaction", "p"), ("spotlight", "spotlight", "spotlight", "h"),
    ("counter", "counter", "counter", "c"), ("pencil", "pencil", "draw", "d"), ("highlighter", "highlighter", "highlighter", "m"),
];
const ARROWS: [(&str, &str); 4] = [("tapered", "editor.arrowStandard"), ("fancy", "editor.arrowFancy"), ("curved", "editor.arrowCurved"), ("double", "editor.arrowDouble")];
const LETTERS: [(&str, &str); 7] = [
    ("plain", "editor.textPlain"), ("rounded", "editor.textRounded"), ("monospaced", "editor.textMonospaced"), ("outlined", "editor.textOutlined"),
    ("boxed", "editor.textBoxed"), ("rounded_boxed", "editor.textRoundedBoxed"), ("monospaced_boxed", "editor.textMonospacedBoxed"),
];
const COUNTERS: [(&str, &str); 4] = [("numbers", "editor.numbers"), ("upper_letters", "editor.capitalLetters"), ("lower_letters", "editor.smallLetters"), ("roman", "editor.romanNumerals")];
const FORMS: [(&str, &str); 3] = [("rounded_rect", "editor.roundedRectangle"), ("rect", "tool.rectangle"), ("ellipse", "tool.ellipse")];
const REDACTIONS: [&str; 4] = ["pixelate", "secureBlur", "blur", "blackOut"];
const CROPS: [(u32, u32); 6] = [(1, 1), (4, 3), (5, 4), (3, 2), (16, 9), (9, 16)];

/// The plain colours of the Background panel; None is transparent.
pub const PLAIN: [Option<&str>; 17] = [
    Some("121212"), Some("FFFFFF"), Some("E23644"), Some("F9861B"), Some("F1A91F"), Some("0A9151"), Some("2388F6"), Some("8A3AF1"), None,
    Some("383838"), Some("EBEBEB"), Some("F9BEB6"), Some("FFC669"), Some("FBDF8F"), Some("9CEABA"), Some("A7D8F5"), Some("D4B7F8"),
];
pub const GRADIENTS: u32 = 20;
pub const TONES: [&str; 3] = ["light", "mid", "dark"];
/// The panel's sliders: name in the document, text, most.
pub const SLIDERS: [(&str, &str, f64); 4] = [("padding", "background.padding", 300.0), ("inset", "background.inset", 100.0), ("shadow", "common.shadow", 1.0), ("corners", "background.corners", 120.0)];
/// Where the picture stands, row by row.
pub const PLACES: [(&str, &str, &str); 9] = [
    ("start", "start", "topLeft"), ("center", "start", "top"), ("end", "start", "topRight"),
    ("start", "center", "left"), ("center", "center", "centre"), ("end", "center", "right"),
    ("start", "end", "bottomLeft"), ("center", "end", "bottom"), ("end", "end", "bottomRight"),
];

pub fn color(hex: &str) -> Value {
    let part = |at: usize| hex.get(at..at + 2).and_then(|v| u8::from_str_radix(v, 16).ok()).unwrap_or(0);
    json!({ "r": part(0), "g": part(2), "b": part(4), "a": 255 })
}

pub fn hex(color: &Value) -> String {
    ["r", "g", "b"].map(|part| format!("{:02X}", color[part].as_u64().unwrap_or(0))).concat()
}

/// The background a capture gets first.
pub fn first_background() -> Value {
    json!({
        "fill": { "type": "gradient", "id": 3 }, "padding": 80, "inset": 0, "auto_balance": false, "shadow": 0.28, "corners": 16,
        "alignment": { "h": "center", "v": "center" }, "ratio": { "type": "auto" },
    })
}

/// The background with `changes` made, starting from the usual one.
pub fn background(state: &Value, changes: Value) -> Value {
    let mut next = first_background();
    for source in [&state["background"], &changes] {
        for (name, value) in source.as_object().into_iter().flatten() {
            next[name] = value.clone();
        }
    }
    json!({ "op": "background", "background": next })
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Zoom {
    Fit,
    To(f64),
    By(f64),
}

/// Something the user types in.
#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Ask {
    CounterStart,
    CropRatio,
    Size,
    PresetName,
}

#[derive(Clone, Debug, PartialEq)]
pub enum Does {
    /// An operation of the drawing, as `editor::Op` reads it.
    Op(Value),
    Zoom(Zoom),
    /// Leaves the editor, or gives the picture away: save, copy, done and so on.
    Leave(&'static str),
    /// Adds a picture: "object", "paste" or an id of the history.
    Add(String),
    Paste,
    Cut,
    Background,
    Close,
    Ask(Ask),
}

/// What an option's button shows.
#[derive(Clone, Debug, PartialEq)]
pub enum Face {
    Icon(&'static str),
    Words(String),
    Dot(Value),
}

#[derive(Clone, Debug, PartialEq)]
pub enum Control {
    /// Colours to choose from; `op` is made for each by `color_op`.
    Colors { hint: String, now: Value, is_fill: bool },
    /// Lines of these widths.
    Widths { hint: String, now: f64, widths: Vec<u32> },
    List { hint: String, face: Face, entries: Vec<Option<Choice<Does>>> },
    /// `field` is sent by `slide_op`.
    Slider { hint: String, value: f64, min: f64, max: f64, field: &'static str },
    Button { hint: String, icon: &'static str, is_on: bool, does: Does },
}

fn op(value: Value) -> Does {
    Does::Op(value)
}

/// The style with one part changed.
pub fn style(state: &Value, name: &str, value: Value) -> Value {
    let mut style = state["style"].clone();
    style[name] = value;
    json!({ "op": "style", "style": style })
}

pub fn slide_op(state: &Value, field: &str, value: f64) -> Value {
    if field == "spotlightStrength" { json!({ "op": field, "strength": value }) } else { style(state, field, json!(value)) }
}

/// What a colour of the palette is called.
pub fn color_name(value: &Value) -> Option<String> {
    let (_, name) = COLORS.iter().find(|(known, _)| hex(value).eq_ignore_ascii_case(known))?;
    Some(text(&format!("color.{name}")))
}

pub fn color_op(state: &Value, is_fill: bool, color: Value) -> Value {
    if is_fill { json!({ "op": "canvasFill", "color": color }) } else { style(state, "color", color) }
}

fn choices(state: &Value, list: &[(&str, &str)], name: &str) -> Vec<Option<Choice<Does>>> {
    list.iter().map(|(value, key)| Some(Choice::new(text(key), state["style"][name] == *value, op(style(state, name, json!(value)))))).collect()
}

/// The options of the tool in use, or of what is selected.
pub fn options(state: &Value) -> Vec<Control> {
    let tool = state["optionsTool"].as_str().or(state["tool"].as_str()).unwrap_or("");
    let own = &state["style"];
    let colors = || Control::Colors { hint: text("common.color"), now: own["color"].clone(), is_fill: false };
    let widths = || Control::Widths { hint: text("editor.strokeWidth"), now: own["stroke_width"].as_f64().unwrap_or(0.0), widths: WIDTHS.to_vec() };
    let list = |hint: &str, face, entries| Control::List { hint: text(hint), face, entries };
    match tool {
        "rectangle" | "ellipse" | "line" => vec![colors(), widths()],
        "filledRectangle" => vec![colors()],
        "arrow" => vec![colors(), widths(), list("editor.arrowStyle", Face::Icon("arrow"), choices(state, &ARROWS, "arrow_style"))],
        "pencil" | "highlighter" => {
            let on = state["drawsOver"] == true;
            let hint = text(if on { "editor.lockClosedHint" } else { "editor.lockOpenHint" });
            vec![colors(), widths(), Control::Button { hint, icon: if on { "locked" } else { "unlocked" }, is_on: on, does: op(json!({ "op": "drawsOver", "on": !on })) }]
        }
        "text" => {
            let now = own["font_size"].as_f64().unwrap_or(0.0);
            let sizes = FONTS.iter().map(|size| Some(Choice::new(size.to_string(), now == *size as f64, op(style(state, "font_size", json!(size)))))).collect();
            vec![colors(), list("editor.fontSize", Face::Words(format!("{now:.0}")), sizes), list("editor.textStyle", Face::Icon("text"), choices(state, &LETTERS, "text_style"))]
        }
        "counter" => {
            let mut entries = choices(state, &COUNTERS, "counter_style");
            entries.extend([None, Some(Choice::new(format!("{} {}", text("editor.startingNumber"), state["counterNumber"]), false, Does::Ask(Ask::CounterStart)))]);
            vec![colors(), widths(), list("editor.numbering", Face::Icon("counter"), entries)]
        }
        "redaction" => {
            let now = state["redaction"].as_str().unwrap_or("");
            let name = |style: &str| text(&format!("tool.{style}"));
            let entries = REDACTIONS.iter().map(|style| Some(Choice::new(name(style), now == *style, op(json!({ "op": "redaction", "style": style }))))).collect();
            let mut controls = vec![list("editor.redactionStyle", Face::Words(name(now)), entries)];
            if now != "blackOut" {
                controls.push(Control::Slider { hint: text("editor.strength"), value: own["effect_strength"].as_f64().unwrap_or(0.5), min: 0.0, max: 1.0, field: "effect_strength" });
            }
            controls
        }
        "spotlight" => {
            let entries = FORMS.iter().map(|(form, key)| Some(Choice::new(text(key), state["spotlightForm"] == *form, op(json!({ "op": "spotlightForm", "form": form }))))).collect();
            vec![
                list("editor.spotlightShape", Face::Icon("spotlight"), entries),
                Control::Slider { hint: text("editor.dimming"), value: state["spotlightStrength"].as_f64().unwrap_or(0.5), min: 0.2, max: 0.9, field: "spotlightStrength" },
            ]
        }
        _ => vec![],
    }
}

/// The crop's shape, its fill and the picture's size, in the crop bar.
pub fn crop_ratio(state: &Value) -> Control {
    let now = &state["cropAspect"];
    let aspect = |aspect: &str, w: u32, h: u32| op(json!({ "op": "cropAspect", "aspect": aspect, "w": w, "h": h }));
    let is_ratio = |w: u32, h: u32| now["aspect"] == "ratio" && now["w"] == w && now["h"] == h;
    let name = match now["aspect"].as_str() {
        Some("ratio") => format!("{}:{}", now["w"], now["h"]),
        Some("original") => text("settings.option.original"),
        _ => text("editor.freeform"),
    };
    let mut entries = vec![
        Some(Choice::new(text("editor.freeform"), now["aspect"] == "freeform", aspect("freeform", 0, 0))),
        Some(Choice::new(text("settings.option.original"), now["aspect"] == "original", aspect("original", 0, 0))),
        None,
    ];
    entries.extend(CROPS.map(|(w, h)| Some(Choice::new(super::area::ratio_name(Some((w, h))), is_ratio(w, h), aspect("ratio", w, h)))));
    entries.extend([None, Some(Choice::new(text("editor.customRatio"), false, Does::Ask(Ask::CropRatio)))]);
    Control::List { hint: text("editor.aspectRatio"), face: Face::Words(name), entries }
}

pub fn output_size(state: &Value) -> Control {
    let scale = state["outputScale"].as_f64().unwrap_or(1.0);
    let mut entries: Vec<_> = [100u32, 75, 50, 25].iter().map(|p| {
        let part = *p as f64 / 100.0;
        Some(Choice::new(format!("{p}%"), (scale - part).abs() < 0.005, op(json!({ "op": "outputScale", "scale": part }))))
    }).collect();
    entries.extend([None, Some(Choice::new(text("editor.customEllipsis"), false, Does::Ask(Ask::Size)))]);
    let size = &state["finalSize"];
    Control::List { hint: text("editor.imageSize"), face: Face::Words(format!("{} × {} px", size[0], size[1])), entries }
}

pub fn zooms(percent: f64, fits: bool) -> Vec<Option<Choice<Does>>> {
    let line = |key: &str, keys, is_on, zoom| Some(Choice { keys, ..Choice::new(text(key), is_on, Does::Zoom(zoom)) });
    let mut entries = vec![
        line("mainMenu.zoomToFit", "Ctrl+0", fits, Zoom::Fit),
        line("mainMenu.zoomIn", "Ctrl++", false, Zoom::By(1.25)),
        line("mainMenu.zoomOut", "Ctrl+−", false, Zoom::By(0.8)),
        None,
    ];
    entries.extend([50.0, 100.0, 200.0, 400.0].map(|to: f64| Some(Choice::new(format!("{to}%"), !fits && percent.round() == to, Does::Zoom(Zoom::To(to))))));
    entries
}

pub struct Question {
    pub title: String,
    pub detail: String,
    pub value: String,
}

pub fn question(ask: Ask, state: &Value) -> Question {
    let (title, detail, value) = match ask {
        Ask::CounterStart => (text("editor.startingNumber"), String::new(), state["counterNumber"].to_string()),
        Ask::CropRatio => (text("editor.customRatio").replace('…', ""), String::new(), "16:10".into()),
        Ask::Size => {
            let scale = state["outputScale"].as_f64().unwrap_or(1.0);
            let side = |at: usize| format!("{:.0}", state["finalSize"][at].as_f64().unwrap_or(0.0) / scale);
            (text("editor.setSize"), filled("editor.sizeNote", &[("width", &side(0)), ("height", &side(1))]), format!("{:.0}", scale * 100.0))
        }
        Ask::PresetName => (text("background.savePreset"), text("editor.presetDetail"), String::new()),
    };
    Question { title, detail, value }
}

/// What the answer to `ask` does; None where it makes no sense.
pub fn answered(ask: Ask, answer: &str) -> Option<Value> {
    let answer = answer.trim();
    match ask {
        Ask::CounterStart => answer.parse::<f64>().ok().filter(|n| *n >= 1.0).map(|n| json!({ "op": "counterNumber", "number": n.round().min(9999.0) as u32 })),
        Ask::CropRatio => {
            let (w, h) = answer.split_once([':', 'x', '×', '/'])?;
            let side = |v: &str| v.trim().parse::<u32>().ok().filter(|v| *v > 0);
            Some(json!({ "op": "cropAspect", "aspect": "ratio", "w": side(w)?, "h": side(h)? }))
        }
        Ask::Size => answer.trim_end_matches('%').trim().parse::<f64>().ok().filter(|p| (5.0..=100.0).contains(p)).map(|p| json!({ "op": "outputScale", "scale": p / 100.0 })),
        Ask::PresetName => None,
    }
}

/// What a key does. `key` is lower case: a letter, a sign, or "left",
/// "delete", "backspace", "escape", "enter" and so on.
pub fn key(key: &str, ctrl: bool, shift: bool, state: &Value) -> Option<Does> {
    let is_cropping = state["tool"] == "crop";
    let is_selected = state["selected"] == true;
    let plain = |name: &str| Some(op(json!({ "op": name })));
    if ctrl {
        return match key {
            "z" => plain(if shift { "redo" } else { "undo" }),
            "y" => plain("redo"),
            "c" if shift || !is_selected => Some(Does::Leave("copy")),
            "c" => plain("copy"),
            "v" => Some(Does::Paste),
            "x" if is_selected => Some(Does::Cut),
            "d" => plain("duplicate"),
            "s" => Some(Does::Leave(if shift { "saveAs" } else { "save" })),
            "u" => Some(Does::Leave("upload")),
            "i" => Some(Does::Add("object".into())),
            "w" => Some(Does::Close),
            "enter" => Some(Does::Leave("done")),
            "0" => Some(Does::Zoom(Zoom::Fit)),
            "1" => Some(Does::Zoom(Zoom::To(100.0))),
            "+" | "=" => Some(Does::Zoom(Zoom::By(1.25))),
            "-" => Some(Does::Zoom(Zoom::By(0.8))),
            _ => None,
        };
    }
    let step = match key {
        "left" => Some((-1, 0)),
        "right" => Some((1, 0)),
        "up" => Some((0, -1)),
        "down" => Some((0, 1)),
        _ => None,
    };
    if let Some((dx, dy)) = step {
        let by = if shift { 10 } else { 1 };
        return (is_selected || is_cropping).then(|| op(json!({ "op": "nudge", "dx": dx * by, "dy": dy * by })));
    }
    match key {
        "delete" | "backspace" => plain("delete"),
        "escape" => plain(if is_cropping { "cancelCrop" } else { "clearSelection" }),
        "enter" if is_cropping => plain("applyCrop"),
        "=" | "-" => Some(op(json!({ "op": "stepSize", "up": key == "=" }))),
        "b" => Some(Does::Background),
        "k" => Some(op(json!({ "op": "tool", "tool": "crop" }))),
        _ => TOOLS.iter().find(|tool| tool.3 == key).map(|tool| op(json!({ "op": "tool", "tool": tool.0 }))),
    }
}

/// What the bars show: they are made again only when this changes.
pub fn look(state: &Value) -> String {
    const SHOWN: [&str; 15] = ["tool", "optionsTool", "style", "redaction", "spotlightForm", "spotlightStrength", "drawsOver", "selected", "crop", "cropAspect", "snapping", "canRevert", "outputScale", "canvasFill", "finalSize"];
    SHOWN.map(|name| state[name].to_string()).join("|") + if state["background"].is_null() { "" } else { "|b" }
}

/// The zoom at which the whole frame is seen, but never over its own size.
pub fn fitting(frame: (f64, f64), scale: f64, view: (f64, f64)) -> f64 {
    const AROUND: f64 = 24.0;
    ((view.0 - 2.0 * AROUND) / frame.0).min((view.1 - 2.0 * AROUND) / frame.1).min(1.0 / scale).max(0.02)
}

/// Keeps a background under a name of the user's.
pub fn save_preset(app: &AppHandle, name: &str, background: &Value) {
    let name: String = name.trim().chars().take(40).collect();
    if name.is_empty() || background.is_null() || background["fill"]["type"] == "image" {
        return;
    }
    let preset = Preset { id: crate::editor::uuid(), name, background: background.clone() };
    state(app).change(app, |settings| settings.background_presets.push(preset));
}

pub fn delete_preset(app: &AppHandle, id: &str) {
    state(app).change(app, |settings| settings.background_presets.retain(|preset| preset.id != id));
}

/// The captures that can be added to the one being edited: ids and names.
pub fn others(app: &AppHandle, label: &str) -> Vec<(String, String)> {
    let items = state(app).store.items().into_iter();
    items.filter(|item| item.ending == "png" && format!("editor-{}", item.id) != label).take(8).map(|item| (item.id, item.name)).collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::editor::Op;

    fn readable(does: &Does) {
        if let Does::Op(value) = does {
            serde_json::from_value::<Op>(value.clone()).unwrap_or_else(|e| panic!("{value}: {e}"));
        }
    }

    fn state(tool: &str) -> Value {
        json!({
            "tool": tool, "optionsTool": null, "redaction": "pixelate", "spotlightForm": "rect", "spotlightStrength": 0.5, "drawsOver": false, "counterNumber": 1, "selected": false,
            "cropAspect": { "aspect": "ratio", "w": 4, "h": 3 }, "outputScale": 1.0, "finalSize": [800, 600], "background": null,
            "style": serde_json::to_value(nbs_core::document::Style::default()).unwrap(),
        })
    }

    #[test]
    fn every_option_is_an_operation_the_editor_knows() {
        for (tool, _, name, _) in TOOLS {
            assert_ne!(text(&format!("tool.{name}")), format!("tool.{name}"));
            let state = state(tool);
            for control in options(&state).into_iter().chain([crop_ratio(&state), output_size(&state)]) {
                match control {
                    Control::List { hint, entries, .. } => {
                        assert!(!hint.starts_with("editor."), "{hint}");
                        for entry in entries.into_iter().flatten() {
                            assert!(!entry.text.contains("editor.") && !entry.text.contains("tool."), "{}", entry.text);
                            readable(&entry.does);
                        }
                    }
                    Control::Button { does, .. } => readable(&does),
                    Control::Slider { field, .. } => readable(&op(slide_op(&state, field, 0.4))),
                    Control::Colors { is_fill, .. } => readable(&op(color_op(&state, is_fill, color("F83442")))),
                    Control::Widths { widths, .. } => readable(&op(style(&state, "stroke_width", json!(widths[0])))),
                }
            }
        }
        readable(&op(background(&state("arrow"), json!({ "corners": 4 }))));
    }

    #[test]
    fn keys_do_what_the_settings_say() {
        let now = state("arrow");
        assert_eq!(key("r", false, false, &now), Some(op(json!({ "op": "tool", "tool": "rectangle" }))));
        assert_eq!(key("s", true, true, &now), Some(Does::Leave("saveAs")));
        assert_eq!(key("left", false, false, &now), None);
        assert_eq!(key("left", false, true, &state("crop")), Some(op(json!({ "op": "nudge", "dx": -10, "dy": 0 }))));
        for name in ["z", "y", "d", "delete", "escape", "=", "k"] {
            for ctrl in [true, false] {
                if let Some(does) = key(name, ctrl, false, &now) {
                    readable(&does);
                }
            }
        }
    }

    #[test]
    fn answers_are_read_as_people_write_them() {
        assert_eq!(answered(Ask::CropRatio, "16 x 10").unwrap()["w"], 16);
        assert_eq!(answered(Ask::CropRatio, "16"), None);
        assert_eq!(answered(Ask::Size, "50 %").unwrap()["scale"], 0.5);
        assert_eq!(answered(Ask::Size, "2"), None);
        assert_eq!(answered(Ask::CounterStart, "0"), None);
        assert_eq!(hex(&color("f83442")), "F83442");
    }

    #[test]
    fn a_small_picture_is_not_blown_up() {
        assert_eq!(fitting((100.0, 100.0), 2.0, (800.0, 600.0)), 0.5);
        assert_eq!(fitting((1504.0, 100.0), 1.0, (800.0, 600.0)), 0.5);
    }
}
