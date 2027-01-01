//! A capture's card in the corner of the screen.

use super::Page;
use crate::ui::painter::Painter;
use crate::ui::{button, column, held, icon_button, on_click, on_keys, on_pull, say, text_button, texture, words, work};
use gtk::prelude::*;
use gtk::{gdk, glib, graphene, gsk};
use openshot_shared::app::state;
use openshot_shared::card::{self, ROOM};
use openshot_shared::menus;
use openshot_shared::shell::AppHandle;
use openshot_shared::store::Item;
use openshot_shared::strings::text;
use openshot_shared::views::clock;
use std::cell::Cell;
use std::rc::Rc;
use std::time::Duration;

const SIZE: (i32, i32) = (210, 150);

/// A recording's kind and length, which trimming changes.
fn length(item: &Item) -> String {
    let kind = if item.ending == "gif" { "GIF  " } else { "" };
    format!("{kind}{}", clock(item.duration.round().max(1.0)))
}

/// Shows the capture as it is now.
fn show(app: &AppHandle, id: &str, picture: &gtk::Picture) {
    let (id, picture) = (id.to_string(), picture.clone());
    let find = move |app: &AppHandle| {
        let store = &state(app).store;
        let item = store.item(&id)?;
        let shot = if item.kind.is_recording() { openshot_shared::shot::Shot::decode(&std::fs::read(store.thumbnail(&id)).ok()?).ok()? } else { store.picture(&item).ok()? };
        Some(shot.fitted(630))
    };
    work(app, find, move |shot| {
        if let Some(shot) = shot {
            picture.set_paintable(Some(&texture(&shot)));
        }
    });
}

/// The ring that fills while the capture is uploaded.
fn ring(part: Rc<Cell<f64>>) -> Painter {
    let ring = Painter::new(move |ring, snapshot| {
        let context = snapshot.append_cairo(&ring.whole());
        context.set_line_width(4.0);
        context.set_line_cap(gtk::cairo::LineCap::Round);
        context.set_source_rgba(1.0, 1.0, 1.0, 0.25);
        context.arc(21.0, 21.0, 17.0, 0.0, std::f64::consts::TAU);
        context.stroke().ok();
        if part.get() > 0.0 {
            context.set_source_rgba(1.0, 1.0, 1.0, 1.0);
            context.arc(21.0, 21.0, 17.0, -std::f64::consts::FRAC_PI_2, part.get() * std::f64::consts::TAU - std::f64::consts::FRAC_PI_2);
            context.stroke().ok();
        }
    });
    ring.set_size_request(42, 42);
    ring.set_halign(gtk::Align::Center);
    ring
}

pub fn make(app: &AppHandle, label: &str, id: &str) -> Page {
    let settings = state(app).settings();
    let root = gtk::Fixed::new();
    let Some(item) = state(app).store.item(id) else { return Page::new(&root) };
    let is_right = settings.overlay_side == "right";
    if is_right {
        root.add_css_class("right");
    }
    let is_recording = item.kind.is_recording();
    let is_gif = item.ending == "gif";

    let act = {
        let (app, label, id) = (app.clone(), label.to_string(), id.to_string());
        Rc::new(move |action: &str, keep: bool| {
            if let Some(window) = app.window(&label) {
                card::item_action(&app, &window, id.clone(), action.into(), keep).ok();
            }
        })
    };
    let press = |action: &'static str| {
        let act = act.clone();
        move |_: &gtk::Button| act(action, false)
    };

    let picture = gtk::Picture::new();
    picture.set_content_fit(gtk::ContentFit::Cover);
    picture.set_can_shrink(true);
    picture.set_hexpand(true);
    picture.set_vexpand(true);
    let shown = gtk::Box::new(gtk::Orientation::Vertical, 0);
    shown.add_css_class("shown");
    shown.set_overflow(gtk::Overflow::Hidden);
    shown.append(&picture);
    let card = gtk::Overlay::new();
    card.add_css_class("card");
    card.set_size_request(SIZE.0, SIZE.1);
    card.set_child(Some(&shown));
    say(&card, &item.name);
    let rim = gtk::Box::new(gtk::Orientation::Vertical, 0);
    rim.add_css_class("rim");
    rim.set_can_target(false);
    card.add_overlay(&rim);
    let badge = words(&length(&item), &["badge", "digits"]);
    if is_recording {
        badge.set_halign(gtk::Align::Start);
        badge.set_valign(gtk::Align::End);
        card.add_overlay(&badge);
    }

    let leave = {
        let (act, card) = (act.clone(), card.clone());
        Rc::new(move || {
            card.add_css_class("leaves");
            let act = act.clone();
            glib::timeout_add_local_once(Duration::from_millis(430), move || act("close", false));
        })
    };

    let buttons = gtk::Overlay::new();
    buttons.add_css_class("buttons");
    let middle = column(&[], 10);
    middle.set_halign(gtk::Align::Center);
    middle.set_valign(gtk::Align::Center);
    middle.append(&text_button(&["word"], &text("common.copy"), press("copy")));
    middle.append(&text_button(&["word"], &text("common.saveShort"), {
        let act = act.clone();
        // With Alt it asks where to, or does not, unlike the setting.
        move |button| act(if held(button).contains(gdk::ModifierType::ALT_MASK) { "saveOther" } else { "save" }, false)
    }));
    buttons.set_child(Some(&gtk::Box::new(gtk::Orientation::Vertical, 0)));
    buttons.add_overlay(&middle);
    let corner = |name: &str, hint: &str, x: gtk::Align, y: gtk::Align, press: Box<dyn Fn(&gtk::Button)>| {
        let corner = icon_button(&["corner"], name, 12, &text(hint), press);
        corner.set_halign(x);
        corner.set_valign(y);
        buttons.add_overlay(&corner);
    };
    let (start, end) = (gtk::Align::Start, gtk::Align::End);
    corner("close", "card.closeTip", start, start, Box::new({
        let leave = leave.clone();
        move |_| leave()
    }));
    corner("pin", "card.pinTip", end, start, Box::new(press("pin")));
    match (is_recording, is_gif) {
        (false, _) => corner("pencil", "card.annotateTip", start, end, Box::new(press("annotate"))),
        (true, false) => corner("trim", "card.trimTip", start, end, Box::new(press("annotate"))),
        _ => corner("preview", "card.previewTip", start, end, Box::new(press("preview"))),
    }
    corner("upload", "card.uploadTip", end, end, Box::new(press("upload")));
    card.add_overlay(&buttons);

    // While it is sent.
    let part = Rc::new(Cell::new(0.0));
    let ring = ring(part.clone());
    let sending = column(&[], 8);
    sending.set_halign(gtk::Align::Center);
    sending.set_valign(gtk::Align::Center);
    sending.append(&ring);
    sending.append(&button(&["stopper"], &words(&text("common.cancel"), &[]), "", press("cancelUpload")));
    sending.set_visible(false);
    card.add_overlay(&sending);

    on_click(&card, 1, {
        let act = act.clone();
        move |times, _, _| if times == 2 { act(if is_gif { "preview" } else { "annotate" }, false) }
    });
    on_click(&card, 3, {
        let (app, label, id) = (app.clone(), label.to_string(), id.to_string());
        move |_, _, _| app.shell().show_menu(&app, &label, menus::of_item(&app, &id, true))
    });
    on_pull(&card, {
        let act = act.clone();
        move |held| act("drag", held.contains(gdk::ModifierType::ALT_MASK))
    });
    // Two fingers sideways, off the screen, close it.
    let wheel = gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::HORIZONTAL);
    let swiped = Cell::new(0.0f64);
    wheel.connect_scroll({
        let leave = leave.clone();
        move |_, x, _| {
            swiped.set((swiped.get() + if is_right { -x } else { x }).max(0.0));
            if swiped.get() > 6.0 {
                swiped.set(f64::NEG_INFINITY);
                leave();
            }
            glib::Propagation::Stop
        }
    });
    card.add_controller(wheel);
    on_keys(&root, {
        let act = act.clone();
        move |key, held| {
            let action = match (held.contains(gdk::ModifierType::CONTROL_MASK), key) {
                (false, " ") => "preview",
                (false, "escape") | (true, "w") => {
                    leave();
                    return true;
                }
                (true, "c") => "copy",
                (true, "s") if held.contains(gdk::ModifierType::ALT_MASK) => "saveOther",
                (true, "s") => "save",
                (true, "e") => "annotate",
                (true, "u") => "upload",
                (true, "p") => "pin",
                _ => return false,
            };
            act(action, false);
            true
        }
    });

    // Everything on it grows with the card.
    root.put(&card, 0.0, 0.0);
    let grow = {
        let card = card.clone();
        move |root: &gtk::Fixed| {
            let scale = (root.width_request() as f32 - 2.0 * ROOM as f32) / SIZE.0 as f32;
            root.set_child_transform(&card, Some(&gsk::Transform::new().translate(&graphene::Point::new(ROOM as f32, ROOM as f32)).scale(scale, scale)));
        }
    };
    root.connect_width_request_notify(grow);
    show(app, id, &picture);

    let sends = {
        let card = card.clone();
        move |percent: Option<f64>| {
            sending.set_visible(percent.is_some());
            part.set(percent.unwrap_or(0.0) / 100.0);
            ring.queue_draw();
            if percent.is_some() { card.add_css_class("busy") } else { card.remove_css_class("busy") }
        }
    };
    if openshot_shared::app::lock(&state(app).uploads).contains_key(id) {
        sends(Some(0.0));
    }
    let (app, id) = (app.clone(), id.to_string());
    Page::hearing(&root, move |event, payload| match event {
        "upload" if payload["id"] == *id => sends(payload["percent"].as_f64()),
        "item" if *payload == *id => {
            show(&app, &id, &picture);
            if let Some(item) = state(&app).store.item(&id) {
                badge.set_text(&length(&item));
            }
        }
        _ => {}
    })
}
