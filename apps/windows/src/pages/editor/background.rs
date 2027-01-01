//! The Background panel beside the picture.

use super::bars::{any_color, dark_pill, dot, wheel};
use super::{Asked, Editor};
use crate::ui::form::{check, icon, list, slide};
use crate::ui::menu;
use crate::ui::node::{Align, Node, column, draw, row, scroll, space, words};
use crate::ui::paint::{AZURE, Color, Picture, WHITE, picture, premultiplied, rgb};
use crate::ui::window::{Ui, on};
use openshot_shared::app::state;
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::strings::{filled, text};
use openshot_shared::views::Choice;
use openshot_shared::views::area::{RATIOS, ratio_name};
use openshot_shared::views::drawing::Job;
use openshot_shared::views::editor::{self as view, Ask, GRADIENTS, PLACES, PLAIN, SLIDERS, TONES};
use openshot_shared::{desktop, editor};
use serde_json::{Value, json};
use std::cell::RefCell;
use std::collections::HashMap;
use std::rc::Rc;

/// The side of a swatch's picture: three dots to a point.
const SIDE: u32 = 105;
/// The panel's ground.
const GROUND: Color = rgb(0x5a5c5b);
const WIDE: f32 = 220.0;

thread_local! {
    /// Swatches that never change: the gradients and the desktop's picture.
    static KNOWN: RefCell<HashMap<String, Picture>> = RefCell::default();
}

fn gradient(id: u32) -> Picture {
    KNOWN.with_borrow_mut(|known| {
        known.entry(format!("gradient-{id}")).or_insert_with(|| {
            let mut drawn = vec![0; (SIDE * SIDE * 4) as usize];
            openshot_shared::core::render::gradient_swatch(id as u8, SIDE, &mut drawn);
            premultiplied(SIDE, SIDE, &drawn)
        }).clone()
    })
}

fn heading(key: &str) -> Node {
    words(text(key)).text_size(11.0).weight(600).ink(WHITE.alpha(0.55)).pads([18.0, 0.0, 9.0, 0.0])
}

fn grid(columns: usize, gap: f32, children: Vec<Node>) -> Node {
    let mut rows: Vec<Vec<Node>> = vec![];
    for child in children {
        match rows.last_mut().filter(|row| row.len() < columns) {
            Some(row) => row.push(child),
            None => rows.push(vec![child]),
        }
    }
    column(rows.into_iter().map(|cells| row(cells).gap(gap)).collect()).gap(gap)
}

/// A square with a picture, which may come later.
fn swatch(shown: Option<Picture>, is_on: bool, name: String) -> Node {
    let swatch = draw(move |paint, place| if let Some(shown) = &shown { paint.picture(shown, place.covered(shown.width as f32, shown.height as f32)) });
    swatch.clip().size(35.0, 35.0).round(8.0).edge(0.75, WHITE.alpha(0.12)).hint(name).when(is_on, |swatch| swatch.ring(1.0, 3.0, AZURE))
}

impl Editor {
    pub fn toggle_background(self: &Rc<Self>, on: bool) {
        self.panel.set(on);
        let settings = state(&self.app).settings();
        if on && self.state.borrow()["background"].is_null() {
            let background = settings.background_last_used.clone().unwrap_or_else(view::first_background);
            self.op(json!({ "op": "background", "background": background }));
        }
        if settings.background_remember_open {
            state(&self.app).change(&self.app, |settings| settings.background_panel_was_open = on);
        }
        self.load_swatches();
        self.again();
    }

    fn set_background(self: &Rc<Self>, changes: Value) {
        self.op(view::background(&self.state.borrow(), changes));
    }

    fn fills(self: &Rc<Self>, fill: Value) -> impl Fn(&Rc<Ui>) + 'static {
        on(self, move |own, _| own.set_background(json!({ "fill": fill })))
    }

    fn known(&self, name: &str) -> Option<Picture> {
        KNOWN.with_borrow(|known| known.get(name).cloned()).or_else(|| self.swatches.borrow().get(name).cloned())
    }

    /// The swatches made of the desktop's picture and of the capture, when
    /// the panel is open. They are made again with each new stage.
    pub fn load_swatches(self: &Rc<Self>) {
        let Some(ui) = self.ui.upgrade().filter(|_| self.panel.get()) else { return };
        if self.known("wallpaper").is_none() {
            self.load(&ui, "wallpaper", |app| Some(desktop::wallpaper(app)?.fitted(SIDE * 2)));
        }
        let source = self.state.borrow()["frame"].to_string();
        if self.swatches_of.replace(source.clone()) != source {
            for tone in TONES {
                let label = ui.label.clone();
                self.load(&ui, tone, move |app| editor::blurred_swatch(app, &label, tone));
            }
        }
    }

    fn load(self: &Rc<Self>, ui: &Rc<Ui>, name: &'static str, make: impl FnOnce(&AppHandle) -> Option<Shot> + Send + 'static) {
        let own = self.clone();
        ui.work(make, move |_, shot| if let Some(shot) = shot {
            let made = picture(&shot);
            if name == "wallpaper" {
                KNOWN.with_borrow_mut(|known| known.insert(name.into(), made));
            } else {
                own.swatches.borrow_mut().insert(name, made);
            }
        });
    }

    pub fn background_panel(self: &Rc<Self>) -> Node {
        let now = self.state.borrow()["background"].clone();
        scroll("background", column(self.panel_parts(&now)).pads([11.0, 15.0, 16.0, 15.0])).w(WIDE + 30.0).fill(GROUND)
    }

    fn panel_parts(self: &Rc<Self>, now: &Value) -> Vec<Node> {
        let fill = &now["fill"];
        let is_on = |value: &Value| fill == value;
        let presets = row(vec![words(text("background.presetsEllipsis")).grow(), icon("chevron", 11.0)]).h(26.0).pad(0.0, 12.0).round(7.0).fill(WHITE.alpha(0.16)).hover(WHITE.alpha(0.23)).press(on(self, |own, ui| own.presets(ui)));
        let keep = row(vec![icon("add", 17.0)]).hint(text("background.savePreset")).press(on(self, |own, ui| {
            let can = {
                let state = own.state.borrow();
                !state["background"].is_null() && state["background"]["fill"]["type"] != "image"
            };
            if can {
                own.question(ui, Ask::PresetName);
            }
        }));
        let none = row(vec![words(text("common.none")).text_size(12.0).weight(600)]).main(Align::Center).h(32.0).round(7.0).fill(WHITE.alpha(0.16)).when(now.is_null(), |none| none.ring(1.0, 3.0, AZURE)).press(on(self, |own, _| own.op(json!({ "op": "background", "background": null }))));
        let all = self.all_gradients.get();
        let more = heading(if all { "background.showLess" } else { "background.showMore" }).press(on(self, move |own, _| own.all_gradients.set(!all)));
        let gradients = (0..if all { GRADIENTS } else { GRADIENTS / 2 }).map(|id| {
            let value = json!({ "type": "gradient", "id": id });
            swatch(Some(gradient(id)), is_on(&value), filled("background.gradientName", &[("number", &(id + 1).to_string())])).press(self.fills(value))
        });
        let add = |from: &'static str| on(self, move |own, _| own.push(Job::Add(from.into())));
        let more_pictures = row(vec![icon("add", 14.0)]).main(Align::Center).size(35.0, 35.0).round(8.0).edge(1.5, WHITE.alpha(0.28)).hint(text("background.addImage")).press(add("background"));
        let tones = TONES.map(|tone| {
            let value = json!({ "type": "blurred", "tone": tone });
            let name = text(&format!("background.tone{}{}", tone[..1].to_uppercase(), &tone[1..]));
            swatch(self.known(tone), is_on(&value), filled("background.blurredName", &[("tone", &name)])).press(self.fills(value))
        });
        let mut plain: Vec<Node> = PLAIN.iter().map(|color| {
            let (value, shown, name) = match color {
                Some(hex) => {
                    let mut value = view::color(hex);
                    let shown = dot(&value, 16.0);
                    value["type"] = json!("color");
                    (value, shown, format!("#{hex}"))
                }
                None => (json!({ "type": "transparent" }), dot(&json!({}), 16.0), text("settings.option.transparent")),
            };
            shown.round(8.0).hint(name).when(is_on(&value), |spot| spot.ring(1.0, 3.0, AZURE)).press(self.fills(value))
        }).collect();
        let before = fill.clone();
        plain.push(wheel(16.0).hint(text("color.chooseAny")).press(on(self, move |own, ui| if let Some(mut color) = any_color(ui, &before) {
            color["type"] = json!("color");
            own.set_background(json!({ "fill": color }));
        })));
        vec![
            row(vec![presets.grow(), keep]).gap(9.0),
            row(vec![]).h(11.0),
            none,
            row(vec![heading("background.gradients"), space(), more]),
            grid(5, 11.0, gradients.collect()),
            heading("background.wallpapers"),
            row(vec![swatch(self.known("wallpaper"), fill["type"] == "image", text("editor.desktopPicture")).press(add("wallpaper")), more_pictures]).gap(11.0),
            heading("background.blurred"),
            row(tones.into()).gap(11.0),
            heading("background.plainColor"),
            grid(9, 9.0, plain),
            row(vec![]).h(18.0),
            row(vec![]).h(1.0).fill(WHITE.alpha(0.1)),
            self.adjustments(now),
        ]
    }

    fn adjustments(self: &Rc<Self>, now: &Value) -> Node {
        const HALF: f32 = (WIDE - 20.0) / 2.0;
        let slider = |index: usize, w: f32| {
            let (name, key, most) = SLIDERS[index];
            column(vec![heading(key), self.background_slider(name, &text(key), most, now[name].as_f64().unwrap_or(0.0))]).w(w)
        };
        let own = self.clone();
        let balance = check(&text("background.autoBalance"), now["auto_balance"] == true, move |_, on| own.set_background(json!({ "auto_balance": on }))).off(now.is_null()).w(HALF).across(Align::End);
        let places = grid(3, 9.0, PLACES.iter().map(|place| self.place(now, *place)).collect()).off(now.is_null());
        let names = RATIOS.iter().map(|ratio| match ratio { None => text("common.auto"), Some((1, 1)) => "1:1".into(), other => ratio_name(*other) }).collect();
        let chosen = RATIOS.iter().position(|ratio| ratio.is_some_and(|(w, h)| now["ratio"]["w"] == w && now["ratio"]["h"] == h)).unwrap_or(0);
        let own = self.clone();
        let ratio = list(names, chosen, move |_, index| {
            own.set_background(json!({ "ratio": RATIOS[index].map_or(json!({ "type": "auto" }), |(w, h)| json!({ "type": "ratio", "w": w, "h": h })) }));
        }).fill(rgb(0x3f4140)).off(now.is_null());
        column(vec![
            slider(0, WIDE),
            row(vec![slider(1, HALF), balance]).gap(20.0),
            row(vec![slider(2, HALF), slider(3, HALF)]).gap(20.0),
            row(vec![column(vec![heading("background.alignment"), places]).w(HALF), column(vec![heading("background.ratio"), ratio]).w(HALF)]).gap(20.0).items(Align::Start),
        ])
    }

    fn background_slider(self: &Rc<Self>, name: &'static str, label: &str, most: f64, value: f64) -> Node {
        let (own, ended) = (self.clone(), self.clone());
        slide((0.0, most, if most > 1.0 { 1.0 } else { 0.01 }), value, label, move |_, value| {
            if !own.adjusts.replace(true) {
                if own.state.borrow()["background"].is_null() {
                    own.set_background(json!({ "padding": 0, "shadow": 0, "corners": 0 }));
                }
                own.op(json!({ "op": "beginAdjust" }));
            }
            let mut op = view::background(&own.state.borrow(), json!({ name: value }));
            op["op"] = json!("adjust");
            // Seen at once, not when it is drawn.
            own.state.borrow_mut()["background"] = op["background"].clone();
            own.op(op);
        }, move |_, _| if ended.adjusts.replace(false) {
            ended.op(json!({ "op": "endAdjust" }));
        })
    }

    fn place(self: &Rc<Self>, now: &Value, (h, v, name): (&'static str, &'static str, &'static str)) -> Node {
        let side = |place: &str| match place {
            "start" => Align::Start,
            "end" => Align::End,
            _ => Align::Center,
        };
        let is_on = if now.is_null() { h == "center" && v == "center" } else { now["alignment"]["h"] == h && now["alignment"]["v"] == v };
        let mark = row(vec![]).size(7.0, 5.0).round(1.0).fill(if is_on { WHITE } else { WHITE.alpha(0.55) }).at(side(h), side(v));
        crate::ui::node::stack(vec![mark]).size(20.0, 15.0).pad(3.0, 3.0).round(2.0).edge(1.0, if is_on { WHITE } else { WHITE.alpha(0.28) }).hint(text(&format!("alignment.{name}")))
            .press(on(self, move |own, _| own.set_background(json!({ "alignment": { "h": h, "v": v } }))))
    }

    fn presets(self: &Rc<Self>, ui: &Rc<Ui>) {
        #[derive(Clone)]
        enum Chosen {
            Nothing,
            Use(Value),
            Delete(String),
        }
        let presets = state(&self.app).settings().background_presets;
        let mut entries: Vec<_> = presets.iter().map(|preset| Some(Choice::new(preset.name.clone(), false, Chosen::Use(preset.background.clone())))).collect();
        if entries.is_empty() {
            entries.push(Some(Choice::new(text("background.noSavedPresets"), false, Chosen::Nothing)));
        } else {
            entries.push(None);
            entries.extend(presets.iter().map(|preset| Some(Choice::new(format!("{}: {}", text("background.deletePreset"), preset.name), false, Chosen::Delete(preset.id.clone())))));
        }
        match menu::list(ui, entries) {
            Some(Chosen::Use(background)) => self.op(json!({ "op": "background", "background": background })),
            Some(Chosen::Delete(id)) => view::delete_preset(&self.app, &id),
            _ => {}
        }
    }

    pub fn question(self: &Rc<Self>, ui: &Ui, what: Ask) {
        self.typed.replace(view::question(what, &self.state.borrow()).value);
        self.asked.set(Some(Asked::For(what)));
        ui.fields.focus("answer");
        self.again();
    }

    /// The question over the window, if there is one.
    pub fn question_shown(self: &Rc<Self>) -> Option<Node> {
        use crate::ui::form::{answers, ask, field, pill, title};
        let cancel = || dark_pill(&text("common.cancel"), on(self, |own, _| own.asked.set(None)));
        let soft = |words: Node| words.lines(0).ink(WHITE.alpha(0.55));
        let parts = match self.asked.get()? {
            Asked::Save => {
                let leave = |key: &str, action: &'static str| {
                    let press = on(self, move |own: &Rc<Editor>, _: &Rc<Ui>| {
                        own.asked.set(None);
                        own.leave(action);
                    });
                    if action == "done" { pill(&text(key), true, press) } else { dark_pill(&text(key), press) }
                };
                vec![title(&text("editor.saveQuestion")), soft(words(text("editor.saveQuestionDetail"))), answers(vec![leave("editor.dontSave", "discard"), cancel(), leave("common.saveShort", "done")]).pads([10.0, 0.0, 0.0, 0.0])]
            }
            Asked::For(what) => {
                let question = view::question(what, &self.state.borrow());
                let mut parts = vec![title(&question.title)];
                if !question.detail.is_empty() {
                    parts.push(soft(words(question.detail)));
                }
                parts.push(field("answer", &self.typed.borrow(), "", 60).fill(rgb(0x161616)).ink(crate::ui::style::PALE));
                parts.push(answers(vec![cancel(), pill(&text("common.save"), true, on(self, |own, _| own.accept()))]).pads([10.0, 0.0, 0.0, 0.0]));
                parts
            }
        };
        Some(ask(column(parts).gap(8.0).w(376.0)))
    }
}
