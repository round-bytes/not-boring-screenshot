//! Trims a recording. The shared part decodes each picture.

use super::Page;
use crate::ui::form::{list, slide};
use crate::ui::icon::icon;
use crate::ui::painter::{Painter, rect};
use crate::ui::{AZURE, column, icon_button, number_field, on_keys, row, text_button, texture, words, work};
use gtk::prelude::*;
use gtk::{gdk, glib, graphene, gsk};
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::strings::{filled, text};
use openshot_shared::trim;
use openshot_shared::views::trimming::{QUALITIES, Trim};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::Instant;

/// How many pictures the strip shows.
const PICTURES: usize = 10;
/// The width of the yellow ends.
const END: f64 = 11.0;

struct Editor {
    app: AppHandle,
    label: String,
    trim: RefCell<Trim>,
    root: gtk::Box,
    screen: gtk::Picture,
    time: gtk::Label,
    size: gtk::Label,
    reel: Painter,
    play: gtk::Button,
    pictures: RefCell<Vec<gdk::Texture>>,
    /// The picture that is wanted next while one is decoded.
    wanted: Cell<Option<f64>>,
    loads: Cell<bool>,
    /// When the picture at 0 would have been shown.
    began: Cell<Option<Instant>>,
    /// The end that the arrow keys move.
    held: Cell<Option<bool>>,
}

impl Editor {
    fn load(&self, time: f64, side: u32, then: impl FnOnce(Option<Shot>) + 'static) {
        let label = self.label.clone();
        work(&self.app, move |app| trim::picture(app, &label, time, side), then);
    }

    /// Shows the picture at `now`; while one is decoded only the newest wish
    /// is kept.
    fn show(self: &Rc<Self>) {
        let now = {
            let trim = self.trim.borrow();
            self.time.set_label(&trim.length());
            self.size.set_label(&trim.estimate());
            trim.now
        };
        self.reel.queue_draw();
        self.wanted.set(Some(now));
        self.next();
    }

    fn next(self: &Rc<Self>) {
        if self.loads.get() {
            return;
        }
        let Some(time) = self.wanted.take() else { return };
        self.loads.set(true);
        let own = self.clone();
        self.load(time, 1280, move |shot| {
            own.loads.set(false);
            if let Some(shot) = shot {
                own.screen.set_paintable(Some(&texture(&shot)));
            }
            own.next();
        });
    }

    fn change(self: &Rc<Self>, change: impl FnOnce(&mut Trim)) {
        change(&mut self.trim.borrow_mut());
        self.show();
    }

    fn stop(&self) {
        if self.began.take().is_some() {
            self.play.set_child(Some(&icon("play", 14)));
        }
    }

    fn toggle(self: &Rc<Self>) {
        if self.began.get().is_some() {
            return self.stop();
        }
        let from = {
            let mut trim = self.trim.borrow_mut();
            if trim.now >= trim.end - 0.05 || trim.now < trim.start {
                trim.now = trim.start;
            }
            trim.now
        };
        let began = Instant::now() - std::time::Duration::from_secs_f64(from);
        self.began.set(Some(began));
        self.play.set_child(Some(&icon("pause", 14)));
        let own = Rc::downgrade(self);
        self.reel.add_tick_callback(move |_, _| {
            let Some(own) = own.upgrade().filter(|own| own.began.get() == Some(began)) else { return glib::ControlFlow::Break };
            let at = began.elapsed().as_secs_f64();
            own.change(|trim| trim.seek(at));
            if at < own.trim.borrow().end {
                return glib::ControlFlow::Continue;
            }
            own.stop();
            glib::ControlFlow::Break
        });
    }

    fn draw(&self, reel: &Painter, snapshot: &gtk::Snapshot) {
        let trim = self.trim.borrow();
        let (w, h) = (reel.width() as f64, reel.height() as f64);
        let part = |seconds: f64| seconds / trim.duration * w;
        let whole = gsk::RoundedRect::from_rect(rect(0.0, 0.0, w, h), 6.0);
        snapshot.push_rounded_clip(&whole);
        snapshot.append_color(&gdk::RGBA::BLACK, &reel.whole());
        let each = w / PICTURES as f64;
        for (index, picture) in self.pictures.borrow().iter().enumerate() {
            let place = rect(index as f64 * each, 0.0, each, h);
            // It covers its place, and keeps its shape.
            let scale = (each / picture.width() as f64).max(h / picture.height() as f64);
            let (pw, ph) = (picture.width() as f64 * scale, picture.height() as f64 * scale);
            snapshot.push_clip(&place);
            snapshot.append_texture(picture, &rect(index as f64 * each + (each - pw) / 2.0, (h - ph) / 2.0, pw, ph));
            snapshot.pop();
        }
        let (start, end) = (part(trim.start), part(trim.end));
        let dark = gdk::RGBA::new(0.0, 0.0, 0.0, 0.6);
        snapshot.append_color(&dark, &rect(0.0, 0.0, start, h));
        snapshot.append_color(&dark, &rect(end, 0.0, w - end, h));
        let yellow = gdk::RGBA::new(0.969, 0.808, 0.275, 1.0);
        snapshot.append_color(&yellow, &rect(start, 0.0, end - start, 3.0));
        snapshot.append_color(&yellow, &rect(start, h - 3.0, end - start, 3.0));
        for (x, is_first) in [(start, true), (end - END, false)] {
            let r = graphene::Size::new(6.0, 6.0);
            let none = graphene::Size::zero();
            let corners = if is_first { [r, none, none, r] } else { [none, r, r, none] };
            snapshot.push_rounded_clip(&gsk::RoundedRect::new(rect(x, 0.0, END, h), corners[0], corners[1], corners[2], corners[3]));
            snapshot.append_color(&yellow, &rect(x, 0.0, END, h));
            snapshot.pop();
            snapshot.append_color(&gdk::RGBA::new(0.0, 0.0, 0.0, 0.5), &rect(x + 4.5, h / 2.0 - 7.0, 2.0, 14.0));
        }
        snapshot.pop();
        if let Some(first) = self.held.get().filter(|_| reel.has_focus()) {
            let x = if first { start } else { end - END };
            snapshot.append_border(&gsk::RoundedRect::from_rect(rect(x - 1.0, -1.0, END + 2.0, h + 2.0), 6.0), &[2.0; 4], &[AZURE; 4]);
        }
        snapshot.append_color(&gdk::RGBA::WHITE, &rect(part(trim.now) - 1.0, -3.0, 2.0, h + 6.0));
    }

    fn move_to(self: &Rc<Self>, x: f64) {
        let held = self.held.get();
        let at = x / self.reel.width() as f64 * self.trim.borrow().duration;
        self.change(|trim| match held {
            Some(true) => trim.set_start(at),
            Some(false) => trim.set_end(at),
            None => trim.seek(at),
        });
    }

    fn save(self: &Rc<Self>, elsewhere: bool) {
        self.stop();
        self.root.set_sensitive(false);
        let (label, trim, own) = (self.label.clone(), self.trim.borrow().clone(), self.clone());
        let save = move |app: &AppHandle| match app.window(&label) {
            Some(window) => trim::trim_save(app, &window, trim.start, trim.end, trim.width, trim.height, QUALITIES[trim.quality].1, elsewhere),
            None => Ok(false),
        };
        work(&self.app, save, move |saved| {
            own.root.set_sensitive(true);
            match saved {
                Err(error) => own.time.set_label(&error),
                Ok(_) => own.time.set_label(&own.trim.borrow().length()),
            }
        });
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str) -> Page {
    let root = column(&["trim"], 0);
    let state = app.window(label).and_then(|window| trim::trim_state(app, &window).ok()).unwrap_or_default();
    let number = |name: &str| state[name].as_f64().unwrap_or(0.0);
    let trim = Trim::new(number("duration").max(0.01), number("width") as u32, number("height") as u32, number("size") as u64);
    let screen = gtk::Picture::new();
    screen.set_can_shrink(true);
    screen.set_vexpand(true);
    screen.add_css_class("movie");
    let time = words("", &["soft", "digits"]);
    let size = words("", &["soft", "digits"]);
    let reel = Painter::new(|_, _| {});
    reel.set_hexpand(true);
    reel.set_size_request(-1, 44);
    reel.set_focusable(true);
    reel.set_tooltip_text(Some(&text("trim.hint")));
    let own: Rc<RefCell<Option<Rc<Editor>>>> = Rc::default();
    let with = |run: fn(&Rc<Editor>)| {
        let own = own.clone();
        move |_: &gtk::Button| {
            let editor = own.borrow().clone();
            if let Some(editor) = editor {
                run(&editor);
            }
        }
    };
    let play = icon_button(&["pill", "square"], "play", 14, &text("trim.play"), with(Editor::toggle));
    let editor = Rc::new(Editor {
        app: app.clone(), label: label.into(), trim: RefCell::new(trim), root: root.clone(), screen: screen.clone(), time: time.clone(), size: size.clone(),
        reel: reel.clone(), play: play.clone(), pictures: RefCell::default(), wanted: Cell::new(None), loads: Cell::new(false), began: Cell::new(None), held: Cell::new(None),
    });
    own.replace(Some(editor.clone()));
    root.connect_unrealize(move |_| {
        // The window is gone; what plays stops.
        if let Some(editor) = own.take() {
            editor.stop();
        }
    });
    reel.set_draw({
        let editor = Rc::downgrade(&editor);
        move |reel, snapshot| if let Some(editor) = editor.upgrade() { editor.draw(reel, snapshot) }
    });
    let pull = gtk::GestureDrag::new();
    pull.connect_drag_begin({
        let editor = editor.clone();
        move |_, x, _| {
            editor.stop();
            editor.reel.grab_focus();
            let held = {
                let trim = editor.trim.borrow();
                let w = editor.reel.width() as f64;
                let (start, end) = (trim.start / trim.duration * w, trim.end / trim.duration * w);
                if (start - 5.0..start + END + 3.0).contains(&x) { Some(true) } else if (end - END - 3.0..end + 5.0).contains(&x) { Some(false) } else { None }
            };
            editor.held.set(held);
            editor.move_to(x);
        }
    });
    pull.connect_drag_update({
        let editor = editor.clone();
        move |pull, x, _| if let Some((from, _)) = pull.start_point() { editor.move_to(from + x) }
    });
    reel.add_controller(pull);
    let pointer = gtk::EventControllerMotion::new();
    pointer.connect_motion({
        let editor = Rc::downgrade(&editor);
        move |_, x, _| {
            let Some(editor) = editor.upgrade() else { return };
            let trim = editor.trim.borrow();
            let w = editor.reel.width() as f64;
            let near = [trim.start / trim.duration * w + END / 2.0, trim.end / trim.duration * w - END / 2.0].iter().any(|end| (end - x).abs() < 9.0);
            editor.reel.set_cursor_from_name(Some(if near { "ew-resize" } else { "default" }));
        }
    });
    reel.add_controller(pointer);

    let below = column(&["below"], 12);
    below.append(&time);
    let lane = row(&[], 10);
    lane.append(&play);
    lane.append(&reel);
    below.append(&lane);
    let group = gtk::Grid::builder().row_spacing(9).column_spacing(12).build();
    group.add_css_class("group-box");
    let name = |key: &str| {
        let name = words(&text(key), &[]);
        name.set_xalign(1.0);
        name
    };
    let quality = row(&[], 10);
    let quality_name = words(&editor.trim.borrow().quality_name(), &[]);
    let range = slide((0.0, QUALITIES.len() as f64 - 1.0, 1.0), QUALITIES.len() as f64 - 1.0, &text("video.qualityLabel"), {
        let (editor, quality_name) = (editor.clone(), quality_name.clone());
        move |value| {
            let mut trim = editor.trim.borrow_mut();
            trim.quality = value as usize;
            quality_name.set_label(&trim.quality_name());
            editor.size.set_label(&trim.estimate());
        }
    }, |_| {});
    range.set_size_request(190, -1);
    quality.append(&range);
    quality.append(&quality_name);
    group.attach(&name("video.qualityLabel"), 0, 0, 1, 1);
    group.attach(&quality, 1, 0, 1, 1);
    let dimensions = row(&[], 10);
    let fields: Rc<RefCell<Vec<gtk::Entry>>> = Rc::default();
    let fill = {
        let (editor, fields) = (editor.clone(), fields.clone());
        Rc::new(move || {
            let trim = editor.trim.borrow();
            editor.size.set_label(&trim.estimate());
            for (field, value) in fields.borrow().iter().zip([trim.width, trim.height]) {
                field.set_text(&value.to_string());
            }
        })
    };
    let sizes = editor.trim.borrow().sizes();
    let last = sizes.len() - 1;
    let choice = list(&sizes, 0, {
        let (editor, fill) = (editor.clone(), fill.clone());
        move |index| {
            editor.trim.borrow_mut().choose_size(index);
            fill();
        }
    });
    for is_width in [true, false] {
        let (editor, fill, choice) = (editor.clone(), fill.clone(), choice.clone());
        fields.borrow_mut().push(number_field(&text(if is_width { "editor.width" } else { "editor.height" }), move |value| {
            {
                let mut trim = editor.trim.borrow_mut();
                if is_width { trim.set_width(value as u32) } else { trim.set_height(value as u32) }
            }
            choice.set_selected(last as u32);
            fill();
        }));
    }
    dimensions.append(&choice);
    dimensions.append(&fields.borrow()[0]);
    dimensions.append(&words("×", &[]));
    dimensions.append(&fields.borrow()[1]);
    fill();
    group.attach(&name("video.dimensions"), 0, 1, 1, 1);
    group.attach(&dimensions, 1, 1, 1, 1);
    below.append(&group);
    let ends = row(&[], 8);
    let close = {
        let (app, label) = (app.clone(), label.to_string());
        Rc::new(move || openshot_shared::windows::close(&app, &label))
    };
    ends.append(&text_button(&["pill"], &text("common.cancel"), {
        let close = close.clone();
        move |_| close()
    }));
    size.set_hexpand(true);
    size.set_xalign(0.0);
    ends.append(&size);
    for (key, elsewhere) in [("common.saveAs", true), ("common.done", false)] {
        let editor = editor.clone();
        ends.append(&text_button(if elsewhere { &["pill"] } else { &["pill", "main"] }, &text(key), move |_| editor.save(elsewhere)));
    }
    below.append(&ends);
    root.append(&screen);
    root.append(&below);

    on_keys(window, {
        let editor = Rc::downgrade(&editor);
        move |key, _| {
            let Some(editor) = editor.upgrade() else { return false };
            if fields.borrow().iter().any(|field| field.focus_child().is_some()) {
                return false;
            }
            let step = match key {
                " " => {
                    editor.toggle();
                    return true;
                }
                "escape" => {
                    close();
                    return true;
                }
                "left" => -0.1,
                "right" => 0.1,
                _ => return false,
            };
            let held = editor.held.get().filter(|_| editor.reel.has_focus());
            editor.change(|trim| match held {
                Some(true) => trim.set_start(trim.start + step),
                Some(false) => trim.set_end(trim.end + step),
                None => trim.seek(trim.now + step),
            });
            true
        }
    });

    editor.show();
    more_pictures(&editor, 0);
    let editor = Rc::downgrade(&editor);
    Page::hearing(&root, move |event, payload| {
        if let Some(editor) = editor.upgrade().filter(|_| event == "trim") {
            editor.time.set_label(&filled("trim.progress", &[("percent", &payload.to_string())]));
        }
    })
}

/// The strip's pictures, one after another.
fn more_pictures(editor: &Rc<Editor>, index: usize) {
    if index == PICTURES {
        return;
    }
    let time = (index as f64 + 0.5) / PICTURES as f64 * editor.trim.borrow().duration;
    let own = Rc::downgrade(editor);
    editor.load(time, 160, move |shot| {
        let Some(own) = own.upgrade() else { return };
        if let Some(shot) = shot {
            own.pictures.borrow_mut().push(texture(&shot));
            own.reel.queue_draw();
        }
        more_pictures(&own, index + 1);
    });
}
