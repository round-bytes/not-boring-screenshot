//! A capture pinned over the other windows.

use super::Page;
use crate::ui::icon::icon;
use crate::ui::{button, icon_button, on_click, on_keys, on_pull, row, text_button, texture, words, work};
use gtk::prelude::*;
use gtk::{gdk, glib};
use openshot_shared::app::state;
use openshot_shared::card;
use openshot_shared::menus;
use openshot_shared::pin::{self, ROOM};
use openshot_shared::settings::Settings;
use openshot_shared::shell::AppHandle;
use openshot_shared::strings::text;
use std::cell::Cell;
use std::rc::Rc;

fn wear(root: &gtk::Overlay, settings: &Settings) {
    for (on, look) in [(settings.pin_rounded_corners, "rounded"), (settings.pin_shadow, "shadow"), (settings.pin_border, "border")] {
        if on { root.add_css_class(look) } else { root.remove_css_class(look) }
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str) -> Page {
    let root = gtk::Overlay::new();
    let own = app.window(label);
    let Some(first) = own.as_ref().and_then(|own| pin::pin_state(app, own)) else { return Page::new(&root) };
    let id = first.id.clone();
    let change = {
        let (app, label) = (app.clone(), label.to_string());
        Rc::new(move |zoom: Option<f64>, opacity: Option<f64>, locked: Option<bool>| {
            if let Some(window) = app.window(&label) {
                pin::pin_change(&app, &window, zoom, opacity, locked);
                openshot_shared::app::tell(&app, "pins", ());
            }
        })
    };
    let now = {
        let (app, label) = (app.clone(), label.to_string());
        Rc::new(move || app.window(&label).and_then(|window| pin::pin_state(&app, &window)))
    };
    let act = {
        let (app, label, id) = (app.clone(), label.to_string(), id.clone());
        Rc::new(move |action: &str| {
            if let Some(window) = app.window(&label) {
                card::item_action(&app, &window, id.clone(), action.into(), true).ok();
            }
        })
    };
    let close = {
        let (app, label) = (app.clone(), label.to_string());
        Rc::new(move || {
            if let Some(window) = app.window(&label) {
                pin::pin_close(&app, &window);
            }
        })
    };

    let picture = gtk::Picture::new();
    picture.set_content_fit(gtk::ContentFit::Fill);
    picture.set_can_shrink(true);
    picture.set_hexpand(true);
    picture.set_vexpand(true);
    let frame = gtk::Box::new(gtk::Orientation::Vertical, 0);
    frame.add_css_class("picture");
    frame.set_overflow(gtk::Overflow::Hidden);
    frame.append(&picture);
    let box_ = gtk::Overlay::new();
    let room = ROOM as i32;
    (box_.set_margin_top(room), box_.set_margin_bottom(room), box_.set_margin_start(room), box_.set_margin_end(room));
    box_.set_child(Some(&frame));
    let edge = gtk::Box::new(gtk::Orientation::Vertical, 0);
    edge.add_css_class("edge");
    edge.set_can_target(false);
    box_.add_overlay(&edge);
    root.add_css_class("pin");
    root.set_child(Some(&box_));
    wear(&root, &state(app).settings());

    let tools = gtk::Overlay::new();
    tools.add_css_class("tools");
    tools.set_child(Some(&gtk::Box::new(gtk::Orientation::Vertical, 0)));
    let place = |widget: &gtk::Widget, x: gtk::Align, y: gtk::Align| {
        widget.set_halign(x);
        widget.set_valign(y);
        tools.add_overlay(widget);
    };
    let closer = icon_button(&["round"], "close", 12, &text("pin.closeTip"), {
        let close = close.clone();
        move |_| close()
    });
    let lock = icon_button(&["round"], "unlocked", 12, &text("pin.lockTip"), {
        let change = change.clone();
        move |_| change(None, None, Some(true))
    });
    let zoom = text_button(&["zoom", "digits"], "", {
        let change = change.clone();
        move |_| change(Some(1.0), None, None)
    });
    zoom.set_tooltip_text(Some(&text("pin.sizeTip")));
    let grips = row(&[], 7);
    grips.set_halign(gtk::Align::Center);
    grips.append(&icon("grip", 11));
    grips.append(&icon("file", 14));
    grips.append(&icon("grip", 11));
    let holder = button(&["holder"], &grips, &text("pin.dragTip"), |_| {});
    on_pull(&holder, {
        let act = act.clone();
        move |_| act("drag")
    });
    place(closer.upcast_ref(), gtk::Align::Start, gtk::Align::Start);
    place(lock.upcast_ref(), gtk::Align::End, gtk::Align::Start);
    place(zoom.upcast_ref(), gtk::Align::Center, gtk::Align::Start);
    place(holder.upcast_ref(), gtk::Align::Center, gtk::Align::End);
    box_.add_overlay(&tools);

    let show = {
        let (root, tools, now) = (root.clone(), tools.clone(), now.clone());
        Rc::new(move || {
            let Some(pin) = now() else { return };
            zoom.set_child(Some(&words(&format!("{:.0}%", pin.zoom * 100.0), &["digits"])));
            root.child().inspect(|child| child.set_opacity(pin.opacity));
            tools.set_visible(!pin.locked);
            let is_small = root.width_request() < 220 || root.height_request() < 130;
            let gap = if is_small { 5 } else { 10 };
            (closer.set_margin_start(gap), closer.set_margin_top(gap), lock.set_margin_end(gap), lock.set_margin_top(gap));
            (zoom.set_margin_top(12), holder.set_margin_bottom(10));
            for other in [lock.upcast_ref::<gtk::Widget>(), zoom.upcast_ref(), holder.upcast_ref()] {
                other.set_visible(!is_small);
            }
        })
    };
    root.connect_width_request_notify({
        let show = show.clone();
        move |_| show()
    });
    show();
    {
        let (id, picture) = (id.clone(), picture.clone());
        work(app, move |app| state(app).store.item(&id).and_then(|item| state(app).store.picture(&item).ok()), move |shot| {
            if let Some(shot) = shot {
                picture.set_paintable(Some(&texture(&shot)));
            }
        });
    }

    super::recording::moves_window(&frame, window);
    on_click(&box_, 1, {
        let act = act.clone();
        move |times, _, _| if times == 2 { act("annotate") }
    });
    on_click(&root, 3, {
        let (app, label) = (app.clone(), label.to_string());
        move |_, _, _| app.shell().show_menu(&app, &label, menus::of_pin(&app, &label))
    });
    let wheel = gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::VERTICAL);
    let waits = Rc::new(Cell::new(false));
    wheel.connect_scroll({
        let (change, now) = (change.clone(), now.clone());
        move |wheel, _, y| {
            if y == 0.0 || waits.replace(true) {
                return glib::Propagation::Stop;
            }
            let own = waits.clone();
            glib::timeout_add_local_once(std::time::Duration::from_millis(30), move || own.set(false));
            let Some(pin) = now() else { return glib::Propagation::Stop };
            if wheel.current_event_state().contains(gdk::ModifierType::ALT_MASK) {
                change(None, Some(pin.opacity + if y < 0.0 { 0.05 } else { -0.05 }), None);
            } else {
                change(Some(pin.zoom * if y < 0.0 { 1.08 } else { 1.0 / 1.08 }), None, None);
            }
            glib::Propagation::Stop
        }
    });
    root.add_controller(wheel);
    on_keys(window, move |key, held| match key {
        "escape" => {
            close();
            true
        }
        "c" if held.contains(gdk::ModifierType::CONTROL_MASK) => {
            act("copy");
            true
        }
        _ => false,
    });

    let (app, root_) = (app.clone(), root.clone());
    Page::hearing(&root, move |event, payload| match event {
        "pins" => show(),
        "settings" => wear(&root_, &state(&app).settings()),
        "item" if *payload == *id => {
            let picture = picture.clone();
            let id = id.clone();
            work(&app, move |app| state(app).store.item(&id).and_then(|item| state(app).store.picture(&item).ok()), move |shot| {
                if let Some(shot) = shot {
                    picture.set_paintable(Some(&texture(&shot)));
                }
            });
        }
        _ => {}
    })
}
