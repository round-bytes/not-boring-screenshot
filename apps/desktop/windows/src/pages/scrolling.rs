//! Beside an area that is being scrolled: the picture so far, and Done.

use crate::ui::form::{icon, solid_pill};
use crate::ui::node::{Align, Node, column, draw, row, words};
use crate::ui::paint::{BLACK, Picture, Rect, WHITE, picture};
use crate::ui::window::{Held, Page, Ui};
use openshot_shared::scrolling;
use openshot_shared::strings::text;
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

#[derive(Default)]
pub struct Scrolling {
    picture: RefCell<Option<Picture>>,
    hint: RefCell<String>,
    length: Cell<u64>,
    loads: Cell<bool>,
}

impl Page for Scrolling {
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        let shown = self.picture.borrow().clone();
        let so_far = draw(move |paint, place| {
            let Some(shown) = &shown else { return };
            // It grows from the foot up.
            let fitted = place.grown(-2.0).fitted(shown.width as f32, shown.height as f32);
            let at = Rect { y: place.y + place.h - 2.0 - fitted.h, ..fitted };
            paint.shadow(at, 8.0, 16.0, 4.0, BLACK.alpha(0.45));
            paint.clipped(at, 8.0, || paint.picture(shown, at));
        }).grow();
        let hint = self.hint.borrow().clone();
        let hint = if hint.is_empty() { text("scrolling.hintScroll") } else { hint };
        let hint = row(vec![words(hint).text_size(12.0).weight(500).lines(0).text_align(Align::Center)]).pad(4.0, 12.0).round(12.0).fill(BLACK.alpha(0.7)).ink(WHITE).across(Align::Center);
        let foot = row(vec![
            solid_pill(vec![icon("close", 13.0), words(text("common.cancel")).weight(500)], false, |ui| scrolling::scrolling_end(&ui.app, false)),
            solid_pill(vec![icon("done", 13.0), words(text("common.done")).weight(500)], true, |ui| scrolling::scrolling_end(&ui.app, true)),
        ]);
        column(vec![so_far, hint, foot.gap(8.0).pads([0.0, 0.0, 14.0, 0.0]).across(Align::Center)]).gap(10.0)
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, _: Held) -> bool {
        let ends = key == "escape" || key == "enter";
        if ends {
            scrolling::scrolling_end(&ui.app, key == "enter");
        }
        ends
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, payload: &Value) {
        if event != "scrolling" {
            return;
        }
        self.hint.replace(text(payload["hint"].as_str().unwrap_or("")));
        ui.again();
        let now = payload["length"].as_u64().unwrap_or(0);
        if now == self.length.get() || self.loads.get() {
            return;
        }
        self.length.set(now);
        self.loads.set(true);
        let own = self.clone();
        ui.work(scrolling::preview, move |_, shot| {
            own.loads.set(false);
            if let Some(shot) = shot {
                own.picture.replace(Some(picture(&shot)));
            }
        });
    }
}
