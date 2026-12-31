//! Draws the shared icons in the colour of the text around them.

use super::painter::Painter;
use gtk::prelude::*;
use gtk::{cairo, gdk};
use openshot_shared::kurbo::PathEl;
use openshot_shared::views::icons::{GRID, Paint, icon as strokes};

/// What an icon lies on, for the parts cut out of it.
fn under(widget: &gtk::Widget) -> gdk::RGBA {
    let mut parent = widget.parent();
    for _ in 0..2 {
        let Some(now) = parent else { break };
        if now.has_css_class("on") || now.has_css_class("main") {
            return super::AZURE;
        }
        if now.has_css_class("corner") {
            return gdk::RGBA::WHITE;
        }
        parent = now.parent();
    }
    gdk::RGBA::new(0.353, 0.361, 0.357, 1.0)
}

pub fn draw(context: &cairo::Context, name: &str, size: f64, ink: gdk::RGBA, under: gdk::RGBA) {
    context.scale(size / GRID, size / GRID);
    context.set_line_cap(cairo::LineCap::Round);
    context.set_line_join(cairo::LineJoin::Round);
    for stroke in strokes(name) {
        let set = |paint: Paint| {
            let color = if paint == Paint::Ink { ink } else { under };
            context.set_source_rgba(color.red() as f64, color.green() as f64, color.blue() as f64, color.alpha() as f64 * stroke.opacity);
        };
        context.new_path();
        for part in stroke.path.elements() {
            match *part {
                PathEl::MoveTo(p) => context.move_to(p.x, p.y),
                PathEl::LineTo(p) => context.line_to(p.x, p.y),
                PathEl::QuadTo(c, p) => {
                    let (x, y) = context.current_point().unwrap_or((c.x, c.y));
                    context.curve_to(x + (c.x - x) * 2.0 / 3.0, y + (c.y - y) * 2.0 / 3.0, p.x + (c.x - p.x) * 2.0 / 3.0, p.y + (c.y - p.y) * 2.0 / 3.0, p.x, p.y);
                }
                PathEl::CurveTo(a, b, p) => context.curve_to(a.x, a.y, b.x, b.y, p.x, p.y),
                PathEl::ClosePath => context.close_path(),
            }
        }
        if let Some(fill) = stroke.fill {
            set(fill);
            context.fill_preserve().ok();
        }
        if let Some(line) = stroke.line {
            set(line);
            context.set_line_width(stroke.width);
            context.stroke_preserve().ok();
        }
    }
    context.new_path();
}

pub fn icon(name: &str, size: i32) -> Painter {
    let name = name.to_string();
    let icon = Painter::new(move |icon, snapshot| {
        #[allow(deprecated)]
        let ink = icon.style_context().color();
        let context = snapshot.append_cairo(&icon.whole());
        draw(&context, &name, size as f64, ink, under(icon.upcast_ref()));
    });
    icon.set_size_request(size, size);
    icon.set_halign(gtk::Align::Center);
    icon.set_valign(gtk::Align::Center);
    icon.set_can_target(false);
    icon
}
