//! Drop-down lists under a button, and right-click menus.

use super::{button, column, icon::icon, line, row, words};
use gtk::prelude::*;
use gtk::{gdk, gio, glib};
use openshot_shared::menus::{self, Entry};
use openshot_shared::shell::AppHandle;
use openshot_shared::views::Choice;
use std::cell::RefCell;
use std::rc::Rc;

thread_local! {
    /// The list opened last, which may be closed by now.
    static LAST: RefCell<Option<glib::WeakRef<gtk::Popover>>> = RefCell::default();
}

fn detach(popover: &gtk::Popover) {
    if popover.parent().is_some() {
        popover.unparent();
    }
}

/// Puts `popover` on `parent`. GTK 4.8 crashes where a list is taken away
/// while it still counts as what is under the pointer, so a closed one stays,
/// hidden, until the next is opened or its window goes.
fn attach(popover: &gtk::Popover, parent: &gtk::Widget) {
    let last = LAST.replace(Some(popover.downgrade())).and_then(|last| last.upgrade());
    if let Some(last) = last {
        detach(&last);
    }
    popover.set_parent(parent);
    let open = popover.downgrade();
    parent.connect_unrealize(move |_| if let Some(open) = open.upgrade() { detach(&open) });
}

/// Opens `content` under `anchor` until a click elsewhere.
pub fn popover(anchor: &impl IsA<gtk::Widget>, content: &impl IsA<gtk::Widget>) -> gtk::Popover {
    let popover = gtk::Popover::new();
    popover.set_has_arrow(false);
    popover.add_css_class("menu");
    popover.set_child(Some(content));
    popover.set_offset(0, 4);
    let parent = anchor.root().and_downcast::<gtk::Window>().and_then(|window| window.child());
    if let Some(parent) = parent {
        attach(&popover, &parent);
        if let Some(place) = anchor.compute_bounds(&parent) {
            popover.set_pointing_to(Some(&gdk::Rectangle::new(place.x() as i32, place.y() as i32, place.width() as i32, place.height() as i32)));
        }
        popover.popup();
    }
    // Its hint would cover the list.
    if anchor.has_tooltip() {
        anchor.set_has_tooltip(false);
        let anchor = anchor.upcast_ref::<gtk::Widget>().downgrade();
        popover.connect_closed(move |_| if let Some(anchor) = anchor.upgrade() { anchor.set_has_tooltip(true) });
    }
    popover
}

/// A list of `entries`; `choose` gets what the chosen one does.
pub fn list<T: Clone + 'static>(anchor: &impl IsA<gtk::Widget>, entries: Vec<Option<Choice<T>>>, choose: impl Fn(T) + 'static) -> gtk::Popover {
    let rows = entries.into_iter().map(|entry| entry.map(|e| (words(&e.text, &[]).upcast::<gtk::Widget>(), e.is_on, e.keys, e.does))).collect();
    rich_list(anchor, rows, choose)
}

/// The same with any widget for a line.
pub fn rich_list<T: Clone + 'static>(anchor: &impl IsA<gtk::Widget>, entries: Vec<Option<(gtk::Widget, bool, &'static str, T)>>, choose: impl Fn(T) + 'static) -> gtk::Popover {
    let content = column(&[], 0);
    let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).propagate_natural_height(true).propagate_natural_width(true).max_content_height(520).child(&content).build();
    let open = popover(anchor, &scroll);
    let choose = Rc::new(choose);
    for entry in entries {
        let Some((what, is_on, keys, does)) = entry else {
            content.append(&line(gtk::Orientation::Horizontal));
            continue;
        };
        let inner = row(&[], 8);
        let mark = gtk::Box::new(gtk::Orientation::Horizontal, 0);
        mark.set_size_request(14, -1);
        if is_on {
            mark.append(&icon("done", 13));
        }
        inner.append(&mark);
        inner.append(&what);
        if !keys.is_empty() {
            let keys = words(keys, &["keys"]);
            keys.set_hexpand(true);
            keys.set_halign(gtk::Align::End);
            inner.append(&keys);
        }
        let (open, choose) = (open.clone(), choose.clone());
        content.append(&button(&["entry"], &inner, "", move |_| {
            open.popdown();
            choose(does.clone());
        }));
    }
    open
}

/// The desktop's own menu, at the pointer.
pub fn context(app: &AppHandle, root: &gtk::Widget, entries: &[Entry]) {
    let actions = gio::SimpleActionGroup::new();
    let model = model(app, entries, &actions);
    root.insert_action_group("menu", Some(&actions));
    let menu = gtk::PopoverMenu::from_model_full(&model, gtk::PopoverMenuFlags::NESTED);
    menu.set_has_arrow(false);
    menu.set_halign(gtk::Align::Start);
    attach(menu.upcast_ref(), root);
    let at = root.native().and_then(|native| {
        let pointer = root.display().default_seat()?.pointer()?;
        native.surface()?.device_position(&pointer)
    });
    if let Some((x, y, _)) = at {
        menu.set_pointing_to(Some(&gdk::Rectangle::new(x as i32, y as i32, 1, 1)));
    }
    menu.popup();
}

fn model(app: &AppHandle, entries: &[Entry], actions: &gio::SimpleActionGroup) -> gio::Menu {
    let menu = gio::Menu::new();
    let mut section = gio::Menu::new();
    for entry in entries {
        match entry {
            Entry::Line => {
                menu.append_section(None, &section);
                section = gio::Menu::new();
            }
            Entry::List { title, entries, .. } => section.append_submenu(Some(title), &model(app, entries, actions)),
            Entry::Item(item) => {
                let name = format!("i{}", item.id.bytes().map(|b| format!("{b:02x}")).collect::<String>());
                let action = match item.is_on {
                    Some(on) => gio::SimpleAction::new_stateful(&name, None, &on.to_variant()),
                    None => gio::SimpleAction::new(&name, None),
                };
                action.set_enabled(item.is_enabled);
                let (app, id) = (app.clone(), item.id.clone());
                action.connect_activate(move |_, _| menus::chosen(&app, &id));
                actions.add_action(&action);
                section.append(Some(&item.title.replace('_', "__")), Some(&format!("menu.{name}")));
            }
        }
    }
    menu.append_section(None, &section);
    menu
}
