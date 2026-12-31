//! A capture pinned over the other windows.

use crate::ui::form::icon;
use crate::ui::menu;
use crate::ui::node::{Align, Node, draw, row, stack, words};
use crate::ui::paint::{BLACK, Picture, WHITE, picture, rgb};
use crate::ui::window::{Held, Page, Ui, on};
use openshot_shared::app::{state, tell};
use openshot_shared::card;
use openshot_shared::menus;
use openshot_shared::pin::{self, ROOM};
use openshot_shared::strings::text;
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::rc::Rc;

struct Pin {
    id: String,
    picture: RefCell<Option<Picture>>,
    waits: Cell<bool>,
}

fn change(ui: &Ui, zoom: Option<f64>, opacity: Option<f64>, locked: Option<bool>) {
    if let Some(window) = ui.app.window(&ui.label) {
        pin::pin_change(&ui.app, &window, zoom, opacity, locked);
        tell(&ui.app, "pins", ());
    }
}

fn close(ui: &Ui) {
    if let Some(window) = ui.app.window(&ui.label) {
        pin::pin_close(&ui.app, &window);
    }
}

fn round(name: &str, hint: &str, press: impl Fn(&Rc<Ui>) + 'static) -> Node {
    row(vec![icon(name, 12.0)]).main(Align::Center).size(22.0, 22.0).round(11.0).fill(rgb(0xe6e6e6)).hover(WHITE).ink(rgb(0x333333)).hint(text(hint)).press(press)
}

impl Pin {
    fn act(&self, ui: &Ui, action: &str) {
        if let Some(window) = ui.app.window(&ui.label) {
            card::item_action(&ui.app, &window, self.id.clone(), action.into(), true).ok();
        }
    }

    fn load(self: &Rc<Self>, ui: &Rc<Ui>) {
        let (own, id) = (self.clone(), self.id.clone());
        ui.work(move |app| state(app).store.item(&id).and_then(|item| state(app).store.picture(&item).ok()), move |_, shot| if let Some(shot) = shot {
            own.picture.replace(Some(picture(&shot)));
        });
    }

    fn tools(self: &Rc<Self>, zoom: f64, is_small: bool) -> Vec<Node> {
        let gap = if is_small { 5.0 } else { 10.0 };
        let at = |node: Node, x, y, down: f32, side: f32| row(vec![node]).pad(down, side).at(x, y);
        let mut tools = vec![at(round("close", "pin.closeTip", |ui| close(ui)), Align::Start, Align::Start, gap, gap)];
        if is_small {
            return tools;
        }
        let zoom = row(vec![words(format!("{:.0}%", zoom * 100.0)).weight(500)]).main(Align::Center).size(49.0, 18.0).round(9.0).fill(BLACK.alpha(0.35)).ink(WHITE).hint(text("pin.sizeTip")).press(|ui| change(ui, Some(1.0), None, None));
        let grips = row(vec![icon("grip", 11.0), icon("file", 14.0), icon("grip", 11.0)]).gap(7.0).main(Align::Center).h(22.0).pad(0.0, 6.0).round(6.0).fill(rgb(0xe6e6e6)).hover(WHITE).ink(rgb(0x333333)).hint(text("pin.dragTip")).cursor("grab").pull({
            let own = self.clone();
            move |ui, _| own.act(ui, "drag")
        });
        tools.push(at(round("unlocked", "pin.lockTip", |ui| change(ui, None, None, Some(true))), Align::End, Align::Start, gap, gap));
        tools.push(at(zoom, Align::Center, Align::Start, 12.0, 0.0));
        tools.push(at(grips, Align::Center, Align::End, 10.0, 0.0));
        tools
    }
}

impl Page for Pin {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let Some(pin) = ui.app.window(&ui.label).and_then(|window| pin::pin_state(&ui.app, &window)) else { return row(vec![]) };
        let settings = state(&ui.app).settings();
        let shown = self.picture.borrow().clone();
        let (w, h) = ui.size();
        let is_small = w < 220.0 || h < 130.0;
        let mut parts = vec![draw(move |paint, place| if let Some(shown) = &shown { paint.picture(shown, place) })];
        if !pin.locked {
            let opacity = ui.ease("tools", 0.0, ui.hovers("pin") as u8 as f32, 200);
            parts.push(stack(self.tools(pin.zoom, is_small)).opacity(opacity));
        }
        let mut frame = stack(parts).clip().name("pin").moves_window().twice(on(&self, |own, ui| own.act(ui, "annotate"))).other(|ui| menu::context(&ui.app, ui.hwnd, &menus::of_pin(&ui.app, &ui.label)));
        frame = frame.when(settings.pin_rounded_corners, |frame| frame.round(18.0));
        frame = frame.when(settings.pin_shadow, |frame| frame.shadow(6.0, 20.0, BLACK.alpha(0.42)));
        frame = frame.when(settings.pin_border, |frame| frame.edge(0.75, rgb(0x7d7d7d).alpha(0.6)));
        let own = self.clone();
        let frame = frame.wheel(move |ui, turn| {
            if turn.y == 0.0 || own.waits.replace(true) {
                return true;
            }
            let waits = own.clone();
            ui.after(30, move |_| waits.waits.set(false));
            let Some(pin) = ui.app.window(&ui.label).and_then(|window| pin::pin_state(&ui.app, &window)) else { return true };
            if turn.held.alt {
                change(ui, None, Some(pin.opacity + if turn.y < 0.0 { 0.05 } else { -0.05 }), None);
            } else {
                change(ui, Some(pin.zoom * if turn.y < 0.0 { 1.08 } else { 1.0 / 1.08 }), None, None);
            }
            true
        });
        let room = ROOM as f32;
        stack(vec![frame]).pad(room, room).opacity(pin.opacity as f32)
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, held: Held) -> bool {
        match key {
            "escape" => close(ui),
            "c" if held.ctrl => self.act(ui, "copy"),
            _ => return false,
        }
        true
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, payload: &Value) {
        match event {
            "pins" | "settings" => ui.again(),
            "item" if *payload == *self.id => self.load(ui),
            _ => {}
        }
    }
}

pub fn make(ui: &Rc<Ui>) -> Option<Rc<dyn Page>> {
    let first = ui.app.window(&ui.label).and_then(|window| pin::pin_state(&ui.app, &window))?;
    let page = Rc::new(Pin { id: first.id.clone(), picture: RefCell::default(), waits: Cell::new(false) });
    page.load(ui);
    Some(page)
}
