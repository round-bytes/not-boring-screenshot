//! What a window shows: boxes in rows and columns, words, and drawings. It is
//! made anew whenever something changes; `Ui` keeps what has to stay.

use super::paint::{Color, Paint, Rect};
use super::window::{Held, Pointer, Ui};
use std::rc::Rc;

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Align {
    Start,
    Center,
    End,
    Fill,
}

pub type Press = Rc<dyn Fn(&Rc<Ui>)>;
pub type Pulled = Rc<dyn Fn(&Rc<Ui>, Held)>;
pub type Moves = Rc<dyn Fn(&Rc<Ui>, Pointer)>;
pub type Wheel = Rc<dyn Fn(&Rc<Ui>, Turn) -> bool>;
pub type Draws = Rc<dyn Fn(&Paint, Rect)>;

/// A turn of the wheel: in notches, to the right and down.
#[derive(Clone, Copy, Debug)]
pub struct Turn {
    pub x: f32,
    pub y: f32,
    /// Where the pointer is on the node.
    pub at: (f32, f32),
    pub held: Held,
}

#[derive(Clone)]
pub struct Words {
    pub text: String,
    pub size: f32,
    pub weight: i32,
    /// None goes on over as many lines as it takes.
    pub lines: Option<u32>,
    pub align: Align,
    pub mono: bool,
}

#[derive(Clone)]
pub struct Entry {
    pub name: &'static str,
    pub text: String,
    pub digits: bool,
    pub secret: bool,
    pub most: u32,
    pub hint: String,
}

pub enum What {
    Row,
    Column,
    /// One over the other.
    Stack,
    Words(Words),
    Draw(Draws),
    /// Windows' own text field.
    Entry(Entry),
    Scroll { name: &'static str, across: bool },
}

#[derive(Clone, Copy)]
pub struct Shadow {
    pub blur: f32,
    pub down: f32,
    pub color: Color,
}

pub struct Node {
    pub what: What,
    pub children: Vec<Node>,
    pub w: Option<f32>,
    pub h: Option<f32>,
    pub min: (f32, f32),
    pub most_w: f32,
    /// Top, right, bottom, left.
    pub pad: [f32; 4],
    pub gap: f32,
    pub grows: bool,
    /// Its place across the row or column, or in the stack.
    pub at: (Option<Align>, Option<Align>),
    /// Where its children go: along, and across.
    pub main: Align,
    pub items: Option<Align>,
    pub fill: Option<Color>,
    pub hover: Option<Color>,
    pub ink: Option<Color>,
    pub radius: f32,
    pub edge: Option<(f32, Color)>,
    /// Around it, at a distance: which one is chosen.
    pub ring: Option<(f32, f32, Color)>,
    pub shadow: Option<Shadow>,
    pub opacity: f32,
    pub shift: (f32, f32),
    pub zoom: f32,
    pub clips: bool,
    pub is_off: bool,
    /// The pointer goes through it to what is under it.
    pub is_air: bool,
    /// For `Ui::hovers`.
    pub name: Option<&'static str>,
    pub hint: String,
    pub cursor: Option<&'static str>,
    pub press: Option<Press>,
    pub twice: Option<Press>,
    pub other: Option<Press>,
    pub pull: Option<Pulled>,
    pub pointer: Option<Moves>,
    pub wheel: Option<Wheel>,
    /// The arrow keys, while it has the keys.
    pub step: Option<Rc<dyn Fn(&Rc<Ui>, f64)>>,
    pub moves_window: bool,
    /// What `layout` found.
    pub size: (f32, f32),
    pub place: Rect,
}

impl Node {
    fn new(what: What, children: Vec<Node>) -> Node {
        Node {
            what, children, w: None, h: None, min: (0.0, 0.0), most_w: f32::MAX, pad: [0.0; 4], gap: 0.0, grows: false, at: (None, None), main: Align::Start, items: None,
            fill: None, hover: None, ink: None, radius: 0.0, edge: None, ring: None, shadow: None, opacity: 1.0, shift: (0.0, 0.0), zoom: 1.0, clips: false, is_off: false, is_air: false,
            name: None, hint: String::new(), cursor: None, press: None, twice: None, other: None, pull: None, pointer: None, wheel: None, step: None, moves_window: false,
            size: (0.0, 0.0), place: Rect::default(),
        }
    }

    pub fn gap(mut self, gap: f32) -> Node { self.gap = gap; self }
    pub fn pad(mut self, y: f32, x: f32) -> Node { self.pad = [y, x, y, x]; self }
    pub fn pads(mut self, pad: [f32; 4]) -> Node { self.pad = pad; self }
    pub fn w(mut self, w: f32) -> Node { self.w = Some(w); self }
    pub fn h(mut self, h: f32) -> Node { self.h = Some(h); self }
    pub fn size(self, w: f32, h: f32) -> Node { self.w(w).h(h) }
    pub fn min(mut self, w: f32, h: f32) -> Node { self.min = (w, h); self }
    pub fn most(mut self, w: f32) -> Node { self.most_w = w; self }
    pub fn grow(mut self) -> Node { self.grows = true; self }
    /// Its place across a row or column.
    pub fn across(mut self, at: Align) -> Node { self.at = (Some(at), Some(at)); self }
    /// Its place in a stack.
    pub fn at(mut self, x: Align, y: Align) -> Node { self.at = (Some(x), Some(y)); self }
    pub fn main(mut self, main: Align) -> Node { self.main = main; self }
    pub fn items(mut self, items: Align) -> Node { self.items = Some(items); self }
    pub fn fill(mut self, color: Color) -> Node { self.fill = Some(color); self }
    pub fn hover(mut self, color: Color) -> Node { self.hover = Some(color); self }
    pub fn ink(mut self, color: Color) -> Node { self.ink = Some(color); self }
    pub fn round(mut self, radius: f32) -> Node { self.radius = radius; self }
    pub fn edge(mut self, width: f32, color: Color) -> Node { self.edge = Some((width, color)); self }
    pub fn ring(mut self, gap: f32, width: f32, color: Color) -> Node { self.ring = Some((gap, width, color)); self }
    pub fn shadow(mut self, down: f32, blur: f32, color: Color) -> Node { self.shadow = Some(Shadow { blur, down, color }); self }
    pub fn opacity(mut self, opacity: f32) -> Node { self.opacity *= opacity; self }
    pub fn shift(mut self, x: f32, y: f32) -> Node { self.shift = (x, y); self }
    pub fn zoom(mut self, zoom: f32) -> Node { self.zoom = zoom; self }
    pub fn clip(mut self) -> Node { self.clips = true; self }
    pub fn off(mut self, off: bool) -> Node { self.is_off = off; self }
    pub fn air(mut self) -> Node { self.is_air = true; self }
    pub fn name(mut self, name: &'static str) -> Node { self.name = Some(name); self }
    pub fn hint(mut self, hint: impl Into<String>) -> Node { self.hint = hint.into(); self }
    pub fn cursor(mut self, cursor: &'static str) -> Node { self.cursor = Some(cursor); self }
    pub fn press(mut self, press: impl Fn(&Rc<Ui>) + 'static) -> Node { self.press = Some(Rc::new(press)); self }
    pub fn twice(mut self, press: impl Fn(&Rc<Ui>) + 'static) -> Node { self.twice = Some(Rc::new(press)); self }
    /// The right button.
    pub fn other(mut self, press: impl Fn(&Rc<Ui>) + 'static) -> Node { self.other = Some(Rc::new(press)); self }
    pub fn pull(mut self, pull: impl Fn(&Rc<Ui>, Held) + 'static) -> Node { self.pull = Some(Rc::new(pull)); self }
    pub fn pointer(mut self, moves: impl Fn(&Rc<Ui>, Pointer) + 'static) -> Node { self.pointer = Some(Rc::new(moves)); self }
    pub fn wheel(mut self, wheel: impl Fn(&Rc<Ui>, Turn) -> bool + 'static) -> Node { self.wheel = Some(Rc::new(wheel)); self }
    pub fn step(mut self, step: impl Fn(&Rc<Ui>, f64) + 'static) -> Node { self.step = Some(Rc::new(step)); self }
    pub fn moves_window(mut self) -> Node { self.moves_window = true; self }
    /// With `change` made to it only if `when`.
    pub fn when(self, when: bool, change: impl FnOnce(Node) -> Node) -> Node { if when { change(self) } else { self } }

    pub fn text_size(mut self, size: f32) -> Node { if let What::Words(words) = &mut self.what { words.size = size } self }
    pub fn weight(mut self, weight: i32) -> Node { if let What::Words(words) = &mut self.what { words.weight = weight } self }
    /// Over at most this many lines, 0 for any number.
    pub fn lines(mut self, lines: u32) -> Node { if let What::Words(words) = &mut self.what { words.lines = (lines > 0).then_some(lines) } self }
    pub fn text_align(mut self, align: Align) -> Node { if let What::Words(words) = &mut self.what { words.align = align } self }

    pub fn is_solid(&self) -> bool {
        self.fill.is_some() || self.takes_presses() || self.other.is_some() || self.wheel.is_some() || self.name.is_some() || !self.hint.is_empty()
    }

    pub fn takes_presses(&self) -> bool {
        self.press.is_some() || self.twice.is_some() || self.pull.is_some() || self.pointer.is_some() || self.moves_window
    }

    pub fn takes_keys(&self) -> bool {
        !self.is_off && (self.press.is_some() || self.step.is_some())
    }
}

pub fn row(children: Vec<Node>) -> Node {
    Node::new(What::Row, children)
}

pub fn column(children: Vec<Node>) -> Node {
    Node::new(What::Column, children)
}

pub fn stack(children: Vec<Node>) -> Node {
    Node::new(What::Stack, children)
}

pub fn draw(draws: impl Fn(&Paint, Rect) + 'static) -> Node {
    Node::new(What::Draw(Rc::new(draws)), vec![])
}

pub fn words(text: impl Into<String>) -> Node {
    Node::new(What::Words(Words { text: text.into(), size: 13.0, weight: 400, lines: Some(1), align: Align::Start, mono: false }), vec![])
}

pub fn entry(entry: Entry) -> Node {
    Node::new(What::Entry(entry), vec![])
}

/// Scrolls up and down; what is in it takes its width.
pub fn scroll(name: &'static str, child: Node) -> Node {
    Node::new(What::Scroll { name, across: false }, vec![child]).clip()
}

pub fn scroll_across(name: &'static str, child: Node) -> Node {
    Node::new(What::Scroll { name, across: true }, vec![child]).clip()
}

pub fn space() -> Node {
    row(vec![]).grow()
}
