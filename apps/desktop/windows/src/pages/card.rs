//! A capture's card in the corner of the screen.

use crate::ui::form::icon;
use crate::ui::menu;
use crate::ui::node::{Align, Node, column, draw, row, stack, words};
use crate::ui::paint::{BLACK, Picture, Rect, WHITE, picture, rgb};
use crate::ui::window::{Held, Page, Ui, on};
use openshot_shared::app::{lock, state};
use openshot_shared::card::{self, ROOM};
use openshot_shared::menus;
use openshot_shared::shot::Shot;
use openshot_shared::store::Item;
use openshot_shared::strings::text;
use openshot_shared::views::clock;
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

const SIZE: (f32, f32) = (210.0, 150.0);

struct Card {
    id: String,
    is_right: bool,
    is_recording: bool,
    is_gif: bool,
    badge: RefCell<String>,
    /// The capture, and the same blurred for when the buttons are over it.
    pictures: RefCell<Option<(Picture, Picture)>>,
    /// While it is sent.
    percent: Cell<Option<f64>>,
    leaves: Cell<bool>,
    swiped: Cell<f32>,
}

/// A recording's kind and length, which trimming changes.
fn badge(item: &Item) -> String {
    let kind = if item.ending == "gif" { "GIF  " } else { "" };
    if item.kind.is_recording() { format!("{kind}{}", clock(item.duration.round().max(1.0))) } else { String::new() }
}

/// Softened and darkened, so that the buttons stand out.
fn dulled(shot: &Shot) -> Shot {
    let mut shot = shot.fitted(210);
    let (w, h) = (shot.width as usize, shot.height as usize);
    // Three plain averages, one after another, are as good as a bell curve.
    for _ in 0..3 {
        average(&mut shot.rgba, w, h, 4, w * 4);
        average(&mut shot.rgba, h, w, w * 4, 4);
    }
    for pixel in shot.rgba.chunks_exact_mut(4) {
        let gray = 0.299 * pixel[0] as f32 + 0.587 * pixel[1] as f32 + 0.114 * pixel[2] as f32;
        for part in &mut pixel[..3] {
            *part = ((gray + (*part as f32 - gray) * 0.55) * 0.8) as u8;
        }
    }
    shot
}

/// Averages each of `count` lines of `length` pixels, `step` bytes apart.
fn average(rgba: &mut [u8], length: usize, count: usize, step: usize, line: usize) {
    const REACH: usize = 8;
    let mut before = vec![0u32; length];
    for start in (0..count).map(|index| index * line) {
        for part in 0..4 {
            for (at, value) in before.iter_mut().enumerate() {
                *value = rgba[start + at * step + part] as u32;
            }
            let at = |index: isize| before[index.clamp(0, length as isize - 1) as usize];
            let mut sum: u32 = (-(REACH as isize)..=REACH as isize).map(at).sum();
            for index in 0..length {
                rgba[start + index * step + part] = (sum / (2 * REACH as u32 + 1)) as u8;
                sum = sum + at(index as isize + REACH as isize + 1) - at(index as isize - REACH as isize);
            }
        }
    }
}

impl Card {
    /// Shows the capture as it is now.
    fn load(self: &Rc<Self>, ui: &Rc<Ui>) {
        let (own, id) = (self.clone(), self.id.clone());
        ui.work(move |app| {
            let store = &state(app).store;
            let item = store.item(&id)?;
            let shot = if item.kind.is_recording() { Shot::decode(&std::fs::read(store.thumbnail(&id)).ok()?).ok()? } else { store.picture(&item).ok()? };
            let shot = shot.fitted(630);
            let dull = dulled(&shot);
            Some((shot, dull, badge(&item)))
        }, move |_, found| if let Some((shot, dull, badge)) = found {
            own.badge.replace(badge);
            own.pictures.replace(Some((picture(&shot), picture(&dull))));
        });
    }

    fn act(&self, ui: &Ui, action: &str, keep: bool) {
        if let Some(window) = ui.app.window(&ui.label) {
            card::item_action(&ui.app, &window, self.id.clone(), action.into(), keep).ok();
        }
    }

    fn leave(self: &Rc<Self>, ui: &Rc<Ui>) {
        if !self.leaves.replace(true) {
            let own = self.clone();
            ui.after(430, move |ui| own.act(ui, "close", false));
            ui.again();
        }
    }

    fn does(self: &Rc<Self>, action: &'static str) -> impl Fn(&Rc<Ui>) + 'static {
        on(self, move |own, ui| own.act(ui, action, false))
    }

    fn buttons(self: &Rc<Self>, opacity: f32) -> Node {
        let word = |key: &str| row(vec![words(text(key)).text_size(12.0).weight(500)]).main(Align::Center).h(27.0).pad(0.0, 11.0).round(13.5).fill(WHITE.alpha(0.76)).hover(WHITE).ink(rgb(0x111111)).across(Align::Center);
        // With Alt it asks where to, or does not, unlike the setting.
        let save = on(self, |own: &Rc<Card>, ui: &Rc<Ui>| own.act(ui, if Held::now().alt { "saveOther" } else { "save" }, false));
        let corner = |name: &str, hint: &str, x, y, press: Box<dyn Fn(&Rc<Ui>)>| {
            let button = row(vec![icon(name, 12.0)]).main(Align::Center).size(22.0, 22.0).round(11.0).fill(WHITE.alpha(0.76)).hover(WHITE).ink(rgb(0x111111)).hint(text(hint)).press(press);
            row(vec![button]).pad(6.0, 6.0).at(x, y)
        };
        let (start, end) = (Align::Start, Align::End);
        let (name, hint, action) = match (self.is_recording, self.is_gif) {
            (false, _) => ("pencil", "card.annotateTip", "annotate"),
            (true, false) => ("trim", "card.trimTip", "annotate"),
            _ => ("preview", "card.previewTip", "preview"),
        };
        stack(vec![
            column(vec![word("common.copy").press(self.does("copy")), word("common.saveShort").press(save)]).gap(10.0).at(Align::Center, Align::Center),
            corner("close", "card.closeTip", start, start, Box::new(on(self, |own, ui| own.leave(ui)))),
            corner("pin", "card.pinTip", end, start, Box::new(self.does("pin"))),
            corner(name, hint, start, end, Box::new(self.does(action))),
            corner("upload", "card.uploadTip", end, end, Box::new(self.does("upload"))),
        ]).opacity(opacity)
    }

    fn sending(self: &Rc<Self>, percent: f64) -> Node {
        let ring = draw(move |paint, place| {
            let middle = (place.x + 21.0, place.y + 21.0);
            paint.arc(middle, 17.0, 1.0, 4.0, WHITE.alpha(0.25));
            if percent > 0.0 {
                paint.arc(middle, 17.0, (percent / 100.0) as f32, 4.0, WHITE);
            }
        }).size(42.0, 42.0).across(Align::Center);
        let stopper = row(vec![words(text("common.cancel")).text_size(11.0).weight(600)]).pad(3.0, 9.0).round(9.0).fill(BLACK.alpha(0.45)).ink(WHITE).across(Align::Center).press(self.does("cancelUpload"));
        column(vec![ring, stopper]).gap(8.0).at(Align::Center, Align::Center)
    }
}

impl Page for Card {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let percent = self.percent.get();
        let is_over = ui.hovers("card") || percent.is_some();
        let (over, buttons) = (ui.ease("over", 0.0, is_over as u8 as f32, 200), ui.ease("buttons", 0.0, (is_over && percent.is_none()) as u8 as f32, 200));
        let (came, left) = (ui.ease("came", 0.0, 1.0, 260), ui.ease("left", 0.0, self.leaves.get() as u8 as f32, 430));
        let pictures = self.pictures.borrow().clone();
        let shown = draw(move |paint, place| {
            let Some((clear, dull)) = &pictures else { return };
            let place = place.covered(clear.width as f32, clear.height as f32);
            paint.picture(clear, place);
            if over > 0.0 {
                // It comes nearer as it is blurred.
                let more = 0.12 * over;
                let large = Rect { x: place.x - place.w * more / 2.0, y: place.y - place.h * more / 2.0, w: place.w * (1.0 + more), h: place.h * (1.0 + more) };
                paint.faint(over, || paint.picture(dull, large));
            }
        });
        let mut parts = vec![shown];
        let badge = self.badge.borrow().clone();
        if !badge.is_empty() {
            let badge = row(vec![words(badge).text_size(11.0).weight(600)]).pad(1.0, 6.0).round(6.0).fill(BLACK.alpha(0.6)).ink(WHITE);
            parts.push(row(vec![badge]).pads([0.0, 0.0, 7.0, 8.0]).at(Align::Start, Align::End).opacity(1.0 - over).air());
        }
        parts.push(self.buttons(buttons));
        parts.extend(percent.map(|percent| self.sending(percent)));
        let side = if self.is_right { 1.0 } else { -1.0 };
        let zoom = (ui.size().0 - 2.0 * ROOM as f32) / SIZE.0;
        let (room, is_right) = (ROOM as f32, self.is_right);
        let card = stack(parts)
            .size(SIZE.0, SIZE.1).round(18.0).clip().fill(rgb(0x3b3c3d)).edge(0.75, rgb(0x7d7d7d).alpha(0.44)).shadow(6.0, 20.0, BLACK.alpha(0.38))
            .name("card")
            .opacity(came * (1.0 - left))
            .shift(room + side * (26.0 * (1.0 - came) + 30.0 * left), room)
            .zoom(zoom)
            .twice(on(&self, |own, ui| own.act(ui, if own.is_gif { "preview" } else { "annotate" }, false)))
            .other(on(&self, |own, ui| menu::context(&ui.app, ui.hwnd, &menus::of_item(&ui.app, &own.id, true))))
            .pull({
                let own = self.clone();
                move |ui, held| own.act(ui, "drag", held.alt)
            })
            // Two fingers sideways, off the screen, close it.
            .wheel({
                let own = self.clone();
                move |ui, turn| {
                    own.swiped.set((own.swiped.get() + if is_right { -turn.x } else { turn.x }).max(0.0));
                    if own.swiped.get() > 1.5 {
                        own.leave(ui);
                    }
                    true
                }
            });
        stack(vec![card])
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, held: Held) -> bool {
        let action = match (held.ctrl, key) {
            (false, " ") => "preview",
            (false, "escape") | (true, "w") => {
                self.leave(ui);
                return true;
            }
            (true, "c") => "copy",
            (true, "s") if held.alt => "saveOther",
            (true, "s") => "save",
            (true, "e") => "annotate",
            (true, "u") => "upload",
            (true, "p") => "pin",
            _ => return false,
        };
        self.act(ui, action, false);
        true
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, payload: &Value) {
        match event {
            "upload" if payload["id"] == *self.id => {
                self.percent.set(payload["percent"].as_f64());
                ui.again();
            }
            "item" if *payload == *self.id => self.load(ui),
            _ => {}
        }
    }
}

pub fn make(ui: &Rc<Ui>, id: &str) -> Option<Rc<dyn Page>> {
    let item = state(&ui.app).store.item(id)?;
    let (is_recording, is_gif) = (item.kind.is_recording(), item.ending == "gif");
    let card = Rc::new(Card {
        id: id.into(), is_right: state(&ui.app).settings().overlay_side == "right", is_recording, is_gif, badge: RefCell::new(badge(&item)), pictures: RefCell::default(),
        percent: Cell::new(lock(&state(&ui.app).uploads).contains_key(id).then_some(0.0)), leaves: Cell::new(false), swiped: Cell::new(0.0),
    });
    card.load(ui);
    Some(card)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_blurred_picture_keeps_its_size_and_its_light() {
        let mut shot = Shot { width: 60, height: 40, rgba: vec![0; 60 * 40 * 4], scale: 1.0 };
        for (at, pixel) in shot.rgba.chunks_exact_mut(4).enumerate() {
            pixel.copy_from_slice(&if at % 60 < 30 { [255; 4] } else { [0, 0, 0, 255] });
        }
        let dull = dulled(&shot);
        let at = |x: usize| dull.rgba[(20 * 60 + x) * 4];
        assert_eq!((dull.width, dull.height), (60, 40));
        assert!(at(0) > 190 && at(59) < 10 && (80..125).contains(&at(30)));
        assert_eq!(dull.rgba[3], 255);
    }
}
