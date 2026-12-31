//! What GTK 4 leaves out: where a window is, over which others, and whether
//! it takes the keys. The window manager is asked for it over X11. Without
//! X11 all of it does nothing, and the compositor decides.

use openshot_shared::windows::Frame;
use std::collections::HashMap;
use std::sync::{LazyLock, Mutex};
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{AtomEnum, ClientMessageEvent, ConfigureWindowAux, ConnectionExt, EventMask, PropMode};
use x11rb::rust_connection::RustConnection;
use x11rb::wrapper::ConnectionExt as _;

pub struct Desktop {
    connection: RustConnection,
    root: u32,
    screen: usize,
    atoms: Mutex<HashMap<String, u32>>,
}

static DESKTOP: LazyLock<Option<Desktop>> = LazyLock::new(|| {
    let (connection, screen) = x11rb::connect(None).ok()?;
    let root = connection.setup().roots.get(screen)?.root;
    Some(Desktop { connection, root, screen, atoms: Mutex::default() })
});

pub fn desktop() -> Option<&'static Desktop> {
    DESKTOP.as_ref()
}

impl Desktop {
    fn atom(&self, name: &str) -> u32 {
        let mut atoms = self.atoms.lock().unwrap_or_else(|e| e.into_inner());
        if let Some(atom) = atoms.get(name) {
            return *atom;
        }
        let atom = self.connection.intern_atom(false, name.as_bytes()).ok().and_then(|c| c.reply().ok()).map_or(0, |r| r.atom);
        atoms.insert(name.into(), atom);
        atom
    }

    /// Before a panel is shown: it is no window to switch to.
    pub fn is_panel(&self, window: u32) {
        let (kind, utility) = (self.atom("_NET_WM_WINDOW_TYPE"), self.atom("_NET_WM_WINDOW_TYPE_UTILITY"));
        self.connection.change_property32(PropMode::REPLACE, window, kind, AtomEnum::ATOM, &[utility]).ok();
        self.connection.flush().ok();
    }

    fn ask(&self, window: u32, message: &str, data: [u32; 5]) {
        let event = ClientMessageEvent::new(32, window, self.atom(message), data);
        self.connection.send_event(false, self.root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, event).ok();
        self.connection.flush().ok();
    }

    /// Turns a state such as "ABOVE" or "SKIP_TASKBAR" on or off.
    pub fn set_state(&self, window: u32, state: &str, on: bool) {
        let atom = self.atom(&format!("_NET_WM_STATE_{state}"));
        self.ask(window, "_NET_WM_STATE", [on as u32, atom, 0, 2, 0]);
    }

    pub fn place(&self, window: u32, x: f64, y: f64) {
        // Bits 8 and 9: x and y are given. Static gravity: without a frame's size.
        self.ask(window, "_NET_MOVERESIZE_WINDOW", [10 | 1 << 8 | 1 << 9 | 2 << 12, x.round() as i32 as u32, y.round() as i32 as u32, 0, 0]);
        self.connection.configure_window(window, &ConfigureWindowAux::new().x(x.round() as i32).y(y.round() as i32)).ok();
        self.connection.flush().ok();
    }

    /// Brings a window to the front with the keys, as a taskbar would.
    pub fn activate(&self, window: u32) {
        self.ask(window, "_NET_ACTIVE_WINDOW", [2, 0, 0, 0, 0]);
    }

    pub fn frame(&self, window: u32) -> Option<Frame> {
        let size = self.connection.get_geometry(window).ok()?.reply().ok()?;
        let at = self.connection.translate_coordinates(window, self.root, 0, 0).ok()?.reply().ok()?;
        Some(Frame { x: at.dst_x as f64, y: at.dst_y as f64, w: size.width as f64, h: size.height as f64 })
    }

    pub fn pointer(&self) -> Option<(f64, f64)> {
        let at = self.connection.query_pointer(self.root).ok()?.reply().ok()?;
        Some((at.root_x as f64, at.root_y as f64))
    }

    /// The desktop without its panels.
    pub fn work_area(&self) -> Option<Frame> {
        let reply = self.connection.get_property(false, self.root, self.atom("_NET_WORKAREA"), AtomEnum::CARDINAL, 0, 4).ok()?.reply().ok()?;
        let v: Vec<f64> = reply.value32()?.map(|v| v as f64).collect();
        (v.len() == 4).then(|| Frame { x: v[0], y: v[1], w: v[2], h: v[3] })
    }

    pub fn is_composited(&self) -> bool {
        let owner = self.atom(&format!("_NET_WM_CM_S{}", self.screen));
        self.connection.get_selection_owner(owner).ok().and_then(|c| c.reply().ok()).is_some_and(|r| r.owner != 0)
    }
}

/// What both have.
pub fn shared_part(a: Frame, b: Frame) -> Option<Frame> {
    let (x, y) = (a.x.max(b.x), a.y.max(b.y));
    let (w, h) = ((a.x + a.w).min(b.x + b.w) - x, (a.y + a.h).min(b.y + b.h) - y);
    (w > 0.0 && h > 0.0).then_some(Frame { x, y, w, h })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn the_work_area_is_cut_to_a_screen() {
        let screen = Frame { x: 1920.0, y: 0.0, w: 1280.0, h: 1024.0 };
        let work = Frame { x: 0.0, y: 30.0, w: 3200.0, h: 1000.0 };
        assert_eq!(shared_part(screen, work), Some(Frame { x: 1920.0, y: 30.0, w: 1280.0, h: 994.0 }));
        assert_eq!(shared_part(screen, Frame { x: 0.0, y: 0.0, w: 10.0, h: 10.0 }), None);
    }
}
