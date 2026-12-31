//! Small parts every window is made of.

pub mod form;
pub mod icon;
pub mod menu;
pub mod painter;
pub mod style;

use gtk::prelude::*;
use gtk::{gdk, glib};
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;

pub const AZURE: gdk::RGBA = gdk::RGBA::new(0.118, 0.533, 1.0, 1.0);

/// Runs `work` on the main thread, after what was asked for before.
pub fn post(work: impl FnOnce() + Send + 'static) {
    glib::source::idle_add_full(glib::Priority::DEFAULT, once(work));
}

fn once(work: impl FnOnce() + Send + 'static) -> impl FnMut() -> glib::ControlFlow + Send + 'static {
    let mut work = Some(work);
    move || {
        if let Some(work) = work.take() {
            work();
        }
        glib::ControlFlow::Break
    }
}

/// Does `work` beside the windows, then `then` with what came of it.
pub fn work<T: Send + 'static>(app: &AppHandle, work: impl FnOnce(&AppHandle) -> T + Send + 'static, then: impl FnOnce(T) + 'static) {
    let app = app.clone();
    glib::spawn_future_local(async move {
        if let Ok(result) = gtk::gio::spawn_blocking(move || work(&app)).await {
            then(result);
        }
    });
}

pub fn texture(shot: &Shot) -> gdk::Texture {
    pixels(&shot.rgba, shot.width, shot.height, gdk::MemoryFormat::R8g8b8a8)
}

pub fn pixels(bytes: &[u8], width: u32, height: u32, format: gdk::MemoryFormat) -> gdk::Texture {
    gdk::MemoryTexture::new(width as i32, height as i32, format, &glib::Bytes::from(bytes), width as usize * 4).upcast()
}

pub fn row(classes: &[&str], gap: i32) -> gtk::Box {
    let row = gtk::Box::new(gtk::Orientation::Horizontal, gap);
    row.set_css_classes(classes);
    row
}

pub fn column(classes: &[&str], gap: i32) -> gtk::Box {
    let column = gtk::Box::new(gtk::Orientation::Vertical, gap);
    column.set_css_classes(classes);
    column
}

pub fn words(text: &str, classes: &[&str]) -> gtk::Label {
    let label = gtk::Label::new(Some(text));
    label.set_css_classes(classes);
    label
}

/// Words that go on over several lines.
pub fn lines(text: &str, classes: &[&str], width: i32) -> gtk::Label {
    let label = words(text, classes);
    label.set_wrap(true);
    label.set_wrap_mode(gtk::pango::WrapMode::WordChar);
    label.set_max_width_chars(width);
    label.set_xalign(0.0);
    label
}

/// What a screen reader calls `widget`. The binding has it only for newer
/// versions of GTK than the oldest this app runs on.
pub fn say(widget: &impl IsA<gtk::Widget>, text: &str) {
    use glib::translate::ToGlibPtr;
    unsafe extern "C" {
        fn gtk_accessible_update_property_value(this: *mut gtk::ffi::GtkAccessible, count: i32, properties: *mut i32, values: *const glib::gobject_ffi::GValue);
    }
    let value = text.to_value();
    let widget: *mut gtk::ffi::GtkWidget = widget.as_ref().to_glib_none().0;
    // SAFETY: every widget is a GtkAccessible; both lists hold one entry, and
    // the value is copied.
    unsafe { gtk_accessible_update_property_value(widget.cast(), 1, [gtk::ffi::GTK_ACCESSIBLE_PROPERTY_LABEL].as_mut_ptr(), value.to_glib_none().0) };
}

/// A button without the desktop's own look; `hint` is also read aloud.
pub fn button(classes: &[&str], child: &impl IsA<gtk::Widget>, hint: &str, press: impl Fn(&gtk::Button) + 'static) -> gtk::Button {
    let button = gtk::Button::new();
    button.set_css_classes(classes);
    button.add_css_class("bare");
    button.set_child(Some(child));
    button.set_valign(gtk::Align::Center);
    if !hint.is_empty() {
        button.set_tooltip_text(Some(hint));
        say(&button, hint);
    }
    button.connect_clicked(press);
    button
}

pub fn icon_button(classes: &[&str], name: &str, size: i32, hint: &str, press: impl Fn(&gtk::Button) + 'static) -> gtk::Button {
    button(classes, &icon::icon(name, size), hint, press)
}

pub fn text_button(classes: &[&str], text: &str, press: impl Fn(&gtk::Button) + 'static) -> gtk::Button {
    button(classes, &words(text, &[]), "", press)
}

/// An icon with words after it.
pub fn labelled(name: &str, size: i32, text: &str) -> gtk::Box {
    let both = row(&[], 7);
    both.append(&icon::icon(name, size));
    both.append(&words(text, &[]));
    both
}

pub fn line(orientation: gtk::Orientation) -> gtk::Separator {
    let line = gtk::Separator::new(orientation);
    line.add_css_class("line");
    line
}

pub fn clear(holder: &impl IsA<gtk::Widget>) {
    while let Some(child) = holder.first_child() {
        child.unparent();
    }
}

/// Calls `press` with each key pressed in `widget`: its name in lower case,
/// and the modifiers. It answers whether the key was used.
pub fn on_keys(widget: &impl IsA<gtk::Widget>, press: impl Fn(&str, gdk::ModifierType) -> bool + 'static) {
    let keys = gtk::EventControllerKey::new();
    keys.set_propagation_phase(gtk::PropagationPhase::Capture);
    keys.connect_key_pressed(move |_, key, _, held| if press(&key_name(key), held) { glib::Propagation::Stop } else { glib::Propagation::Proceed });
    widget.add_controller(keys);
}

pub fn key_name(key: gdk::Key) -> String {
    let name = match key {
        gdk::Key::Return | gdk::Key::KP_Enter => "enter".into(),
        gdk::Key::space => " ".into(),
        _ => key.to_unicode().filter(|c| !c.is_control()).map_or_else(|| key.name().map(|n| n.to_string()).unwrap_or_default(), String::from),
    };
    name.to_lowercase()
}

/// The keys held right now, for what a button does.
pub fn held(widget: &impl IsA<gtk::Widget>) -> gdk::ModifierType {
    let keyboard = widget.display().default_seat().and_then(|seat| seat.keyboard());
    keyboard.map_or(gdk::ModifierType::empty(), |keyboard| keyboard.modifier_state())
}

pub fn on_click(widget: &impl IsA<gtk::Widget>, button: u32, press: impl Fn(i32, f64, f64) + 'static) {
    let click = gtk::GestureClick::builder().button(button).build();
    click.connect_pressed(move |_, times, x, y| press(times, x, y));
    widget.add_controller(click);
}

/// Calls `drag` once when the pointer is pressed and pulled away.
pub fn on_pull(widget: &impl IsA<gtk::Widget>, drag: impl Fn(gdk::ModifierType) + 'static) {
    let pull = gtk::GestureDrag::new();
    pull.connect_drag_update(move |pull, x, y| {
        if x.hypot(y) > 5.0 {
            let held = pull.current_event_state();
            pull.set_state(gtk::EventSequenceState::Claimed);
            pull.reset();
            drag(held);
        }
    });
    widget.add_controller(pull);
}

/// A field for a whole number. `set` gets it once it is entered.
pub fn number_field(hint: &str, set: impl Fn(f64) + 'static) -> gtk::Entry {
    let field = gtk::Entry::new();
    field.set_css_classes(&["field", "number", "digits"]);
    field.set_input_purpose(gtk::InputPurpose::Digits);
    field.set_width_chars(4);
    field.set_max_width_chars(4);
    EntryExt::set_alignment(&field, 0.5);
    field.set_valign(gtk::Align::Center);
    field.set_tooltip_text(Some(hint));
    say(&field, hint);
    let set = std::rc::Rc::new(move |field: &gtk::Entry| {
        if let Ok(value) = field.text().trim().parse::<f64>() {
            set(value.max(1.0));
        }
    });
    field.connect_activate({
        let set = set.clone();
        move |field| set(field)
    });
    let focus = gtk::EventControllerFocus::new();
    let was = std::rc::Rc::new(std::cell::RefCell::new(glib::GString::new()));
    focus.connect_enter({
        let (field, was) = (field.downgrade(), was.clone());
        move |_| {
            if let Some(field) = field.upgrade() {
                was.replace(field.text());
                glib::idle_add_local_once(move || field.select_region(0, -1));
            }
        }
    });
    focus.connect_leave({
        let field = field.downgrade();
        move |_| {
            if let Some(field) = field.upgrade().filter(|field| field.text() != *was.borrow()) {
                set(&field);
            }
        }
    });
    field.add_controller(focus);
    field
}
