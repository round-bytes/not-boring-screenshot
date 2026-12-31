//! The Background panel beside the picture.

use super::Editor;
use super::bars::{dot, rule};
use crate::ui::form::{check, list, slide};
use crate::ui::icon::icon;
use crate::ui::painter::{Painter, rect};
use crate::ui::{button, column, icon_button, menu, pixels, row, text_button, texture, words, work};
use gtk::prelude::*;
use gtk::{gdk, gsk};
use openshot_shared::app::state;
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

thread_local! {
    /// Swatches that never change: the gradients and the desktop's picture.
    static KNOWN: RefCell<HashMap<String, gdk::Texture>> = RefCell::default();
}

fn heading(key: &str) -> gtk::Label {
    let heading = words(&text(key), &["heading"]);
    heading.set_xalign(0.0);
    heading.set_hexpand(true);
    heading
}

fn grid(columns: u32, gap: u32, children: Vec<gtk::Widget>) -> gtk::Grid {
    let grid = gtk::Grid::builder().column_spacing(gap as i32).row_spacing(gap as i32).build();
    for (index, child) in children.iter().enumerate() {
        grid.attach(child, index as i32 % columns as i32, index as i32 / columns as i32, 1, 1);
    }
    grid
}

/// A square with a picture, which may come later.
fn swatch() -> (Painter, Rc<RefCell<Option<gdk::Texture>>>) {
    let picture: Rc<RefCell<Option<gdk::Texture>>> = Rc::default();
    let shown = picture.clone();
    let swatch = Painter::new(move |swatch, snapshot| {
        let whole = swatch.whole();
        let round = gsk::RoundedRect::from_rect(whole, 8.0);
        snapshot.push_rounded_clip(&round);
        if let Some(picture) = shown.borrow().as_ref() {
            let (w, h) = (picture.width() as f64, picture.height() as f64);
            let scale = (35.0 / w).max(35.0 / h);
            snapshot.append_texture(picture, &rect((35.0 - w * scale) / 2.0, (35.0 - h * scale) / 2.0, w * scale, h * scale));
        }
        snapshot.pop();
        snapshot.append_border(&round, &[0.75; 4], &[gdk::RGBA::new(1.0, 1.0, 1.0, 0.12); 4]);
    });
    swatch.set_size_request(35, 35);
    (swatch, picture)
}

impl Editor {
    pub fn toggle_background(self: &Rc<Self>, on: bool) {
        self.panel.set_visible(on);
        let settings = state(&self.app).settings();
        if on && self.state.borrow()["background"].is_null() {
            let background = settings.background_last_used.clone().unwrap_or_else(view::first_background);
            self.op(json!({ "op": "background", "background": background }));
        }
        if settings.background_remember_open {
            state(&self.app).change(&self.app, |settings| settings.background_panel_was_open = on);
        }
        self.bars();
        self.show_background();
    }

    fn set_background(self: &Rc<Self>, changes: Value) {
        let op = view::background(&self.state.borrow(), changes);
        self.op(op);
    }

    fn fills(self: &Rc<Self>, fill: Value) -> impl Fn(&gtk::Button) + 'static {
        let own = self.clone();
        move |_| own.set_background(json!({ "fill": fill }))
    }

    /// Makes the panel again when what it shows has changed, but never while
    /// one of its sliders is held.
    pub fn show_background(self: &Rc<Self>) {
        if self.adjusts.get() || self.open.borrow().is_some() {
            return;
        }
        let now = self.state.borrow()["background"].clone();
        let presets = state(&self.app).settings().background_presets.len();
        let look = format!("{now}|{}|{presets}", self.all_gradients.get());
        if self.panel_look.replace(look.clone()) == look {
            return;
        }
        let at = self.panel.vadjustment().value();
        let content = self.panel_content(&now);
        self.panel.set_child(Some(&content));
        let panel = self.panel.clone();
        gtk::glib::idle_add_local_once(move || panel.vadjustment().set_value(at));
    }

    fn panel_content(self: &Rc<Self>, now: &Value) -> gtk::Box {
        let fill = &now["fill"];
        let content = column(&["panel-content"], 0);
        let own = self.clone();
        let head = row(&[], 9);
        let both = row(&[], 6);
        let name = words(&text("background.presetsEllipsis"), &[]);
        name.set_hexpand(true);
        name.set_xalign(0.0);
        both.append(&name);
        both.append(&icon("chevron", 11));
        let presets = button(&["pill", "preset"], &both, "", move |button| own.presets(button));
        presets.set_hexpand(true);
        head.append(&presets);
        let own = self.clone();
        head.append(&icon_button(&[], "add", 17, &text("background.savePreset"), move |_| {
            let can = {
                let state = own.state.borrow();
                !state["background"].is_null() && state["background"]["fill"]["type"] != "image"
            };
            if can {
                own.question(Ask::PresetName);
            }
        }));
        content.append(&head);
        let own = self.clone();
        let none = text_button(if now.is_null() { &["none", "on"] } else { &["none"] }, &text("common.none"), move |_| own.op(json!({ "op": "background", "background": null })));
        content.append(&none);

        let titles = row(&[], 0);
        titles.append(&heading("background.gradients"));
        let all = self.all_gradients.get();
        let own = self.clone();
        titles.append(&text_button(&["heading"], &text(if all { "background.showLess" } else { "background.showMore" }), move |_| {
            own.all_gradients.set(!all);
            let own = own.clone();
            gtk::glib::idle_add_local_once(move || own.show_background());
        }));
        content.append(&titles);
        let is_on = |value: &Value| if fill == value { ["swatch", "on"].as_slice() } else { &["swatch"] };
        let gradients = (0..if all { GRADIENTS } else { GRADIENTS / 2 }).map(|id| {
            let value = json!({ "type": "gradient", "id": id });
            let (shown, picture) = swatch();
            picture.replace(Some(gradient(id)));
            button(is_on(&value), &shown, &filled("background.gradientName", &[("number", &(id + 1).to_string())]), self.fills(value.clone())).upcast()
        });
        content.append(&grid(5, 11, gradients.collect()));

        content.append(&heading("background.wallpapers"));
        let (shown, picture) = swatch();
        self.load("wallpaper", &shown, &picture, true, |app| Some(desktop::wallpaper(app)?.fitted(SIDE * 2)));
        let add = |from: &'static str| {
            let own = self.clone();
            move |_: &gtk::Button| own.push(Job::Add(from.into()))
        };
        let own_picture = button(if fill["type"] == "image" { &["swatch", "on"] } else { &["swatch"] }, &shown, &text("editor.desktopPicture"), add("wallpaper"));
        let more = icon_button(&["swatch", "more"], "add", 14, &text("background.addImage"), add("background"));
        more.set_size_request(35, 35);
        content.append(&grid(5, 11, vec![own_picture.upcast(), more.upcast()]));

        content.append(&heading("background.blurred"));
        let tones = TONES.map(|tone| {
            let value = json!({ "type": "blurred", "tone": tone });
            let (shown, picture) = swatch();
            let label = self.label.clone();
            self.load(&format!("{}-{tone}", self.label), &shown, &picture, false, move |app| editor::blurred_swatch(app, &label, tone));
            let name = text(&format!("background.tone{}{}", tone[..1].to_uppercase(), &tone[1..]));
            button(is_on(&value), &shown, &filled("background.blurredName", &[("tone", &name)]), self.fills(value.clone())).upcast()
        });
        content.append(&grid(5, 11, tones.into()));

        content.append(&heading("background.plainColor"));
        let mut plain: Vec<gtk::Widget> = PLAIN.iter().map(|color| {
            let (value, shown, name) = match color {
                Some(hex) => {
                    let mut value = view::color(hex);
                    let shown = dot(&value, 16);
                    value["type"] = json!("color");
                    (value, shown, format!("#{hex}"))
                }
                None => (json!({ "type": "transparent" }), dot(&json!({}), 16), text("settings.option.transparent")),
            };
            button(if *fill == value { &["spot", "on"] } else { &["spot"] }, &shown, &name, self.fills(value.clone())).upcast()
        }).collect();
        let own = self.clone();
        plain.push(self.any_color(16, fill, move |mut color| {
            color["type"] = json!("color");
            own.set_background(json!({ "fill": color }));
        }).upcast());
        content.append(&grid(9, 9, plain));
        content.append(&rule());

        let slider = |index: usize| {
            let (name, key, most) = SLIDERS[index];
            let whole = column(&[], 0);
            whole.append(&heading(key));
            whole.append(&self.background_slider(name, &text(key), most, now[name].as_f64().unwrap_or(0.0)));
            whole
        };
        content.append(&slider(0));
        let pair = gtk::Grid::builder().column_spacing(20).column_homogeneous(true).build();
        pair.attach(&slider(1), 0, 0, 1, 1);
        let own = self.clone();
        let balance = check(&text("background.autoBalance"), now["auto_balance"] == true, move |on| own.set_background(json!({ "auto_balance": on })));
        balance.set_sensitive(!now.is_null());
        balance.set_valign(gtk::Align::End);
        balance.add_css_class("small");
        pair.attach(&balance, 1, 0, 1, 1);
        pair.attach(&slider(2), 0, 1, 1, 1);
        pair.attach(&slider(3), 1, 1, 1, 1);
        let places = column(&[], 0);
        places.append(&heading("background.alignment"));
        let shown = grid(3, 9, PLACES.iter().map(|place| self.place(now, *place)).collect());
        shown.set_sensitive(!now.is_null());
        places.append(&shown);
        pair.attach(&places, 0, 2, 1, 1);
        let ratio = column(&[], 0);
        ratio.append(&heading("background.ratio"));
        let names: Vec<String> = RATIOS.iter().map(|ratio| match ratio { None => text("common.auto"), Some((1, 1)) => "1:1".into(), other => ratio_name(*other) }).collect();
        let chosen = RATIOS.iter().position(|ratio| ratio.is_some_and(|(w, h)| now["ratio"]["w"] == w && now["ratio"]["h"] == h)).unwrap_or(0);
        let own = self.clone();
        let choice = list(&names, chosen, move |index| {
            own.set_background(json!({ "ratio": RATIOS[index].map_or(json!({ "type": "auto" }), |(w, h)| json!({ "type": "ratio", "w": w, "h": h })) }));
        });
        choice.set_sensitive(!now.is_null());
        ratio.append(&choice);
        pair.attach(&ratio, 1, 2, 1, 1);
        content.append(&pair);
        content
    }

    /// The picture of a swatch, made beside the window.
    fn load(self: &Rc<Self>, name: &str, shown: &Painter, picture: &Rc<RefCell<Option<gdk::Texture>>>, keeps: bool, make: impl FnOnce(&openshot_shared::shell::AppHandle) -> Option<Shot> + Send + 'static) {
        // An older one stands until then.
        picture.replace(KNOWN.with_borrow(|known| known.get(name).cloned()));
        if keeps && picture.borrow().is_some() {
            return;
        }
        let (name, shown, picture) = (name.to_string(), shown.clone(), picture.clone());
        work(&self.app, make, move |shot| {
            if let Some(shot) = shot {
                let made = texture(&shot);
                KNOWN.with_borrow_mut(|known| known.insert(name, made.clone()));
                picture.replace(Some(made));
                shown.queue_draw();
            }
        });
    }

    fn background_slider(self: &Rc<Self>, name: &'static str, label: &str, most: f64, value: f64) -> gtk::Scale {
        let (own, ended) = (self.clone(), self.clone());
        slide((0.0, most, if most > 1.0 { 1.0 } else { 0.01 }), value, label, move |value| {
            if !own.adjusts.replace(true) {
                if own.state.borrow()["background"].is_null() {
                    own.set_background(json!({ "padding": 0, "shadow": 0, "corners": 0 }));
                }
                own.op(json!({ "op": "beginAdjust" }));
            }
            let mut op = view::background(&own.state.borrow(), json!({ name: value }));
            op["op"] = json!("adjust");
            own.op(op);
        }, move |_| {
            ended.adjusts.set(false);
            ended.op(json!({ "op": "endAdjust" }));
        })
    }

    fn place(self: &Rc<Self>, now: &Value, (h, v, name): (&'static str, &'static str, &'static str)) -> gtk::Widget {
        let side = |place: &str| match place {
            "start" => gtk::Align::Start,
            "end" => gtk::Align::End,
            _ => gtk::Align::Center,
        };
        let is_on = if now.is_null() { h == "center" && v == "center" } else { now["alignment"]["h"] == h && now["alignment"]["v"] == v };
        let mark = row(&["mark"], 0);
        mark.set_halign(side(h));
        mark.set_valign(side(v));
        mark.set_hexpand(true);
        mark.set_size_request(7, 5);
        let own = self.clone();
        let place = button(if is_on { &["place", "on"] } else { &["place"] }, &mark, &text(&format!("alignment.{name}")), move |_| own.set_background(json!({ "alignment": { "h": h, "v": v } })));
        place.set_size_request(18, 14);
        place.upcast()
    }

    fn presets(self: &Rc<Self>, anchor: &gtk::Button) {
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
        let own = self.clone();
        self.hang(menu::list(anchor, entries, move |chosen| match chosen {
            Chosen::Nothing => {}
            Chosen::Use(background) => own.op(json!({ "op": "background", "background": background })),
            Chosen::Delete(id) => view::delete_preset(&own.app, &id),
        }));
    }
}

fn gradient(id: u32) -> gdk::Texture {
    KNOWN.with_borrow_mut(|known| {
        known.entry(format!("gradient-{id}")).or_insert_with(|| {
            let mut drawn = vec![0; (SIDE * SIDE * 4) as usize];
            openshot_shared::core::render::gradient_swatch(id as u8, SIDE, &mut drawn);
            pixels(&drawn, SIDE, SIDE, gdk::MemoryFormat::R8g8b8a8Premultiplied)
        }).clone()
    })
}
