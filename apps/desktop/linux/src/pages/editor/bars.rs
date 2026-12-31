//! The bars above and below the picture.

use super::Editor;
use crate::ui::form::{check, slide};
use crate::ui::icon::icon;
use crate::ui::painter::{Painter, rect};
use crate::ui::{button, clear, column, icon_button, labelled, line, menu, number_field, on_pull, row, text_button, words, work};
use gtk::prelude::*;
use gtk::{gdk, gsk};
use openshot_shared::app::state;
use openshot_shared::editor;
use openshot_shared::strings::text;
use openshot_shared::views::drawing::Job;
use openshot_shared::views::editor::{self as view, COLORS, Control, Does, Face, TOOLS};
use serde_json::{Value, json};
use std::rc::Rc;

fn rgba(color: &Value) -> gdk::RGBA {
    let part = |name: &str| color[name].as_f64().unwrap_or(0.0) as f32 / 255.0;
    gdk::RGBA::new(part("r"), part("g"), part("b"), part("a"))
}

/// A round spot of a colour, chequered where it is seen through.
pub fn dot(color: &Value, size: i32) -> Painter {
    let color = rgba(color);
    let dot = Painter::new(move |dot, snapshot| {
        let (w, h) = (dot.width() as f64, dot.height() as f64);
        let round = gsk::RoundedRect::from_rect(rect(0.0, 0.0, w, h), (w / 2.0) as f32);
        snapshot.push_rounded_clip(&round);
        if color.alpha() < 1.0 {
            snapshot.append_color(&gdk::RGBA::WHITE, &dot.whole());
            let gray = gdk::RGBA::new(0.72, 0.72, 0.72, 1.0);
            snapshot.append_color(&gray, &rect(w / 2.0, 0.0, w / 2.0, h / 2.0));
            snapshot.append_color(&gray, &rect(0.0, h / 2.0, w / 2.0, h / 2.0));
        }
        snapshot.append_color(&color, &dot.whole());
        snapshot.pop();
        snapshot.append_border(&round, &[0.75; 4], &[gdk::RGBA::new(1.0, 1.0, 1.0, 0.4); 4]);
    });
    dot.set_size_request(size, size);
    dot.set_halign(gtk::Align::Center);
    dot.set_valign(gtk::Align::Center);
    dot.set_can_target(false);
    dot
}

fn gap(width: i32) -> gtk::Box {
    let gap = row(&[], 0);
    gap.set_size_request(width, -1);
    gap
}

fn space() -> gtk::Box {
    let space = row(&[], 0);
    space.set_hexpand(true);
    space
}

impl Editor {
    pub fn does_on_press(self: &Rc<Self>, does: Does) -> impl Fn(&gtk::Button) + 'static {
        let own = Rc::downgrade(self);
        move |_| if let Some(own) = own.upgrade() { own.does(does.clone()) }
    }

    fn pill(self: &Rc<Self>, name: &str, hint: &str, is_on: bool, does: Does) -> gtk::Button {
        icon_button(if is_on { &["pill", "square", "on"] } else { &["pill", "square"] }, name, 16, hint, self.does_on_press(does))
    }

    /// The bars are made again when what hangs from them is closed.
    pub fn hang(self: &Rc<Self>, popover: gtk::Popover) {
        let own = Rc::downgrade(self);
        popover.connect_closed(move |_| {
            let own = own.clone();
            gtk::glib::idle_add_local_once(move || {
                if let Some(own) = own.upgrade() {
                    own.open.take();
                    own.refresh();
                }
            });
        });
        self.open.replace(Some(popover));
    }

    /// A button from which something opens.
    fn option(self: &Rc<Self>, hint: &str, face: &gtk::Widget, open: impl Fn(&Rc<Editor>, &gtk::Button) + 'static) -> gtk::Button {
        let both = row(&[], 4);
        both.set_halign(gtk::Align::Center);
        both.append(face);
        both.append(&icon("chevron", 9));
        let own = Rc::downgrade(self);
        let option = button(&["pill", "option"], &both, hint, move |button| if let Some(own) = own.upgrade() { open(&own, button) });
        option.set_size_request(44, -1);
        option
    }

    /// A colour, with its name for who asked for names.
    fn face(&self, color: &Value) -> gtk::Widget {
        let shown = dot(color, 15);
        let Some(name) = view::color_name(color).filter(|_| state(&self.app).settings().show_color_names) else { return shown.upcast() };
        let both = row(&[], 6);
        shown.set_valign(gtk::Align::Center);
        both.append(&shown);
        both.append(&words(&name, &[]));
        both.upcast()
    }

    fn control(self: &Rc<Self>, control: Control) -> gtk::Button {
        match control {
            Control::Colors { hint, now, is_fill } => self.option(&hint, &self.face(&now), move |own, button| own.palette(button, &now, is_fill)),
            Control::Widths { hint, now, widths } => self.option(&hint, icon("line", 15).upcast_ref(), move |own, button| {
                let entries = widths.iter().map(|width| {
                    let shown = row(&["width"], 0);
                    shown.set_size_request(74, (*width).min(18) as i32);
                    shown.set_valign(gtk::Align::Center);
                    Some((shown.upcast(), now == *width as f64, "", *width))
                });
                let chosen = own.clone();
                own.hang(menu::rich_list(button, entries.collect(), move |width| {
                    let op = view::style(&chosen.state.borrow(), "stroke_width", json!(width));
                    chosen.op(op);
                }));
            }),
            Control::List { hint, face, entries } => {
                let face: gtk::Widget = match face {
                    Face::Icon(name) => icon(name, 15).upcast(),
                    Face::Words(text) => words(&text, &["digits"]).upcast(),
                    Face::Dot(color) => dot(&color, 15).upcast(),
                };
                self.option(&hint, &face, move |own, button| {
                    let chosen = own.clone();
                    own.hang(menu::list(button, entries.clone(), move |does| {
                        chosen.does(does.clone());
                        if let Does::Op(op) = does
                            && op["op"] == "style"
                        {
                            chosen.restyle_typing(&op["style"]);
                        }
                    }));
                })
            }
            Control::Slider { hint, value, min, max, field } => self.option(&hint.clone(), icon("advanced", 15).upcast_ref(), move |own, button| {
                let content = column(&["slide-box"], 6);
                let name = words(&hint, &[]);
                name.set_xalign(0.0);
                content.append(&name);
                let changed = own.clone();
                let range = slide((min, max, 0.01), value, &hint, move |value| {
                    let op = view::slide_op(&changed.state.borrow(), field, value);
                    changed.op(op);
                }, |_| {});
                range.set_size_request(190, -1);
                content.append(&range);
                own.hang(menu::popover(button, &content));
            }),
            Control::Button { hint, icon, is_on, does } => self.pill(icon, &hint, is_on, does),
        }
    }

    fn color(self: &Rc<Self>, color: Value, is_fill: bool) {
        let op = view::color_op(&self.state.borrow(), is_fill, color);
        if op["op"] == "style" {
            self.restyle_typing(&op["style"]);
        }
        self.op(op);
    }

    fn palette(self: &Rc<Self>, anchor: &gtk::Button, now: &Value, is_fill: bool) {
        let content = column(&["palette"], 10);
        let popover = menu::popover(anchor, &content);
        let mut colors: Vec<(String, Value)> = if is_fill {
            vec![(text("color.black"), view::color("000000")), (text("color.white"), view::color("FFFFFF")), (text("settings.option.transparent"), json!({ "r": 0, "g": 0, "b": 0, "a": 0 }))]
        } else {
            COLORS.iter().map(|(value, name)| (text(&format!("color.{name}")), view::color(value))).collect()
        };
        if !is_fill {
            colors.extend(state(&self.app).settings().favorite_colors.iter().map(|value| (format!("#{value}"), view::color(value))));
        }
        let has_names = state(&self.app).settings().show_color_names;
        for (name, color) in colors {
            let is_now = !is_fill && view::hex(&color) == view::hex(now);
            let (own, popover) = (self.clone(), popover.clone());
            let shown = dot(&color, 26);
            let spot = button(if is_now { &["spot", "on"] } else { &["spot"] }, &shown, &name, move |_| {
                popover.popdown();
                own.color(color.clone(), is_fill);
            });
            if has_names {
                let both = row(&[], 10);
                both.append(&spot);
                both.append(&words(&name, &[]));
                content.append(&both);
            } else {
                content.append(&spot);
            }
        }
        let own = self.clone();
        content.append(&self.any_color(26, now, move |color| own.color(color, is_fill)));
        self.hang(popover);
    }

    /// Opens the desktop's own window for colours.
    pub fn any_color(self: &Rc<Self>, size: i32, now: &Value, choose: impl Fn(Value) + 'static) -> gtk::Button {
        let wheel = Painter::new(|wheel, snapshot| {
            let whole = wheel.whole();
            let round = gsk::RoundedRect::from_rect(whole, whole.width() / 2.0);
            let colors = [(1.0, 0.0, 0.0), (1.0, 1.0, 0.0), (0.0, 1.0, 0.0), (0.0, 1.0, 1.0), (0.0, 0.0, 1.0), (1.0, 0.0, 1.0), (1.0, 0.0, 0.0)];
            let stops: Vec<gsk::ColorStop> = colors.iter().enumerate().map(|(i, (r, g, b))| gsk::ColorStop::new(i as f32 / 6.0, gdk::RGBA::new(*r, *g, *b, 1.0))).collect();
            snapshot.push_rounded_clip(&round);
            snapshot.append_conic_gradient(&whole, &whole.center(), 0.0, &stops);
            snapshot.pop();
        });
        wheel.set_size_request(size, size);
        let (window, now, choose) = (self.window.clone(), rgba(now), Rc::new(choose));
        button(&["spot"], &wheel, &text("color.chooseAny"), move |_| {
            #[allow(deprecated)]
            {
                let dialog = gtk::ColorChooserDialog::new(Some(&text("common.color")), Some(&window));
                dialog.set_modal(true);
                dialog.set_use_alpha(false);
                dialog.set_rgba(&now);
                let choose = choose.clone();
                dialog.connect_response(move |dialog, response| {
                    if response == gtk::ResponseType::Ok {
                        let color = dialog.rgba();
                        let part = |v: f32| (v * 255.0).round() as u8;
                        choose(json!({ "r": part(color.red()), "g": part(color.green()), "b": part(color.blue()), "a": 255 }));
                    }
                    dialog.destroy();
                });
                dialog.present();
            }
        })
    }

    pub fn bars(self: &Rc<Self>) {
        // What is open keeps the button it hangs from.
        if self.open.borrow().is_some() {
            return;
        }
        let state = self.state.borrow().clone();
        self.look.replace(view::look(&state));
        clear(&self.top);
        if state["tool"] == "crop" { self.crop_bars(&state) } else { self.tool_bars(&state) }
    }

    fn zoom_pill(self: &Rc<Self>) -> gtk::Button {
        if self.zoom.parent().is_some() {
            self.zoom.unparent();
        }
        self.option(&text("editor.zoom"), self.zoom.upcast_ref(), |own, button| {
            let chosen = own.clone();
            own.hang(menu::list(button, view::zooms(own.canvas.percent(), own.canvas.fits()), move |does| chosen.does(does)));
        })
    }

    fn tool_bars(self: &Rc<Self>, state: &Value) {
        let top = &self.top;
        let tool = |name: &str| Does::Op(json!({ "op": "tool", "tool": name }));
        top.append(&self.pill("crop", &format!("{} (K)", text("editor.crop")), false, tool("crop")));
        let own = Rc::downgrade(self);
        top.append(&icon_button(&["pill", "square"], "addPicture", 16, &text("editor.addScreenshot"), move |button| if let Some(own) = own.upgrade() { own.add_picture(button) }));
        top.append(&self.pill("background", &format!("{} (B)", text("background.title")), self.panel.is_visible(), Does::Background));
        top.append(&gap(6));
        let strip = row(&["strip-of-tools"], 0);
        strip.set_valign(gtk::Align::Center);
        for (name, picture, label, key) in TOOLS {
            let classes: &[&str] = if state["tool"] == name { &["tool", "on"] } else { &["tool"] };
            strip.append(&icon_button(classes, picture, 16, &format!("{} ({})", text(&format!("tool.{label}")), key.to_uppercase()), self.does_on_press(tool(name))));
        }
        top.append(&strip);
        top.append(&gap(6));
        for control in view::options(state) {
            top.append(&self.control(control));
        }
        top.append(&space());
        top.append(&text_button(&["pill"], &text("editor.saveAs"), self.does_on_press(Does::Leave("saveAs"))));
        let done = text_button(&["pill", "main"], &text("common.done"), self.does_on_press(Does::Leave("done")));
        done.set_tooltip_text(Some(&text("editor.doneHint")));
        top.append(&done);

        let start = row(&[], 6);
        start.append(&self.zoom_pill());
        self.foot.set_start_widget(Some(&start));
        let inner = row(&[], 10);
        inner.append(&icon("grip", 12));
        inner.append(&words(&text("editor.dragMe"), &[]));
        inner.append(&icon("grip", 12));
        let drag = button(&["pill", "drag-me"], &inner, &text("editor.dragMeHint"), |_| {});
        let own = Rc::downgrade(self);
        on_pull(&drag, move |_| {
            let Some(own) = own.upgrade() else { return };
            own.commit();
            let label = own.label.clone();
            work(&own.app, move |app| app.window(&label).map(|window| editor::editor_drag(app, &window)), |_| {});
        });
        self.foot.set_center_widget(Some(&drag));
        let end = row(&[], 6);
        end.append(&self.pill("share", &text("common.upload"), false, Does::Leave("upload")));
        end.append(&self.pill("pin", &text("common.pinToScreen"), false, Does::Leave("pin")));
        end.append(&self.pill("copy", &text("common.copy"), false, Does::Leave("copy")));
        self.foot.set_end_widget(Some(&end));
    }

    fn crop_bars(self: &Rc<Self>, state: &Value) {
        let top = &self.top;
        let op = |value: Value| Does::Op(value);
        let side = |name: &str| state["crop"][name].as_f64().unwrap_or(0.0).round();
        let (w, h) = (side("w"), side("h"));
        top.append(&space());
        top.append(&self.pill("crop", &text("editor.crop"), true, op(json!({ "op": "cancelCrop" }))));
        top.append(&self.control(view::crop_ratio(state)));
        let field = |is_width: bool| {
            let own = Rc::downgrade(self);
            let field = number_field(&text(if is_width { "editor.width" } else { "editor.height" }), move |value| {
                if let Some(own) = own.upgrade() {
                    own.op(json!({ "op": "cropSize", "w": if is_width { value } else { w } as u32, "h": if is_width { h } else { value } as u32 }));
                }
            });
            field.set_text(&if is_width { w } else { h }.to_string());
            field
        };
        top.append(&field(true));
        top.append(&self.pill("swap", &text("editor.swapSides"), false, op(json!({ "op": "cropSize", "w": h as u32, "h": w as u32 }))));
        top.append(&field(false));
        top.append(&self.control(Control::Colors { hint: text("editor.canvasFill"), now: state["canvasFill"].clone(), is_fill: true }));
        top.append(&self.pill("rotate", &text("editor.rotateLeft"), false, op(json!({ "op": "rotate" }))));
        let flip = self.pill("flip", &text("editor.flipHint"), false, op(json!({ "op": "flip", "vertical": false })));
        // With Alt it is turned upside down.
        let upside = gtk::GestureClick::builder().propagation_phase(gtk::PropagationPhase::Capture).build();
        let own = Rc::downgrade(self);
        upside.connect_pressed(move |click, _, _, _| {
            if click.current_event_state().contains(gdk::ModifierType::ALT_MASK)
                && let Some(own) = own.upgrade()
            {
                click.set_state(gtk::EventSequenceState::Claimed);
                own.op(json!({ "op": "flip", "vertical": true }));
            }
        });
        flip.add_controller(upside);
        top.append(&flip);
        top.append(&words(&text("editor.imageSizeLabel"), &[]));
        top.append(&self.control(view::output_size(state)));
        top.append(&space());
        top.append(&text_button(&["pill"], &text("common.cancel"), self.does_on_press(op(json!({ "op": "cancelCrop" })))));
        top.append(&text_button(&["pill", "main"], &text("editor.crop"), self.does_on_press(op(json!({ "op": "applyCrop" })))));

        let start = row(&[], 12);
        start.append(&self.zoom_pill());
        let own = Rc::downgrade(self);
        let snaps = check(&text("editor.snapToEdges"), state["snapping"] == true, move |on| if let Some(own) = own.upgrade() { own.op(json!({ "op": "snapping", "on": on })) });
        snaps.set_tooltip_text(Some(&text("editor.snapHint")));
        start.append(&snaps);
        self.foot.set_start_widget(Some(&start));
        self.foot.set_center_widget(None::<&gtk::Widget>);
        let revert = text_button(&["pill"], &text("editor.revert"), self.does_on_press(op(json!({ "op": "revert" }))));
        revert.set_sensitive(state["canRevert"] == true);
        self.foot.set_end_widget(Some(&revert));
    }

    fn add_picture(self: &Rc<Self>, anchor: &gtk::Button) {
        let entry = |name: &str, label: &str, from: &str| Some((labelled(name, 14, label).upcast(), false, "", from.to_string()));
        let mut entries = vec![entry("file", &text("editor.fromFile"), "object"), entry("copy", &text("mainMenu.paste"), "paste")];
        let others = view::others(&self.app, &self.label);
        if !others.is_empty() {
            entries.push(None);
        }
        entries.extend(others.iter().map(|(id, name)| entry("wallpaper", name, id)));
        let own = self.clone();
        self.hang(menu::rich_list(anchor, entries, move |from| own.push(Job::Add(from))));
    }
}

/// A line between two parts of the panel.
pub fn rule() -> gtk::Separator {
    let rule = line(gtk::Orientation::Horizontal);
    rule.set_margin_top(18);
    rule
}
