//! What stands in each window.

mod card;
mod dim;
mod editor;
mod history;
mod notice;
mod overlay;
mod pin;
mod preview;
mod recording;
mod scrolling;
mod settings;
mod trim;
mod welcome;

use gtk::prelude::*;
use openshot_shared::shell::{AppHandle, Page as Kind};
use serde_json::Value;
use std::rc::Rc;

type Hears = Rc<dyn Fn(&str, &Value)>;

pub struct Page {
    pub root: gtk::Widget,
    /// Told what has changed: the name of it and its value.
    pub hears: Option<Hears>,
    /// Asked instead of closing the window at once.
    pub on_close: Option<Rc<dyn Fn()>>,
}

impl Page {
    fn new(root: &impl IsA<gtk::Widget>) -> Page {
        Page { root: root.clone().upcast(), hears: None, on_close: None }
    }

    fn hearing(root: &impl IsA<gtk::Widget>, hears: impl Fn(&str, &Value) + 'static) -> Page {
        Page { hears: Some(Rc::new(hears)), ..Page::new(root) }
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str, page: &Kind) -> Page {
    match page {
        Kind::Card { id } => card::make(app, label, id),
        Kind::Controls => recording::controls(app, window),
        Kind::Countdown { seconds } => recording::countdown(app, label, *seconds),
        Kind::Dim { area, look } => dim::make(window, *area, look),
        Kind::Editor => editor::make(app, window, label),
        Kind::History => history::make(app, window, label),
        Kind::Notice => notice::make(app, label),
        Kind::Overlay { display } => overlay::make(app, window, label, *display),
        Kind::Pin => pin::make(app, window, label),
        Kind::Preview { id } => preview::make(app, window, label, id),
        Kind::Scrolling => scrolling::make(app, window),
        Kind::Settings { tab } => settings::make(app, window, label, tab),
        Kind::Trim => trim::make(app, window, label),
        Kind::Welcome => welcome::make(app),
    }
}
