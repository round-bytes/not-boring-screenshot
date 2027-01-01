//! The controls of a running recording, and the countdown before one.

use super::Page;
use crate::ui::icon::icon;
use crate::ui::{button, icon_button, on_click, row, words};
use gtk::prelude::*;
use gtk::{gdk, glib};
use openshot_shared::recording;
use openshot_shared::shell::AppHandle;
use openshot_shared::strings::text;
use openshot_shared::views::clock;
use std::cell::Cell;
use std::time::Duration;

/// Moves a window without a title bar, from a press on `handle`.
pub fn moves_window(handle: &impl IsA<gtk::Widget>, window: &gtk::Window) {
    let window = window.downgrade();
    let pull = gtk::GestureDrag::new();
    pull.connect_drag_update(move |pull, x, y| {
        if x.hypot(y) < 3.0 {
            return;
        }
        let Some(window) = window.upgrade() else { return };
        let Some(surface) = window.surface().and_downcast::<gdk::Toplevel>() else { return };
        let Some(device) = pull.device() else { return };
        let (at_x, at_y, _) = surface.device_position(&device).unwrap_or((0.0, 0.0, gdk::ModifierType::empty()));
        pull.set_state(gtk::EventSequenceState::Claimed);
        surface.begin_move(&device, gdk::BUTTON_PRIMARY as i32, at_x, at_y, pull.current_event_time());
        pull.reset();
    });
    handle.add_controller(pull);
}

pub fn controls(app: &AppHandle, window: &gtk::Window) -> Page {
    let act = |action: &'static str| {
        let app = app.clone();
        move |_: &gtk::Button| recording::recording_do(&app, action)
    };
    let panel = row(&["panel", "controls"], 2);
    panel.set_halign(gtk::Align::Center);
    panel.set_valign(gtk::Align::Center);
    let time = words("0:00", &["digits"]);
    let both = row(&[], 7);
    both.append(&icon("stop", 20));
    both.append(&time);
    panel.append(&button(&["stop"], &both, &text("recording.stop"), act("stop")));
    let pause = icon_button(&[], "pause", 18, &text("recording.pause"), act("pause"));
    panel.append(&pause);
    panel.append(&icon_button(&[], "restart", 18, &text("recording.restart"), act("restart")));
    panel.append(&icon_button(&[], "discard", 18, &text("recording.discard"), act("discard")));
    let grip = row(&[], 0);
    grip.append(&icon("gripUp", 14));
    grip.set_size_request(22, -1);
    grip.set_cursor_from_name(Some("grab"));
    moves_window(&grip, window);
    panel.append(&grip);

    let (app, was_paused) = (app.clone(), Cell::new(false));
    let timer = glib::timeout_add_local(Duration::from_millis(200), move || {
        let state = recording::recording_state(&app);
        if state.is_null() {
            return glib::ControlFlow::Continue;
        }
        time.set_label(&clock(state["seconds"].as_f64().unwrap_or(0.0)));
        let is_paused = state["paused"] == true;
        if was_paused.replace(is_paused) != is_paused {
            pause.set_child(Some(&icon(if is_paused { "play" } else { "pause" }, 18)));
            pause.set_tooltip_text(Some(&text(if is_paused { "recording.resume" } else { "recording.pause" })));
        }
        glib::ControlFlow::Continue
    });
    let timer = Cell::new(Some(timer));
    panel.connect_unrealize(move |_| {
        if let Some(timer) = timer.take() {
            timer.remove();
        }
    });
    let root = row(&[], 0);
    panel.set_hexpand(true);
    root.append(&panel);
    Page::new(&root)
}

/// A click stops it: the app sees that the window is gone.
pub fn countdown(app: &AppHandle, label: &str, seconds: u32) -> Page {
    let number = words(&seconds.to_string(), &["digits"]);
    let both = row(&["count"], 10);
    let inner = row(&[], 10);
    inner.set_halign(gtk::Align::Center);
    inner.set_hexpand(true);
    inner.append(&icon("timer", 28));
    inner.append(&number);
    both.append(&inner);
    both.set_tooltip_text(Some(&text("timer.cancelHint")));
    both.set_halign(gtk::Align::Center);
    both.set_valign(gtk::Align::Center);
    both.set_hexpand(true);
    let (app, label) = (app.clone(), label.to_string());
    on_click(&both, 1, move |_, _, _| openshot_shared::windows::close(&app, &label));
    let left = Cell::new(seconds);
    let number = number.downgrade();
    glib::timeout_add_seconds_local(1, move || {
        let Some(number) = number.upgrade() else { return glib::ControlFlow::Break };
        left.set(left.get().saturating_sub(1).max(1));
        number.set_label(&left.get().to_string());
        glib::ControlFlow::Continue
    });
    let root = row(&[], 0);
    root.append(&both);
    Page::new(&root)
}
