//! The annotation editor's window. The shared part draws the picture and
//! knows the tools; here are the window's bars, its canvas and its keys.
//!
//! What changes the drawing goes through `work.rs`, one thing after another.

mod background;
mod bars;
mod canvas;
mod typing;
mod work;

use crate::ui::node::{Node, column, draw, row, stack};
use crate::ui::paint::{BLACK, Picture, rgb};
use crate::ui::style::PALE;
use crate::ui::window::{Held, Page, Ui};
use canvas::Canvas;
use openshot_shared::app::state;
use openshot_shared::shell::AppHandle;
use openshot_shared::views::drawing::Job;
use openshot_shared::views::editor::{self as view, Ask, Does};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::collections::HashMap;
use std::rc::{Rc, Weak};
use typing::Typing;
use work::Queue;

/// What is asked over the window.
#[derive(Clone, Copy, PartialEq)]
enum Asked {
    /// Whether to keep what was drawn, when the window is closed.
    Save,
    For(Ask),
}

struct Editor {
    app: AppHandle,
    ui: Weak<Ui>,
    canvas: Canvas,
    /// What the shared part last said of the drawing.
    state: RefCell<Value>,
    queue: Queue,
    /// An annotation that was copied.
    copied: RefCell<Option<String>>,
    typing: RefCell<Option<Typing>>,
    /// Whether the Background panel is open.
    panel: Cell<bool>,
    /// Whether a slider of the panel is being moved.
    adjusts: Cell<bool>,
    all_gradients: Cell<bool>,
    swatches: RefCell<HashMap<&'static str, Picture>>,
    /// The frame they were made of.
    swatches_of: RefCell<String>,
    asked: Cell<Option<Asked>>,
    typed: RefCell<String>,
}

impl Editor {
    fn again(&self) {
        if let Some(ui) = self.ui.upgrade() {
            ui.again();
        }
    }

    fn op(self: &Rc<Self>, op: Value) {
        self.push(Job::Op(op));
    }

    fn does(self: &Rc<Self>, does: Does) {
        match does {
            // The text being typed is put into the picture first.
            Does::Op(op) if op["op"] == "tool" => {
                self.commit();
                self.op(op);
            }
            Does::Op(op) => self.op(op),
            Does::Zoom(zoom) => self.set_zoom(zoom, None),
            Does::Leave(action) => self.leave(action),
            Does::Add(from) => self.push(Job::Add(from)),
            Does::Paste => {
                let copied = self.copied.borrow().clone();
                self.push(match copied {
                    Some(json) => Job::Op(json!({ "op": "paste", "json": json })),
                    None => Job::Add("paste".into()),
                });
            }
            Does::Cut => {
                self.op(json!({ "op": "copy" }));
                self.op(json!({ "op": "delete" }));
            }
            Does::Background => self.toggle_background(!self.panel.get()),
            Does::Close => self.close(),
            Does::Ask(what) => if let Some(ui) = self.ui.upgrade() {
                self.question(&ui, what);
            },
        }
    }

    fn leave(self: &Rc<Self>, action: &'static str) {
        self.commit();
        let background = self.state.borrow()["background"].clone();
        if !background.is_null() && background["fill"]["type"] != "image" {
            state(&self.app).change(&self.app, |settings| settings.background_last_used = Some(background));
        }
        self.push(Job::Leave(action));
    }

    fn close(self: &Rc<Self>) {
        self.commit();
        self.push(Job::Close);
    }

    /// The answer to what is asked.
    fn accept(self: &Rc<Self>) {
        let answer = self.typed.borrow().clone();
        match self.asked.take() {
            Some(Asked::Save) => self.leave("done"),
            Some(Asked::For(Ask::PresetName)) => {
                let background = self.state.borrow()["background"].clone();
                view::save_preset(&self.app, &answer, &background);
            }
            Some(Asked::For(what)) => if let Some(op) = view::answered(what, &answer) {
                self.op(op);
            },
            None => {}
        }
    }
}

impl Page for Editor {
    fn view(self: Rc<Self>, _: &Rc<Ui>) -> Node {
        let (own, points, turns) = (self.clone(), self.clone(), self.clone());
        let picture = draw(move |paint, place| own.draw_canvas(paint, place)).clip().grow().cursor(self.canvas.cursor())
            .pointer(move |_, pointer| points.points(pointer))
            .wheel(move |_, turn| turns.turns(turn));
        let line = || row(vec![]).h(1.0).fill(BLACK.alpha(0.25));
        let mut middle = vec![];
        if self.panel.get() {
            middle.push(self.background_panel());
            middle.push(row(vec![]).w(1.0).fill(BLACK.alpha(0.25)));
        }
        middle.push(picture);
        let bar = rgb(0x5a5c5b);
        let whole = column(vec![self.top_bar().fill(bar), line(), row(middle).items(crate::ui::node::Align::Fill).grow(), line(), self.foot_bar().fill(bar)]);
        let mut parts = vec![whole];
        parts.extend(self.question_shown());
        stack(parts).fill(rgb(0x222423)).ink(PALE)
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, held: Held) -> bool {
        if self.asked.get().is_some() {
            match key {
                "escape" => self.asked.set(None),
                "enter" => self.accept(),
                _ => return false,
            }
            return true;
        }
        if self.typing.borrow().is_some() {
            return self.typing_key(key, held);
        }
        if ui.fields.focused().is_some() || held.alt {
            return false;
        }
        let does = view::key(key, held.ctrl, held.shift, &self.state.borrow());
        let is_used = does.is_some();
        if let Some(does) = does {
            self.does(does);
        }
        is_used
    }

    fn typed(self: Rc<Self>, _: &Rc<Ui>, letter: char) {
        self.type_letter(letter);
    }

    fn edited(self: Rc<Self>, _: &Rc<Ui>, name: &'static str, text: &str, ended: bool) {
        match name {
            "answer" => *self.typed.borrow_mut() = text.into(),
            _ if !ended => {}
            _ => if let Ok(value) = text.parse::<u32>() {
                self.crop_side(name == "cropWidth", value.max(1));
            },
        }
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, _: &Value) {
        if event == "settings" {
            ui.again();
        }
    }

    fn closes(self: Rc<Self>, _: &Rc<Ui>) -> bool {
        self.close();
        true
    }
}

pub fn make(ui: &Rc<Ui>) -> Rc<dyn Page> {
    let settings = state(&ui.app).settings();
    let editor = Rc::new(Editor {
        app: ui.app.clone(), ui: Rc::downgrade(ui), canvas: Canvas::default(), state: RefCell::new(json!({})), queue: Queue::default(), copied: RefCell::default(), typing: RefCell::default(),
        panel: Cell::new(settings.background_remember_open && settings.background_panel_was_open), adjusts: Cell::new(false), all_gradients: Cell::new(false),
        swatches: RefCell::default(), swatches_of: RefCell::default(), asked: Cell::new(None), typed: RefCell::default(),
    });
    editor.op(json!({ "op": "look" }));
    editor
}
