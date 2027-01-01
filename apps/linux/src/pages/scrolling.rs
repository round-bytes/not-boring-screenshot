//! Beside an area that is being scrolled: the picture so far, and Done.

use super::Page;
use crate::ui::{button, column, labelled, on_keys, row, texture, words, work};
use gtk::prelude::*;
use openshot_shared::scrolling;
use openshot_shared::shell::AppHandle;
use openshot_shared::strings::text;
use std::cell::Cell;
use std::rc::Rc;

pub fn make(app: &AppHandle, window: &gtk::Window) -> Page {
    let root = column(&[], 10);
    let picture = gtk::Picture::new();
    picture.set_can_shrink(true);
    picture.set_vexpand(true);
    picture.set_valign(gtk::Align::End);
    picture.set_halign(gtk::Align::Center);
    picture.add_css_class("so-far");
    let room = gtk::Box::new(gtk::Orientation::Vertical, 0);
    room.set_vexpand(true);
    room.append(&picture);
    let hint = words(&text("scrolling.hintScroll"), &["hint"]);
    hint.set_halign(gtk::Align::Center);
    let end = |keep: bool| {
        let app = app.clone();
        move |_: &gtk::Button| scrolling::scrolling_end(&app, keep)
    };
    let foot = row(&[], 8);
    foot.set_halign(gtk::Align::Center);
    foot.set_margin_bottom(14);
    foot.append(&button(&["solid-pill"], &labelled("close", 13, &text("common.cancel")), "", end(false)));
    foot.append(&button(&["solid-pill", "main"], &labelled("done", 13, &text("common.done")), "", end(true)));
    root.append(&room);
    root.append(&hint);
    root.append(&foot);
    on_keys(window, {
        let app = app.clone();
        move |key, _| {
            if key == "escape" || key == "enter" {
                scrolling::scrolling_end(&app, key == "enter");
            }
            key == "escape" || key == "enter"
        }
    });

    let app = app.clone();
    let (length, loads) = (Cell::new(0), Rc::new(Cell::new(false)));
    Page::hearing(&root, move |event, payload| {
        if event != "scrolling" {
            return;
        }
        hint.set_label(&text(payload["hint"].as_str().unwrap_or("")));
        let now = payload["length"].as_u64().unwrap_or(0);
        if now == length.get() || loads.get() {
            return;
        }
        length.set(now);
        loads.set(true);
        let (loads, picture) = (loads.clone(), picture.clone());
        work(&app, scrolling::preview, move |shot| {
            loads.set(false);
            if let Some(shot) = shot {
                picture.set_paintable(Some(&texture(&shot)));
            }
        });
    })
}
