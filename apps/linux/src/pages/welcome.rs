//! The welcome guide.

use super::Page;
use crate::ui::icon::icon;
use crate::ui::{clear, column, row, text_button, texture, words, work};
use gtk::prelude::*;
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::views::panes::{self, Greeting};
use std::rc::Rc;

/// The app's icon at `size`.
pub fn app_icon(size: i32) -> gtk::Image {
    let image = gtk::Image::new();
    if let Ok(shot) = Shot::decode(include_bytes!("../../../../core/crates/openshot-shared/icons/icon.png")) {
        image.set_paintable(Some(&texture(&shot)));
    }
    image.set_pixel_size(size);
    image
}

fn show(app: &AppHandle, root: &gtk::Box, pages: &Rc<Vec<Greeting>>, index: usize) {
    clear(root);
    let page = &pages[index];
    let middle = column(&[], 13);
    middle.set_vexpand(true);
    middle.set_valign(gtk::Align::Center);
    match page.sign {
        Some(name) => {
            let sign = row(&["sign"], 0);
            sign.set_halign(gtk::Align::Center);
            sign.set_margin_bottom(22);
            let drawn = icon(name, 50);
            drawn.set_hexpand(true);
            sign.append(&drawn);
            middle.append(&sign);
        }
        None => {
            let own = app_icon(116);
            own.set_margin_bottom(14);
            middle.append(&own);
        }
    }
    middle.append(&words(&page.title, &["headline"]));
    let lead = words(&page.words, &["lead"]);
    lead.set_wrap(true);
    lead.set_max_width_chars(40);
    lead.set_justify(gtk::Justification::Center);
    lead.set_halign(gtk::Align::Center);
    middle.append(&lead);
    root.append(&middle);
    let feet = row(&["feet"], 18);
    let buttons = row(&[], 18);
    buttons.set_hexpand(true);
    buttons.set_halign(gtk::Align::Center);
    for (at, (label, does)) in page.buttons.iter().enumerate() {
        let is_main = at + 1 == page.buttons.len();
        let (app, root, pages, does) = (app.clone(), root.clone(), pages.clone(), *does);
        let press = text_button(if is_main { &["pill", "main"] } else { &["pill"] }, label, move |button| {
            button.set_sensitive(false);
            let (then_app, root, pages) = (app.clone(), root.clone(), pages.clone());
            work(&app, move |app| panes::greet(app, does), move |()| {
                if index + 1 < pages.len() {
                    show(&then_app, &root, &pages, index + 1);
                }
            });
        });
        buttons.append(&press);
        if is_main {
            press.grab_focus();
        }
    }
    feet.append(&buttons);
    root.append(&feet);
}

pub fn make(app: &AppHandle) -> Page {
    let root = column(&[], 0);
    show(app, &root, &Rc::new(panes::welcome()), 0);
    Page::new(&root)
}
