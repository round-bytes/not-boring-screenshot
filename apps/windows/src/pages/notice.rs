//! The notice at the top of the screen. It leaves by itself.

use crate::later;
use crate::ui::form::{icon, panel, pill};
use crate::ui::node::{Align, Node, column, row, stack, words};
use crate::ui::window::{Page, Ui, on};
use openshot_shared::notice::{self, notice_open};
use std::cell::Cell;
use std::rc::Rc;

struct Notice {
    icon: &'static str,
    title: String,
    detail: String,
    button: String,
    stays: u64,
    leaves: Cell<bool>,
    timer: Cell<Option<usize>>,
}

impl Notice {
    fn stop(&self) {
        if let Some(timer) = self.timer.take() {
            later::cancel(timer);
        }
    }

    fn wait(self: &Rc<Self>, ui: &Rc<Ui>) {
        self.stop();
        let own = self.clone();
        self.timer.set(Some(ui.after(self.stays, move |ui| {
            own.timer.take();
            // Not while the pointer is on it.
            if ui.hovers("notice") { own.wait(ui) } else { own.leave(ui) }
        })));
    }

    fn leave(self: &Rc<Self>, ui: &Rc<Ui>) {
        self.stop();
        if !self.leaves.replace(true) {
            ui.after(420, |ui| ui.close());
            ui.again();
        }
    }
}

impl Page for Notice {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let shown = ui.ease("came", 0.0, 1.0, 400) - ui.ease("left", 0.0, self.leaves.get() as u8 as f32, 400);
        let mut told = vec![words(&*self.title).weight(600)];
        if !self.detail.is_empty() {
            told.push(words(&*self.detail).text_size(11.0).lines(3).most(290.0).opacity(0.55));
        }
        let mut parts = vec![icon(self.icon, 20.0), column(told)];
        if !self.button.is_empty() {
            parts.push(pill(&self.button, true, |ui| notice_open(&ui.app)));
        }
        let notice = panel(row(parts)).gap(13.0).pad(9.0, 14.0).min(0.0, 50.0).name("notice").opacity(shown).shift(0.0, 12.0 - 14.0 * (1.0 - shown)).at(Align::Center, Align::Start).press(on(&self, |own, ui| own.leave(ui)));
        stack(vec![notice])
    }

    fn takes_keys(&self) -> bool {
        false
    }
}

pub fn make(ui: &Rc<Ui>) -> Option<Rc<dyn Page>> {
    let notice = notice::notice_state(&ui.app)?;
    let icon = match notice.icon {
        "text" => "ocr",
        "done" | "link" | "failure" => notice.icon,
        _ => "about",
    };
    let stays = if notice.icon == "failure" || !notice.button.is_empty() { 7000 } else { 3500 };
    let page = Rc::new(Notice { icon, title: notice.title, detail: notice.detail, button: notice.button, stays, leaves: Cell::new(false), timer: Cell::new(None) });
    page.wait(ui);
    Some(page)
}
