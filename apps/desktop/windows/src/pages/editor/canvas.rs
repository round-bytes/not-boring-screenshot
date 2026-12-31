//! The picture with the annotations over it: scrolling, zooming, and what the
//! pointer does on it. The shared part draws both; this places them.

use super::Editor;
use crate::ui::node::Turn;
use crate::ui::paint::{Paint, Picture, Rect, WHITE, premultiplied, rect};
use crate::ui::window::{Held, Moved, Pointer};
use openshot_shared::core::geometry;
use openshot_shared::editor::{self, Bitmap};
use openshot_shared::views::drawing::{Job, Stage, smaller};
use openshot_shared::views::editor::{Zoom, fitting};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use std::sync::Arc;

/// Room around the frame, and how far beside it handles may stand.
const AROUND: f64 = 24.0;
const REACH: f64 = 60.0;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
struct Place {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

fn place(value: &Value) -> Place {
    let side = |name: &str| value[name].as_f64().unwrap_or(0.0);
    Place { x: side("x"), y: side("y"), w: side("w"), h: side("h") }
}

#[derive(Default)]
pub struct Canvas {
    whole: RefCell<Option<Arc<Bitmap>>>,
    stage: RefCell<Option<Picture>>,
    small: RefCell<Option<Picture>>,
    /// The annotations, and where they are on the sheet.
    layer: RefCell<Option<(Picture, Place)>>,
    pub zoom: Cell<f64>,
    /// Whether the picture is held to a size the user chose.
    is_sized: Cell<bool>,
    /// What is seen of the sheet, and how large that is.
    view: Cell<(f64, f64)>,
    full: Cell<(f64, f64)>,
    scroll: Cell<(f64, f64)>,
    /// Where the frame's corner is on the sheet.
    origin: Cell<(f64, f64)>,
    /// The frame and the stage, in points of the picture.
    frame: Cell<Place>,
    placed: Cell<Place>,
    cursor: Cell<Option<&'static str>>,
    is_held: Cell<bool>,
    types: Cell<bool>,
    draws: Cell<bool>,
    again: Cell<bool>,
    scales: Cell<bool>,
}

impl Canvas {
    pub fn fits(&self) -> bool {
        !self.is_sized.get()
    }

    pub fn cursor(&self) -> &'static str {
        self.cursor.get().unwrap_or("default")
    }

    /// Where a point of the picture is on the sheet, and the other way round.
    pub fn place_of(&self, x: f64, y: f64) -> (f64, f64) {
        let (frame, zoom, origin) = (self.frame.get(), self.zoom.get(), self.origin.get());
        (origin.0 + (x - frame.x) * zoom, origin.1 + (y - frame.y) * zoom)
    }

    fn point_at(&self, x: f64, y: f64) -> (f64, f64) {
        let (frame, zoom, origin) = (self.frame.get(), self.zoom.get().max(1e-6), self.origin.get());
        ((x - origin.0) / zoom + frame.x, (y - origin.1) / zoom + frame.y)
    }

    fn scroll_to(&self, x: f64, y: f64) {
        let (view, full) = (self.view.get(), self.full.get());
        self.scroll.set((x.clamp(0.0, (full.0 - view.0).max(0.0)).round(), y.clamp(0.0, (full.1 - view.1).max(0.0)).round()));
    }

    /// Works out the sizes after a change of the frame, the zoom or the window.
    fn measure(&self, scale: f64) {
        let (frame, (w, h)) = (self.frame.get(), self.view.get());
        if self.fits() {
            self.zoom.set(fitting((frame.w, frame.h), scale, (w, h)));
        }
        let zoom = self.zoom.get();
        let (fw, fh) = (frame.w * zoom, frame.h * zoom);
        self.full.set((w.max(fw + 2.0 * AROUND).floor(), h.max(fh + 2.0 * AROUND).floor()));
        let full = self.full.get();
        self.origin.set((((full.0 - fw) / 2.0).round(), ((full.1 - fh) / 2.0).round()));
        let (x, y) = self.scroll.get();
        self.scroll_to(x, y);
    }
}

impl Editor {
    /// Dots to a point of the page.
    fn k(&self) -> f64 {
        self.ui.upgrade().map_or(1.0, |ui| ui.dots() as f64)
    }

    fn scale(&self) -> f64 {
        self.state.borrow()["scale"].as_f64().unwrap_or(1.0)
    }

    pub fn percent(&self) -> f64 {
        (self.canvas.zoom.get() * self.scale() * 100.0).round()
    }

    pub fn set_stage(self: &Rc<Self>, stage: Stage) {
        let shown = |picture: &Bitmap| premultiplied(picture.width, picture.height, &picture.pixels);
        self.canvas.stage.replace(Some(shown(&stage.whole)));
        self.canvas.small.replace(stage.small.as_ref().map(shown));
        self.canvas.whole.replace(Some(Arc::new(stage.whole)));
        self.scale_down();
    }

    /// Makes the smaller picture for the size at which it is shown.
    fn scale_down(self: &Rc<Self>) {
        let canvas = &self.canvas;
        let Some(whole) = canvas.whole.borrow().clone() else { return };
        let placed = canvas.placed.get();
        let side = (placed.w.max(placed.h) * canvas.zoom.get() * self.k()).round() as u32;
        if side == 0 || canvas.scales.get() {
            return;
        }
        let has = canvas.small.borrow().as_ref().map(|small| small.width.max(small.height));
        let needs = whole.width.max(whole.height) * 2 >= side * 3;
        if has == needs.then_some(side) {
            return;
        }
        if !needs {
            canvas.small.take();
            return self.again();
        }
        let Some(ui) = self.ui.upgrade() else { return };
        canvas.scales.set(true);
        let (own, source) = (self.clone(), whole.clone());
        ui.work(move |_| smaller(&source, side), move |_, small| {
            let canvas = &own.canvas;
            canvas.scales.set(false);
            // The stage may have changed meanwhile.
            if canvas.whole.borrow().as_ref().is_some_and(|now| Arc::ptr_eq(now, &whole)) {
                canvas.small.replace(small.map(|small| premultiplied(small.width, small.height, &small.pixels)));
            }
            own.scale_down();
        });
    }

    /// Shows the state's frame and what is drawn on it.
    pub fn show_drawing(self: &Rc<Self>) {
        let (frame, stage) = {
            let state = self.state.borrow();
            (place(&state["frame"]), place(&state["stage"]))
        };
        let before = (self.canvas.frame.replace(frame), self.canvas.placed.replace(stage));
        if before != (frame, stage) { self.lay_out() } else { self.draw_annotations() }
        self.again();
    }

    fn lay_out(self: &Rc<Self>) {
        if self.canvas.frame.get().w > 0.0 && self.canvas.view.get().0 >= 2.0 {
            self.canvas.measure(self.scale());
            self.draw_annotations();
            self.scale_down();
        }
    }

    /// `about` stays where it is, a point of the window's part for the picture.
    pub fn set_zoom(self: &Rc<Self>, zoom: Zoom, about: Option<(f64, f64)>) {
        let canvas = &self.canvas;
        let ((w, h), scroll) = (canvas.view.get(), canvas.scroll.get());
        let (x, y) = about.unwrap_or((w / 2.0, h / 2.0));
        let held = canvas.point_at(x + scroll.0, y + scroll.1);
        let to = match zoom {
            Zoom::Fit => None,
            Zoom::To(percent) => Some(percent),
            Zoom::By(times) => Some(canvas.zoom.get() * self.scale() * 100.0 * times),
        };
        canvas.is_sized.set(to.is_some());
        if let Some(percent) = to {
            canvas.zoom.set((percent / 100.0).clamp(0.05, 8.0) / self.scale());
        }
        canvas.measure(self.scale());
        let (sheet_x, sheet_y) = canvas.place_of(held.0, held.1);
        canvas.scroll_to(sheet_x - x, sheet_y - y);
        self.draw_annotations();
        self.scale_down();
        self.again();
    }

    /// Has the annotations in view drawn. Of several calls only the last counts.
    fn draw_annotations(self: &Rc<Self>) {
        let canvas = &self.canvas;
        if canvas.draws.replace(true) {
            canvas.again.set(true);
            return;
        }
        let Some(ui) = self.ui.upgrade() else { return };
        let (frame, zoom, (w, h), (left, top)) = (canvas.frame.get(), canvas.zoom.get(), canvas.view.get(), canvas.scroll.get());
        let reach = REACH / zoom;
        let (from, to) = (canvas.point_at(left, top), canvas.point_at(left + w, top + h));
        let (x, y) = (from.0.max(frame.x - reach), from.1.max(frame.y - reach));
        let (right, bottom) = (to.0.min(frame.x + frame.w + reach), to.1.min(frame.y + frame.h + reach));
        let k = self.k();
        let dots = zoom * k;
        let (width, height) = (((right - x) * dots).round(), ((bottom - y) * dots).round());
        if !(width >= 1.0 && height >= 1.0) {
            canvas.draws.set(false);
            return;
        }
        let source = geometry::Rect { x: x as f32, y: y as f32, w: (width / dots) as f32, h: (height / dots) as f32 };
        let (label, own) = (ui.label.clone(), self.clone());
        let (at_x, at_y) = canvas.place_of(x, y);
        ui.work(move |app| editor::editor_overlay(app, &app.window(&label).ok_or("closed")?, source, width as u32, height as u32, k as f32), move |_, drawn| {
            let canvas = &own.canvas;
            if let Ok(drawn) = drawn {
                let layer = premultiplied(drawn.width, drawn.height, &drawn.pixels);
                canvas.layer.replace(Some((layer, Place { x: at_x, y: at_y, w: width / k, h: height / k })));
            }
            canvas.draws.set(false);
            if canvas.again.replace(false) {
                own.draw_annotations();
            }
        });
    }

    pub fn draw_canvas(self: &Rc<Self>, paint: &Paint, view: Rect) {
        let canvas = &self.canvas;
        let size = (view.w as f64, view.h as f64);
        if canvas.view.replace(size) != size {
            self.lay_out();
        }
        let (stage, zoom, scroll) = (canvas.placed.get(), canvas.zoom.get(), canvas.scroll.get());
        let (left, top) = (view.x - scroll.0 as f32, view.y - scroll.1 as f32);
        let (x, y) = canvas.place_of(stage.x, stage.y);
        let shown = rect(x, y, stage.w * zoom, stage.h * zoom).moved(left, top);
        // From near, each pixel is a square.
        if zoom * self.k() > 2.0 {
            if let Some(whole) = canvas.stage.borrow().as_ref() {
                paint.squares(whole, shown);
            }
        } else if let Some(picture) = canvas.small.borrow().as_ref().or(canvas.stage.borrow().as_ref()) {
            paint.picture(picture, shown);
        }
        if let Some((layer, at)) = canvas.layer.borrow().as_ref() {
            paint.picture(layer, rect(at.x, at.y, at.w, at.h).moved(left, top));
        }
        self.draw_typing(paint, left, top);
        // How much there is beside what is seen.
        let full = canvas.full.get();
        let bar = |at: f64, seen: f64, all: f64| ((at / all * seen) as f32 + 3.0, (seen / all * seen) as f32 - 6.0);
        if full.0 > size.0 + 1.0 {
            let (at, length) = bar(scroll.0, size.0, full.0);
            paint.round(Rect { x: view.x + at, y: view.y + view.h - 8.0, w: length, h: 5.0 }, 2.5, WHITE.alpha(0.32));
        }
        if full.1 > size.1 + 1.0 {
            let (at, length) = bar(scroll.1, size.1, full.1);
            paint.round(Rect { x: view.x + view.w - 8.0, y: view.y + at, w: 5.0, h: length }, 2.5, WHITE.alpha(0.32));
        }
    }

    fn pointed(&self, name: &str, (x, y): (f64, f64), held: Held) -> Value {
        json!({ "op": name, "x": x, "y": y, "mods": { "shift": held.shift, "alt": held.alt, "ctrl": held.ctrl }, "zoom": self.canvas.zoom.get() })
    }

    pub fn points(self: &Rc<Self>, pointer: Pointer) {
        let canvas = &self.canvas;
        let scroll = canvas.scroll.get();
        let (sheet_x, sheet_y) = (pointer.x as f64 + scroll.0, pointer.y as f64 + scroll.1);
        let at = canvas.point_at(sheet_x, sheet_y);
        match pointer.what {
            Moved::Down => {
                let types = self.typing.borrow().is_some();
                canvas.types.set(types && self.press_typing(sheet_x, sheet_y, pointer.held.shift));
                // A click beside the text only ends it.
                if canvas.types.get() || self.commit() {
                    return self.again();
                }
                canvas.is_held.set(true);
                let mut op = self.pointed("down", at, pointer.held);
                op["clicks"] = json!(pointer.times.max(1));
                self.push(Job::Op(op));
            }
            Moved::Drag if canvas.types.get() => {
                self.press_typing(sheet_x, sheet_y, true);
                self.again();
            }
            Moved::Drag if canvas.is_held.get() => self.push(Job::Op(self.pointed("drag", at, pointer.held))),
            Moved::Up => {
                canvas.types.set(false);
                if canvas.is_held.replace(false) {
                    self.push(Job::Op(self.pointed("up", at, pointer.held)));
                }
            }
            Moved::Hover if self.typing.borrow().is_some() => canvas.cursor.set(Some("text")),
            Moved::Hover if self.queue.is_idle() && !canvas.draws.get() => {
                let window = self.ui.upgrade().and_then(|ui| self.app.window(&ui.label));
                let cursor = window.and_then(|window| editor::editor_cursor(&self.app, &window, at.0 as f32, at.1 as f32, canvas.zoom.get() as f32).ok());
                if canvas.cursor.replace(cursor) != cursor {
                    self.again();
                }
            }
            _ => {}
        }
    }

    pub fn turns(self: &Rc<Self>, turn: Turn) -> bool {
        if turn.held.ctrl {
            self.set_zoom(Zoom::By((-turn.y as f64 / 5.0).exp()), Some((turn.at.0 as f64, turn.at.1 as f64)));
            return true;
        }
        let before = self.canvas.scroll.get();
        let (x, y) = if turn.held.shift { (turn.y, 0.0) } else { (turn.x, turn.y) };
        self.canvas.scroll_to(before.0 + x as f64 * 56.0, before.1 + y as f64 * 56.0);
        if self.canvas.scroll.get() != before {
            self.draw_annotations();
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_point_is_found_again_on_the_sheet() {
        let canvas = Canvas::default();
        canvas.view.set((400.0, 300.0));
        canvas.frame.set(Place { x: 10.0, y: 20.0, w: 1000.0, h: 500.0 });
        canvas.is_sized.set(true);
        canvas.zoom.set(2.0);
        canvas.measure(1.0);
        assert_eq!(canvas.full.get(), (2048.0, 1048.0));
        let (x, y) = canvas.place_of(100.0, 50.0);
        assert_eq!((x, y), (204.0, 84.0));
        assert_eq!(canvas.point_at(x, y), (100.0, 50.0));
        canvas.scroll_to(9999.0, -5.0);
        assert_eq!(canvas.scroll.get(), (1648.0, 0.0));
    }
}
