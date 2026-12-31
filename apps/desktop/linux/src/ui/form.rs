//! Boxes to tick, lists, slides and questions.

use super::{column, row, say, words};
use gtk::prelude::*;
use std::cell::Cell;
use std::rc::Rc;
use std::time::Duration;

pub fn check(label: &str, is_on: bool, change: impl Fn(bool) + 'static) -> gtk::CheckButton {
    let check = gtk::CheckButton::new();
    check.add_css_class("check");
    if !label.is_empty() {
        check.set_label(Some(label));
    }
    check.set_active(is_on);
    check.connect_toggled(move |check| change(check.is_active()));
    check
}

/// A list of which one is chosen.
pub fn list(options: &[String], chosen: usize, change: impl Fn(usize) + 'static) -> gtk::DropDown {
    let options: Vec<&str> = options.iter().map(String::as_str).collect();
    let list = gtk::DropDown::from_strings(&options);
    list.add_css_class("field");
    list.set_selected(chosen as u32);
    list.connect_selected_notify(move |list| change(list.selected() as usize));
    list
}

/// `change` hears every step, and `settle` where it comes to rest: not
/// while it is still held.
pub fn slide((min, max, step): (f64, f64, f64), value: f64, label: &str, change: impl Fn(f64) + 'static, settle: impl Fn(f64) + 'static) -> gtk::Scale {
    let slide = gtk::Scale::with_range(gtk::Orientation::Horizontal, min, max, step);
    slide.add_css_class("slide");
    slide.set_draw_value(false);
    slide.set_value(value);
    say(&slide, label);
    let (last, settle) = (Rc::new(Cell::new(value)), Rc::new(settle));
    let moves = Rc::new(Cell::new(false));
    slide.connect_value_changed(move |slide| {
        // GTK steps only with the keys.
        let value = min + ((slide.value() - min) / step).round() * step;
        if last.replace(value) == value {
            return;
        }
        change(value);
        if moves.replace(true) {
            return;
        }
        let (slide, last, moves, settle) = (slide.downgrade(), last.clone(), moves.clone(), settle.clone());
        let before = Cell::new(f64::NAN);
        gtk::glib::timeout_add_local(Duration::from_millis(150), move || {
            // GTK marks a slide with this while the pointer holds it.
            let is_held = slide.upgrade().is_some_and(|slide| slide.has_css_class("dragging"));
            if is_held || before.replace(last.get()) != last.get() {
                return gtk::glib::ControlFlow::Continue;
            }
            moves.set(false);
            settle(last.get());
            gtk::glib::ControlFlow::Break
        });
    });
    slide
}

/// Something asked over the window. Returns what takes it away.
pub fn ask(over: &gtk::Overlay, content: &gtk::Box) -> Rc<dyn Fn()> {
    let shade = column(&["shade"], 0);
    content.add_css_class("dialog");
    content.set_halign(gtk::Align::Center);
    content.set_valign(gtk::Align::Center);
    content.set_vexpand(true);
    shade.append(content);
    over.add_overlay(&shade);
    let over = over.downgrade();
    let shade = shade.downgrade();
    Rc::new(move || {
        if let (Some(over), Some(shade)) = (over.upgrade(), shade.upgrade()) {
            over.remove_overlay(&shade);
        }
    })
}

/// The buttons at the end of a question.
pub fn answers(buttons: &[gtk::Button]) -> gtk::Box {
    let answers = row(&[], 8);
    answers.set_halign(gtk::Align::End);
    buttons.iter().for_each(|button| answers.append(button));
    answers
}

pub fn title(text: &str) -> gtk::Label {
    let title = words(text, &["strong"]);
    title.set_xalign(0.0);
    title.set_wrap(true);
    title
}
