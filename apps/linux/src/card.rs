//! The card a capture leaves in the corner.

use crate::{app::App, place};
use gtk::{gdk, prelude::*};
use nbs_shell::{CardAction, layout, store::Item};
use std::path::Path;
use std::rc::Rc;

pub fn load_style() {
    let style = gtk::CssProvider::new();
    style.load_from_string(include_str!("style.css"));
    let display = gdk::Display::default().expect("GTK has started");
    gtk::style_context_add_provider_for_display(&display, &style, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION);
}

pub fn open(app: &Rc<App>, item: &Item, thumbnail: &Path) -> gtk::Window {
    let picture = gtk::Picture::for_filename(thumbnail);
    picture.set_content_fit(gtk::ContentFit::Cover);

    let middle = gtk::Box::new(gtk::Orientation::Vertical, 10);
    middle.set_halign(gtk::Align::Center);
    middle.set_valign(gtk::Align::Center);
    middle.append(&button(app, item, CardAction::Copy, gtk::Button::with_label("Copy")));
    middle.append(&button(app, item, CardAction::Save, gtk::Button::with_label("Save")));

    let close = button(app, item, CardAction::Close, gtk::Button::from_icon_name("window-close-symbolic"));
    close.set_tooltip_text(Some("Close"));
    close.add_css_class("corner");
    close.set_halign(gtk::Align::Start);
    close.set_valign(gtk::Align::Start);

    // Shown under the pointer, by style.css.
    let controls = gtk::Overlay::new();
    controls.add_css_class("controls");
    controls.set_child(Some(&middle));
    controls.add_overlay(&close);

    let card = gtk::Overlay::new();
    card.add_css_class("card");
    card.set_overflow(gtk::Overflow::Hidden);
    // Only the child sets the size: a picture would ask for its own.
    let size = gtk::Box::new(gtk::Orientation::Vertical, 0);
    size.set_size_request(layout::CARD_WIDTH as i32, layout::CARD_HEIGHT as i32);
    card.set_child(Some(&size));
    card.add_overlay(&picture);
    card.add_overlay(&controls);

    let window = gtk::Window::builder().title(&item.name).decorated(false).resizable(false).child(&card).build();
    window.add_css_class("floating");
    place::prepare(&window);
    window.set_visible(true);
    window
}

fn button(app: &Rc<App>, item: &Item, action: CardAction, button: gtk::Button) -> gtk::Button {
    let (app, id) = (app.clone(), item.id.clone());
    button.connect_clicked(move |_| app.act(id.clone(), action));
    button
}
