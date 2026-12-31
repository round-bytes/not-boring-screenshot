//! What the editor's window asks of the drawing, one thing after another, and
//! what comes of it. None of it is for the windows' thread.

use crate::editor::{self, Bitmap};
use crate::shell::AppHandle;
use crate::shot::Shot;
use serde_json::{Value, json};
use std::collections::VecDeque;

pub enum Job {
    /// An `editor::Op`.
    Op(Value),
    Add(String),
    Leave(&'static str),
    Close,
}

/// Puts `job` behind the others. Moves come faster than they are drawn: only
/// the newest counts.
pub fn push(jobs: &mut VecDeque<Job>, job: Job) {
    let replaces = match (&job, jobs.back()) {
        (Job::Op(new), Some(Job::Op(old))) => new["op"] == old["op"] && (new["op"] == "drag" || new["op"] == "adjust"),
        _ => false,
    };
    if replaces {
        jobs.pop_back();
    }
    jobs.push_back(job);
}

/// The capture or the stage it is on, and the same made smaller where it is
/// shown small: a graphics card alone would leave out lines.
pub struct Stage {
    pub whole: Bitmap,
    pub small: Option<Bitmap>,
}

#[derive(Default)]
pub struct Done {
    pub answer: Option<Value>,
    pub stage: Option<Stage>,
    pub left: Option<Result<bool, String>>,
    pub failed: Option<String>,
}

/// `shown` is the revision of the stage the window has.
pub fn run(app: &AppHandle, label: &str, job: Job, shown: Option<u64>) -> Done {
    let mut done = Done::default();
    let Some(window) = app.window(label) else { return done };
    let op = match job {
        Job::Op(op) => op,
        Job::Close => json!({ "op": "look" }),
        Job::Add(from) => {
            if let Err(error) = editor::editor_add(app, &window, from) {
                done.failed = Some(error);
            }
            json!({ "op": "look" })
        }
        Job::Leave(action) => {
            done.left = Some(editor::editor_leave(app, &window, action.into()));
            json!({ "op": "look" })
        }
    };
    let Ok(op) = serde_json::from_value(op) else { return done };
    let Ok(answer) = editor::editor_do(app, &window, op) else { return done };
    if answer["state"]["stageRevision"].as_u64() != shown
        && let Ok(whole) = editor::editor_stage(app, &window)
    {
        done.stage = Some(Stage { whole, small: None });
    }
    done.answer = Some(answer);
    done
}

/// `picture` with its longer side `side` long, if it is much longer.
pub fn smaller(picture: &Bitmap, side: u32) -> Option<Bitmap> {
    if picture.width.max(picture.height) * 2 < side * 3 {
        return None;
    }
    let shot = Shot { rgba: picture.pixels.clone(), width: picture.width, height: picture.height, scale: 1.0 }.fitted(side.max(1));
    Some(Bitmap { width: shot.width, height: shot.height, pixels: shot.rgba })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_picture_is_made_smaller_only_where_it_helps() {
        let picture = Bitmap { pixels: vec![200; 400 * 100 * 4], width: 400, height: 100 };
        let small = smaller(&picture, 200).unwrap();
        assert_eq!((small.width, small.height), (200, 50));
        assert!(smaller(&picture, 300).is_none());
        assert!(smaller(&picture, 800).is_none());
    }

    #[test]
    fn only_the_newest_move_is_kept() {
        let mut jobs = VecDeque::new();
        for x in 0..3 {
            push(&mut jobs, Job::Op(json!({ "op": "drag", "x": x })));
        }
        push(&mut jobs, Job::Op(json!({ "op": "up" })));
        push(&mut jobs, Job::Op(json!({ "op": "up" })));
        assert_eq!(jobs.len(), 3);
        assert!(matches!(&jobs[0], Job::Op(op) if op["x"] == 2));
    }
}
