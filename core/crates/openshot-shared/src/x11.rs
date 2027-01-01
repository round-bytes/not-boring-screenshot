//! Windows with their title bars. X11 knows a window apart from the frame
//! the window manager put around it, and a window that draws its own shadow
//! together with that shadow.

use crate::shot::{Area, Shot};
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{AtomEnum, ConnectionExt, ImageFormat, Window};
use x11rb::rust_connection::RustConnection;

/// What to add on each side, in pixels; less than 0 where a shadow is to go.
#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Edges {
    pub left: i32,
    pub right: i32,
    pub top: i32,
    pub bottom: i32,
}

pub struct Screen {
    connection: RustConnection,
    root: Window,
}

impl Screen {
    pub fn open() -> Option<Screen> {
        let (connection, screen) = x11rb::connect(None).ok()?;
        let root = connection.setup().roots.get(screen)?.root;
        Some(Screen { connection, root })
    }

    fn sides(&self, window: Window, name: &str) -> Option<[i32; 4]> {
        let atom = self.connection.intern_atom(true, name.as_bytes()).ok()?.reply().ok()?.atom;
        let reply = self.connection.get_property(false, window, atom, AtomEnum::CARDINAL, 0, 4).ok()?.reply().ok()?;
        let values: Vec<i32> = reply.value32()?.map(|value| value as i32).collect();
        values.try_into().ok()
    }

    pub fn edges(&self, window: Window) -> Edges {
        let shadow = self.sides(window, "_GTK_FRAME_EXTENTS").filter(|sides| sides.iter().any(|side| *side > 0));
        let ([left, right, top, bottom], sign) = match shadow {
            Some(sides) => (sides, -1),
            None => (self.sides(window, "_NET_FRAME_EXTENTS").unwrap_or_default(), 1),
        };
        Edges { left: left * sign, right: right * sign, top: top * sign, bottom: bottom * sign }
    }

    /// The window under the root that holds `window`.
    fn frame(&self, mut window: Window) -> Option<Window> {
        loop {
            let parent = self.connection.query_tree(window).ok()?.reply().ok()?.parent;
            if parent == self.root || parent == x11rb::NONE {
                return Some(window);
            }
            window = parent;
        }
    }

    /// The window with its title bar and without its shadow.
    pub fn picture(&self, window: Window, scale: f32) -> Option<Shot> {
        let edges = self.edges(window);
        let frame = self.frame(window)?;
        let size = self.connection.get_geometry(frame).ok()?.reply().ok()?;
        let image = self.connection.get_image(ImageFormat::Z_PIXMAP, frame, 0, 0, size.width, size.height, !0).ok()?.reply().ok()?;
        let (width, height) = (size.width as u32, size.height as u32);
        if image.data.len() != (width * height * 4) as usize {
            return None;
        }
        let rgba = image.data.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0], if image.depth == 32 { p[3] } else { 255 }]).collect();
        let shot = Shot { rgba, width, height, scale };
        // A frame may itself be wider than what it says is there.
        let at = self.connection.translate_coordinates(window, frame, 0, 0).ok()?.reply().ok()?;
        let inner = self.connection.get_geometry(window).ok()?.reply().ok()?;
        let (x, y) = ((at.dst_x as i32 - edges.left).max(0), (at.dst_y as i32 - edges.top).max(0));
        let (w, h) = (inner.width as i32 + edges.left + edges.right, inner.height as i32 + edges.top + edges.bottom);
        shot.crop(Area { x: x as u32, y: y as u32, w: w.max(1) as u32, h: h.max(1) as u32 }.within(width, height)?)
    }
}
