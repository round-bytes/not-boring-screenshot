//! The welcome guide.

use crate::ui::form::{icon, image, rule};
use crate::ui::node::{Align, Node, column, row, stack, words};
use crate::ui::paint::{AZURE, BLACK, Picture, WHITE, picture, rgb};
use crate::ui::style::theme;
use crate::ui::window::{Held, Page, Ui, on};
use openshot_shared::shot::Shot;
use openshot_shared::views::panes::{self, Greeting, Welcome as Step};
use std::cell::{Cell, OnceCell};
use std::rc::Rc;

thread_local! {
    static ICON: OnceCell<Option<Picture>> = const { OnceCell::new() };
}

/// The app's icon at `size`.
pub fn app_icon(size: f32) -> Node {
    let own = ICON.with(|own| own.get_or_init(|| Shot::decode(include_bytes!("../../../../core/crates/openshot-shared/icons/icon.png")).ok().map(|shot| picture(&shot))).clone());
    own.map_or_else(|| row(vec![]), image).size(size, size)
}

struct Welcome {
    pages: Vec<Greeting>,
    at: Cell<usize>,
    waits: Cell<bool>,
}

impl Welcome {
    fn next(self: &Rc<Self>, ui: &Rc<Ui>, does: Step) {
        if self.waits.replace(true) {
            return;
        }
        let own = self.clone();
        ui.work(move |app| panes::greet(app, does), move |_, ()| {
            own.waits.set(false);
            if own.at.get() + 1 < own.pages.len() {
                own.at.set(own.at.get() + 1);
            }
        });
        ui.again();
    }
}

impl Page for Welcome {
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        let (theme, page) = (theme(), &self.pages[self.at.get()]);
        let sign = match page.sign {
            Some(name) => {
                let foot = row(vec![]).h(9.0).fill(rgb(0xd9d9d9)).at(Align::Fill, Align::End);
                let plate = stack(vec![foot, row(vec![icon(name, 50.0)]).main(Align::Center)]).size(108.0, 98.0).round(16.0).clip().fill(WHITE).ink(rgb(0x4a4a4a)).shadow(6.0, 18.0, BLACK.alpha(0.3));
                row(vec![plate]).pads([0.0, 0.0, 22.0, 0.0])
            }
            None => row(vec![app_icon(116.0)]).pads([0.0, 0.0, 14.0, 0.0]),
        };
        let middle = column(vec![
            sign.across(Align::Center),
            words(&*page.title).text_size(23.0).weight(700).text_align(Align::Center),
            words(&*page.words).text_size(14.0).ink(theme.soft).lines(0).most(400.0).text_align(Align::Center).across(Align::Center),
        ]).gap(13.0).main(Align::Center).grow();
        let last = page.buttons.len() - 1;
        let buttons = page.buttons.iter().enumerate().map(|(index, (label, does))| {
            let does = *does;
            let button = row(vec![words(&**label).weight(600)]).main(Align::Center).min(94.0, 0.0).h(33.0).pad(0.0, 16.0).round(16.5).off(self.waits.get()).press(on(&self, move |own, ui| own.next(ui, does)));
            if index == last { button.fill(AZURE).hover(AZURE.alpha(0.88)).ink(WHITE) } else { button.fill(theme.pill).hover(theme.pill_over) }
        });
        let feet = row(buttons.collect()).gap(18.0).main(Align::Center).h(76.0);
        column(vec![middle, rule(), feet]).fill(theme.ground).ink(theme.ink)
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, _: Held) -> bool {
        if key == "enter"
            && let Some((_, does)) = self.pages[self.at.get()].buttons.last()
        {
            self.next(ui, *does);
        }
        key == "enter"
    }
}

pub fn make() -> Rc<dyn Page> {
    Rc::new(Welcome { pages: panes::welcome(), at: Cell::new(0), waits: Cell::new(false) })
}
