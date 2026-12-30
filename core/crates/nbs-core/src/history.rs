//! Undo and redo as whole-document snapshots.

use crate::document::Document;

#[derive(Clone, Debug)]
pub struct History {
    snapshots: Vec<Document>,
    /// Index of the current snapshot.
    current: usize,
}

impl History {
    pub fn new(initial: &Document) -> Self {
        History {
            snapshots: vec![initial.clone()],
            current: 0,
        }
    }

    /// Records `doc` as a new step. A no-op when it equals the current
    /// snapshot; otherwise discards anything that could be redone.
    pub fn commit(&mut self, doc: &Document) {
        if self.snapshots[self.current] == *doc {
            return;
        }
        self.snapshots.truncate(self.current + 1);
        self.snapshots.push(doc.clone());
        self.current += 1;
    }

    pub fn undo(&mut self) -> Option<Document> {
        if !self.can_undo() {
            return None;
        }
        self.current -= 1;
        Some(self.snapshots[self.current].clone())
    }

    pub fn redo(&mut self) -> Option<Document> {
        if !self.can_redo() {
            return None;
        }
        self.current += 1;
        Some(self.snapshots[self.current].clone())
    }

    pub fn can_undo(&self) -> bool {
        self.current > 0
    }

    pub fn can_redo(&self) -> bool {
        self.current + 1 < self.snapshots.len()
    }

    /// The document as of the latest commit, undo or redo.
    pub fn current(&self) -> &Document {
        &self.snapshots[self.current]
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::document::{Shape, Style};
    use crate::geometry::{Point, Size};

    fn with_counter(doc: &Document, x: f32) -> Document {
        let mut d = doc.clone();
        d.add(
            Shape::Counter {
                center: Point::new(x, 0.),
                restart: false,
                first: None,
                size: None,
            },
            Style::default(),
        );
        d
    }

    #[test]
    fn history_undo_redo_and_redo_cleared_by_commit() {
        let initial = Document::new(Size::new(10., 10.), 1.).unwrap();
        let mut h = History::new(&initial);
        let a = with_counter(&initial, 1.);
        let b = with_counter(&a, 2.);
        h.commit(&a);
        h.commit(&b);
        assert_eq!(h.undo(), Some(a.clone()));
        assert!(h.can_redo());
        let c = with_counter(&a, 3.);
        h.commit(&c);
        assert!(!h.can_redo());
        assert_eq!(h.redo(), None);
        assert_eq!(h.undo(), Some(a));
        assert_eq!(h.undo(), Some(initial));
        assert_eq!(h.undo(), None);
    }

    #[test]
    fn history_ignores_commit_of_unchanged_document() {
        let initial = Document::new(Size::new(10., 10.), 1.).unwrap();
        let mut h = History::new(&initial);
        let a = with_counter(&initial, 1.);
        h.commit(&a);
        h.commit(&a);
        assert!(h.undo().is_some());
        assert!(!h.can_undo());
        h.commit(&initial); // equal to the current snapshot after the undo
        assert!(h.can_redo());
    }
}
