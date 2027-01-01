//! The annotation editor's window. The shared part draws the picture and
//! knows the tools; here are the window's bars, its canvas and its keys.
//!
//! What changes the drawing goes through `work.rs`, one thing after another.

mod background;
mod bars;
mod canvas;
mod typing;
mod work;

use super::Page;
use crate::ui::form::{answers, ask, title};
use crate::ui::{column, lines, on_keys, text_button};
use canvas::Canvas;
use gtk::prelude::*;
use gtk::{gdk, glib};
use openshot_shared::app::state;
use openshot_shared::shell::AppHandle;
use openshot_shared::strings::text;
use openshot_shared::views::drawing::Job;
use openshot_shared::views::editor::{self as view, Ask, Does};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use typing::Typing;
use work::Queue;

struct Editor {
    app: AppHandle,
    label: String,
    window: gtk::Window,
    over: gtk::Overlay,
    top: gtk::Box,
    foot: gtk::CenterBox,
    panel: gtk::ScrolledWindow,
    canvas: Rc<Canvas>,
    zoom: gtk::Label,
    /// What the shared part last said of the drawing.
    state: RefCell<Value>,
    queue: Queue,
    /// An annotation that was copied.
    copied: RefCell<Option<String>>,
    typing: RefCell<Option<Typing>>,
    /// What the bars and the panel show now.
    look: RefCell<String>,
    panel_look: RefCell<String>,
    /// The list or slider that hangs from a button of the bars.
    open: RefCell<Option<gtk::Popover>>,
    /// Whether a slider of the panel is being moved.
    adjusts: Cell<bool>,
    all_gradients: Cell<bool>,
    /// Takes the open question away.
    asked: RefCell<Option<Rc<dyn Fn()>>>,
}

impl Editor {
    fn op(self: &Rc<Self>, op: Value) {
        self.push(Job::Op(op));
    }

    /// Runs `op` after the text being typed is in the picture.
    fn op_after_text(self: &Rc<Self>, op: Value) {
        self.commit();
        self.op(op);
    }

    fn does(self: &Rc<Self>, does: Does) {
        match does {
            Does::Op(op) if op["op"] == "tool" => self.op_after_text(op),
            Does::Op(op) => self.op(op),
            Does::Zoom(zoom) => self.canvas.set_zoom(zoom, None),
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
            Does::Background => self.toggle_background(!self.panel.is_visible()),
            Does::Close => self.close(),
            Does::Ask(what) => self.question(what),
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

    /// Whether to keep what was drawn, when the window is closed.
    fn ask_to_save(self: &Rc<Self>) {
        if self.asked.borrow().is_some() {
            return;
        }
        let content = column(&["question-box"], 8);
        content.append(&title(&text("editor.saveQuestion")));
        content.append(&lines(&text("editor.saveQuestionDetail"), &["soft"], 48));
        let answer = |key: &str, action: Option<&'static str>, is_main: bool| {
            let own = self.clone();
            text_button(if is_main { &["pill", "main"] } else { &["pill"] }, &text(key), move |_| {
                own.end_question();
                if let Some(action) = action {
                    own.leave(action);
                }
            })
        };
        let save = answer("common.saveShort", Some("done"), true);
        content.append(&answers(&[answer("editor.dontSave", Some("discard"), false), answer("common.cancel", None, false), save.clone()]));
        self.asked.replace(Some(ask(&self.over, &content)));
        save.grab_focus();
    }

    fn end_question(&self) {
        if let Some(close) = self.asked.take() {
            close();
        }
    }

    fn question(self: &Rc<Self>, what: Ask) {
        let question = view::question(what, &self.state.borrow());
        let content = column(&["question-box"], 8);
        content.append(&title(&question.title));
        if !question.detail.is_empty() {
            content.append(&lines(&question.detail, &["soft"], 48));
        }
        let input = gtk::Entry::new();
        input.add_css_class("field");
        input.set_text(&question.value);
        input.set_max_length(60);
        content.append(&input);
        let cancel = {
            let own = self.clone();
            text_button(&["pill"], &text("common.cancel"), move |_| own.end_question())
        };
        let accept = {
            let (own, input) = (self.clone(), input.clone());
            text_button(&["pill", "main"], &text("common.save"), move |_| {
                let answer = input.text();
                own.end_question();
                if what == Ask::PresetName {
                    let background = own.state.borrow()["background"].clone();
                    view::save_preset(&own.app, &answer, &background);
                } else if let Some(op) = view::answered(what, &answer) {
                    own.op(op);
                }
            })
        };
        input.connect_activate({
            let accept = accept.clone();
            move |_| accept.emit_clicked()
        });
        content.append(&answers(&[cancel, accept]));
        self.asked.replace(Some(ask(&self.over, &content)));
        input.grab_focus();
    }

    /// Draws again what has changed.
    fn refresh(self: &Rc<Self>) {
        let look = view::look(&self.state.borrow());
        if *self.look.borrow() != look {
            self.bars();
        }
        if self.panel.is_visible() {
            self.show_background();
        }
    }

    fn key(self: &Rc<Self>, key: &str, held: gdk::ModifierType) -> bool {
        if self.asked.borrow().is_some() {
            if key == "escape" {
                self.end_question();
            }
            return key == "escape";
        }
        let open = self.open.borrow().clone();
        if let Some(open) = open {
            if key == "escape" {
                open.popdown();
            }
            return key == "escape";
        }
        let types = self.typing.borrow().is_some();
        let in_field = gtk::prelude::RootExt::focus(&self.window).is_some_and(|focus| focus.is::<gtk::Text>() || focus.is::<gtk::TextView>());
        let ctrl = held.contains(gdk::ModifierType::CONTROL_MASK);
        if types {
            let ends = key == "escape" || (key == "enter" && ctrl);
            if ends {
                self.commit();
            }
            return ends;
        }
        if in_field || held.contains(gdk::ModifierType::ALT_MASK) {
            return false;
        }
        let does = view::key(key, ctrl, held.contains(gdk::ModifierType::SHIFT_MASK), &self.state.borrow());
        let is_used = does.is_some();
        if let Some(does) = does {
            self.does(does);
        }
        is_used
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str) -> Page {
    let over = gtk::Overlay::new();
    let whole = column(&["editor"], 0);
    let top = crate::ui::row(&["bar", "top"], 6);
    let foot = gtk::CenterBox::new();
    foot.set_css_classes(&["bar", "foot"]);
    let middle = crate::ui::row(&[], 0);
    middle.set_vexpand(true);
    let panel = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).vscrollbar_policy(gtk::PolicyType::External).build();
    panel.set_css_classes(&["background-panel"]);
    panel.set_size_request(250, -1);
    // Not even where something in it would like more room.
    panel.set_hexpand(false);
    panel.set_visible(false);
    let canvas = Canvas::new();
    middle.append(&panel);
    middle.append(&canvas.root);
    whole.append(&top);
    whole.append(&middle);
    whole.append(&foot);
    over.set_child(Some(&whole));
    let editor = Rc::new(Editor {
        app: app.clone(), label: label.into(), window: window.clone(), over: over.clone(), top, foot, panel, canvas: canvas.clone(), zoom: crate::ui::words("", &["digits"]),
        state: RefCell::new(json!({})), queue: Queue::default(), copied: RefCell::default(), typing: RefCell::default(), look: RefCell::default(), panel_look: RefCell::default(),
        open: RefCell::default(), adjusts: Cell::new(false), all_gradients: Cell::new(false), asked: RefCell::default(),
    });
    canvas.connect(&editor);
    editor.op(json!({ "op": "look" }));

    on_keys(window, {
        let editor = Rc::downgrade(&editor);
        move |key, held| editor.upgrade().is_some_and(|editor| editor.key(key, held))
    });
    // It lives as long as its window.
    let kept = RefCell::new(Some(editor.clone()));
    over.connect_unrealize(move |_| {
        if let Some(editor) = kept.take() {
            glib::idle_add_local_once(move || drop(editor));
        }
    });
    let settings = state(app).settings();
    let opens = settings.background_remember_open && settings.background_panel_was_open;
    if opens {
        editor.panel.set_visible(true);
    }
    let own = Rc::downgrade(&editor);
    let hears = move |event: &str, _: &Value| {
        if event == "settings"
            && let Some(editor) = own.upgrade()
        {
            editor.panel_look.take();
            editor.refresh();
        }
    };
    let own = Rc::downgrade(&editor);
    Page {
        on_close: Some(Rc::new(move || if let Some(editor) = own.upgrade() { editor.close() })),
        ..Page::hearing(&over, hears)
    }
}
