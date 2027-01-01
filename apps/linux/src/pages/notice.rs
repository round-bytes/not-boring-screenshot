//! The notice at the top of the screen. It leaves by itself.

use super::Page;
use crate::ui::icon::icon;
use crate::ui::{column, lines, on_click, row, text_button, words};
use gtk::glib;
use gtk::prelude::*;
use openshot_shared::notice;
use openshot_shared::shell::AppHandle;
use std::cell::RefCell;
use std::rc::Rc;
use std::time::Duration;

pub fn make(app: &AppHandle, label: &str) -> Page {
    let root = column(&[], 0);
    let Some(notice) = notice::notice_state(app) else { return Page::new(&root) };
    let panel = row(&["panel", "notice"], 13);
    panel.set_halign(gtk::Align::Center);
    panel.set_margin_top(12);
    let name = match notice.icon {
        "text" => "ocr",
        "done" | "link" | "failure" => notice.icon,
        _ => "about",
    };
    panel.append(&icon(name, 20));
    let told = column(&[], 0);
    told.set_valign(gtk::Align::Center);
    let title = words(&notice.title, &["strong"]);
    title.set_xalign(0.0);
    told.append(&title);
    if !notice.detail.is_empty() {
        let detail = lines(&notice.detail, &["small"], 46);
        detail.set_opacity(0.55);
        detail.set_lines(3);
        detail.set_ellipsize(gtk::pango::EllipsizeMode::End);
        told.append(&detail);
    }
    panel.append(&told);
    if !notice.button.is_empty() {
        let app = app.clone();
        panel.append(&text_button(&["pill", "main"], &notice.button, move |_| notice::notice_open(&app)));
    }
    root.append(&panel);

    let leave = {
        let (app, label, panel) = (app.clone(), label.to_string(), panel.clone());
        Rc::new(move || {
            panel.add_css_class("leaves");
            let (app, label, panel) = (app.clone(), label.clone(), panel.clone());
            glib::timeout_add_local_once(Duration::from_millis(420), move || {
                // A newer notice may have taken the window's name.
                if panel.root().is_some() {
                    openshot_shared::windows::close(&app, &label);
                }
            });
        })
    };
    let stays = Duration::from_millis(if notice.icon == "failure" || !notice.button.is_empty() { 7000 } else { 3500 });
    let timer: Rc<RefCell<Option<glib::SourceId>>> = Rc::default();
    let wait = {
        let (timer, leave) = (timer.clone(), leave.clone());
        Rc::new(move || {
            let (own, leave) = (timer.clone(), leave.clone());
            let source = glib::timeout_add_local_once(stays, move || {
                own.take();
                leave();
            });
            if let Some(old) = timer.replace(Some(source)) {
                old.remove();
            }
        })
    };
    let pointer = gtk::EventControllerMotion::new();
    pointer.connect_enter({
        let timer = timer.clone();
        move |_, _, _| {
            if let Some(timer) = timer.take() {
                timer.remove();
            }
        }
    });
    pointer.connect_leave({
        let wait = wait.clone();
        move |_| wait()
    });
    panel.add_controller(pointer);
    on_click(&panel, 1, move |_, _, _| leave());
    root.connect_unrealize(move |_| {
        if let Some(timer) = timer.take() {
            timer.remove();
        }
    });
    wait();
    Page::new(&root)
}
