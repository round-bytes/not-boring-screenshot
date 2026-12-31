//! Trims a recording. The shared part decodes each picture.

use crate::ui::form::{icon, image, list, number, pill, slide};
use crate::ui::node::{Align, Node, column, draw, row, words};
use crate::ui::paint::{AZURE, BLACK, Paint, Picture, Rect, WHITE, picture, rgb};
use crate::ui::style::theme;
use crate::ui::window::{Held, Moved, Page, Pointer, Ui, on};
use openshot_shared::shot::Shot;
use openshot_shared::strings::{filled, text};
use openshot_shared::trim;
use openshot_shared::views::trimming::{QUALITIES, Trim};
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::time::{Duration, Instant};

/// How many pictures the strip shows.
const PICTURES: usize = 10;
/// The width of the yellow ends.
const END: f32 = 11.0;

struct Editor {
    trim: RefCell<Trim>,
    screen: RefCell<Option<Picture>>,
    pictures: RefCell<Vec<Picture>>,
    /// How far the saving is, or why it failed, in place of the length.
    said: RefCell<Option<String>>,
    size: Cell<usize>,
    /// The picture that is wanted next while one is decoded.
    wanted: Cell<Option<f64>>,
    loads: Cell<bool>,
    saves: Cell<bool>,
    /// When the picture at 0 would have been shown.
    began: Cell<Option<Instant>>,
    /// The end that the pointer and the arrow keys move.
    held: Cell<Option<bool>>,
}

fn load(ui: &Rc<Ui>, time: f64, side: u32, then: impl FnOnce(&Rc<Ui>, Option<Shot>) + 'static) {
    let label = ui.label.clone();
    ui.work(move |app| trim::picture(app, &label, time, side), then);
}

impl Editor {
    /// Shows the picture at `now`; while one is decoded only the newest wish
    /// is kept.
    fn show(self: &Rc<Self>, ui: &Rc<Ui>) {
        self.wanted.set(Some(self.trim.borrow().now));
        self.next(ui);
        ui.again();
    }

    fn next(self: &Rc<Self>, ui: &Rc<Ui>) {
        if self.loads.get() {
            return;
        }
        let Some(time) = self.wanted.take() else { return };
        self.loads.set(true);
        let own = self.clone();
        load(ui, time, 1280, move |ui, shot| {
            own.loads.set(false);
            if let Some(shot) = shot {
                own.screen.replace(Some(picture(&shot)));
            }
            own.next(ui);
        });
    }

    fn change(self: &Rc<Self>, ui: &Rc<Ui>, change: impl FnOnce(&mut Trim)) {
        change(&mut self.trim.borrow_mut());
        self.show(ui);
    }

    fn toggle(self: &Rc<Self>, ui: &Rc<Ui>) {
        if self.began.take().is_some() {
            return;
        }
        let from = {
            let mut trim = self.trim.borrow_mut();
            if trim.now >= trim.end - 0.05 || trim.now < trim.start {
                trim.now = trim.start;
            }
            trim.now
        };
        let began = Instant::now() - Duration::from_secs_f64(from);
        self.began.set(Some(began));
        self.play(ui, began);
    }

    fn play(self: &Rc<Self>, ui: &Rc<Ui>, began: Instant) {
        if self.began.get() != Some(began) {
            return;
        }
        let at = began.elapsed().as_secs_f64();
        self.change(ui, |trim| trim.seek(at));
        if at >= self.trim.borrow().end {
            self.began.take();
            return;
        }
        let own = self.clone();
        ui.after(15, move |ui| own.play(ui, began));
    }

    fn draw(&self, paint: &Paint, place: Rect) {
        let trim = self.trim.borrow();
        let Rect { x, y, w, h } = place;
        let part = |seconds: f64| x + (seconds / trim.duration) as f32 * w;
        let (start, end) = (part(trim.start), part(trim.end));
        let yellow = rgb(0xf7ce46);
        paint.clipped(place, 6.0, || {
            paint.fill(place, BLACK);
            let each = w / PICTURES as f32;
            for (index, picture) in self.pictures.borrow().iter().enumerate() {
                let own = Rect { x: x + index as f32 * each, w: each, ..place };
                paint.clipped(own, 0.0, || paint.picture(picture, own.covered(picture.width as f32, picture.height as f32)));
            }
            let dark = BLACK.alpha(0.6);
            paint.fill(Rect { w: start - x, ..place }, dark);
            paint.fill(Rect { x: end, w: x + w - end, ..place }, dark);
            paint.fill(Rect { x: start + 5.0, w: (end - start - 10.0).max(0.0), h: 3.0, ..place }, yellow);
            paint.fill(Rect { x: start + 5.0, y: y + h - 3.0, w: (end - start - 10.0).max(0.0), h: 3.0 }, yellow);
            for (at, inner) in [(start, start + END - 6.0), (end - END, end - END)] {
                paint.round(Rect { x: at, w: END, ..place }, 6.0, yellow);
                paint.fill(Rect { x: inner, w: 6.0, ..place }, yellow);
                paint.fill(Rect { x: at + 4.5, y: y + h / 2.0 - 7.0, w: 2.0, h: 14.0 }, BLACK.alpha(0.5));
            }
        });
        if let Some(first) = self.held.get() {
            let at = if first { start } else { end - END };
            paint.border(Rect { x: at - 1.0, y: y - 1.0, w: END + 2.0, h: h + 2.0 }, 6.0, 2.0, AZURE);
        }
        paint.fill(Rect { x: part(trim.now) - 1.0, y: y - 3.0, w: 2.0, h: h + 6.0 }, WHITE);
    }

    /// The end under `x` on a strip `w` wide.
    fn end_at(&self, x: f32, w: f32) -> Option<bool> {
        let trim = self.trim.borrow();
        let part = |seconds: f64| (seconds / trim.duration) as f32 * w;
        let (start, end) = (part(trim.start), part(trim.end));
        if (start - 5.0..start + END + 3.0).contains(&x) { Some(true) } else if (end - END - 3.0..end + 5.0).contains(&x) { Some(false) } else { None }
    }

    fn points(self: &Rc<Self>, ui: &Rc<Ui>, pointer: Pointer) {
        match pointer.what {
            Moved::Down => {
                self.began.take();
                self.held.set(self.end_at(pointer.x, pointer.w));
            }
            Moved::Drag => {}
            _ => return ui.again(),
        }
        let at = (pointer.x / pointer.w) as f64 * self.trim.borrow().duration;
        let held = self.held.get();
        self.change(ui, |trim| match held {
            Some(true) => trim.set_start(at),
            Some(false) => trim.set_end(at),
            None => trim.seek(at),
        });
    }

    fn save(self: &Rc<Self>, ui: &Rc<Ui>, elsewhere: bool) {
        self.began.take();
        self.saves.set(true);
        ui.again();
        let (label, trim, own) = (ui.label.clone(), self.trim.borrow().clone(), self.clone());
        ui.work(move |app| match app.window(&label) {
            Some(window) => trim::trim_save(app, &window, trim.start, trim.end, trim.width, trim.height, QUALITIES[trim.quality].1, elsewhere),
            None => Ok(false),
        }, move |_, saved| {
            own.saves.set(false);
            own.said.replace(saved.err());
        });
    }

    fn sizes(self: &Rc<Self>) -> Node {
        let theme = theme();
        let trim = self.trim.borrow();
        let name = |key: &str| words(text(key)).text_align(Align::End).w(90.0);
        let range = slide((0.0, QUALITIES.len() as f64 - 1.0, 1.0), trim.quality as f64, &text("video.qualityLabel"), {
            let own = self.clone();
            move |ui, value| {
                own.trim.borrow_mut().quality = value as usize;
                ui.again();
            }
        }, |_, _| {});
        let quality = row(vec![name("video.qualityLabel"), range.w(190.0), words(trim.quality_name())]).gap(12.0);
        let own = self.clone();
        let choice = list(trim.sizes(), self.size.get(), move |ui, index| {
            own.size.set(index);
            own.trim.borrow_mut().choose_size(index);
            ui.again();
        });
        let field = |id, value: u32, hint: &str| number(id, value as f64, &text(hint)).fill(theme.well).ink(theme.ink).edge(0.5, theme.rule);
        let sizes = row(vec![name("video.dimensions"), choice, field("width", trim.width, "editor.width"), words("×"), field("height", trim.height, "editor.height")]).gap(12.0);
        column(vec![quality, sizes]).gap(9.0).pad(13.0, 16.0).round(8.0).fill(theme.ink.alpha(0.05)).items(Align::Start)
    }
}

impl Page for Editor {
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        let theme = theme();
        let (length, estimate) = {
            let trim = self.trim.borrow();
            (trim.length(), trim.estimate())
        };
        let shown = self.screen.borrow().clone().map_or_else(|| row(vec![]), image);
        let play = row(vec![icon(if self.began.get().is_some() { "pause" } else { "play" }, 14.0)]).main(Align::Center).size(36.0, 26.0).round(13.0).fill(theme.pill).hover(theme.pill_over).hint(text("trim.play")).press(on(&self, |own, ui| own.toggle(ui)));
        let (own, points) = (self.clone(), self.clone());
        let reel = draw(move |paint, place| own.draw(paint, place)).h(44.0).grow().hint(text("trim.hint")).pointer(move |ui, pointer| points.points(ui, pointer));
        let save = |key: &str, elsewhere: bool| pill(&text(key), !elsewhere, on(&self, move |own, ui| own.save(ui, elsewhere)));
        let ends = row(vec![pill(&text("common.cancel"), false, |ui| ui.close()), words(estimate).ink(theme.soft).grow(), save("common.saveAs", true), save("common.done", false)]).gap(8.0);
        let said = self.said.borrow().clone().unwrap_or(length);
        let below = column(vec![words(said).ink(theme.soft), row(vec![play, reel]).gap(10.0), self.sizes(), ends]).gap(12.0).pads([12.0, 14.0, 14.0, 14.0]);
        column(vec![row(vec![shown.grow()]).items(Align::Fill).fill(BLACK).grow(), below]).fill(theme.bar).ink(theme.ink).off(self.saves.get())
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, _: Held) -> bool {
        if ui.fields.focused().is_some() || self.saves.get() {
            return false;
        }
        let step = match key {
            " " => {
                self.toggle(ui);
                return true;
            }
            "escape" => {
                ui.close();
                return true;
            }
            "left" => -0.1,
            "right" => 0.1,
            _ => return false,
        };
        let held = self.held.get();
        self.change(ui, |trim| match held {
            Some(true) => trim.set_start(trim.start + step),
            Some(false) => trim.set_end(trim.end + step),
            None => trim.seek(trim.now + step),
        });
        true
    }

    fn edited(self: Rc<Self>, _: &Rc<Ui>, name: &'static str, text: &str, ended: bool) {
        let Some(value) = text.parse::<u32>().ok().filter(|_| ended) else { return };
        let mut trim = self.trim.borrow_mut();
        if name == "width" { trim.set_width(value) } else { trim.set_height(value) }
        // The last on the list is a size of one's own.
        self.size.set(trim.sizes().len() - 1);
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, payload: &Value) {
        if event == "trim" {
            self.said.replace(Some(filled("trim.progress", &[("percent", &payload.to_string())])));
            ui.again();
        }
    }
}

/// The strip's pictures, one after another.
fn more_pictures(own: Rc<Editor>, ui: &Rc<Ui>, index: usize) {
    if index == PICTURES {
        return;
    }
    let time = (index as f64 + 0.5) / PICTURES as f64 * own.trim.borrow().duration;
    load(ui, time, 160, move |ui, shot| {
        own.pictures.borrow_mut().extend(shot.map(|shot| picture(&shot)));
        more_pictures(own, ui, index + 1);
    });
}

pub fn make(ui: &Rc<Ui>) -> Rc<dyn Page> {
    let state = ui.app.window(&ui.label).and_then(|window| trim::trim_state(&ui.app, &window).ok()).unwrap_or_default();
    let number = |name: &str| state[name].as_f64().unwrap_or(0.0);
    let page = Rc::new(Editor {
        trim: RefCell::new(Trim::new(number("duration").max(0.01), number("width") as u32, number("height") as u32, number("size") as u64)),
        screen: RefCell::default(), pictures: RefCell::default(), said: RefCell::default(), size: Cell::new(0), wanted: Cell::new(None), loads: Cell::new(false), saves: Cell::new(false), began: Cell::new(None), held: Cell::new(None),
    });
    page.show(ui);
    more_pictures(page.clone(), ui, 0);
    page
}
