//! The controls of a running recording, and the countdown before one.

use crate::ui::form::{icon, panel};
use crate::ui::node::{Align, Node, row, stack, words};
use crate::ui::paint::{BLACK, WHITE, rgb};
use crate::ui::style::PALE;
use crate::ui::window::{Page, Ui};
use openshot_shared::recording;
use openshot_shared::strings::text;
use openshot_shared::views::clock;
use std::cell::Cell;
use std::rc::Rc;

struct Controls;

impl Page for Controls {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let state = recording::recording_state(&ui.app);
        let is_paused = state["paused"] == true;
        let button = |parts: Vec<Node>, hint: &str, action: &'static str| row(parts).main(Align::Center).h(34.0).round(8.0).hover(WHITE.alpha(0.13)).hint(text(hint)).press(move |ui| recording::recording_do(&ui.app, action));
        let small = |name: &str, hint: &str, action| button(vec![icon(name, 18.0)], hint, action).w(32.0);
        let time = words(clock(state["seconds"].as_f64().unwrap_or(0.0))).text_size(14.0).weight(600).ink(PALE).min(32.0, 0.0);
        let parts = vec![
            button(vec![icon("stop", 20.0), time], "recording.stop", "stop").gap(7.0).pad(0.0, 9.0).ink(rgb(0xff4b42)),
            if is_paused { small("play", "recording.resume", "pause") } else { small("pause", "recording.pause", "pause") },
            small("restart", "recording.restart", "restart"),
            small("discard", "recording.discard", "discard"),
            row(vec![icon("gripUp", 14.0)]).main(Align::Center).size(22.0, 34.0).cursor("grab").moves_window(),
        ];
        stack(vec![panel(row(parts)).gap(2.0).pad(5.0, 6.0).at(Align::Center, Align::Center)])
    }

    fn takes_keys(&self) -> bool {
        false
    }
}

fn tick(ui: &Rc<Ui>) {
    ui.after(200, |ui| {
        ui.again();
        tick(ui);
    });
}

/// The time goes on by itself.
pub fn controls(ui: &Rc<Ui>) -> Rc<dyn Page> {
    tick(ui);
    Rc::new(Controls)
}

struct Countdown(Cell<u32>);

impl Page for Countdown {
    /// A click stops it: the app sees that the window is gone.
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        let number = words(self.0.get().to_string()).text_size(30.0).weight(700);
        let both = row(vec![icon("timer", 28.0), number]).gap(10.0).main(Align::Center).size(118.0, 58.0).round(29.0).fill(rgb(0xe5383b)).ink(WHITE).shadow(4.0, 16.0, BLACK.alpha(0.4));
        stack(vec![both.hint(text("timer.cancelHint")).at(Align::Center, Align::Center).press(|ui| ui.close())])
    }

    fn takes_keys(&self) -> bool {
        false
    }
}

fn count(own: Rc<Countdown>, ui: &Rc<Ui>) {
    ui.after(1000, move |ui| {
        own.0.set(own.0.get().saturating_sub(1).max(1));
        ui.again();
        count(own, ui);
    });
}

pub fn countdown(ui: &Rc<Ui>, seconds: u32) -> Rc<dyn Page> {
    let page = Rc::new(Countdown(Cell::new(seconds)));
    count(page.clone(), ui);
    page
}
