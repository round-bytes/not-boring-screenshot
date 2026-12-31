//! The frozen screen on which the user chooses what to capture.

use super::dim::around;
use crate::ui::form::{icon, number, panel, solid_pill};
use crate::ui::layout::natural;
use crate::ui::menu;
use crate::ui::node::{Align, Node, column, draw, row, stack, words};
use crate::ui::paint::{AZURE, BLACK, Paint, Picture, Rect, WHITE, picture, picture_of, rect, rgb, measure_words};
use crate::ui::style::PALE;
use crate::ui::window::{Held, Moved, Page, Pointer, Ui, on, plain};
use openshot_shared::app::{lock, state, tell};
use openshot_shared::flow::{self, Choice, Purpose};
use openshot_shared::settings::Settings;
use openshot_shared::settings_window::change_settings;
use openshot_shared::shot::Shot;
use openshot_shared::strings::text;
use openshot_shared::views::Choice as Entry;
use openshot_shared::views::area::{self, Chooser, Does, Key, LENS, Opening, Panels, RATIOS, Shade, magnified, ratio_name};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

struct Overlay {
    display: usize,
    shot: Shot,
    screen: Picture,
    chooser: RefCell<Chooser>,
    settings: RefCell<Settings>,
    command: Cell<bool>,
    is_done: Cell<bool>,
    says: bool,
}

/// The screen's pixels in one line across or down, turned to their opposites:
/// a line that is seen on everything.
fn opposite(shot: &Shot, across: bool, at: usize) -> Picture {
    let (w, h) = (shot.width as usize, shot.height as usize);
    let (count, first, step) = if across { (w, at.min(h - 1) * w, 1) } else { (h, at.min(w - 1), w) };
    let bgra = (0..count).flat_map(|index| {
        let pixel = &shot.rgba[(first + index * step) * 4..][..3];
        // Halfway gray would be its own opposite.
        let turned = |v: u8| if (96..160).contains(&v) { 255 } else { 255 - v };
        [turned(pixel[2]), turned(pixel[1]), turned(pixel[0]), 255]
    }).collect();
    if across { picture_of(count as u32, 1, bgra) } else { picture_of(1, count as u32, bgra) }
}

/// Small words on the screen itself, with `x`, `y` at their upper left.
fn write(paint: &Paint, text: &str, x: f32, y: f32) {
    let words = plain(text, 11.0, 400);
    let at = Rect { x, y, w: 90.0, h: 40.0 };
    for (dx, dy) in [(-1.0, 0.0), (1.0, 0.0), (0.0, -1.0), (0.0, 1.0), (0.7, 0.7), (-0.7, -0.7)] {
        paint.words(&words, at.moved(dx, dy), BLACK.alpha(0.5));
    }
    paint.words(&words, at, WHITE);
}

fn draw_frame(paint: &Paint, Rect { x, y, w, h }: Rect) {
    let (thick, long) = (4.0, 18.0);
    let half = thick / 2.0;
    let bar = |x: f32, y: f32, w: f32, h: f32| {
        let bar = Rect { x, y, w, h };
        paint.round(bar.grown(1.0), 3.0, BLACK.alpha(0.25));
        paint.round(bar, 2.0, WHITE);
    };
    for (cx, cy) in [(0.0, 0.0), (1.0, 0.0), (0.0, 1.0), (1.0, 1.0)] {
        let (px, py) = (x + w * cx, y + h * cy);
        bar(px - half - cx * (long - thick), py - half, long, thick);
        bar(px - half, py - half - cy * (long - thick), thick, long);
    }
    let (across, down) = (x + (w - long) / 2.0, y + (h - long) / 2.0);
    for (px, py, bw, bh) in [(across, y - half, long, thick), (across, y + h - half, long, thick), (x - half, down, thick, long), (x + w - half, down, thick, long)] {
        bar(px, py, bw, bh);
    }
}

impl Overlay {
    /// Pixels to a point of the page.
    fn k(&self, ui: &Ui) -> f64 {
        (self.shot.width as f64 / ui.size().0.max(1.0) as f64).max(0.1)
    }

    fn draw(&self, paint: &Paint, whole: Rect, k: f64) {
        let chooser = self.chooser.borrow();
        let settings = self.settings.borrow();
        let (w, h) = (whole.w, whole.h);
        paint.picture(&self.screen, whole);
        let shrunk = |r: area::Rect| rect(r.x / k, r.y / k, r.w / k, r.h / k);
        match chooser.shade() {
            Shade::None => {}
            Shade::All => paint.fill(whole, BLACK.alpha(0.5)),
            Shade::Around(r, shade) => around(paint, whole, shrunk(r), shade as f32),
            Shade::Tint(r) => paint.fill(shrunk(r), rgb(0x9b9b9b).alpha(0.26)),
        }
        if let Some(found) = chooser.pointed() {
            let place = shrunk(found.area);
            paint.round(place, 10.0, AZURE.alpha(0.28));
            paint.border(place, 10.0, 2.0, AZURE);
            let mut title = plain(&found.title, 13.0, 400);
            title.lines = Some(1);
            let (tw, th) = measure_words(&title, (place.w * 0.9 - 24.0).max(20.0));
            let label = Rect { x: place.x + (place.w - tw - 24.0) / 2.0, y: place.y + place.h - 24.0 - th, w: tw + 24.0, h: th + 10.0 };
            paint.round(label, 12.0, BLACK.alpha(0.6));
            paint.words(&title, Rect { x: label.x + 12.0, y: label.y + 5.0, w: tw, h: th }, WHITE);
        }
        if let Some(frame) = chooser.frame {
            draw_frame(paint, shrunk(frame));
        }
        let Some((px, py)) = chooser.pointer.filter(|_| chooser.aims()) else { return };
        let (x, y) = ((px / k) as f32, (py / k) as f32);
        if settings.crosshair_mode == "always" || (settings.crosshair_mode == "command" && self.command.get()) {
            paint.faint(0.8, || {
                paint.squares(&opposite(&self.shot, true, py as usize), Rect { x: 0.0, y: y.floor(), w, h: 1.0 });
                paint.squares(&opposite(&self.shot, false, px as usize), Rect { x: x.floor(), y: 0.0, w: 1.0, h });
            });
        }
        if let Some(drawn) = chooser.drawn {
            write(paint, &format!("{}\n{}", drawn.w, drawn.h), (x + 12.0).min(w - 40.0), (y + 10.0).min(h - 30.0));
        }
        if settings.show_magnifier {
            let side = LENS as f32;
            let left = if x + 20.0 + side < w { x + 20.0 } else { x - 20.0 - side };
            let top = if y + 20.0 + side < h { y + 20.0 } else { y - 20.0 - side };
            let place = Rect { x: left.round(), y: top.round(), w: side, h: side };
            paint.shadow(place, 9.0, 18.0, 4.0, BLACK.alpha(0.5));
            let lens = crate::ui::paint::premultiplied(LENS as u32, LENS as u32, &magnified(&self.shot, px, py));
            paint.clipped(place, 9.0, || paint.picture(&lens, place));
            paint.border(place.grown(1.0), 10.0, 1.0, WHITE.alpha(0.5));
            // The pixel in the middle.
            let pixel = Rect { x: place.x + 63.0, y: place.y + 63.0, w: 7.0, h: 7.0 };
            paint.border(pixel.grown(2.0), 0.0, 1.0, BLACK.alpha(0.6));
            paint.border(pixel.grown(1.0), 0.0, 1.0, WHITE);
        }
    }

    fn act(&self, ui: &Ui, does: Does) {
        match does {
            Does::Nothing => {}
            Does::Cancel => flow::overlay_cancel(&ui.app),
            Does::Claim => tell(&ui.app, "claimed", self.display),
            Does::Finish { choice, area, window, plain } => {
                if !self.is_done.replace(true) {
                    flow::overlay_finish(&ui.app, self.display, choice, area, window, plain);
                }
            }
        }
        ui.again();
    }

    fn choose(&self, ui: &Ui, choice: Choice) {
        let does = self.chooser.borrow().choose(choice, Held::now().shift);
        self.act(ui, does);
    }

    fn change(&self, ui: &Ui, change: impl FnOnce(&mut Chooser)) {
        change(&mut self.chooser.borrow_mut());
        ui.again();
    }

    fn points(&self, ui: &Ui, pointer: Pointer) {
        let k = self.k(ui);
        let (x, y) = (pointer.x as f64 * k, pointer.y as f64 * k);
        self.command.set(pointer.held.ctrl);
        let does = match pointer.what {
            Moved::Down => self.chooser.borrow_mut().down(x, y, k, pointer.held.shift),
            Moved::Up => self.chooser.borrow_mut().up(pointer.held.shift),
            Moved::Drag | Moved::Hover => return self.change(ui, |c| c.moved(x, y, pointer.held.shift)),
        };
        self.act(ui, does);
    }

    // --- the panels by the frame

    fn sizes(&self, frame: area::Rect) -> Vec<Node> {
        let field = |name, value, hint: &str| number(name, value, &text(hint)).fill(rgb(0x222323)).ink(PALE).edge(0.5, WHITE.alpha(0.1));
        vec![field("width", frame.w, "editor.width"), words("×"), field("height", frame.h, "editor.height")]
    }

    fn ratios(self: &Rc<Self>, ui: &Rc<Ui>) {
        let now = self.chooser.borrow().ratio;
        let value = |ratio: Option<(u32, u32)>| ratio.map_or(0.0, |(w, h)| w as f64 / h as f64);
        let mut entries = vec![];
        for ratio in RATIOS {
            entries.push(Some(Entry::new(ratio_name(ratio), (value(ratio) - now).abs() < 1e-6, value(ratio))));
            if ratio.is_none() {
                entries.push(None);
            }
        }
        if let Some(ratio) = menu::list(ui, entries) {
            self.change(ui, |c| c.set_ratio(ratio));
        }
    }

    fn all_in_one(self: &Rc<Self>, frame: area::Rect) -> Node {
        let mode = |name: &str, label: String, run: fn(&Overlay, &Ui)| {
            column(vec![icon(name, 17.0).across(Align::Center), words(label).text_size(11.0).weight(500).text_align(Align::Center)])
                .gap(4.0).main(Align::Center).min(62.0, 46.0).pad(0.0, 5.0).round(10.0).hover(WHITE.alpha(0.13)).press(on(self, move |own, ui| run(own, ui)))
        };
        let line = || row(vec![]).size(1.0, 34.0).fill(WHITE.alpha(0.1));
        let modes = row(vec![
            mode("area", text("allInOne.area"), |o, ui| o.choose(ui, Choice::Area)),
            mode("fullscreen", text("allInOne.fullscreen"), |o, ui| o.choose(ui, Choice::Fullscreen)),
            mode("window", text("allInOne.window"), |o, ui| o.change(ui, Chooser::pick_window)),
            mode("scrolling", text("allInOne.scrolling"), |o, ui| o.choose(ui, Choice::Scrolling)),
            mode("timer", text("allInOne.timer"), |o, ui| o.choose(ui, Choice::Timer)),
            row(vec![line()]).pad(0.0, 3.0),
            mode("ocr", "OCR".into(), |o, ui| o.choose(ui, Choice::Text)),
            mode("camera", text("settings.tab.recording"), |o, ui| o.change(ui, |c| c.panels = Panels::Record)),
        ]);
        let small = |parts: Vec<Node>, hint: &str| row(parts).gap(3.0).h(28.0).pad(0.0, 5.0).round(6.0).hover(WHITE.alpha(0.13)).hint(text(hint));
        let mut sizes = self.sizes(frame);
        sizes.push(small(vec![icon("expand", 15.0)], "allInOne.wholeScreen").press(on(self, |own, ui| own.change(ui, Chooser::whole_screen))));
        sizes.push(line());
        sizes.push(small(vec![icon("crop", 15.0), icon("chevron", 10.0)], "editor.aspectRatio").press(on(self, |own, ui| own.ratios(ui))));
        row(vec![panel(modes).pad(4.0, 4.0), panel(row(sizes)).gap(7.0).h(54.0).pad(0.0, 12.0)]).gap(12.0)
    }

    fn flip(&self, ui: &Ui, name: &str, now: bool) {
        change_settings(&ui.app, json!({ name: !now }).as_object().cloned().unwrap_or_default());
        self.settings.replace(state(&ui.app).settings());
        ui.again();
    }

    fn options(&self, ui: &Rc<Ui>) {
        let settings = state(&ui.app).settings();
        let entries = vec![
            Some(Entry::new(text("recording.menuShowCountdown"), settings.show_recording_countdown, 0)),
            Some(Entry::new(text("recording.menuDimScreen"), settings.dim_screen_while_recording, 1)),
            None,
            Some(Entry::new(text("recording.recordWindow"), false, 2)),
        ];
        match menu::list(ui, entries) {
            Some(0) => self.flip(ui, "showRecordingCountdown", settings.show_recording_countdown),
            Some(1) => self.flip(ui, "dimScreenWhileRecording", settings.dim_screen_while_recording),
            Some(_) => self.change(ui, Chooser::pick_window),
            None => {}
        }
    }

    fn record(self: &Rc<Self>, frame: area::Rect) -> Node {
        const HIGH: f32 = 41.0;
        let cell = |name: &str, size: f32, hint: &str| row(vec![icon(name, size)]).main(Align::Center).h(HIGH).hover(WHITE.alpha(0.12)).hint(text(hint));
        let down = || row(vec![]).size(1.0, HIGH).fill(WHITE.alpha(0.1));
        let across = || row(vec![]).h(1.0).fill(WHITE.alpha(0.1));
        let mut middle = self.sizes(frame);
        middle.push(row(vec![icon("expand", 14.0)]).h(26.0).pad(0.0, 4.0).round(6.0).hover(WHITE.alpha(0.13)).hint(text("allInOne.wholeScreen")).press(on(self, |own, ui| own.change(ui, Chooser::whole_screen))));
        let upper = row(vec![
            cell("advanced", 16.0, "recording.options").w(51.0).press(on(self, |own, ui| own.options(ui))),
            down(),
            row(middle).gap(5.0).main(Align::Center).grow(),
            down(),
            cell("crop", 15.0, "editor.aspectRatio").w(51.0).press(on(self, |own, ui| own.ratios(ui))),
        ]);
        let settings = self.settings.borrow();
        let choices = [
            ("showCursorInRecordings", "move", "recording.menuShowCursor", settings.show_cursor_in_recordings),
            ("highlightClicks", "pointer", "settings.recording.highlightClicks", settings.highlight_clicks),
            ("showRecordingControls", "stop", "settings.recording.showControls", settings.show_recording_controls),
        ].map(|(name, picture, label, is_on)| {
            let choice = cell(picture, 16.0, label).w(85.0).press(on(self, move |own, ui| own.flip(ui, name, is_on)));
            if is_on { choice.fill(WHITE.alpha(0.12)) } else { choice.opacity(0.45) }
        });
        let grid = panel(column(vec![upper, across(), row(choices.into())])).clip();
        let begin = |sign: Node, label: &str, keys: &str, choice: Choice| {
            row(vec![sign, words(text(label)).weight(500).grow(), words(keys).weight(500).opacity(0.5)]).gap(11.0).h(HIGH).pad(0.0, 14.0).hover(WHITE.alpha(0.12)).press(on(self, move |own, ui| own.choose(ui, choice)))
        };
        let tag = row(vec![words("GIF").text_size(9.0).weight(800)]).h(14.0).pad(0.0, 3.0).round(3.0).fill(PALE).ink(rgb(0x2c2d2e));
        let start = panel(column(vec![begin(tag, "recording.recordGif", "Alt+↩", Choice::RecordGif), across(), begin(icon("camera", 17.0), "recording.recordVideo", "↩", Choice::RecordVideo)])).clip();
        column(vec![grid, start]).gap(8.0).w(255.0)
    }

    fn scrolling(self: &Rc<Self>) -> Node {
        let pill = |name: &str, label: &str, is_main, choice| solid_pill(vec![icon(name, 14.0), words(text(label)).weight(500)], is_main, on(self, move |own, ui| own.choose(ui, choice)));
        row(vec![pill("scrolling", "scrolling.startCapture", true, Choice::Scrolling), pill("restart", "scrolling.autoScroll", false, Choice::ScrollingAuto)]).gap(12.0)
    }
}

impl Page for Overlay {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let k = self.k(ui);
        let (panels, frame, is_drawing, cursor) = {
            let chooser = self.chooser.borrow();
            (chooser.panels, chooser.frame, chooser.is_drawing(), chooser.cursor(k))
        };
        let (own, points) = (self.clone(), self.clone());
        let screen = draw(move |paint, whole| own.draw(paint, whole, k)).cursor(cursor).pointer(move |ui, pointer| points.points(ui, pointer)).other(|ui| flow::overlay_cancel(&ui.app));
        let mut parts = vec![screen];
        if let Some(frame) = frame.filter(|_| !is_drawing) {
            let mut shown = match panels {
                Panels::AllInOne => self.all_in_one(frame),
                Panels::Record => self.record(frame),
                Panels::Scrolling => self.scrolling(),
            };
            let (w, h) = natural(&mut shown);
            let (x, y) = self.chooser.borrow().place_panels((w as f64, h as f64), k);
            parts.push(row(vec![shown]).pads([y.round() as f32, 0.0, 0.0, x.round() as f32]).at(Align::Start, Align::Start).cursor("default"));
        } else if self.says && !is_drawing {
            let say = panel(row(vec![words(text("scrolling.selectArea")).weight(500)])).pad(8.0, 16.0);
            parts.push(row(vec![say]).pads([40.0, 0.0, 0.0, 0.0]).at(Align::Center, Align::Start).air());
        }
        stack(parts)
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, held: Held) -> bool {
        // Enter in a field has set the size already.
        if key == "enter" && ui.fields.focused().is_some() {
            ui.fields.leave(ui);
            return true;
        }
        let key = match key {
            "escape" => Key::Escape,
            " " => Key::Space,
            "enter" => Key::Enter,
            "left" => Key::Left,
            "right" => Key::Right,
            "up" => Key::Up,
            "down" => Key::Down,
            _ => return false,
        };
        let does = self.chooser.borrow_mut().key(key, held.shift, held.alt);
        self.act(ui, does);
        true
    }

    fn key_up(self: Rc<Self>, _: &Rc<Ui>, key: &str) {
        if key == " " {
            self.chooser.borrow_mut().space_up();
        }
    }

    fn edited(self: Rc<Self>, ui: &Rc<Ui>, name: &'static str, text: &str, ended: bool) {
        if let Some(value) = text.parse().ok().filter(|_| ended) {
            self.change(ui, |c| c.resize_side(name == "width", value));
        }
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, payload: &Value) {
        if event == "claimed" && *payload != self.display {
            self.change(ui, Chooser::leave_frame);
        }
    }
}

pub fn make(ui: &Rc<Ui>, display: usize) -> Option<Rc<dyn Page>> {
    let shot = lock(&state(&ui.app).frozen).as_ref().and_then(|frozen| frozen.displays.get(display).map(|(_, shot)| shot.clone()))?;
    let Opening { purpose, windows, last, is_active, pointer } = Opening::read(&flow::overlay_state(&ui.app, display).ok()?)?;
    let mut chooser = Chooser::new(shot.width as f64, shot.height as f64, purpose, windows, last, is_active);
    if is_active {
        chooser.pointer = Some(pointer);
    }
    let says = purpose == Purpose::Scrolling && is_active;
    let screen = picture(&shot);
    Some(Rc::new(Overlay { display, shot, screen, chooser: RefCell::new(chooser), settings: RefCell::new(state(&ui.app).settings()), command: Cell::new(false), is_done: Cell::new(false), says }))
}
