//! The picture with the annotations over it: scrolling, zooming, and what the
//! pointer does on it. The shared part draws both; this places them.

use super::Editor;
use crate::ui::painter::{Painter, rect};
use crate::ui::{self, pixels};
use gtk::prelude::*;
use gtk::{cairo, gdk, glib};
use openshot_shared::core::geometry::Rect;
use openshot_shared::editor::{self, Bitmap};
use openshot_shared::views::drawing::{Job, Stage, smaller};
use openshot_shared::views::editor::{Zoom, fitting};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::rc::{Rc, Weak};
use std::sync::Arc;

/// Room around the frame, and how far beside it handles may stand.
const AROUND: f64 = 24.0;
const REACH: f64 = 60.0;

struct Layer {
    texture: gdk::Texture,
    /// On the whole of what is scrolled.
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

#[derive(Clone, Copy, Default, PartialEq)]
struct Place {
    x: f64,
    y: f64,
    w: f64,
    h: f64,
}

pub struct Canvas {
    pub root: gtk::ScrolledWindow,
    /// What is scrolled, with the text field over the picture.
    pub sheet: gtk::Fixed,
    painter: Painter,
    editor: RefCell<Weak<Editor>>,
    whole: RefCell<Option<Arc<Bitmap>>>,
    stage: RefCell<Option<gdk::Texture>>,
    small: RefCell<Option<gdk::Texture>>,
    /// For every pixel to be seen as a square.
    surface: RefCell<Option<cairo::ImageSurface>>,
    layer: RefCell<Option<Layer>>,
    zoom: Cell<f64>,
    fits: Cell<bool>,
    /// Where the frame's corner is on the sheet.
    origin: Cell<(f64, f64)>,
    /// The frame and the stage, in points of the picture.
    frame: Cell<Place>,
    placed: Cell<Place>,
    is_held: Cell<bool>,
    draws: Cell<bool>,
    again: Cell<bool>,
    scales: Cell<bool>,
}

fn place(value: &Value) -> Place {
    let side = |name: &str| value[name].as_f64().unwrap_or(0.0);
    Place { x: side("x"), y: side("y"), w: side("w"), h: side("h") }
}

impl Canvas {
    pub fn new() -> Rc<Canvas> {
        let painter = Painter::new(|_, _| {});
        let sheet = gtk::Fixed::new();
        sheet.put(&painter, 0.0, 0.0);
        let root = gtk::ScrolledWindow::builder().child(&sheet).hexpand(true).vexpand(true).build();
        root.add_css_class("view");
        Rc::new(Canvas {
            root, sheet, painter, editor: RefCell::default(), whole: RefCell::default(), stage: RefCell::default(), small: RefCell::default(), surface: RefCell::default(), layer: RefCell::default(),
            zoom: Cell::new(0.0), fits: Cell::new(true), origin: Cell::default(), frame: Cell::default(), placed: Cell::default(), is_held: Cell::new(false),
            draws: Cell::new(false), again: Cell::new(false), scales: Cell::new(false),
        })
    }

    fn editor(&self) -> Option<Rc<Editor>> {
        self.editor.borrow().upgrade()
    }

    /// Dots to a point of the page.
    fn k(&self) -> f64 {
        self.root.scale_factor() as f64
    }

    fn view(&self) -> (f64, f64) {
        (self.root.width() as f64, self.root.height() as f64)
    }

    fn scale(&self) -> f64 {
        self.editor().and_then(|editor| editor.state.borrow()["scale"].as_f64()).unwrap_or(1.0)
    }

    pub fn zoom(&self) -> f64 {
        self.zoom.get()
    }

    pub fn percent(&self) -> f64 {
        (self.zoom.get() * self.scale() * 100.0).round()
    }

    pub fn fits(&self) -> bool {
        self.fits.get()
    }

    pub fn set_stage(self: &Rc<Self>, stage: Stage) {
        let Stage { whole, small } = stage;
        self.stage.replace(Some(pixels(&whole.pixels, whole.width, whole.height, gdk::MemoryFormat::R8g8b8a8Premultiplied)));
        self.small.replace(small.map(|small| pixels(&small.pixels, small.width, small.height, gdk::MemoryFormat::R8g8b8a8Premultiplied)));
        self.whole.replace(Some(Arc::new(whole)));
        self.surface.take();
        self.painter.queue_draw();
        self.scale_down();
    }

    /// Makes the smaller picture for the size at which it is shown.
    fn scale_down(self: &Rc<Self>) {
        let Some(whole) = self.whole.borrow().clone() else { return };
        let placed = self.placed.get();
        let side = (placed.w.max(placed.h) * self.zoom.get() * self.k()).round() as u32;
        if side == 0 || self.scales.get() {
            return;
        }
        let has = self.small.borrow().as_ref().map(|small| small.width().max(small.height()) as u32);
        let needs = whole.width.max(whole.height) * 2 >= side * 3;
        if has == needs.then_some(side) {
            return;
        }
        if !needs {
            self.small.take();
            self.painter.queue_draw();
            return;
        }
        let Some(editor) = self.editor() else { return };
        self.scales.set(true);
        let (own, source) = (self.clone(), whole.clone());
        ui::work(&editor.app, move |_| smaller(&source, side), move |small| {
            own.scales.set(false);
            // The stage may have changed meanwhile.
            if own.whole.borrow().as_ref().is_some_and(|now| Arc::ptr_eq(now, &whole)) {
                own.small.replace(small.map(|small| pixels(&small.pixels, small.width, small.height, gdk::MemoryFormat::R8g8b8a8Premultiplied)));
                own.painter.queue_draw();
            }
            own.scale_down();
        });
    }

    /// Shows the editor's state.
    pub fn show(self: &Rc<Self>) {
        let Some(editor) = self.editor() else { return };
        let (frame, stage) = {
            let state = editor.state.borrow();
            (place(&state["frame"]), place(&state["stage"]))
        };
        let before = (self.frame.replace(frame), self.placed.replace(stage));
        let moved = before != (frame, stage);
        if moved { self.lay_out() } else { self.draw_annotations() }
    }

    pub fn set_zoom(self: &Rc<Self>, zoom: Zoom, about: Option<(f64, f64)>) {
        let (w, h) = self.view();
        let (across, down) = (self.root.hadjustment(), self.root.vadjustment());
        // This point of the picture stays where it is.
        let (x, y) = about.unwrap_or((w / 2.0, h / 2.0));
        let held = self.point_at(x + across.value(), y + down.value());
        let to = match zoom {
            Zoom::Fit => None,
            Zoom::To(percent) => Some(percent),
            Zoom::By(times) => Some(self.zoom.get() * self.scale() * 100.0 * times),
        };
        self.fits.set(to.is_none());
        if let Some(percent) = to {
            self.zoom.set((percent / 100.0).clamp(0.05, 8.0) / self.scale());
        }
        self.lay_out();
        if to.is_some() {
            let (sheet_x, sheet_y) = self.place_of(held.0, held.1);
            let (full_w, full_h) = (self.sheet.width_request() as f64, self.sheet.height_request() as f64);
            across.configure((sheet_x - x).clamp(0.0, (full_w - w).max(0.0)), 0.0, full_w.max(w), 20.0, w, w);
            down.configure((sheet_y - y).clamp(0.0, (full_h - h).max(0.0)), 0.0, full_h.max(h), 20.0, h, h);
        }
    }

    pub fn lay_out(self: &Rc<Self>) {
        let (frame, (w, h)) = (self.frame.get(), self.view());
        if frame.w <= 0.0 || w < 2.0 {
            return;
        }
        if self.fits.get() {
            self.zoom.set(fitting((frame.w, frame.h), self.scale(), (w, h)));
        }
        let zoom = self.zoom.get();
        let (fw, fh) = (frame.w * zoom, frame.h * zoom);
        let full = (w.max(fw + 2.0 * AROUND).floor(), h.max(fh + 2.0 * AROUND).floor());
        self.origin.set((((full.0 - fw) / 2.0).round(), ((full.1 - fh) / 2.0).round()));
        // Without bars where all of it is seen.
        let (sw, sh) = (if full.0 <= w { 0 } else { full.0 as i32 }, if full.1 <= h { 0 } else { full.1 as i32 });
        self.sheet.set_size_request(sw, sh);
        self.painter.set_size_request(full.0 as i32, full.1 as i32);
        self.painter.queue_draw();
        self.draw_annotations();
        self.scale_down();
        if let Some(editor) = self.editor() {
            editor.zoom.set_label(&format!("{:.0}%", self.percent()));
            editor.place_typing();
        }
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

    /// Has the annotations in view drawn. Of several calls only the last counts.
    pub fn draw_annotations(self: &Rc<Self>) {
        if self.draws.replace(true) {
            self.again.set(true);
            return;
        }
        let Some(editor) = self.editor() else { return };
        let (frame, zoom, (w, h)) = (self.frame.get(), self.zoom.get(), self.view());
        let (left, top) = (self.root.hadjustment().value(), self.root.vadjustment().value());
        let reach = REACH / zoom;
        let (from, to) = (self.point_at(left, top), self.point_at(left + w, top + h));
        let (x, y) = (from.0.max(frame.x - reach), from.1.max(frame.y - reach));
        let (right, bottom) = (to.0.min(frame.x + frame.w + reach), to.1.min(frame.y + frame.h + reach));
        let dots = zoom * self.k();
        let (width, height) = (((right - x) * dots).round(), ((bottom - y) * dots).round());
        if !(width >= 1.0 && height >= 1.0) {
            self.draws.set(false);
            return;
        }
        let source = Rect { x: x as f32, y: y as f32, w: (width / dots) as f32, h: (height / dots) as f32 };
        let (label, density, k, own) = (editor.label.clone(), self.k() as f32, self.k(), self.clone());
        let (at_x, at_y) = self.place_of(x, y);
        ui::work(&editor.app, move |app| editor::editor_overlay(app, &app.window(&label).ok_or("closed")?, source, width as u32, height as u32, density), move |drawn| {
            if let Ok(drawn) = drawn {
                let texture = pixels(&drawn.pixels, drawn.width, drawn.height, gdk::MemoryFormat::R8g8b8a8Premultiplied);
                own.layer.replace(Some(Layer { texture, x: at_x, y: at_y, w: width / k, h: height / k }));
                own.painter.queue_draw();
            }
            own.draws.set(false);
            if own.again.replace(false) {
                own.draw_annotations();
            }
        });
    }

    fn draw(&self, snapshot: &gtk::Snapshot) {
        let (stage, zoom) = (self.placed.get(), self.zoom.get());
        let (x, y) = self.place_of(stage.x, stage.y);
        let (w, h) = (stage.w * zoom, stage.h * zoom);
        let place = rect(x, y, w, h);
        if zoom * self.k() > 2.0 {
            self.draw_squares(snapshot, (x, y, w, h));
        } else if let Some(picture) = self.small.borrow().as_ref().or(self.stage.borrow().as_ref()) {
            snapshot.append_texture(picture, &place);
        }
        if let Some(layer) = self.layer.borrow().as_ref() {
            snapshot.append_texture(&layer.texture, &rect(layer.x, layer.y, layer.w, layer.h));
        }
    }

    /// The part in view, each pixel a square.
    fn draw_squares(&self, snapshot: &gtk::Snapshot, (x, y, w, h): (f64, f64, f64, f64)) {
        let Some(whole) = self.whole.borrow().clone() else { return };
        if self.surface.borrow().is_none() {
            let bgra: Vec<u8> = whole.pixels.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0], p[3]]).collect();
            let surface = cairo::ImageSurface::create_for_data(bgra, cairo::Format::ARgb32, whole.width as i32, whole.height as i32, whole.width as i32 * 4);
            self.surface.replace(surface.ok());
        }
        let surface = self.surface.borrow();
        let Some(surface) = surface.as_ref() else { return };
        let (view_w, view_h) = self.view();
        let context = snapshot.append_cairo(&rect(self.root.hadjustment().value(), self.root.vadjustment().value(), view_w, view_h));
        context.translate(x, y);
        context.scale(w / whole.width as f64, h / whole.height as f64);
        if context.set_source_surface(surface, 0.0, 0.0).is_ok() {
            context.source().set_filter(cairo::Filter::Nearest);
            context.paint().ok();
        }
    }

    fn pointed(&self, name: &str, x: f64, y: f64, held: gdk::ModifierType) -> Value {
        let (x, y) = self.point_at(x, y);
        let has = |mask| held.contains(mask);
        let mods = json!({ "shift": has(gdk::ModifierType::SHIFT_MASK), "alt": has(gdk::ModifierType::ALT_MASK), "ctrl": has(gdk::ModifierType::CONTROL_MASK) });
        json!({ "op": name, "x": x, "y": y, "mods": mods, "zoom": self.zoom.get() })
    }

    pub fn connect(self: &Rc<Self>, editor: &Rc<Editor>) {
        self.editor.replace(Rc::downgrade(editor));
        let own = Rc::downgrade(self);
        self.painter.set_draw(move |_, snapshot| if let Some(own) = own.upgrade() { own.draw(snapshot) });
        for adjustment in [self.root.hadjustment(), self.root.vadjustment()] {
            let own = Rc::downgrade(self);
            adjustment.connect_value_changed(move |_| if let Some(own) = own.upgrade() { own.draw_annotations() });
            // Its page is the size of the window's part for the picture.
            let own = Rc::downgrade(self);
            adjustment.connect_page_size_notify(move |_| {
                let own = own.clone();
                glib::idle_add_local_once(move || if let Some(own) = own.upgrade() { own.lay_out() });
            });
        }
        let own = Rc::downgrade(self);
        self.root.connect_scale_factor_notify(move |_| if let Some(own) = own.upgrade() { own.lay_out() });

        let click = gtk::GestureClick::builder().button(gdk::BUTTON_PRIMARY).build();
        click.connect_pressed({
            let own = Rc::downgrade(self);
            move |click, times, x, y| {
                let Some((own, editor)) = own.upgrade().and_then(|own| Some((own.clone(), own.editor()?))) else { return };
                GtkWindowExt::set_focus(&editor.window, None::<&gtk::Widget>);
                // A click beside the text only ends it.
                if editor.commit() {
                    return;
                }
                own.is_held.set(true);
                let mut op = own.pointed("down", x, y, click.current_event_state());
                op["clicks"] = json!(times.max(1));
                editor.push(Job::Op(op));
            }
        });
        click.connect_released({
            let own = Rc::downgrade(self);
            move |click, _, x, y| {
                let Some(own) = own.upgrade() else { return };
                if own.is_held.replace(false)
                    && let Some(editor) = own.editor()
                {
                    editor.push(Job::Op(own.pointed("up", x, y, click.current_event_state())));
                }
            }
        });
        self.painter.add_controller(click);
        let motion = gtk::EventControllerMotion::new();
        motion.connect_motion({
            let own = Rc::downgrade(self);
            move |motion, x, y| {
                let Some((own, editor)) = own.upgrade().and_then(|own| Some((own.clone(), own.editor()?))) else { return };
                if own.is_held.get() {
                    editor.push(Job::Op(own.pointed("drag", x, y, motion.current_event_state())));
                } else if editor.queue.is_idle() && !own.draws.get() {
                    let (x, y) = own.point_at(x, y);
                    let cursor = editor.app.window(&editor.label).and_then(|window| editor::editor_cursor(&editor.app, &window, x as f32, y as f32, own.zoom.get() as f32).ok());
                    own.painter.set_cursor_from_name(cursor);
                }
            }
        });
        self.painter.add_controller(motion);
        let wheel = gtk::EventControllerScroll::new(gtk::EventControllerScrollFlags::VERTICAL);
        wheel.set_propagation_phase(gtk::PropagationPhase::Capture);
        let pointer = Rc::new(Cell::new((0.0, 0.0)));
        let follows = gtk::EventControllerMotion::new();
        follows.connect_motion({
            let pointer = pointer.clone();
            move |_, x, y| pointer.set((x, y))
        });
        self.root.add_controller(follows);
        wheel.connect_scroll({
            let own = Rc::downgrade(self);
            move |wheel, _, y| {
                let Some(own) = own.upgrade().filter(|_| wheel.current_event_state().contains(gdk::ModifierType::CONTROL_MASK)) else { return glib::Propagation::Proceed };
                own.set_zoom(Zoom::By((-y / 5.0).exp()), Some(pointer.get()));
                glib::Propagation::Stop
            }
        });
        self.root.add_controller(wheel);
    }
}
