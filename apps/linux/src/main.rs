//! The Linux app. Only what is native to Linux is here; what happens after a
//! capture is decided in nbs-shell. See docs/native-apps.md.

mod app;
mod capture;
mod card;
mod place;

use gtk::{gdk, gio, glib, prelude::*};
use nbs_shell::{Command, Shell};

fn main() -> glib::ExitCode {
    if let Some(unknown) = std::env::args().skip(1).find(|word| Command::from_id(word).is_none()) {
        eprintln!("Unknown command {unknown}. Known: {}", Command::ALL.map(Command::id).join(", "));
        return glib::ExitCode::FAILURE;
    }
    // Before GTK starts a thread, see Shell::open.
    let data = glib::user_data_dir().join("not-boring-screenshot");
    let pictures = glib::user_special_dir(glib::UserDirectory::Pictures).unwrap_or_else(glib::home_dir);
    let shell = Shell::open(&data, &pictures);
    // XWayland can keep a card on top on every desktop; Wayland alone cannot.
    gdk::set_allowed_backends("x11,*");

    let gtk_app = gtk::Application::builder()
        .application_id("com.roundbytes.NotBoringScreenshot")
        .flags(gio::ApplicationFlags::HANDLES_COMMAND_LINE)
        .build();
    let app = app::App::new(&gtk_app, shell);
    gtk_app.connect_startup(|_| card::load_style());
    // A second start hands its words to the first one and ends.
    gtk_app.connect_command_line(move |gtk_app, line| {
        app.stay(gtk_app);
        let words = line.arguments();
        words.iter().filter_map(|word| Command::from_id(word.to_str()?)).for_each(|command| app.run(command));
        glib::ExitCode::SUCCESS
    });
    gtk_app.run()
}
