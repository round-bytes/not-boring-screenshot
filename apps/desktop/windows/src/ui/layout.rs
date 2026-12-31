//! Sizes and places of the nodes, in points.

use super::node::{Align, Node, What};
use super::paint::{Rect, measure_words};
use std::collections::HashMap;

/// How far each scrolled part is, and how much there is of it.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Scrolled {
    pub at: f32,
    pub view: f32,
    pub full: f32,
}

impl Scrolled {
    pub fn to(&mut self, at: f32) {
        self.at = at.clamp(0.0, (self.full - self.view).max(0.0));
    }
}

pub type Scrolls = HashMap<&'static str, Scrolled>;

/// The size `node` wants where it can be `room` wide.
fn measure(node: &mut Node, room: f32) -> (f32, f32) {
    let (across, down) = (node.pad[1] + node.pad[3], node.pad[0] + node.pad[2]);
    let inner = (node.w.unwrap_or(room.min(node.most_w)) - across).max(0.0);
    let gaps = node.gap * node.children.len().saturating_sub(1) as f32;
    let (w, h) = match &node.what {
        What::Words(words) => measure_words(words, inner),
        What::Draw(_) | What::Entry(_) => (0.0, 0.0),
        What::Row => {
            let (mut used, mut height) = (gaps, 0f32);
            // What grows gets what the others leave.
            for grows in [false, true] {
                for child in node.children.iter_mut().filter(|child| child.grows == grows) {
                    let (w, h) = measure(child, (inner - used).max(0.0));
                    used += w;
                    height = height.max(h);
                }
            }
            (used, height)
        }
        What::Column => {
            let sizes: Vec<(f32, f32)> = node.children.iter_mut().map(|child| measure(child, inner)).collect();
            (sizes.iter().fold(0.0, |most: f32, size| most.max(size.0)), sizes.iter().map(|size| size.1).sum::<f32>() + gaps)
        }
        What::Stack => {
            let sizes: Vec<(f32, f32)> = node.children.iter_mut().map(|child| measure(child, inner)).collect();
            (sizes.iter().fold(0.0, |most: f32, size| most.max(size.0)), sizes.iter().fold(0.0, |most: f32, size| most.max(size.1)))
        }
        What::Scroll { across, .. } => {
            let room = if *across { f32::MAX / 4.0 } else { inner };
            node.children.first_mut().map_or((0.0, 0.0), |child| measure(child, room))
        }
    };
    node.size = (node.w.unwrap_or(w + across).max(node.min.0), node.h.unwrap_or(h + down).max(node.min.1));
    node.size
}

/// Where something `size` long goes in `room` from `start`.
fn along(align: Align, start: f32, room: f32, size: f32) -> (f32, f32) {
    match align {
        Align::Start => (start, size),
        Align::Center => (start + (room - size) / 2.0, size),
        Align::End => (start + room - size, size),
        Align::Fill => (start, room),
    }
}

fn place(node: &mut Node, rect: Rect, dots: f32, scrolls: &mut Scrolls) {
    let snap = |v: f32| (v * dots).round() / dots;
    let (x, y) = (snap(rect.x), snap(rect.y));
    node.place = Rect { x, y, w: snap(rect.x + rect.w) - x, h: snap(rect.y + rect.h) - y };
    let [top, right, bottom, left] = node.pad;
    let inner = Rect { x: node.place.x + left, y: node.place.y + top, w: (node.place.w - left - right).max(0.0), h: (node.place.h - top - bottom).max(0.0) };
    match node.what {
        What::Row | What::Column => {
            let is_row = matches!(node.what, What::Row);
            let gaps = node.gap * node.children.len().saturating_sub(1) as f32;
            let of = |size: (f32, f32)| if is_row { size.0 } else { size.1 };
            let room = if is_row { inner.w } else { inner.h };
            let used: f32 = node.children.iter().map(|child| of(child.size)).sum::<f32>() + gaps;
            let growers = node.children.iter().filter(|child| child.grows).count();
            let extra = room - used;
            let mut at = if is_row { inner.x } else { inner.y };
            if growers == 0 {
                at = along(node.main, at, room, used).0;
            }
            let items = node.items.unwrap_or(if is_row { Align::Center } else { Align::Fill });
            for child in &mut node.children {
                let mut length = of(child.size);
                if child.grows {
                    length = (length + extra / growers as f32).max(0.0);
                }
                let rect = if is_row {
                    let (y, h) = along(child.at.1.unwrap_or(items), inner.y, inner.h, child.size.1);
                    Rect { x: at, y, w: length, h }
                } else {
                    let align = child.at.0.unwrap_or(items);
                    // Its own width stays its own.
                    let align = if align == Align::Fill && child.w.is_some() { Align::Start } else { align };
                    let (x, w) = along(align, inner.x, inner.w, child.size.0);
                    Rect { x, y: at, w, h: length }
                };
                place(child, rect, dots, scrolls);
                at += length + node.gap;
            }
        }
        What::Stack => {
            for child in &mut node.children {
                let align = |given: Option<Align>, own: Option<f32>| given.unwrap_or(if own.is_some() { Align::Start } else { Align::Fill });
                let (x, w) = along(align(child.at.0, child.w), inner.x, inner.w, child.size.0);
                let (y, h) = along(align(child.at.1, child.h), inner.y, inner.h, child.size.1);
                place(child, Rect { x, y, w, h }, dots, scrolls);
            }
        }
        What::Scroll { name, across } => {
            let Some(child) = node.children.first_mut() else { return };
            let now = scrolls.entry(name).or_default();
            (now.view, now.full) = if across { (inner.w, child.size.0) } else { (inner.h, child.size.1) };
            now.to(now.at);
            let rect = if across { Rect { x: inner.x - now.at, w: child.size.0.max(inner.w), ..inner } } else { Rect { y: inner.y - now.at, h: child.size.1.max(inner.h), ..inner } };
            place(child, rect, dots, scrolls);
        }
        What::Words(_) | What::Draw(_) | What::Entry(_) => {}
    }
}

/// The size `node` has where nothing holds it.
pub fn natural(node: &mut Node) -> (f32, f32) {
    measure(node, 1e5)
}

/// Lays `node` out in a window of `w` by `h` points with `dots` pixels each.
pub fn lay_out(node: &mut Node, w: f32, h: f32, dots: f32, scrolls: &mut Scrolls) {
    measure(node, w);
    place(node, Rect { x: 0.0, y: 0.0, w, h }, dots, scrolls);
}

/// The indexes of the nodes under a point, from the outermost in.
pub fn under(node: &Node, x: f32, y: f32) -> Option<Vec<usize>> {
    if node.is_air || node.opacity <= 0.0 {
        return None;
    }
    // A zoomed node keeps its upper left corner.
    let (x, y) = back(node, x, y);
    let is_in = node.place.holds(x, y);
    if node.clips && !is_in {
        return None;
    }
    for (index, child) in node.children.iter().enumerate().rev() {
        if let Some(mut path) = under(child, x, y) {
            path.insert(0, index);
            return Some(path);
        }
    }
    (is_in && node.is_solid()).then(Vec::new)
}

/// A point of the window in the terms of a zoomed or shifted node.
pub fn back(node: &Node, x: f32, y: f32) -> (f32, f32) {
    let (x, y) = (x - node.shift.0, y - node.shift.1);
    let (mx, my) = (node.place.x, node.place.y);
    ((x - mx) / node.zoom + mx, (y - my) / node.zoom + my)
}

#[cfg(test)]
mod tests {
    use super::super::node::{column, row, scroll, space, stack};
    use super::*;

    fn laid(mut node: Node, w: f32, h: f32) -> Node {
        lay_out(&mut node, w, h, 1.0, &mut Scrolls::default());
        node
    }

    #[test]
    fn what_grows_takes_what_is_left() {
        let bar = laid(row(vec![row(vec![]).size(30.0, 10.0), space(), row(vec![]).size(20.0, 20.0)]).gap(5.0).pad(4.0, 10.0), 200.0, 40.0);
        assert_eq!(bar.children[0].place, Rect { x: 10.0, y: 15.0, w: 30.0, h: 10.0 });
        assert_eq!(bar.children[1].place.w, 120.0);
        assert_eq!(bar.children[2].place.x, 170.0);
    }

    #[test]
    fn a_stack_puts_its_parts_at_the_edges() {
        let card = laid(stack(vec![row(vec![]).size(20.0, 10.0).at(Align::End, Align::End), row(vec![])]), 100.0, 60.0);
        assert_eq!(card.children[0].place, Rect { x: 80.0, y: 50.0, w: 20.0, h: 10.0 });
        assert_eq!(card.children[1].place, Rect { x: 0.0, y: 0.0, w: 100.0, h: 60.0 });
    }

    #[test]
    fn what_scrolls_across_is_as_wide_as_it_needs() {
        let item = || super::super::node::column(vec![row(vec![row(vec![]).size(40.0, 10.0)]).across(Align::Center)]).w(100.0);
        let mut page = super::super::node::scroll_across("items", row(vec![item(), item()]).gap(20.0));
        let mut scrolls = Scrolls::default();
        lay_out(&mut page, 150.0, 50.0, 1.0, &mut scrolls);
        assert_eq!((scrolls["items"].view, scrolls["items"].full), (150.0, 220.0));
        assert_eq!(page.children[0].children[1].children[0].place.x, 150.0);
    }

    #[test]
    fn scrolling_stops_at_the_end() {
        let mut scrolls = Scrolls::default();
        scrolls.insert("list", Scrolled { at: 900.0, ..Default::default() });
        let mut list = scroll("list", column(vec![row(vec![]).size(50.0, 300.0)]));
        lay_out(&mut list, 100.0, 120.0, 1.0, &mut scrolls);
        assert_eq!(scrolls["list"].at, 180.0);
        assert_eq!(list.children[0].place.y, -180.0);
    }

    #[test]
    fn the_topmost_that_can_be_pressed_is_found() {
        let page = laid(stack(vec![row(vec![]).press(|_| {}), column(vec![row(vec![]).size(10.0, 10.0).press(|_| {})]), row(vec![]).fill(super::super::paint::BLACK).air()]), 50.0, 50.0);
        assert_eq!(under(&page, 5.0, 5.0), Some(vec![1, 0]));
        assert_eq!(under(&page, 30.0, 30.0), Some(vec![0]));
        assert_eq!(under(&page, 60.0, 30.0), None);
    }
}
