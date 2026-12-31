//! The strip of past captures.

use crate::ui::form::{icon, pill};
use crate::ui::menu;
use crate::ui::node::{Align, Node, column, draw, row, scroll_across, stack, words};
use crate::ui::paint::{AZURE, BLACK, Picture, WHITE, picture, rgb};
use crate::ui::style::PALE;
use crate::ui::window::{Held, Page, Ui, on};
use openshot_shared::app::{run, state};
use openshot_shared::shot::Shot;
use openshot_shared::store::Item;
use openshot_shared::strings::text;
use openshot_shared::views::{Choice, ago};
use openshot_shared::{actions, card, history, menus};
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::Rc;

/// The filters' names, and the ending each shows.
const FILTERS: [(&str, &str); 4] = [("All", ""), ("Screenshots", "png"), ("Videos", "mp4"), ("Gifs", "gif")];
/// A capture's width, what is between two, and what is beside them.
const WIDE: f32 = 185.0;
const GAP: f32 = 70.0;
const SIDE: f32 = 54.0;

#[derive(Default)]
struct Strip {
    all: RefCell<Vec<Item>>,
    pictures: RefCell<HashMap<String, Picture>>,
    filter: Cell<usize>,
    chosen: Cell<usize>,
    asks: Cell<bool>,
    was_active: Cell<bool>,
}

fn act(ui: &Ui, id: &str, action: &str) {
    if let Some(window) = ui.app.window(&ui.label) {
        card::item_action(&ui.app, &window, id.into(), action.into(), true).ok();
    }
}

impl Strip {
    fn shown(&self) -> Vec<Item> {
        let ending = FILTERS[self.filter.get()].1;
        self.all.borrow().iter().filter(|item| ending.is_empty() || item.ending == ending).cloned().collect()
    }

    fn choose(&self, ui: &Ui, index: isize) {
        let index = index.clamp(0, (self.shown().len() as isize - 1).max(0)) as usize;
        self.chosen.set(index);
        let start = SIDE + index as f32 * (WIDE + GAP);
        if let Some(now) = ui.scrolls.borrow_mut().get_mut("captures") {
            let at = now.at.min(start - 40.0).max(start + WIDE + 40.0 - now.view);
            now.to(at);
        }
        ui.again();
    }

    fn load(self: &Rc<Self>, ui: &Rc<Ui>) {
        let own = self.clone();
        ui.work(|app| state(app).store.items(), move |ui, items| {
            for item in &items {
                let (own, id, key) = (own.clone(), item.id.clone(), item.id.clone());
                ui.work(move |app| Shot::decode(&std::fs::read(state(app).store.thumbnail(&id)).ok()?).ok(), move |_, shot| if let Some(shot) = shot {
                    own.pictures.borrow_mut().insert(key, picture(&shot));
                });
            }
            own.all.replace(items);
            own.choose(ui, own.chosen.get() as isize);
        });
    }

    fn entry(self: &Rc<Self>, item: &Item, index: usize, now: i64) -> Node {
        let is_on = index == self.chosen.get();
        let shown = self.pictures.borrow().get(&item.id).cloned();
        let mut parts = vec![draw(move |paint, place| if let Some(shown) = &shown { paint.picture(shown, place.covered(shown.width as f32, shown.height as f32)) })];
        if item.ending != "png" {
            let kind = row(vec![words(if item.ending == "gif" { "GIF" } else { "MP4" }).text_size(11.0).weight(600)]).pad(1.0, 6.0).round(6.0).fill(BLACK.alpha(0.6)).ink(WHITE);
            parts.push(row(vec![kind]).pads([0.0, 0.0, 7.0, 8.0]).at(Align::Start, Align::End));
        }
        let frame = stack(parts).size(WIDE, 130.0).round(12.0).clip().fill(WHITE.alpha(0.08)).hint(&*item.name).when(is_on, |frame| frame.ring(1.0, 4.0, AZURE));
        let id = item.id.clone();
        // The time gives way to the button.
        let foot = if is_on {
            row(vec![icon("restore", 13.0), words(text("history.restore")).text_size(12.0).weight(500)]).gap(6.0).h(25.0).pad(0.0, 12.0).round(12.5).fill(AZURE).ink(WHITE).press(move |ui| act(ui, &id, "restore"))
        } else {
            row(vec![words(ago(item.created, now)).text_size(11.0).ink(WHITE.alpha(0.55))]).h(25.0)
        };
        let (id, other) = (item.id.clone(), item.id.clone());
        column(vec![frame, foot.across(Align::Center)]).gap(8.0)
            .press(on(self, move |own, ui| own.choose(ui, index as isize)))
            .twice(move |ui| act(ui, &id, "restore"))
            .other(on(self, move |own, ui| {
                own.choose(ui, index as isize);
                ui.draw();
                menu::context(&ui.app, ui.hwnd, &menus::of_item(&ui.app, &other, false));
            }))
            .pull({
                let id = item.id.clone();
                move |ui, _| act(ui, &id, "drag")
            })
    }

    fn more(self: &Rc<Self>, ui: &Rc<Ui>) {
        let choices = vec![Some(Choice::new(text("history.clearEllipsis"), false, true)), Some(Choice::new(text("menu.settings"), false, false))];
        match menu::list(ui, choices) {
            Some(true) => self.asks.set(true),
            Some(false) => {
                actions::act(&ui.app, "settings");
                ui.close();
            }
            None => {}
        }
    }

    fn question(self: &Rc<Self>) -> Node {
        let told = column(vec![
            words(text("history.clearQuestion")).weight(600).lines(0).most(300.0),
            words(text("history.clearDetail")).ink(WHITE.alpha(0.55)).lines(0).most(300.0),
        ]);
        let answers = row(vec![
            pill(&text("history.keep"), false, on(self, |own, _| own.asks.set(false))).fill(WHITE.alpha(0.16)),
            pill(&text("history.clear"), true, on(self, |own, ui| {
                own.asks.set(false);
                run(&ui.app, history::history_clear);
            })),
        ]);
        row(vec![told.gap(4.0), answers.gap(10.0)]).gap(24.0).main(Align::Center).fill(rgb(0x282a2c).alpha(0.98)).press(|_| {})
    }

    fn nothing(&self, ui: &Ui) -> Node {
        let (title, note) = match (state(&ui.app).settings().history_days, self.all.borrow().is_empty()) {
            (0, _) => ("history.off", "history.offNote"),
            (_, false) => ("history.emptyFiltered", ""),
            _ => ("history.empty", "history.emptyNote"),
        };
        let mut told = vec![words(text(title)).weight(600)];
        if !note.is_empty() {
            told.push(words(text(note)).ink(WHITE.alpha(0.55)));
        }
        column(told).gap(8.0).items(Align::Center).main(Align::Center).grow()
    }
}

impl Page for Strip {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let chips = FILTERS.iter().enumerate().map(|(index, (name, _))| {
            let is_on = index == self.filter.get();
            row(vec![words(text(&format!("history.filter{name}"))).text_size(12.0).weight(500)]).h(22.0).pad(0.0, 10.0).round(11.0).fill(if is_on { AZURE } else { WHITE.alpha(0.16) }).press(on(&self, move |own, ui| {
                own.filter.set(index);
                own.choose(ui, 0);
            }))
        });
        let items = self.shown();
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64);
        let captures = if items.is_empty() {
            self.nothing(ui)
        } else {
            let list = row(items.iter().enumerate().map(|(index, item)| self.entry(item, index, now)).collect()).gap(GAP).pads([16.0, SIDE, 4.0, SIDE]).items(Align::Start);
            scroll_across("captures", list).grow()
        };
        let content = column(vec![row(chips.collect()).gap(15.0).main(Align::Center).pads([14.0, 0.0, 0.0, 0.0]), captures]);
        let more = row(vec![icon("more", 20.0)]).main(Align::Center).size(28.0, 28.0).round(6.0).hover(WHITE.alpha(0.13)).hint(text("history.more")).press(on(&self, |own, ui| own.more(ui)));
        let mut parts = vec![content, row(vec![more]).pads([8.0, 14.0, 0.0, 0.0]).at(Align::End, Align::Start)];
        if self.asks.get() {
            parts.push(self.question());
        }
        let rise = (1.0 - ui.ease("rise", 0.0, 1.0, 400)) * ui.size().1;
        stack(parts).fill(rgb(0x282a2c).alpha(0.93)).ink(PALE).shift(0.0, rise)
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, held: Held) -> bool {
        let at = self.chosen.get() as isize;
        match key {
            "escape" if self.asks.replace(false) => {}
            "escape" => ui.close(),
            "left" => self.choose(ui, at - 1),
            "right" => self.choose(ui, at + 1),
            _ => {
                let Some(item) = self.shown().into_iter().nth(at as usize) else { return false };
                let action = match key {
                    "enter" => "restore",
                    "delete" => "delete",
                    " " => "preview",
                    "c" if held.ctrl => "copy",
                    _ => return false,
                };
                act(ui, &item.id, action);
            }
        }
        true
    }

    fn active(self: Rc<Self>, ui: &Rc<Ui>, on: bool) {
        if self.was_active.replace(on) && !on {
            // Its own dialogs take the keys for a moment.
            ui.after(250, |ui| if !ui.is_active() { ui.close() });
        }
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, _: &Value) {
        if event == "history" || event == "item" {
            self.load(ui);
        }
    }
}

pub fn make(ui: &Rc<Ui>) -> Rc<dyn Page> {
    let page = Rc::new(Strip::default());
    page.load(ui);
    page
}
