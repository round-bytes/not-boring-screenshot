//! A capture large, until a click or a key.

use crate::ui::form::image;
use crate::ui::node::{Node, row, stack};
use crate::ui::paint::{Picture, picture};
use crate::ui::window::{Held, Page, Ui};
use openshot_shared::app::state;
use openshot_shared::shot::Shot;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

#[derive(Default)]
struct Preview {
    picture: RefCell<Option<Picture>>,
    was_active: Cell<bool>,
}

impl Page for Preview {
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        let shown = self.picture.borrow().clone().map_or_else(|| row(vec![]), image);
        stack(vec![shown]).press(|ui| ui.close()).other(|ui| ui.close())
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, _: &str, _: Held) -> bool {
        ui.close();
        true
    }

    fn active(self: Rc<Self>, ui: &Rc<Ui>, on: bool) {
        if self.was_active.replace(on) && !on {
            ui.close();
        }
    }
}

pub fn make(ui: &Rc<Ui>, id: &str) -> Rc<dyn Page> {
    let (page, id) = (Rc::new(Preview::default()), id.to_string());
    let own = page.clone();
    ui.work(move |app| {
        let store = &state(app).store;
        let item = store.item(&id)?;
        if item.ending == "mp4" { Shot::decode(&std::fs::read(store.thumbnail(&id)).ok()?).ok() } else { store.picture(&item).ok() }
    }, move |_, shot| if let Some(shot) = shot {
        own.picture.replace(Some(picture(&shot)));
    });
    page
}
