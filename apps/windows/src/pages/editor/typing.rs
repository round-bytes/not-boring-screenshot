//! Typing on the picture. The annotation itself is hidden meanwhile.

use super::Editor;
use crate::ui::paint::{AZURE, Color, Paint, Rect, line_size, measure_words};
use crate::ui::window::{Held, plain};
use openshot_shared::arboard::Clipboard;
use serde_json::{Value, json};
use std::rc::Rc;

/// A text with a caret, as every text field has it.
#[derive(Default)]
pub struct Text {
    letters: Vec<char>,
    caret: usize,
    /// The other end of what is chosen.
    anchor: usize,
}

impl Text {
    fn chosen(text: &str) -> Text {
        let letters: Vec<char> = text.replace("\r\n", "\n").chars().collect();
        Text { caret: letters.len(), letters, anchor: 0 }
    }

    pub fn text(&self) -> String {
        self.letters.iter().collect()
    }

    fn range(&self) -> std::ops::Range<usize> {
        self.caret.min(self.anchor)..self.caret.max(self.anchor)
    }

    fn insert(&mut self, text: &str) {
        let range = self.range();
        let start = range.start;
        let new: Vec<char> = text.replace("\r\n", "\n").chars().collect();
        let count = new.len();
        self.letters.splice(range, new);
        (self.caret, self.anchor) = (start + count, start + count);
    }

    fn go(&mut self, to: usize, keeps: bool) {
        self.caret = to.min(self.letters.len());
        if !keeps {
            self.anchor = self.caret;
        }
    }

    /// The start of the line at `at`, and its end.
    fn line(&self, at: usize) -> (usize, usize) {
        let start = self.letters[..at].iter().rposition(|c| *c == '\n').map_or(0, |found| found + 1);
        let end = self.letters[at..].iter().position(|c| *c == '\n').map_or(self.letters.len(), |found| at + found);
        (start, end)
    }

    fn word(&self, forward: bool) -> usize {
        let is_word = |at: usize| self.letters[at].is_alphanumeric();
        let mut at = self.caret;
        if forward {
            while at < self.letters.len() && !is_word(at) { at += 1; }
            while at < self.letters.len() && is_word(at) { at += 1; }
        } else {
            while at > 0 && !is_word(at - 1) { at -= 1; }
            while at > 0 && is_word(at - 1) { at -= 1; }
        }
        at
    }

    fn above(&self, down: bool) -> usize {
        let (start, end) = self.line(self.caret);
        let column = self.caret - start;
        if down {
            if end == self.letters.len() { return end; }
            let (next, last) = self.line(end + 1);
            (next + column).min(last)
        } else {
            if start == 0 { return 0; }
            let (before, last) = self.line(start - 1);
            (before + column).min(last)
        }
    }

    /// Whether the key was one for a text.
    fn key(&mut self, key: &str, held: Held) -> bool {
        let range = self.range();
        let has_chosen = !range.is_empty();
        match key {
            "left" if has_chosen && !held.shift => self.go(range.start, false),
            "right" if has_chosen && !held.shift => self.go(range.end, false),
            "left" => self.go(if held.ctrl { self.word(false) } else { self.caret.saturating_sub(1) }, held.shift),
            "right" => self.go(if held.ctrl { self.word(true) } else { self.caret + 1 }, held.shift),
            "up" | "down" => self.go(self.above(key == "down"), held.shift),
            "home" => self.go(if held.ctrl { 0 } else { self.line(self.caret).0 }, held.shift),
            "end" => self.go(if held.ctrl { self.letters.len() } else { self.line(self.caret).1 }, held.shift),
            "backspace" | "delete" => {
                if !has_chosen {
                    self.anchor = match (key, held.ctrl) {
                        ("backspace", false) => self.caret.saturating_sub(1),
                        ("backspace", true) => self.word(false),
                        (_, false) => (self.caret + 1).min(self.letters.len()),
                        (_, true) => self.word(true),
                    };
                }
                self.insert("");
            }
            "enter" => self.insert("\n"),
            "a" if held.ctrl => (self.anchor, self.caret) = (0, self.letters.len()),
            _ => return false,
        }
        true
    }

    /// Where the letter `at` stands: x, y and the line's height. `size` gives
    /// the size of a line's text.
    fn place(&self, at: usize, size: impl Fn(&str) -> (f32, f32)) -> (f32, f32, f32) {
        let (start, _) = self.line(at);
        let (x, high) = size(&self.letters[start..at].iter().collect::<String>());
        (x, self.letters[..start].iter().filter(|c| **c == '\n').count() as f32 * high, high)
    }

    /// The place between two letters that is nearest to a point.
    fn nearest(&self, x: f32, y: f32, size: impl Fn(&str) -> (f32, f32)) -> usize {
        let row = (y / size("").1.max(1.0)).max(0.0) as usize;
        let mut start = 0;
        for _ in 0..row {
            let end = self.line(start).1;
            if end == self.letters.len() {
                break;
            }
            start = end + 1;
        }
        let far = |at: &usize| ((size(&self.letters[start..*at].iter().collect::<String>()).0 - x).abs() * 64.0) as u32;
        (start..=self.line(start).1).min_by_key(far).unwrap_or(start)
    }
}

pub struct Typing {
    text: Text,
    id: Value,
    at: (f64, f64),
    style: Value,
}

/// The text on the sheet: its corner, its size and its letters' size.
struct Place {
    at: (f64, f64),
    words: crate::ui::node::Words,
    size: (f32, f32),
}

impl Editor {
    pub fn type_text(self: &Rc<Self>, edit: &Value) {
        let number = |name: &str| edit[name].as_f64().unwrap_or(0.0);
        self.typing.replace(Some(Typing { text: Text::chosen(edit["text"].as_str().unwrap_or("")), id: edit["id"].clone(), at: (number("x"), number("y")), style: edit["style"].clone() }));
        self.again();
    }

    /// The text in the size and the place it will have.
    fn typing_place(&self, typing: &Typing) -> Place {
        let scale = self.state.borrow()["scale"].as_f64().unwrap_or(1.0);
        let size = typing.style["font_size"].as_f64().unwrap_or(24.0) * scale * self.canvas.zoom.get();
        let mut words = plain(&typing.text.text(), size as f32, 600);
        words.mono = typing.style["text_style"].as_str().is_some_and(|name| name.starts_with("mono"));
        let (w, h) = measure_words(&words, 1e5);
        Place { at: self.canvas.place_of(typing.at.0, typing.at.1), size: (w + size as f32, h.max(size as f32 * 1.2)), words }
    }

    pub fn draw_typing(&self, paint: &Paint, left: f32, top: f32) {
        let typing = self.typing.borrow();
        let Some(typing) = typing.as_ref() else { return };
        let place = self.typing_place(typing);
        let (x, y) = (place.at.0 as f32 + left, place.at.1 as f32 + top);
        let text = &typing.text;
        let stands = |at| text.place(at, |line| line_size(&place.words, line));
        for at in text.range() {
            let (from, y1, h) = stands(at);
            let (to, y2, _) = stands(at + 1);
            let w = if y1 == y2 { to - from } else { 6.0 };
            paint.fill(Rect { x: x + from, y: y + y1, w, h }, AZURE.alpha(0.35));
        }
        let part = |name: &str| typing.style["color"][name].as_f64().unwrap_or(0.0) as f32 / 255.0;
        paint.words(&place.words, Rect { x, y, w: 1e5, h: place.size.1 }, Color { r: part("r"), g: part("g"), b: part("b"), a: 1.0 });
        let (cx, cy, h) = stands(text.caret);
        paint.fill(Rect { x: x + cx - 0.75, y: y + cy, w: 1.5, h: h.max(8.0) }, AZURE);
    }

    /// Puts the caret where the sheet was pressed. False beside the text.
    pub fn press_typing(&self, x: f64, y: f64, keeps: bool) -> bool {
        let mut typing = self.typing.borrow_mut();
        let Some(typing) = typing.as_mut() else { return false };
        let place = self.typing_place(typing);
        let (x, y) = ((x - place.at.0) as f32, (y - place.at.1) as f32);
        if x < -6.0 || y < -6.0 || x > place.size.0 + 6.0 || y > place.size.1 + 6.0 {
            return false;
        }
        let at = typing.text.nearest(x, y, |line| line_size(&place.words, line));
        typing.text.go(at, keeps);
        true
    }

    /// A key while there is typing. Whether it was used.
    pub fn typing_key(self: &Rc<Self>, key: &str, held: Held) -> bool {
        if key == "escape" || (key == "enter" && held.ctrl) {
            return self.commit();
        }
        let mut typing = self.typing.borrow_mut();
        let Some(Typing { text, .. }) = typing.as_mut() else { return false };
        if held.ctrl && matches!(key, "c" | "x" | "v") {
            let Ok(mut clipboard) = Clipboard::new() else { return true };
            if key == "v" {
                text.insert(&clipboard.get_text().unwrap_or_default());
                return true;
            }
            let chosen: String = text.letters[text.range()].iter().collect();
            if !chosen.is_empty() && clipboard.set_text(chosen).is_ok() && key == "x" {
                text.insert("");
            }
            return true;
        }
        text.key(key, held);
        true
    }

    pub fn type_letter(&self, letter: char) {
        if let Some(typing) = self.typing.borrow_mut().as_mut().filter(|_| !letter.is_control()) {
            typing.text.insert(letter.encode_utf8(&mut [0; 4]));
        }
    }

    /// The colour or size chosen meanwhile.
    pub fn restyle_typing(&self, style: &Value) {
        if let Some(typing) = self.typing.borrow_mut().as_mut() {
            typing.style = style.clone();
        }
        self.again();
    }

    /// Puts the text into the picture. Whether there was one.
    pub fn commit(self: &Rc<Self>) -> bool {
        let Some(typing) = self.typing.take() else { return false };
        self.op(json!({ "op": "commitText", "id": typing.id, "x": typing.at.0, "y": typing.at.1, "text": typing.text.text() }));
        true
    }
}



#[cfg(test)]
mod tests {
    use super::*;

    fn press(text: &mut Text, key: &str, ctrl: bool, shift: bool) {
        assert!(text.key(key, Held { ctrl, shift, alt: false }));
    }

    #[test]
    fn a_new_letter_takes_the_place_of_what_is_chosen() {
        let mut text = Text::chosen("Text");
        text.insert("H");
        text.insert("i");
        assert_eq!(text.text(), "Hi");
        press(&mut text, "left", false, true);
        press(&mut text, "backspace", false, false);
        assert_eq!((text.text().as_str(), text.caret), ("H", 1));
    }

    #[test]
    fn the_caret_goes_by_words_and_lines() {
        let mut text = Text::chosen("one two\nthree");
        press(&mut text, "home", false, false);
        assert_eq!(text.caret, 8);
        press(&mut text, "up", false, false);
        assert_eq!(text.caret, 0);
        press(&mut text, "right", true, false);
        assert_eq!(text.caret, 3);
        press(&mut text, "down", false, false);
        assert_eq!(text.caret, 11);
        press(&mut text, "up", false, false);
        press(&mut text, "end", false, false);
        assert_eq!(text.caret, 7);
        press(&mut text, "delete", false, false);
        assert_eq!(text.text(), "one twothree");
    }

    #[test]
    fn a_point_finds_the_letter_that_stands_there() {
        let text = Text::chosen("one\n\nthree");
        let size = |line: &str| (line.chars().count() as f32 * 10.0, 20.0);
        assert_eq!(text.place(6, size), (10.0, 40.0, 20.0));
        assert_eq!(text.place(4, size), (0.0, 20.0, 20.0));
        assert_eq!(text.nearest(14.0, 45.0, size), 6);
        assert_eq!(text.nearest(500.0, 5.0, size), 3);
        assert_eq!(text.nearest(-5.0, 900.0, size), 5);
    }
}
