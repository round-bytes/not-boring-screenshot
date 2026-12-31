//! What is around an area that is being recorded or scrolled.

use crate::ui::node::{Node, draw};
use crate::ui::paint::{BLACK, Paint, Rect, WHITE, rect};
use crate::ui::window::{Page, Ui};
use openshot_shared::shot::Area;
use std::rc::Rc;

pub struct Dim {
    pub area: Area,
    pub look: &'static str,
}

/// Draws `shade` over all of `whole` but the area.
pub fn around(paint: &Paint, whole: Rect, area: Rect, shade: f32) {
    let color = BLACK.alpha(shade);
    let (w, h, right, foot) = (whole.w, whole.h, area.x + area.w, area.y + area.h);
    paint.fill(Rect { x: 0.0, y: 0.0, w, h: area.y }, color);
    paint.fill(Rect { x: 0.0, y: foot, w, h: (h - foot).max(0.0) }, color);
    paint.fill(Rect { x: 0.0, y: area.y, w: area.x, h: area.h }, color);
    paint.fill(Rect { x: right, y: area.y, w: (w - right).max(0.0), h: area.h }, color);
}

fn paint_look(paint: &Paint, whole: Rect, area: Rect, look: &str) {
    if look == "recording" {
        return around(paint, whole, area, 0.5);
    }
    // Just outside, so as not to be in the pictures.
    let white = WHITE.alpha(0.95);
    let Rect { x, y, w, h } = area;
    if look == "outline" {
        return paint.border(area.grown(2.0), 0.0, 2.0, white);
    }
    around(paint, whole, area, 0.25);
    let (thick, long) = (4.0, 22.0);
    let bar = |x: f32, y: f32, w: f32, h: f32| paint.fill(Rect { x, y, w, h }, white);
    for (at_x, at_y, dx, dy) in [(x, y, 1.0, 1.0), (x + w, y, -1.0, 1.0), (x, y + h, 1.0, -1.0), (x + w, y + h, -1.0, -1.0)] {
        let (out_x, out_y): (f32, f32) = (at_x - dx * thick, at_y - dy * thick);
        bar(out_x.min(out_x + dx * long), out_y.min(out_y + dy * thick), long, thick);
        bar(out_x.min(out_x + dx * thick), out_y.min(out_y + dy * long), thick, long);
    }
}

impl Page for Dim {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let k = ui.dots() as f64;
        let area = rect(self.area.x as f64 / k, self.area.y as f64 / k, self.area.w as f64 / k, self.area.h as f64 / k);
        let look = self.look;
        draw(move |paint, whole| paint_look(paint, whole, area, look))
    }
}
