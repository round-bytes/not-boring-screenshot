//! Image objects: other screenshots placed on the canvas. The session
//! holds their pixels by id; the document names the id.

use std::collections::HashMap;

use tiny_skia::{FilterQuality, PixmapPaint, PixmapRef, Transform};

use super::composite::with_shadow;
use super::{Frame, Image};
use crate::document::{Annotation, MAX_IMAGE_OBJECTS, Shape};
use crate::geometry::Rect;

/// Image objects' pixels by id, premultiplied RGBA8. Holds at most
/// `MAX_IMAGE_OBJECTS` images, however many an undo history names: past
/// that, the one set longest ago that the current document does not name
/// is let go, and supplied again when an undo brings it back.
#[derive(Default)]
pub struct ObjectImages {
    images: HashMap<String, Held>,
    next: u64,
}

struct Held {
    data: Vec<u8>,
    width: u32,
    height: u32,
    /// Changes each time pixels are set under the id.
    generation: u64,
}

impl ObjectImages {
    /// Holds `data` under `id`, replacing what was there; `keep` are the
    /// ids the current document names.
    pub fn insert(&mut self, id: String, data: Vec<u8>, width: u32, height: u32, keep: &[String]) {
        self.next += 1;
        self.images.insert(
            id.clone(),
            Held {
                data,
                width,
                height,
                generation: self.next,
            },
        );
        while self.images.len() > MAX_IMAGE_OBJECTS {
            let oldest = self
                .images
                .iter()
                .filter(|(held, _)| **held != id && !keep.contains(held))
                .min_by_key(|(_, image)| image.generation)
                .map(|(held, _)| held.clone());
            match oldest {
                Some(old) => self.images.remove(&old),
                None => break,
            };
        }
    }

    pub fn get(&self, id: &str) -> Option<Image<'_>> {
        self.images.get(id).map(|i| Image {
            data: &i.data,
            width: i.width,
            height: i.height,
        })
    }

    pub fn contains(&self, id: &str) -> bool {
        self.images.contains_key(id)
    }

    pub fn len(&self) -> usize {
        self.images.len()
    }

    pub fn is_empty(&self) -> bool {
        self.images.is_empty()
    }

    pub(crate) fn generation(&self, id: &str) -> Option<u64> {
        self.images.get(id).map(|i| i.generation)
    }
}

/// The transform from an image's own pixels (`w` x `h`) to `rect`, turned
/// `quarter_turns` times anticlockwise and then flipped left to right when
/// `flipped`: the stage's own orientation rule.
pub(crate) fn placement(w: f32, h: f32, quarter_turns: u8, flipped: bool, rect: Rect) -> Transform {
    let (mut tw, mut th) = (w, h);
    let mut t = Transform::identity();
    for _ in 0..quarter_turns % 4 {
        // (x, y) on a tw x th image goes to (y, tw - x).
        t = t.post_concat(Transform::from_row(0.0, -1.0, 1.0, 0.0, 0.0, tw));
        (tw, th) = (th, tw);
    }
    if flipped {
        t = t.post_concat(Transform::from_row(-1.0, 0.0, 0.0, 1.0, tw, 0.0));
    }
    let r = rect.normalised();
    t.post_concat(Transform::from_row(r.w / tw, 0.0, 0.0, r.h / th, r.x, r.y))
}

/// Draws image object `a` with the pixels `image`, with the soft object
/// shadow when `shadow` is on. `bounds` is its rectangle in image pixels.
pub(crate) fn draw(
    out: &mut tiny_skia::PixmapMut,
    frame: &Frame,
    a: &Annotation,
    image: Image,
    bounds: Rect,
    shadow: bool,
) {
    let Shape::Image {
        rect,
        quarter_turns,
        flipped,
        ..
    } = &a.shape
    else {
        return;
    };
    let Some(src) = PixmapRef::from_bytes(image.data, image.width, image.height) else {
        return;
    };
    let place = placement(
        image.width as f32,
        image.height as f32,
        *quarter_turns,
        *flipped,
        *rect,
    );
    // One image pixel to one output pixel is copied as it is; anything
    // else is filtered.
    let device = frame.device_rect(bounds);
    let (iw, ih) = if quarter_turns % 2 == 1 {
        (image.height, image.width)
    } else {
        (image.width, image.height)
    };
    let whole = |v: f32| (v - v.round()).abs() < 1e-3;
    let exact = (device.w - iw as f32).abs() < 1e-3
        && (device.h - ih as f32).abs() < 1e-3
        && whole(device.x)
        && whole(device.y);
    let quality = if exact {
        FilterQuality::Nearest
    } else {
        FilterQuality::Bilinear
    };
    let paint = PixmapPaint {
        quality,
        ..PixmapPaint::default()
    };
    with_shadow(out, frame, device, shadow, |layer, t| {
        layer.draw_pixmap(0, 0, src, &paint, place.post_concat(t), None);
    });
}
