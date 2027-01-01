//! The frozen screen on which the user chooses what to capture.

use super::Page;
use super::dim::around;
use crate::ui::icon::icon;
use crate::ui::painter::{Painter, rect};
use crate::ui::{AZURE, button, clear, column, held, icon_button, labelled, line, menu, number_field, on_keys, pixels, row, texture, words};
use gtk::prelude::*;
use gtk::{gdk, glib, graphene, gsk};
use openshot_shared::app::{state, tell};
use openshot_shared::flow::{self, Choice, Purpose};
use openshot_shared::settings::Settings;
use openshot_shared::settings_window::change_settings;
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::strings::text;
use openshot_shared::views::Choice as Entry;
use openshot_shared::views::area::{Chooser, Does, Key, LENS, Opening, Panels, RATIOS, Rect, Shade, magnified, ratio_name};
use serde_json::json;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

struct Overlay {
    app: AppHandle,
    display: usize,
    shot: Shot,
    chooser: RefCell<Chooser>,
    settings: RefCell<Settings>,
    command: Cell<bool>,
    is_done: Cell<bool>,
    root: gtk::Overlay,
    canvas: Painter,
    /// What stands by the frame.
    floating: gtk::Fixed,
    row: gtk::Box,
    shown: Cell<Option<Panels>>,
    fields: RefCell<Vec<gtk::Entry>>,
    say: gtk::Label,
}

fn point(x: f64, y: f64) -> graphene::Point {
    graphene::Point::new(x as f32, y as f32)
}

/// Small words on the screen itself, with `x`, `y` at their upper left.
fn write(widget: &Painter, snapshot: &gtk::Snapshot, text: &str, x: f64, y: f64) {
    let layout = widget.create_pango_layout(Some(text));
    let mut font = widget.pango_context().font_description().unwrap_or_default();
    font.set_absolute_size(11.0 * gtk::pango::SCALE as f64);
    layout.set_font_description(Some(&font));
    let shadow = gsk::Shadow::new(gdk::RGBA::BLACK, 0.0, 0.0, 3.0);
    snapshot.push_shadow(&[shadow, shadow]);
    snapshot.save();
    snapshot.translate(&point(x, y));
    snapshot.append_layout(&layout, &gdk::RGBA::WHITE);
    snapshot.restore();
    snapshot.pop();
}

impl Overlay {
    /// Pixels to a point of the page.
    fn k(&self) -> f64 {
        let width = self.canvas.width() as f64;
        if width < 200.0 { self.canvas.scale_factor() as f64 } else { self.shot.width as f64 / width }
    }

    fn draw(&self, canvas: &Painter, snapshot: &gtk::Snapshot, screen: &gdk::Texture) {
        let k = self.k();
        let chooser = self.chooser.borrow();
        let settings = self.settings.borrow();
        let (w, h) = (canvas.width() as f64, canvas.height() as f64);
        snapshot.append_texture(screen, &canvas.whole());
        let shrunk = |r: Rect| (r.x / k, r.y / k, r.w / k, r.h / k);
        match chooser.shade() {
            Shade::None => {}
            Shade::All => snapshot.append_color(&gdk::RGBA::new(0.0, 0.0, 0.0, 0.5), &canvas.whole()),
            Shade::Around(r, shade) => around(snapshot, (w, h), shrunk(r), shade as f32),
            Shade::Tint(r) => {
                let r = shrunk(r);
                snapshot.append_color(&gdk::RGBA::new(0.608, 0.608, 0.608, 0.26), &rect(r.0, r.1, r.2, r.3));
            }
        }
        if let Some(found) = chooser.pointed() {
            let (x, y, w, h) = shrunk(found.area);
            let round = gsk::RoundedRect::from_rect(rect(x, y, w, h), 10.0);
            snapshot.push_rounded_clip(&round);
            snapshot.append_color(&gdk::RGBA::new(0.118, 0.533, 1.0, 0.28), &rect(x, y, w, h));
            snapshot.pop();
            snapshot.append_border(&round, &[2.0; 4], &[AZURE; 4]);
            let layout = canvas.create_pango_layout(Some(&found.title));
            layout.set_width(((w * 0.9 - 24.0).max(20.0) * gtk::pango::SCALE as f64) as i32);
            layout.set_ellipsize(gtk::pango::EllipsizeMode::End);
            let (tw, th) = layout.pixel_size();
            let (bw, bh) = (tw as f64 + 24.0, th as f64 + 10.0);
            let (bx, by) = (x + (w - bw) / 2.0, y + h - 14.0 - bh);
            snapshot.push_rounded_clip(&gsk::RoundedRect::from_rect(rect(bx, by, bw, bh), 12.0));
            snapshot.append_color(&gdk::RGBA::new(0.0, 0.0, 0.0, 0.6), &rect(bx, by, bw, bh));
            snapshot.pop();
            snapshot.save();
            snapshot.translate(&point(bx + 12.0, by + 5.0));
            snapshot.append_layout(&layout, &gdk::RGBA::WHITE);
            snapshot.restore();
        }
        if let Some(frame) = chooser.frame {
            draw_frame(snapshot, shrunk(frame));
        }
        let Some((x, y)) = chooser.pointer.filter(|_| chooser.aims()).map(|(x, y)| (x / k, y / k)) else { return };
        if settings.crosshair_mode == "always" || (settings.crosshair_mode == "command" && self.command.get()) {
            snapshot.push_blend(gsk::BlendMode::Difference);
            snapshot.append_texture(screen, &canvas.whole());
            snapshot.pop();
            let gray = gdk::RGBA::new(1.0, 1.0, 1.0, 0.75);
            snapshot.append_color(&gray, &rect(0.0, y.floor(), w, 1.0));
            snapshot.append_color(&gray, &rect(x.floor(), 0.0, 1.0, h));
            snapshot.pop();
        }
        if let Some(drawn) = chooser.drawn {
            write(canvas, snapshot, &format!("{}\n{}", drawn.w, drawn.h), (x + 12.0).min(w - 40.0), (y + 10.0).min(h - 30.0));
        }
        if settings.show_magnifier {
            let side = LENS as f64;
            let gx = if x + 20.0 + side < w { x + 20.0 } else { x - 20.0 - side };
            let gy = if y + 20.0 + side < h { y + 20.0 } else { y - 20.0 - side };
            let place = rect(gx.round(), gy.round(), side, side);
            let round = gsk::RoundedRect::from_rect(place, 9.0);
            snapshot.append_outset_shadow(&round, &gdk::RGBA::new(0.0, 0.0, 0.0, 0.5), 0.0, 4.0, 0.0, 18.0);
            snapshot.append_outset_shadow(&round, &gdk::RGBA::new(1.0, 1.0, 1.0, 0.5), 0.0, 0.0, 1.0, 0.0);
            let lens = magnified(&self.shot, x * k, y * k);
            snapshot.push_rounded_clip(&round);
            snapshot.append_texture(&pixels(&lens, LENS as u32, LENS as u32, gdk::MemoryFormat::R8g8b8a8), &place);
            snapshot.pop();
            // The pixel in the middle.
            let (mx, my) = (gx.round() + 63.0, gy.round() + 63.0);
            let ring = |by: f64| gsk::RoundedRect::from_rect(rect(mx - by, my - by, 7.0 + 2.0 * by, 7.0 + 2.0 * by), 0.0);
            snapshot.append_border(&ring(2.0), &[1.0; 4], &[gdk::RGBA::new(0.0, 0.0, 0.0, 0.6); 4]);
            snapshot.append_border(&ring(1.0), &[1.0; 4], &[gdk::RGBA::WHITE; 4]);
        }
    }

    fn act(self: &Rc<Self>, does: Does) {
        match does {
            Does::Nothing => {}
            Does::Cancel => flow::overlay_cancel(&self.app),
            Does::Claim => tell(&self.app, "claimed", self.display),
            Does::Finish { choice, area, window, plain } => {
                if !self.is_done.replace(true) {
                    flow::overlay_finish(&self.app, self.display, choice, area, window, plain);
                }
                return;
            }
        }
        self.refresh();
    }

    fn choose(self: &Rc<Self>, choice: Choice) {
        let does = self.chooser.borrow().choose(choice, held(&self.root).contains(gdk::ModifierType::SHIFT_MASK));
        self.act(does);
    }

    /// The panels and the drawing as the chooser has it now.
    fn refresh(self: &Rc<Self>) {
        let (panels, frame, is_drawing, cursor) = {
            let chooser = self.chooser.borrow();
            (chooser.panels, chooser.frame, chooser.is_drawing(), chooser.cursor(self.k()))
        };
        self.canvas.queue_draw();
        self.root.set_cursor_from_name(Some(cursor));
        let shows = frame.filter(|_| !is_drawing).map(|_| panels);
        if self.shown.replace(shows) != shows {
            clear(&self.row);
            self.fields.take();
            match shows {
                Some(Panels::AllInOne) => self.all_in_one(),
                Some(Panels::Record) => self.record(),
                Some(Panels::Scrolling) => self.scrolling(),
                None => {}
            }
        }
        self.floating.set_visible(shows.is_some());
        if frame.is_some() || is_drawing {
            self.say.set_visible(false);
        }
        let Some(frame) = frame else { return };
        for (field, value) in self.fields.borrow().iter().zip([frame.w, frame.h]) {
            if !field.has_focus() && field.focus_child().is_none() {
                field.set_text(&value.to_string());
            }
        }
        let size = self.row.preferred_size().1;
        let (x, y) = self.chooser.borrow().place_panels((size.width() as f64, size.height() as f64), self.k());
        self.floating.move_(&self.row, x.round(), y.round());
    }

    fn change(self: &Rc<Self>, change: impl FnOnce(&mut Chooser)) {
        change(&mut self.chooser.borrow_mut());
        self.refresh();
    }

    fn size_fields(self: &Rc<Self>, holder: &gtk::Box) {
        let field = |is_width: bool, hint: &str| {
            let overlay = Rc::downgrade(self);
            number_field(&text(hint), move |value| {
                if let Some(overlay) = overlay.upgrade() {
                    overlay.change(|c| c.resize_side(is_width, value));
                }
            })
        };
        let fields = vec![field(true, "editor.width"), field(false, "editor.height")];
        holder.append(&fields[0]);
        holder.append(&words("×", &[]));
        holder.append(&fields[1]);
        self.fields.replace(fields);
    }

    fn does(self: &Rc<Self>, run: impl Fn(&Rc<Overlay>, &gtk::Button) + 'static) -> impl Fn(&gtk::Button) + 'static {
        let overlay = Rc::downgrade(self);
        move |button| {
            if let Some(overlay) = overlay.upgrade() {
                run(&overlay, button);
            }
        }
    }

    fn ratios(self: &Rc<Self>, anchor: &gtk::Button) {
        let now = self.chooser.borrow().ratio;
        let value = |ratio: Option<(u32, u32)>| ratio.map_or(0.0, |(w, h)| w as f64 / h as f64);
        let mut entries = vec![];
        for ratio in RATIOS {
            entries.push(Some(Entry::new(ratio_name(ratio), (value(ratio) - now).abs() < 1e-6, value(ratio))));
            if ratio.is_none() {
                entries.push(None);
            }
        }
        let overlay = self.clone();
        menu::list(anchor, entries, move |ratio| overlay.change(|c| c.set_ratio(ratio)));
    }

    fn all_in_one(self: &Rc<Self>) {
        let modes = row(&["panel", "modes"], 0);
        let mode = |name: &str, label: &str, run: Box<dyn Fn(&Rc<Overlay>)>| {
            let both = column(&[], 4);
            both.set_valign(gtk::Align::Center);
            both.append(&icon(name, 17));
            both.append(&words(label, &[]));
            modes.append(&button(&[], &both, "", self.does(move |overlay, _| run(overlay))));
        };
        mode("area", &text("allInOne.area"), Box::new(|o| o.choose(Choice::Area)));
        mode("fullscreen", &text("allInOne.fullscreen"), Box::new(|o| o.choose(Choice::Fullscreen)));
        mode("window", &text("allInOne.window"), Box::new(|o| o.change(Chooser::pick_window)));
        mode("scrolling", &text("allInOne.scrolling"), Box::new(|o| o.choose(Choice::Scrolling)));
        mode("timer", &text("allInOne.timer"), Box::new(|o| o.choose(Choice::Timer)));
        modes.append(&line(gtk::Orientation::Vertical));
        mode("ocr", "OCR", Box::new(|o| o.choose(Choice::Text)));
        mode("camera", &text("settings.tab.recording"), Box::new(|o| o.change(|c| c.panels = Panels::Record)));
        let sizes = row(&["panel", "sizes"], 7);
        self.size_fields(&sizes);
        sizes.append(&icon_button(&[], "expand", 15, &text("allInOne.wholeScreen"), self.does(|o, _| o.change(Chooser::whole_screen))));
        sizes.append(&line(gtk::Orientation::Vertical));
        let both = row(&[], 3);
        both.append(&icon("crop", 15));
        both.append(&icon("chevron", 10));
        sizes.append(&button(&[], &both, &text("editor.aspectRatio"), self.does(|o, button| o.ratios(button))));
        self.row.append(&modes);
        self.row.append(&sizes);
    }

    fn flip(&self, name: &str, now: bool) {
        change_settings(&self.app, json!({ name: !now }).as_object().cloned().unwrap_or_default());
        self.settings.replace(state(&self.app).settings());
    }

    fn record(self: &Rc<Self>) {
        let both = column(&["record"], 8);
        both.set_size_request(255, -1);
        let grid = column(&["panel"], 0);
        grid.set_overflow(gtk::Overflow::Hidden);
        let upper = row(&[], 0);
        let options = icon_button(&["cell"], "advanced", 16, &text("recording.options"), self.does(|o, button| {
            let settings = state(&o.app).settings();
            let entries = vec![
                Some(Entry::new(text("recording.menuShowCountdown"), settings.show_recording_countdown, 0)),
                Some(Entry::new(text("recording.menuDimScreen"), settings.dim_screen_while_recording, 1)),
                None,
                Some(Entry::new(text("recording.recordWindow"), false, 2)),
            ];
            let o = o.clone();
            menu::list(button, entries, move |chosen| match chosen {
                0 => o.flip("showRecordingCountdown", settings.show_recording_countdown),
                1 => o.flip("dimScreenWhileRecording", settings.dim_screen_while_recording),
                _ => o.change(Chooser::pick_window),
            });
        }));
        options.set_size_request(51, -1);
        let middle = row(&["middle"], 6);
        middle.set_hexpand(true);
        middle.set_halign(gtk::Align::Center);
        self.size_fields(&middle);
        middle.append(&icon_button(&[], "expand", 14, &text("allInOne.wholeScreen"), self.does(|o, _| o.change(Chooser::whole_screen))));
        let ratio = icon_button(&["cell"], "crop", 15, &text("editor.aspectRatio"), self.does(|o, button| o.ratios(button)));
        ratio.set_size_request(51, -1);
        upper.append(&options);
        upper.append(&line(gtk::Orientation::Vertical));
        upper.append(&middle);
        upper.append(&line(gtk::Orientation::Vertical));
        upper.append(&ratio);
        grid.append(&upper);
        grid.append(&line(gtk::Orientation::Horizontal));
        let choices = row(&[], 0);
        choices.set_homogeneous(true);
        for (name, picture, label) in [
            ("showCursorInRecordings", "move", "recording.menuShowCursor"),
            ("highlightClicks", "pointer", "settings.recording.highlightClicks"),
            ("showRecordingControls", "stop", "settings.recording.showControls"),
        ] {
            let is_on = move |settings: &Settings| match name {
                "showCursorInRecordings" => settings.show_cursor_in_recordings,
                "highlightClicks" => settings.highlight_clicks,
                _ => settings.show_recording_controls,
            };
            let choice = icon_button(&["cell", "choice"], picture, 16, &text(label), self.does(move |o, button| {
                let now = is_on(&o.settings.borrow());
                o.flip(name, now);
                if now { button.remove_css_class("on") } else { button.add_css_class("on") }
            }));
            if is_on(&self.settings.borrow()) {
                choice.add_css_class("on");
            }
            choices.append(&choice);
        }
        grid.append(&choices);
        let start = column(&["panel"], 0);
        start.set_overflow(gtk::Overflow::Hidden);
        let begin = |sign: gtk::Widget, label: &str, keys: &str, choice: Choice| {
            let inner = row(&[], 11);
            inner.append(&sign);
            inner.append(&words(&text(label), &[]));
            let keys = words(keys, &["keys"]);
            keys.set_hexpand(true);
            keys.set_halign(gtk::Align::End);
            inner.append(&keys);
            start.append(&button(&["cell", "begin"], &inner, "", self.does(move |o, _| o.choose(choice))));
        };
        let tag = words("GIF", &["tag"]);
        tag.set_valign(gtk::Align::Center);
        begin(tag.upcast(), "recording.recordGif", "Alt+↩", Choice::RecordGif);
        start.append(&line(gtk::Orientation::Horizontal));
        begin(icon("camera", 17).upcast(), "recording.recordVideo", "↩", Choice::RecordVideo);
        both.append(&grid);
        both.append(&start);
        self.row.append(&both);
    }

    fn scrolling(self: &Rc<Self>) {
        self.row.append(&button(&["solid-pill", "main"], &labelled("scrolling", 14, &text("scrolling.startCapture")), "", self.does(|o, _| o.choose(Choice::Scrolling))));
        self.row.append(&button(&["solid-pill"], &labelled("restart", 14, &text("scrolling.autoScroll")), "", self.does(|o, _| o.choose(Choice::ScrollingAuto))));
    }
}

fn draw_frame(snapshot: &gtk::Snapshot, (x, y, w, h): (f64, f64, f64, f64)) {
    let (thick, long) = (4.0, 18.0);
    let half = thick / 2.0;
    let bar = |x: f64, y: f64, w: f64, h: f64| {
        let round = gsk::RoundedRect::from_rect(rect(x, y, w, h), 2.0);
        snapshot.append_outset_shadow(&round, &gdk::RGBA::new(0.0, 0.0, 0.0, 0.5), 0.0, 0.0, 0.0, 2.0);
        snapshot.push_rounded_clip(&round);
        snapshot.append_color(&gdk::RGBA::WHITE, &rect(x, y, w, h));
        snapshot.pop();
    };
    for (cx, cy) in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)] {
        let (px, py) = (x + w * cx, y + h * cy);
        bar(px - half - cx * (long - thick), py - half, long, thick);
        bar(px - half, py - half - cy * (long - thick), thick, long);
    }
    for (px, py, bw, bh) in [(x + (w - long) / 2.0, y - half, long, thick), (x + (w - long) / 2.0, y + h - half, long, thick), (x - half, y + (h - long) / 2.0, thick, long), (x + w - half, y + (h - long) / 2.0, thick, long)] {
        bar(px, py, bw, bh);
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, _label: &str, display: usize) -> Page {
    let root = gtk::Overlay::new();
    let shot = openshot_shared::app::lock(&state(app).frozen).as_ref().and_then(|frozen| frozen.displays.get(display).map(|(_, shot)| shot.clone()));
    let read = flow::overlay_state(app, display).ok().and_then(|state| Opening::read(&state));
    let (Some(shot), Some(Opening { purpose, windows, last, is_active, pointer })) = (shot, read) else { return Page::new(&root) };
    let (w, h) = (shot.width as f64, shot.height as f64);
    let mut chooser = Chooser::new(w, h, purpose, windows, last, is_active);
    if is_active {
        chooser.pointer = Some(pointer);
    }
    let screen = texture(&shot);
    let floating = gtk::Fixed::new();
    floating.set_can_target(true);
    let panels = row(&[], 12);
    panels.set_cursor_from_name(Some("default"));
    floating.put(&panels, 0.0, 0.0);
    // Clicks beside the panels are for the screen.
    floating.set_halign(gtk::Align::Fill);
    let say = words(&text("scrolling.selectArea"), &["panel", "say"]);
    say.set_halign(gtk::Align::Center);
    say.set_valign(gtk::Align::Start);
    say.set_margin_top(40);
    say.set_can_target(false);
    say.set_visible(purpose == Purpose::Scrolling && is_active && chooser.frame.is_none());
    let canvas = Painter::new(|_, _| {});
    let overlay = Rc::new(Overlay {
        app: app.clone(), display, shot, chooser: RefCell::new(chooser), settings: RefCell::new(state(app).settings()),
        command: Cell::new(false), is_done: Cell::new(false), root: root.clone(), canvas: canvas.clone(), floating: floating.clone(),
        row: panels, shown: Cell::new(None), fields: RefCell::default(), say: say.clone(),
    });
    canvas.set_draw({
        let overlay = Rc::downgrade(&overlay);
        move |canvas, snapshot| {
            if let Some(overlay) = overlay.upgrade() {
                overlay.draw(canvas, snapshot, &screen);
            }
        }
    });
    canvas.connect_scale_factor_notify(|canvas| canvas.queue_draw());
    root.set_child(Some(&canvas));
    root.add_overlay(&floating);
    root.add_overlay(&say);

    let motion = gtk::EventControllerMotion::new();
    motion.connect_motion({
        let overlay = overlay.clone();
        move |motion, x, y| {
            let held = motion.current_event_state();
            overlay.command.set(held.contains(gdk::ModifierType::CONTROL_MASK));
            let k = overlay.k();
            overlay.change(|c| c.moved(x * k, y * k, held.contains(gdk::ModifierType::SHIFT_MASK)));
        }
    });
    root.add_controller(motion);
    let click = gtk::GestureClick::builder().button(0).build();
    click.connect_pressed({
        let overlay = overlay.clone();
        move |click, _, x, y| {
            if click.current_button() == gdk::BUTTON_SECONDARY {
                flow::overlay_cancel(&overlay.app);
                return;
            }
            let on_panel = overlay.root.pick(x, y, gtk::PickFlags::DEFAULT).is_some_and(|found| found.is_ancestor(&overlay.row) || found == overlay.row);
            if click.current_button() != gdk::BUTTON_PRIMARY || on_panel {
                return;
            }
            // The size fields let go of the keys.
            if let Some(window) = overlay.root.root() {
                window.set_focus(None::<&gtk::Widget>);
            }
            let k = overlay.k();
            let does = overlay.chooser.borrow_mut().down(x * k, y * k, k, click.current_event_state().contains(gdk::ModifierType::SHIFT_MASK));
            overlay.act(does);
        }
    });
    click.connect_released({
        let overlay = overlay.clone();
        move |click, _, _, _| {
            if click.current_button() == gdk::BUTTON_PRIMARY {
                let does = overlay.chooser.borrow_mut().up(click.current_event_state().contains(gdk::ModifierType::SHIFT_MASK));
                overlay.act(does);
            }
        }
    });
    root.add_controller(click);

    on_keys(window, {
        let overlay = overlay.clone();
        move |key, held| {
            let types = overlay.fields.borrow().iter().any(|field| field.focus_child().is_some());
            let key = match key {
                "escape" => Key::Escape,
                "enter" if types => {
                    // Leaving the field sets the size.
                    if let Some(window) = overlay.root.root() {
                        window.set_focus(None::<&gtk::Widget>);
                    }
                    return true;
                }
                _ if types => return false,
                " " => Key::Space,
                "enter" => Key::Enter,
                "left" => Key::Left,
                "right" => Key::Right,
                "up" => Key::Up,
                "down" => Key::Down,
                _ => return false,
            };
            let does = overlay.chooser.borrow_mut().key(key, held.contains(gdk::ModifierType::SHIFT_MASK), held.contains(gdk::ModifierType::ALT_MASK));
            overlay.act(does);
            true
        }
    });
    let released = gtk::EventControllerKey::new();
    released.connect_key_released({
        let overlay = overlay.clone();
        move |_, key, _, _| if key == gdk::Key::space { overlay.chooser.borrow_mut().space_up() }
    });
    window.add_controller(released);
    root.connect_map({
        let overlay = overlay.clone();
        move |_| {
            let overlay = overlay.clone();
            glib::idle_add_local_once(move || overlay.refresh());
        }
    });
    overlay.refresh();
    Page::hearing(&root, move |event, payload| {
        if event == "claimed" && *payload != overlay.display {
            overlay.change(Chooser::leave_frame);
        }
    })
}
