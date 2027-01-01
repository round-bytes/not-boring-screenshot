//! The look of the windows, in the values of docs/design-guide.md.

use gtk::gdk;

pub fn load() {
    let Some(display) = gdk::Display::default() else { return };
    let look = gtk::CssProvider::new();
    look.connect_parsing_error(|_, at, error| eprintln!("style.css:{}: {error}", at.start_location().lines() + 1));
    look.load_from_data(include_str!("../style.css"));
    gtk::style_context_add_provider_for_display(&display, &look, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION + 1);
    let colors = gtk::CssProvider::new();
    gtk::style_context_add_provider_for_display(&display, &colors, gtk::STYLE_PROVIDER_PRIORITY_APPLICATION);
    let manager = adw::StyleManager::default();
    let follow = move |manager: &adw::StyleManager| colors.load_from_data(if manager.is_dark() { DARK } else { LIGHT });
    follow(&manager);
    manager.connect_dark_notify(follow);
}

const DARK: &str = "
@define-color ink #f2f2f2; @define-color soft alpha(white, 0.55); @define-color faint alpha(white, 0.28); @define-color ground #1e1e1e; @define-color bar #5a5c5b;
@define-color pill alpha(white, 0.16); @define-color pillover alpha(white, 0.23); @define-color well alpha(black, 0.28); @define-color rule alpha(white, 0.1); @define-color plate alpha(white, 0.11); @define-color segments #323232;";
const LIGHT: &str = "
@define-color ink #1d1d1f; @define-color soft alpha(black, 0.55); @define-color faint alpha(black, 0.28); @define-color ground #f4f4f5; @define-color bar #e4e5e6;
@define-color pill alpha(black, 0.08); @define-color pillover alpha(black, 0.14); @define-color well alpha(black, 0.07); @define-color rule alpha(black, 0.1); @define-color plate alpha(black, 0.07); @define-color segments #dedede;";
