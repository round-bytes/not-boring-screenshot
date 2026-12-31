//! Pictures of the screen: from the desktop's portal on Wayland, from the X
//! server itself on X11.

use gtk::gio;
use nbs_shell::Shot;
use x11rb::connection::Connection;
use x11rb::protocol::randr::ConnectionExt as _;
use x11rb::protocol::xproto::{ConnectionExt as _, ImageFormat};

/// The display under the pointer. The portal gives all displays in one picture.
pub async fn display() -> Result<Shot, String> {
    if std::env::var_os("WAYLAND_DISPLAY").is_some() {
        return portal().await;
    }
    gio::spawn_blocking(|| x11().map_err(|e| e.to_string())).await.unwrap_or_else(|_| Err("The capture failed".into()))
}

async fn portal() -> Result<Shot, String> {
    let request = ashpd::desktop::screenshot::Screenshot::request().interactive(false).modal(false);
    let answer = request.send().await.and_then(|request| request.response()).map_err(|e| e.to_string())?;
    let file = gio::prelude::FileExt::path(&gio::File::for_uri(answer.uri().as_str())).ok_or("The desktop gave no picture")?;
    let shot = std::fs::read(&file).map_err(|e| e.to_string()).and_then(|bytes| Shot::decode(&bytes));
    // The portal leaves its file behind.
    std::fs::remove_file(&file).ok();
    shot
}

fn x11() -> Result<Shot, Box<dyn std::error::Error>> {
    let (x, screen) = x11rb::connect(None)?;
    let root = x.setup().roots[screen].root;
    let pointer = x.query_pointer(root)?.reply()?;
    let monitors = x.randr_get_monitors(root, true)?.reply()?.monitors;
    let inside = |start: i16, length: u16, at: i16| (start as i32..start as i32 + length as i32).contains(&(at as i32));
    let under = monitors.iter().find(|m| inside(m.x, m.width, pointer.root_x) && inside(m.y, m.height, pointer.root_y));
    let m = under.or(monitors.first()).ok_or("There is no display")?;
    let image = x.get_image(ImageFormat::Z_PIXMAP, root, m.x, m.y, m.width, m.height, !0)?.reply()?;
    let (width, height) = (m.width as u32, m.height as u32);
    if image.data.len() != (width * height * 4) as usize {
        return Err(format!("Displays with {} bits of colour are not supported", image.depth).into());
    }
    let mut rgba = image.data;
    for pixel in rgba.as_chunks_mut::<4>().0 {
        pixel.swap(0, 2);
        pixel[3] = 255;
    }
    Ok(Shot { rgba, width, height, scale: 1.0 })
}
