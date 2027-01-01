//! What is around an area that is being recorded or scrolled.

use super::Page;
use crate::ui::painter::{Painter, rect};
use gtk::gdk::RGBA;
use gtk::prelude::*;
use openshot_shared::shot::Area;

/// Draws `shade` over all of `whole` but the area.
pub fn around(snapshot: &gtk::Snapshot, (w, h): (f64, f64), (x, y, aw, ah): (f64, f64, f64, f64), shade: f32) {
    let color = RGBA::new(0.0, 0.0, 0.0, shade);
    snapshot.append_color(&color, &rect(0.0, 0.0, w, y));
    snapshot.append_color(&color, &rect(0.0, y + ah, w, (h - y - ah).max(0.0)));
    snapshot.append_color(&color, &rect(0.0, y, x, ah));
    snapshot.append_color(&color, &rect(x + aw, y, (w - x - aw).max(0.0), ah));
}

pub fn make(_window: &gtk::Window, area: Area, look: &'static str) -> Page {
    let page = Painter::new(move |page, snapshot| {
        let k = page.scale_factor() as f64;
        let (x, y, w, h) = (area.x as f64 / k, area.y as f64 / k, area.w as f64 / k, area.h as f64 / k);
        let whole = (page.width() as f64, page.height() as f64);
        if look == "recording" {
            around(snapshot, whole, (x, y, w, h), 0.5);
            return;
        }
        // Just outside, so as not to be in the pictures.
        let white = RGBA::new(1.0, 1.0, 1.0, 0.95);
        let bar = |x: f64, y: f64, w: f64, h: f64| snapshot.append_color(&white, &rect(x, y, w, h));
        if look == "outline" {
            let thin = 2.0;
            bar(x - thin, y - thin, w + 2.0 * thin, thin);
            bar(x - thin, y + h, w + 2.0 * thin, thin);
            bar(x - thin, y, thin, h);
            bar(x + w, y, thin, h);
            return;
        }
        around(snapshot, whole, (x, y, w, h), 0.25);
        let (thick, long) = (4.0, 22.0);
        for (at_x, at_y, dx, dy) in [(x, y, 1.0, 1.0), (x + w, y, -1.0, 1.0), (x, y + h, 1.0, -1.0), (x + w, y + h, -1.0, -1.0)] {
            let (out_x, out_y) = (at_x - dx * thick, at_y - dy * thick);
            bar(out_x.min(out_x + dx * long), out_y.min(out_y + dy * thick), long, thick);
            bar(out_x.min(out_x + dx * thick), out_y.min(out_y + dy * long), thick, long);
        }
    });
    Page::new(&page)
}
