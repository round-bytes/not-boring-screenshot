//! Openshot for Linux: GTK 4 windows around what `openshot-shared` does.

mod desktop;
mod pages;
mod shell;
mod tray;
mod ui;

use adw::prelude::*;
use gtk::{gio, glib};
use openshot_shared as shared;
use shared::shell::AppHandle;
use std::cell::OnceCell;
use std::rc::Rc;
use std::sync::LazyLock;

/// The name on the message bus; a second start hands its arguments over.
const ID: &str = "com.roundbytes.Openshot";

fn main() -> glib::ExitCode {
    let arguments: Vec<String> = std::env::args_os().map(|word| word.to_string_lossy().into_owned()).collect();
    if let Some(words) = shared::actions::misspelt(&arguments) {
        eprintln!("{words}");
        return glib::ExitCode::FAILURE;
    }
    LazyLock::force(&shared::LOCAL_OFFSET);
    // Placing windows and taking pictures need X11; Wayland desktops have it too.
    if std::env::var_os("GDK_BACKEND").is_none() && std::env::var_os("DISPLAY").is_some() {
        // SAFETY: no other thread runs yet.
        unsafe { std::env::set_var("GDK_BACKEND", "x11") };
    }
    glib::set_application_name("Openshot");
    glib::set_prgname(Some("openshot"));
    let application = adw::Application::builder().application_id(ID).flags(gio::ApplicationFlags::HANDLES_COMMAND_LINE).build();
    let running: Rc<OnceCell<AppHandle>> = Rc::default();
    application.connect_startup({
        let running = running.clone();
        move |application| {
            ui::style::load();
            shell::install_link_handler();
            let app = AppHandle::new(shell::Gtk::new());
            tray::start(&app);
            running.set(app).ok();
            // No window is open most of the time.
            std::mem::forget(application.hold());
        }
    });
    let is_started = std::cell::Cell::new(false);
    let started = running.clone();
    application.connect_command_line(move |_, line| {
        let arguments: Vec<String> = line.arguments().iter().map(|a| a.to_string_lossy().into_owned()).collect();
        if let Some(app) = started.get() {
            if is_started.replace(true) { shared::started_again(app, &arguments) } else { shared::start(app, arguments) }
        }
        glib::ExitCode::SUCCESS
    });
    let code = application.run();
    if let Some(app) = running.get() {
        shared::actions::stop_all(app);
    }
    code
}
