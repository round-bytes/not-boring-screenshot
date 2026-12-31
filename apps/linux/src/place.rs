//! Puts a window at a place, on top and without taking the keyboard. GTK has no
//! call for this. It works on X11 and XWayland; layer shell comes later.

use gdk4_x11::{X11Display, X11Monitor, X11Surface};
use gtk::{gdk, prelude::*};
use nbs_shell::layout::Rect;
use x11rb::connection::Connection;
use x11rb::protocol::xproto::{ClientMessageEvent, ConfigureWindowAux, ConnectionExt, EventMask};

/// The first display without its panels, in points.
pub fn work_area() -> Rect {
    let monitor = gdk::Display::default().and_then(|display| display.monitors().item(0)).and_downcast::<gdk::Monitor>();
    let Some(monitor) = monitor else { return Rect::default() };
    let area = monitor.downcast_ref::<X11Monitor>().map_or_else(|| monitor.geometry(), |monitor| monitor.workarea());
    Rect { x: area.x().into(), y: area.y().into(), w: area.width().into(), h: area.height().into() }
}

/// Call before the window is shown for the first time.
pub fn prepare(window: &gtk::Window) {
    WidgetExt::realize(window);
    if let Some(surface) = window.surface().and_downcast::<X11Surface>() {
        surface.set_skip_taskbar_hint(true);
        surface.set_skip_pager_hint(true);
        // A window that nobody used does not get the keyboard.
        surface.set_user_time(0);
    }
}

pub fn float(window: &gtk::Window, frame: Rect) {
    let Some(surface) = window.surface().and_downcast::<X11Surface>() else { return };
    let scale = surface.scale_factor() as f64;
    if surface.display().is::<X11Display>() {
        // GTK has to have shown the window before another connection moves it.
        surface.display().sync();
        move_on_top(surface.xid() as u32, (frame.x * scale) as i32, (frame.y * scale) as i32).ok();
    }
}

fn move_on_top(window: u32, left: i32, top: i32) -> Result<(), Box<dyn std::error::Error>> {
    let (x, screen) = x11rb::connect(None)?;
    let atom = |name: &str| Ok::<_, Box<dyn std::error::Error>>(x.intern_atom(false, name.as_bytes())?.reply()?.atom);
    let state = atom("_NET_WM_STATE")?;
    // 1 adds the states; the last 1 says an app asks, not a person.
    let (above, everywhere) = (atom("_NET_WM_STATE_ABOVE")?, atom("_NET_WM_STATE_STICKY")?);
    let event = ClientMessageEvent::new(32, window, state, [1, above, everywhere, 1, 0]);
    x.send_event(false, x.setup().roots[screen].root, EventMask::SUBSTRUCTURE_REDIRECT | EventMask::SUBSTRUCTURE_NOTIFY, event)?;
    x.configure_window(window, &ConfigureWindowAux::new().x(left).y(top))?;
    x.flush()?;
    // An answered question proves that the server took what came before it.
    x.get_input_focus()?.reply()?;
    Ok(())
}
