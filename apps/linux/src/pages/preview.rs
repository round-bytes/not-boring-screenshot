//! A capture large, until a click or a key.

use super::Page;
use crate::ui::{on_click, on_keys, texture, work};
use gtk::prelude::*;
use openshot_shared::app::state;
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str, id: &str) -> Page {
    let picture = gtk::Picture::new();
    picture.set_can_shrink(true);
    picture.add_css_class("large");
    let find = {
        let id = id.to_string();
        move |app: &AppHandle| {
            let store = &state(app).store;
            let item = store.item(&id)?;
            if item.ending == "mp4" { Shot::decode(&std::fs::read(store.thumbnail(&id)).ok()?).ok() } else { store.picture(&item).ok() }
        }
    };
    let shown = picture.clone();
    work(app, find, move |shot| {
        if let Some(shot) = shot {
            shown.set_paintable(Some(&texture(&shot)));
        }
    });
    let close = {
        let (app, label) = (app.clone(), label.to_string());
        move || openshot_shared::windows::close(&app, &label)
    };
    on_click(&picture, 0, {
        let close = close.clone();
        move |_, _, _| close()
    });
    on_keys(window, {
        let close = close.clone();
        move |_, _| {
            close();
            true
        }
    });
    let was_active = std::cell::Cell::new(false);
    window.connect_is_active_notify(move |window| {
        if was_active.replace(window.is_active()) && !window.is_active() {
            close();
        }
    });
    Page::new(&picture)
}
