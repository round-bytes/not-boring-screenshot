//! The bars above and below the picture.

use super::Editor;
use crate::dialogs;
use crate::ui::form::{check, icon, number, pill, slide};
use crate::ui::menu;
use crate::ui::node::{Align, Node, draw, row, space, words};
use crate::ui::paint::{AZURE, BLACK, Color, Rect, WHITE, rgb};
use crate::ui::style::PALE;
use crate::ui::window::{Held, Ui, on};
use openshot_shared::app::state;
use openshot_shared::editor;
use openshot_shared::shot::Shot;
use openshot_shared::strings::text;
use openshot_shared::views::Choice;
use openshot_shared::views::drawing::Job;
use openshot_shared::views::editor::{self as view, COLORS, Control, Does, Face, TOOLS};
use serde_json::{Value, json};
use std::rc::Rc;

const PILL: Color = WHITE.alpha(0.16);
const PILL_OVER: Color = WHITE.alpha(0.23);

pub fn color_of(value: &Value) -> Color {
    let part = |name: &str| value[name].as_f64().unwrap_or(0.0) as f32 / 255.0;
    Color { r: part("r"), g: part("g"), b: part("b"), a: part("a") }
}

/// A round spot of a colour, chequered where it is seen through.
pub fn dot(color: &Value, size: f32) -> Node {
    let color = color_of(color);
    draw(move |paint, place| {
        let half = place.w / 2.0;
        paint.clipped(place, half, || {
            if color.a < 1.0 {
                paint.fill(place, WHITE);
                paint.fill(Rect { x: place.x + half, w: half, h: half, ..place }, rgb(0xb8b8b8));
                paint.fill(Rect { y: place.y + half, w: half, h: half, ..place }, rgb(0xb8b8b8));
            }
            paint.fill(place, color);
        });
        paint.border(place, half, 0.75, WHITE.alpha(0.4));
    }).size(size, size)
}

/// The same for a menu.
fn dot_picture(color: &Value) -> Shot {
    const SIDE: u32 = 16;
    let part = |name: &str| color[name].as_u64().unwrap_or(0) as u8;
    let mut shot = Shot { width: SIDE, height: SIDE, rgba: vec![0; (SIDE * SIDE * 4) as usize], scale: 1.0 };
    for (at, pixel) in shot.rgba.chunks_exact_mut(4).enumerate() {
        let (x, y) = ((at as u32 % SIDE) as f32 - 7.5, (at as u32 / SIDE) as f32 - 7.5);
        let far = x.hypot(y);
        let edge = ((8.0 - far).clamp(0.0, 1.0) * 255.0) as u8;
        // A thin rim, or white would not be seen.
        pixel.copy_from_slice(&if far > 6.6 || part("a") == 0 { [140, 140, 140, edge] } else { [part("r"), part("g"), part("b"), edge] });
    }
    shot
}

fn width_picture(width: u32) -> Shot {
    let high = width.clamp(1, 18);
    Shot { width: 74, height: high, rgba: [128, 128, 128, 255].repeat((74 * high) as usize), scale: 1.0 }
}

pub fn dark_pill(text: &str, press: impl Fn(&Rc<Ui>) + 'static) -> Node {
    pill(text, false, press).fill(PILL).hover(PILL_OVER)
}

impl Editor {
    fn does_on_press(self: &Rc<Self>, does: Does) -> impl Fn(&Rc<Ui>) + 'static {
        on(self, move |own, _| own.does(does.clone()))
    }

    fn button(self: &Rc<Self>, name: &str, hint: &str, is_on: bool, does: Does) -> Node {
        let button = row(vec![icon(name, 16.0)]).main(Align::Center).size(36.0, 26.0).round(13.0).hint(hint).press(self.does_on_press(does));
        if is_on { button.fill(AZURE).ink(WHITE) } else { button.fill(PILL).hover(PILL_OVER) }
    }

    /// A button from which something opens.
    fn option(self: &Rc<Self>, hint: &str, face: Node, open: impl Fn(&Rc<Editor>, &Rc<Ui>) + 'static) -> Node {
        row(vec![face, icon("chevron", 9.0)]).gap(4.0).main(Align::Center).h(26.0).min(44.0, 0.0).pad(0.0, 9.0).round(13.0).fill(PILL).hover(PILL_OVER).hint(hint).press(on(self, open))
    }

    /// A colour, with its name for who asked for names.
    fn face(&self, color: &Value) -> Node {
        let name = view::color_name(color).filter(|_| state(&self.app).settings().show_color_names);
        match name {
            Some(name) => row(vec![dot(color, 15.0), words(name).weight(500)]).gap(6.0),
            None => dot(color, 15.0),
        }
    }

    fn control(self: &Rc<Self>, control: Control) -> Node {
        match control {
            Control::Colors { hint, now, is_fill } => self.option(&hint, self.face(&now), move |own, ui| own.palette(ui, &now, is_fill)),
            Control::Widths { hint, now, widths } => self.option(&hint, icon("line", 15.0), move |own, ui| {
                let lines = widths.iter().map(|width| Some((Choice::new(width.to_string(), now == *width as f64, *width), Some(width_picture(*width)))));
                if let Some(width) = menu::drawn_list(ui, lines.collect()) {
                    own.op(view::style(&own.state.borrow(), "stroke_width", json!(width)));
                }
            }),
            Control::List { hint, face, entries } => {
                let face = match face {
                    Face::Icon(name) => icon(name, 15.0),
                    Face::Words(text) => words(text).weight(500),
                    Face::Dot(color) => dot(&color, 15.0),
                };
                self.option(&hint, face, move |own, ui| {
                    let Some(does) = menu::list(ui, entries.clone()) else { return };
                    own.does(does.clone());
                    if let Does::Op(op) = does
                        && op["op"] == "style"
                    {
                        own.restyle_typing(&op["style"]);
                    }
                })
            }
            Control::Slider { hint, value, min, max, field } => {
                let own = self.clone();
                let range = slide((min, max, 0.01), value, &hint, move |_, value| own.op(view::slide_op(&own.state.borrow(), field, value)), |_, _| {});
                row(vec![range.w(96.0)]).h(26.0).pad(0.0, 12.0).round(13.0).fill(PILL)
            }
            Control::Button { hint, icon, is_on, does } => self.button(icon, &hint, is_on, does),
        }
    }

    fn color(self: &Rc<Self>, color: Value, is_fill: bool) {
        let op = view::color_op(&self.state.borrow(), is_fill, color);
        if op["op"] == "style" {
            self.restyle_typing(&op["style"]);
        }
        self.op(op);
    }

    fn palette(self: &Rc<Self>, ui: &Rc<Ui>, now: &Value, is_fill: bool) {
        let mut colors: Vec<(String, Value)> = if is_fill {
            vec![(text("color.black"), view::color("000000")), (text("color.white"), view::color("FFFFFF")), (text("settings.option.transparent"), json!({ "r": 0, "g": 0, "b": 0, "a": 0 }))]
        } else {
            COLORS.iter().map(|(value, name)| (text(&format!("color.{name}")), view::color(value))).collect()
        };
        if !is_fill {
            colors.extend(state(&self.app).settings().favorite_colors.iter().map(|value| (format!("#{value}"), view::color(value))));
        }
        let has_names = state(&self.app).settings().show_color_names;
        let mut lines: Vec<_> = colors.into_iter().map(|(name, color)| {
            let name = if has_names { name } else { String::new() };
            let picture = dot_picture(&color);
            let is_now = if is_fill { color == *now } else { view::hex(&color) == view::hex(now) };
            Some((Choice::new(name, is_now, Some(color)), Some(picture)))
        }).collect();
        lines.extend([None, Some((Choice::new(text("color.chooseAny"), false, None), None))]);
        let chosen = match menu::drawn_list(ui, lines) {
            Some(Some(color)) => Some(color),
            Some(None) => any_color(ui, now),
            None => None,
        };
        if let Some(color) = chosen {
            self.color(color, is_fill);
        }
    }

    pub fn top_bar(self: &Rc<Self>) -> Node {
        let state = self.state.borrow().clone();
        let parts = if state["tool"] == "crop" { self.crop_bar(&state) } else { self.tool_bar(&state) };
        row(parts).gap(6.0).h(52.0).pad(0.0, 12.0)
    }

    fn zoom_pill(self: &Rc<Self>) -> Node {
        self.option(&text("editor.zoom"), words(format!("{:.0}%", self.percent())).weight(500), |own, ui| {
            if let Some(does) = menu::list(ui, view::zooms(own.percent(), own.canvas.fits())) {
                own.does(does);
            }
        })
    }

    fn tool_bar(self: &Rc<Self>, state: &Value) -> Vec<Node> {
        let tool = |name: &str| Does::Op(json!({ "op": "tool", "tool": name }));
        let gap = || row(vec![]).w(6.0);
        let add = row(vec![icon("addPicture", 16.0)]).main(Align::Center).size(36.0, 26.0).round(13.0).fill(PILL).hover(PILL_OVER).hint(text("editor.addScreenshot")).press(on(self, |own, ui| own.add_picture(ui)));
        let tools = TOOLS.iter().map(|(name, picture, label, key)| {
            let button = row(vec![icon(picture, 16.0)]).main(Align::Center).size(33.0, 26.0).round(13.0).hint(format!("{} ({})", text(&format!("tool.{label}")), key.to_uppercase())).press(self.does_on_press(tool(name)));
            if state["tool"] == *name { button.fill(AZURE).ink(WHITE) } else { button.hover(PILL) }
        });
        let mut parts = vec![
            self.button("crop", &format!("{} (K)", text("editor.crop")), false, tool("crop")),
            add,
            self.button("background", &format!("{} (B)", text("background.title")), self.panel.get(), Does::Background),
            gap(),
            row(tools.collect()).h(26.0).round(13.0).fill(PILL),
            gap(),
        ];
        parts.extend(view::options(state).into_iter().map(|control| self.control(control)));
        parts.push(space());
        parts.push(dark_pill(&text("editor.saveAs"), self.does_on_press(Does::Leave("saveAs"))));
        parts.push(pill(&text("common.done"), true, self.does_on_press(Does::Leave("done"))).hint(text("editor.doneHint")));
        parts
    }

    fn drag_me(self: &Rc<Self>) -> Node {
        let label = words(text("editor.dragMe")).text_size(12.0).weight(600);
        let own = self.clone();
        row(vec![icon("grip", 12.0), label, icon("grip", 12.0)]).gap(10.0).h(31.0).pad(0.0, 14.0).round(15.5).fill(PILL).hover(PILL_OVER).edge(0.75, WHITE.alpha(0.1)).hint(text("editor.dragMeHint")).cursor("grab").pull(move |ui, _| {
            own.commit();
            let label = ui.label.clone();
            ui.work(move |app| app.window(&label).map(|window| editor::editor_drag(app, &window)), |_, _| {});
        })
    }

    pub fn foot_bar(self: &Rc<Self>) -> Node {
        let state = self.state.borrow().clone();
        let is_cropping = state["tool"] == "crop";
        let mut start = vec![self.zoom_pill()];
        let mut parts = vec![];
        let end = if is_cropping {
            let own = self.clone();
            start.push(check(&text("editor.snapToEdges"), state["snapping"] == true, move |_, on| own.op(json!({ "op": "snapping", "on": on }))).hint(text("editor.snapHint")));
            vec![dark_pill(&text("editor.revert"), self.does_on_press(Does::Op(json!({ "op": "revert" })))).off(state["canRevert"] != true)]
        } else {
            parts.push(row(vec![self.drag_me()]).main(Align::Center));
            vec![
                self.button("share", &text("common.upload"), false, Does::Leave("upload")),
                self.button("pin", &text("common.pinToScreen"), false, Does::Leave("pin")),
                self.button("copy", &text("common.copy"), false, Does::Leave("copy")),
            ]
        };
        parts.push(row(start).gap(12.0).at(Align::Start, Align::Center));
        parts.push(row(end).gap(6.0).at(Align::End, Align::Center));
        crate::ui::node::stack(parts).h(52.0).pad(0.0, 12.0)
    }

    fn crop_bar(self: &Rc<Self>, state: &Value) -> Vec<Node> {
        let op = |value: Value| Does::Op(value);
        let side = |name: &str| state["crop"][name].as_f64().unwrap_or(0.0).round();
        let (w, h) = (side("w"), side("h"));
        let field = |name, value, hint: &str| number(name, value, &text(hint)).fill(rgb(0x3f4140)).ink(PALE).edge(0.5, WHITE.alpha(0.1));
        // With Alt it is turned upside down.
        let flip = self.button("flip", &text("editor.flipHint"), false, Does::Close).press(on(self, |own, _| own.op(json!({ "op": "flip", "vertical": Held::now().alt }))));
        vec![
            space(),
            self.button("crop", &text("editor.crop"), true, op(json!({ "op": "cancelCrop" }))),
            self.control(view::crop_ratio(state)),
            field("cropWidth", w, "editor.width"),
            self.button("swap", &text("editor.swapSides"), false, op(json!({ "op": "cropSize", "w": h as u32, "h": w as u32 }))),
            field("cropHeight", h, "editor.height"),
            self.control(Control::Colors { hint: text("editor.canvasFill"), now: state["canvasFill"].clone(), is_fill: true }),
            self.button("rotate", &text("editor.rotateLeft"), false, op(json!({ "op": "rotate" }))),
            flip,
            words(text("editor.imageSizeLabel")),
            self.control(view::output_size(state)),
            space(),
            dark_pill(&text("common.cancel"), self.does_on_press(op(json!({ "op": "cancelCrop" })))),
            pill(&text("editor.crop"), true, self.does_on_press(op(json!({ "op": "applyCrop" })))),
        ]
    }

    pub fn crop_side(self: &Rc<Self>, is_width: bool, value: u32) {
        let side = |name: &str| self.state.borrow()["crop"][name].as_f64().unwrap_or(0.0).round() as u32;
        let (w, h) = if is_width { (value, side("h")) } else { (side("w"), value) };
        self.op(json!({ "op": "cropSize", "w": w, "h": h }));
    }

    fn add_picture(self: &Rc<Self>, ui: &Rc<Ui>) {
        let entry = |label: String, from: &str| Some(Choice::new(label, false, from.to_string()));
        let mut entries = vec![entry(text("editor.fromFile"), "object"), entry(text("mainMenu.paste"), "paste")];
        let others = view::others(&self.app, &ui.label);
        if !others.is_empty() {
            entries.push(None);
        }
        entries.extend(others.into_iter().map(|(id, name)| entry(name, &id)));
        if let Some(from) = menu::list(ui, entries) {
            self.push(Job::Add(from));
        }
    }
}

/// Windows' own window for colours.
pub fn any_color(ui: &Rc<Ui>, now: &Value) -> Option<Value> {
    let (r, g, b) = dialogs::color(ui.hwnd, color_of(now))?;
    Some(json!({ "r": r, "g": g, "b": b, "a": 255 }))
}

/// All colours in a round, for the button that opens the window for them.
pub fn wheel(size: f32) -> Node {
    draw(move |paint, place| {
        let (x, y, radius) = (place.x + place.w / 2.0, place.y + place.h / 2.0, place.w / 2.0);
        const PARTS: usize = 24;
        for part in 0..PARTS {
            let hue = part as f32 / PARTS as f32 * 6.0;
            let level = |shift: f32| (2.0 - ((hue + shift) % 6.0 - 3.0).abs()).clamp(0.0, 1.0);
            let color = Color { r: 1.0 - level(0.0), g: level(1.0), b: level(5.0), a: 1.0 };
            let angle = |at: usize| at as f64 / PARTS as f64 * std::f64::consts::TAU;
            let mut slice = openshot_shared::kurbo::BezPath::new();
            slice.move_to((0.0, 0.0));
            // A little wider than its part, or lines would be left between.
            for at in [angle(part), angle(part) + 0.15, angle(part + 1) + 0.02] {
                slice.line_to((at.sin(), -at.cos()));
            }
            slice.close_path();
            paint.path(&slice, (x, y), radius, Some(color), None);
        }
        paint.border(place, radius, 0.75, BLACK.alpha(0.2));
    }).size(size, size)
}
