//! Runs what changes the drawing beside the window, one thing after another,
//! and shows what came of it.

use super::Editor;
use crate::ui;
use gtk::prelude::*;
use openshot_shared::views::drawing::{self, Done, Job};
use std::cell::{Cell, RefCell};
use std::collections::VecDeque;
use std::rc::Rc;

#[derive(Default)]
pub struct Queue {
    jobs: RefCell<VecDeque<Job>>,
    runs: Cell<bool>,
    /// The stage that is shown.
    revision: Cell<Option<u64>>,
}

impl Queue {
    pub fn is_idle(&self) -> bool {
        !self.runs.get()
    }
}

impl Editor {
    pub fn push(self: &Rc<Self>, job: Job) {
        drawing::push(&mut self.queue.jobs.borrow_mut(), job);
        self.next();
    }

    fn next(self: &Rc<Self>) {
        if self.queue.runs.get() {
            return;
        }
        let Some(job) = self.queue.jobs.borrow_mut().pop_front() else { return };
        self.queue.runs.set(true);
        let closes = matches!(job, Job::Close);
        let (label, shown, own) = (self.label.clone(), self.queue.revision.get(), self.clone());
        ui::work(&self.app, move |app| drawing::run(app, &label, job, shown), move |done| {
            own.queue.runs.set(false);
            own.show(done, closes);
            own.next();
        });
    }

    fn show(self: &Rc<Self>, done: Done, closes: bool) {
        if let Some(Err(error)) = done.left {
            openshot_shared::notice::error(&self.app, &error);
        }
        if let Some(error) = done.failed {
            openshot_shared::notice::error(&self.app, &error);
        }
        let Some(mut answer) = done.answer else { return };
        if let Some(copied) = answer["copied"].as_str() {
            self.copied.replace(Some(copied.into()));
        }
        let state = answer["state"].take();
        let is_first = self.queue.revision.get().is_none();
        self.queue.revision.set(state["stageRevision"].as_u64());
        self.state.replace(state);
        if let Some(stage) = done.stage {
            self.canvas.set_stage(stage);
        }
        self.canvas.show();
        if is_first && !self.state.borrow()["background"].is_null() {
            self.panel.set_visible(true);
        }
        self.refresh();
        if !answer["textEdit"].is_null() {
            self.type_text(&answer["textEdit"]);
        }
        if closes {
            if self.state.borrow()["changed"] == true { self.ask_to_save() } else { self.push(Job::Leave("discard")) }
        }
    }
}
