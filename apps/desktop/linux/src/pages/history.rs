//! The strip of past captures.

use super::Page;
use crate::ui::{button, clear, column, icon_button, labelled, lines, menu, on_click, on_keys, on_pull, row, text_button, texture, words, work};
use gtk::prelude::*;
use gtk::{gdk, glib};
use openshot_shared::app::state;
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::store::Item;
use openshot_shared::strings::text;
use openshot_shared::views::{Choice, ago};
use openshot_shared::{card, history, menus};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

/// The filters' names, and the ending each shows.
const FILTERS: [(&str, &str); 4] = [("All", ""), ("Screenshots", "png"), ("Videos", "mp4"), ("Gifs", "gif")];

struct Strip {
    app: AppHandle,
    label: String,
    root: gtk::Overlay,
    chips: gtk::Box,
    list: gtk::Box,
    scroll: gtk::ScrolledWindow,
    empty: gtk::Box,
    all: RefCell<Vec<Item>>,
    filter: Cell<usize>,
    chosen: Cell<usize>,
}

impl Strip {
    fn act(&self, item: &Item, action: &str) {
        if let Some(window) = self.app.window(&self.label) {
            card::item_action(&self.app, &window, item.id.clone(), action.into(), true).ok();
        }
    }

    fn close(&self) {
        openshot_shared::windows::close(&self.app, &self.label);
    }

    fn shown(&self) -> Vec<Item> {
        let ending = FILTERS[self.filter.get()].1;
        self.all.borrow().iter().filter(|item| ending.is_empty() || item.ending == ending).cloned().collect()
    }

    fn choose(&self, index: isize) {
        let count = self.shown().len() as isize;
        let index = index.clamp(0, (count - 1).max(0));
        self.chosen.set(index as usize);
        let mut child = self.list.first_child();
        for at in 0.. {
            let Some(now) = child else { break };
            let is_on = at == index;
            if is_on { now.add_css_class("on") } else { now.remove_css_class("on") }
            // The time gives way to the button.
            if let Some(foot) = now.last_child().and_downcast::<gtk::Stack>() {
                foot.set_visible_child_name(if is_on { "restore" } else { "time" });
            }
            if is_on && let Some(place) = now.compute_bounds(&self.list) {
                let adjustment = self.scroll.hadjustment();
                let (start, end) = (place.x() as f64 - 40.0, (place.x() + place.width()) as f64 + 40.0);
                if start < adjustment.value() {
                    adjustment.set_value(start);
                } else if end > adjustment.value() + adjustment.page_size() {
                    adjustment.set_value(end - adjustment.page_size());
                }
            }
            child = now.next_sibling();
        }
    }

    fn entry(self: &Rc<Self>, item: &Item, index: usize) -> gtk::Box {
        let entry = column(&["capture"], 8);
        entry.set_size_request(185, -1);
        let picture = gtk::Picture::new();
        picture.set_content_fit(gtk::ContentFit::Cover);
        picture.set_can_shrink(true);
        picture.set_hexpand(true);
        picture.set_vexpand(true);
        let holder = gtk::Overlay::new();
        holder.add_css_class("picture");
        holder.set_overflow(gtk::Overflow::Hidden);
        holder.set_size_request(185, 130);
        holder.set_vexpand(false);
        holder.set_child(Some(&picture));
        holder.set_tooltip_text(Some(&item.name));
        if item.ending != "png" {
            let kind = words(if item.ending == "gif" { "GIF" } else { "MP4" }, &["badge"]);
            kind.set_halign(gtk::Align::Start);
            kind.set_valign(gtk::Align::End);
            holder.add_overlay(&kind);
        }
        let id = item.id.clone();
        work(&self.app, move |app| Shot::decode(&std::fs::read(state(app).store.thumbnail(&id)).ok()?).ok(), move |shot| {
            if let Some(shot) = shot {
                picture.set_paintable(Some(&texture(&shot)));
            }
        });
        entry.append(&holder);
        let now = std::time::SystemTime::now().duration_since(std::time::UNIX_EPOCH).map_or(0, |d| d.as_secs() as i64);
        let restore = button(&["pill", "main", "restore"], &labelled("restore", 13, &text("history.restore")), "", {
            let (strip, item) = (self.clone(), item.clone());
            move |_| strip.act(&item, "restore")
        });
        restore.set_halign(gtk::Align::Center);
        let foot = gtk::Stack::new();
        foot.add_named(&words(&ago(item.created, now), &["soft", "small"]), Some("time"));
        foot.add_named(&restore, Some("restore"));
        entry.append(&foot);
        on_click(&entry, 1, {
            let (strip, item) = (self.clone(), item.clone());
            move |times, _, _| if times == 2 { strip.act(&item, "restore") } else { strip.choose(index as isize) }
        });
        on_click(&entry, 3, {
            let (strip, item) = (self.clone(), item.clone());
            move |_, _, _| {
                strip.choose(index as isize);
                strip.app.shell().show_menu(&strip.app, &strip.label, menus::of_item(&strip.app, &item.id, false));
            }
        });
        on_pull(&holder, {
            let (strip, item) = (self.clone(), item.clone());
            move |_| strip.act(&item, "drag")
        });
        entry
    }

    fn show(self: &Rc<Self>) {
        clear(&self.chips);
        for (index, (name, _)) in FILTERS.iter().enumerate() {
            let strip = self.clone();
            let classes: &[&str] = if index == self.filter.get() { &["chip", "on"] } else { &["chip"] };
            self.chips.append(&text_button(classes, &text(&format!("history.filter{name}")), move |_| {
                strip.filter.set(index);
                strip.chosen.set(0);
                let strip = strip.clone();
                glib::idle_add_local_once(move || strip.show());
            }));
        }
        clear(&self.list);
        clear(&self.empty);
        let items = self.shown();
        self.scroll.set_visible(!items.is_empty());
        self.empty.set_visible(items.is_empty());
        if items.is_empty() {
            let (title, note) = match (state(&self.app).settings().history_days, self.all.borrow().is_empty()) {
                (0, _) => ("history.off", "history.offNote"),
                (_, false) => ("history.emptyFiltered", ""),
                _ => ("history.empty", "history.emptyNote"),
            };
            self.empty.append(&words(&text(title), &["strong"]));
            if !note.is_empty() {
                self.empty.append(&words(&text(note), &["soft"]));
            }
        }
        for (index, item) in items.iter().enumerate() {
            self.list.append(&self.entry(item, index));
        }
        self.choose(self.chosen.get() as isize);
    }

    fn load(self: &Rc<Self>) {
        let strip = self.clone();
        work(&self.app, |app| state(app).store.items(), move |items| {
            strip.all.replace(items);
            strip.show();
        });
    }

    fn ask(self: &Rc<Self>) {
        let question = row(&["question"], 24);
        let told = column(&[], 4);
        told.set_hexpand(true);
        told.set_halign(gtk::Align::End);
        told.set_valign(gtk::Align::Center);
        told.append(&lines(&text("history.clearQuestion"), &["strong"], 44));
        told.append(&lines(&text("history.clearDetail"), &["soft"], 44));
        question.append(&told);
        let answers = row(&[], 10);
        answers.set_hexpand(true);
        answers.set_valign(gtk::Align::Center);
        answers.append(&text_button(&["pill"], &text("history.keep"), {
            let (root, question) = (self.root.clone(), question.clone());
            move |_| root.remove_overlay(&question)
        }));
        answers.append(&text_button(&["pill", "main"], &text("history.clear"), {
            let (strip, question) = (self.clone(), question.clone());
            move |_| {
                strip.root.remove_overlay(&question);
                openshot_shared::app::run(&strip.app, history::history_clear);
            }
        }));
        question.append(&answers);
        self.root.add_overlay(&question);
    }

    fn key(self: &Rc<Self>, key: &str, held: gdk::ModifierType) -> bool {
        let at = self.chosen.get() as isize;
        match key {
            "escape" => self.close(),
            "left" => self.choose(at - 1),
            "right" => self.choose(at + 1),
            _ => {
                let Some(item) = self.shown().into_iter().nth(at as usize) else { return false };
                let action = match key {
                    "enter" => "restore",
                    "delete" => "delete",
                    " " => "preview",
                    "c" if held.contains(gdk::ModifierType::CONTROL_MASK) => "copy",
                    _ => return false,
                };
                self.act(&item, action);
            }
        }
        true
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str) -> Page {
    let root = gtk::Overlay::new();
    let content = column(&["strip"], 0);
    let chips = row(&[], 15);
    chips.set_halign(gtk::Align::Center);
    chips.set_margin_top(14);
    content.append(&chips);
    let list = row(&[], 70);
    (list.set_margin_start(54), list.set_margin_end(54), list.set_margin_top(16), list.set_margin_bottom(4));
    let scroll = gtk::ScrolledWindow::builder().vscrollbar_policy(gtk::PolicyType::Never).vexpand(true).child(&list).build();
    content.append(&scroll);
    let empty = column(&[], 8);
    empty.set_vexpand(true);
    empty.set_valign(gtk::Align::Center);
    content.append(&empty);
    root.set_child(Some(&content));
    let strip = Rc::new(Strip {
        app: app.clone(), label: label.into(), root: root.clone(), chips, list, scroll, empty,
        all: RefCell::default(), filter: Cell::new(0), chosen: Cell::new(0),
    });
    let more = icon_button(&[], "more", 20, &text("history.more"), {
        let strip = strip.clone();
        move |button| {
            let choices = vec![Some(Choice::new(text("history.clearEllipsis"), false, 0)), Some(Choice::new(text("menu.settings"), false, 1))];
            let strip = strip.clone();
            menu::list(button, choices, move |chosen| if chosen == 0 { strip.ask() } else {
                openshot_shared::actions::act(&strip.app, "settings");
                strip.close();
            });
        }
    });
    more.set_halign(gtk::Align::End);
    more.set_valign(gtk::Align::Start);
    (more.set_margin_end(18), more.set_margin_top(12));
    root.add_overlay(&more);

    on_keys(window, {
        let strip = strip.clone();
        move |key, held| strip.key(key, held)
    });
    let was_active = Cell::new(false);
    window.connect_is_active_notify({
        let strip = strip.clone();
        move |window| {
            if was_active.replace(window.is_active()) && !window.is_active() {
                let (strip, window) = (strip.clone(), window.clone());
                // Its own menus take the keys for a moment.
                glib::timeout_add_local_once(std::time::Duration::from_millis(250), move || if !window.is_active() { strip.close() });
            }
        }
    });
    strip.load();
    Page::hearing(&root, move |event, _| if event == "history" || event == "item" { strip.load() })
}
