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

use crate::ui::node::{Node, row};
use crate::ui::window::{Page, Ui};
use openshot_shared::shell::Page as Kind;
use std::rc::Rc;

/// For a window whose capture is gone.
struct Nothing;

impl Page for Nothing {
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        row(vec![])
    }
}

pub fn make(ui: &Rc<Ui>, page: &Kind) -> Rc<dyn Page> {
    let made = match page {
        Kind::Card { id } => card::make(ui, id),
        Kind::Controls => Some(recording::controls(ui)),
        Kind::Countdown { seconds } => Some(recording::countdown(ui, *seconds)),
        Kind::Dim { area, look } => Some(Rc::new(dim::Dim { area: *area, look }) as Rc<dyn Page>),
        Kind::Editor => Some(editor::make(ui)),
        Kind::History => Some(history::make(ui)),
        Kind::Notice => notice::make(ui),
        Kind::Overlay { display } => overlay::make(ui, *display),
        Kind::Pin => pin::make(ui),
        Kind::Preview { id } => Some(preview::make(ui, id)),
        Kind::Scrolling => Some(Rc::new(scrolling::Scrolling::default()) as Rc<dyn Page>),
        Kind::Settings { tab } => Some(settings::make(ui, tab)),
        Kind::Trim => Some(trim::make(ui)),
        Kind::Welcome => Some(welcome::make()),
    };
    made.unwrap_or_else(|| Rc::new(Nothing))
}
