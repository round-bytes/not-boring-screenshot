//! `Shell` with GTK 4. Its windows live on the main thread; every call from
//! another thread is handed over to it, in order.

use crate::desktop::{desktop, shared_part};
use crate::pages::{self, Page as Shown};
use crate::ui::post;
use global_hotkey::hotkey::HotKey;
use global_hotkey::{GlobalHotKeyEvent, GlobalHotKeyManager, HotKeyState};
use gtk::prelude::*;
use gtk::{gdk, gio, glib};
use openshot_shared::menus::Entry;
use openshot_shared::shell::{AppHandle, Filter, Kind, NewWindow, Page, Screen, Shell};
use openshot_shared::windows::Frame;
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::{Arc, Mutex, OnceLock, mpsc};

/// An open window.
struct Open {
    window: gtk::Window,
    page: Shown,
    /// Where a panel belongs; None for an ordinary window.
    frame: Cell<Option<Frame>>,
    is_above: Cell<bool>,
    lets_through: Cell<bool>,
    takes_keys: bool,
}

thread_local! {
    static OPEN: RefCell<BTreeMap<String, Rc<Open>>> = const { RefCell::new(BTreeMap::new()) };
}

fn open_one(label: &str) -> Option<Rc<Open>> {
    OPEN.with_borrow(|open| open.get(label).cloned())
}

pub fn window(label: &str) -> Option<gtk::Window> {
    open_one(label).map(|open| open.window.clone())
}

fn xid(window: &gtk::Window) -> Option<u32> {
    let surface = window.surface()?.downcast::<gdk4_x11::X11Surface>().ok()?;
    Some(surface.xid() as u32)
}

impl Open {
    fn scale(&self) -> f64 {
        self.window.scale_factor() as f64
    }

    /// Asks the window manager for everything a panel needs. It forgets it
    /// all when a window is hidden.
    fn arrange(&self) {
        if self.lets_through.get()
            && let Some(surface) = self.window.surface()
        {
            surface.set_input_region(Some(&gtk::cairo::Region::create()));
        }
        let (Some(desktop), Some(id)) = (desktop(), xid(&self.window)) else { return };
        desktop.set_state(id, "ABOVE", self.is_above.get());
        let Some(frame) = self.frame.get() else { return };
        desktop.set_state(id, "SKIP_TASKBAR", true);
        desktop.set_state(id, "SKIP_PAGER", true);
        // On every workspace.
        desktop.set_state(id, "STICKY", true);
        if !self.window.is_fullscreen() {
            desktop.place(id, frame.x, frame.y);
        }
        if self.takes_keys {
            desktop.activate(id);
        }
    }

    fn set_size(&self, frame: Frame) {
        let (w, h) = ((frame.w / self.scale()).round() as i32, (frame.h / self.scale()).round() as i32);
        self.page.root.set_size_request(w, h);
        self.window.set_default_size(w, h);
    }
}

pub struct Gtk {
    screens: Arc<Mutex<Vec<Screen>>>,
    ids: Arc<Mutex<HashMap<String, u32>>>,
    keys: Mutex<Option<GlobalHotKeyManager>>,
    held: Arc<Mutex<Vec<(HotKey, String)>>>,
}

impl Gtk {
    /// On the main thread, once GTK runs.
    pub fn new() -> Gtk {
        let screens: Arc<Mutex<Vec<Screen>>> = Arc::default();
        if let Some(display) = gdk::Display::default() {
            let monitors = display.monitors();
            let read = {
                let screens = screens.clone();
                move |monitors: &gio::ListModel| {
                    let found = monitors.iter::<gdk::Monitor>().flatten().map(|monitor| {
                        let (area, scale) = (monitor.geometry(), monitor.scale_factor() as f64);
                        let frame = Frame { x: area.x() as f64 * scale, y: area.y() as f64 * scale, w: area.width() as f64 * scale, h: area.height() as f64 * scale };
                        Screen { frame, work: frame, scale }
                    });
                    *screens.lock().unwrap_or_else(|e| e.into_inner()) = found.collect();
                }
            };
            read(&monitors);
            monitors.connect_items_changed(move |monitors, _, _, _| read(monitors));
        }
        Gtk { screens, ids: Arc::default(), keys: Mutex::new(GlobalHotKeyManager::new().ok()), held: Arc::default() }
    }
}

fn monitor_at(frame: Frame) -> Option<gdk::Monitor> {
    let monitors = gdk::Display::default()?.monitors();
    monitors.iter::<gdk::Monitor>().flatten().find(|monitor| {
        let (area, scale) = (monitor.geometry(), monitor.scale_factor() as f64);
        area.x() as f64 * scale == frame.x && area.y() as f64 * scale == frame.y
    })
}

fn build(app: &AppHandle, new: NewWindow) -> Rc<Open> {
    let NewWindow { label, page, kind } = new;
    let window = gtk::Window::new();
    let covers = matches!(page, Page::Overlay { .. } | Page::Dim { .. });
    let shown = pages::make(app, &window, &label, &page);
    window.set_child(Some(&shown.root));
    let (frame, takes_keys) = match &kind {
        Kind::Panel { frame, takes_keys, .. } => {
            window.set_decorated(false);
            window.set_title(Some(openshot_shared::windows::PANEL_TITLE));
            window.add_css_class("panel-window");
            (Some(*frame), *takes_keys)
        }
        Kind::Ordinary { title, size, resizable } => {
            window.set_title(Some(title));
            window.set_titlebar(Some(&gtk::HeaderBar::new()));
            window.set_default_size(size.0 as i32, size.1 as i32);
            window.set_resizable(*resizable);
            window.set_icon_name(Some("openshot"));
            window.add_css_class("solid");
            (None, true)
        }
    };
    let open = Rc::new(Open { window: window.clone(), page: shown, frame: Cell::new(frame), is_above: Cell::new(frame.is_some()), lets_through: Cell::new(false), takes_keys });
    if let Some(frame) = frame {
        open.set_size(frame);
        if covers {
            match monitor_at(frame) {
                Some(monitor) => window.fullscreen_on_monitor(&monitor),
                None => window.fullscreen(),
            }
        } else {
            window.set_resizable(false);
        }
        // Not seen before it is in its place.
        open.page.root.set_opacity(0.0);
    }
    window.connect_map({
        let open = Rc::downgrade(&open);
        move |_| {
            let Some(open) = open.upgrade() else { return };
            open.arrange();
            glib::timeout_add_local_once(std::time::Duration::from_millis(40), move || {
                open.arrange();
                if open.page.root.opacity() == 0.0 {
                    open.page.root.set_opacity(1.0);
                    open.page.root.add_css_class("arrived");
                }
            });
        }
    });
    window.connect_close_request({
        let (app, label) = (app.clone(), label.clone());
        move |_| {
            let open = open_one(&label);
            if let Some(ask) = open.as_ref().and_then(|open| open.page.on_close.as_ref()) {
                ask();
                return glib::Propagation::Stop;
            }
            OPEN.with_borrow_mut(|all| all.remove(&label));
            app.is_closed(&label);
            glib::Propagation::Proceed
        }
    });
    open
}

impl Shell for Gtk {
    fn open(&self, app: &AppHandle, new: NewWindow) {
        let (app, ids) = (app.clone(), self.ids.clone());
        post(move || {
            let label = new.label.clone();
            // It may have been closed again already.
            if app.window(&label).is_none() {
                return;
            }
            let open = build(&app, new);
            if let Some(old) = OPEN.with_borrow_mut(|all| all.insert(label.clone(), open.clone())) {
                old.window.destroy();
            }
            WidgetExt::realize(&open.window);
            if let Some(id) = xid(&open.window) {
                ids.lock().unwrap_or_else(|e| e.into_inner()).insert(label.clone(), id);
                if open.frame.get().is_some()
                    && let Some(desktop) = desktop()
                {
                    desktop.is_panel(id);
                }
                if !open.takes_keys
                    && let Some(surface) = open.window.surface().and_downcast::<gdk4_x11::X11Surface>()
                {
                    surface.set_user_time(0);
                }
            }
            if app.window(&label).is_some_and(|w| w.is_visible()) {
                open.window.set_visible(true);
            }
        });
    }

    fn close(&self, label: &str) {
        let (label, ids) = (label.to_string(), self.ids.clone());
        post(move || {
            ids.lock().unwrap_or_else(|e| e.into_inner()).remove(&label);
            if let Some(open) = OPEN.with_borrow_mut(|all| all.remove(&label)) {
                open.window.destroy();
            }
        });
    }

    fn place(&self, label: &str, frame: Frame) {
        let label = label.to_string();
        post(move || {
            if let Some(open) = open_one(&label) {
                open.frame.set(Some(frame));
                open.set_size(frame);
                open.arrange();
            }
        });
    }

    fn set_shown(&self, label: &str, shown: bool) {
        let label = label.to_string();
        post(move || {
            let Some(open) = open_one(&label) else { return };
            if !shown
                && open.frame.get().is_some()
                && let Some(now) = desktop().zip(xid(&open.window)).and_then(|(desktop, id)| desktop.frame(id))
            {
                open.frame.set(Some(now));
            }
            open.window.set_visible(shown);
        });
    }

    fn set_on_top(&self, label: &str, on: bool) {
        let label = label.to_string();
        post(move || {
            if let Some(open) = open_one(&label) {
                open.is_above.set(on);
                if let Some((desktop, id)) = desktop().zip(xid(&open.window)) {
                    desktop.set_state(id, "ABOVE", on);
                }
            }
        });
    }

    fn set_click_through(&self, label: &str, on: bool) {
        let label = label.to_string();
        post(move || {
            let Some(open) = open_one(&label) else { return };
            open.lets_through.set(on);
            if let Some(surface) = open.window.surface() {
                let whole = gtk::cairo::Region::create_rectangle(&gtk::cairo::RectangleInt::new(0, 0, surface.width(), surface.height()));
                surface.set_input_region(Some(&if on { gtk::cairo::Region::create() } else { whole }));
            }
        });
    }

    fn focus(&self, label: &str) {
        let label = label.to_string();
        post(move || {
            let Some(open) = open_one(&label) else { return };
            open.window.present();
            if let Some((desktop, id)) = desktop().zip(xid(&open.window)) {
                desktop.activate(id);
            }
        });
    }

    fn frame(&self, label: &str) -> Option<Frame> {
        let id = *self.ids.lock().unwrap_or_else(|e| e.into_inner()).get(label)?;
        desktop()?.frame(id)
    }

    fn tell(&self, event: &str, payload: Value) {
        let event = event.to_string();
        post(move || {
            let open: Vec<Rc<Open>> = OPEN.with_borrow(|all| all.values().cloned().collect());
            for open in open {
                if let Some(hear) = &open.page.hears {
                    hear(&event, &payload);
                }
            }
        });
    }

    fn screens(&self) -> Vec<Screen> {
        let work = desktop().and_then(|d| d.work_area());
        let screens = self.screens.lock().unwrap_or_else(|e| e.into_inner()).clone();
        screens.into_iter().map(|s| Screen { work: work.and_then(|w| shared_part(s.frame, w)).unwrap_or(s.frame), ..s }).collect()
    }

    fn pointer(&self) -> (f64, f64) {
        desktop().and_then(|d| d.pointer()).unwrap_or_default()
    }

    fn is_composited(&self) -> bool {
        desktop().is_none_or(|d| d.is_composited())
    }

    fn pick_file(&self, (name, endings): Filter) -> Option<PathBuf> {
        ask_for_file(gtk::FileChooserAction::Open, None, String::new(), Some(filter(name, endings)))
    }

    fn pick_folder(&self) -> Option<PathBuf> {
        ask_for_file(gtk::FileChooserAction::SelectFolder, None, String::new(), None)
    }

    fn pick_new_file(&self, folder: &Path, name: &str, (kind, endings): Filter) -> Option<PathBuf> {
        ask_for_file(gtk::FileChooserAction::Save, Some(folder.to_path_buf()), name.into(), Some(filter(kind, endings)))
    }

    fn refresh_tray(&self) {
        crate::tray::refresh();
    }

    fn drag(&self, label: &str, file: PathBuf, picture: Vec<u8>, dropped: Box<dyn Fn() + Send>) {
        let label = label.to_string();
        post(move || {
            drag(&label, &file, &picture, dropped);
        });
    }

    fn set_shortcuts(&self, app: &AppHandle, shortcuts: &BTreeMap<String, String>) -> Vec<String> {
        let keys = self.keys.lock().unwrap_or_else(|e| e.into_inner());
        let Some(manager) = keys.as_ref() else { return shortcuts.keys().cloned().collect() };
        listen(app, &self.held);
        let mut held = self.held.lock().unwrap_or_else(|e| e.into_inner());
        for (key, _) in held.drain(..) {
            manager.unregister(key).ok();
        }
        let mut refused = vec![];
        for (action, keys) in shortcuts {
            match keys.parse::<HotKey>() {
                Ok(key) if manager.register(key).is_ok() => held.push((key, action.clone())),
                _ => refused.push(action.clone()),
            }
        }
        refused
    }

    fn starts_at_login(&self) -> bool {
        autostart_file().is_some_and(|file| file.exists())
    }

    fn set_starts_at_login(&self, on: bool) -> Result<(), String> {
        let file = autostart_file().ok_or("no home folder")?;
        if !on {
            return if file.exists() { std::fs::remove_file(file).map_err(|e| e.to_string()) } else { Ok(()) };
        }
        let entry = format!("[Desktop Entry]\nType=Application\nName=Openshot\nIcon=openshot\nExec={}\nX-GNOME-Autostart-enabled=true\n", quoted_program());
        std::fs::create_dir_all(file.parent().expect("it is in a folder")).and_then(|()| std::fs::write(file, entry)).map_err(|e| e.to_string())
    }

    fn open_with_system(&self, target: &str) -> Result<(), String> {
        let target = if target.contains("://") { target.to_string() } else { gio::File::for_path(target).uri().to_string() };
        gio::AppInfo::launch_default_for_uri(&target, gio::AppLaunchContext::NONE).map_err(|e| e.to_string())
    }

    fn reveal(&self, path: &Path) {
        let uri = gio::File::for_path(path).uri().to_string();
        let arguments = (vec![uri], String::new()).to_variant();
        let shown = gio::bus_get_sync(gio::BusType::Session, gio::Cancellable::NONE).and_then(|bus| {
            bus.call_sync(Some("org.freedesktop.FileManager1"), "/org/freedesktop/FileManager1", "org.freedesktop.FileManager1", "ShowItems", Some(&arguments), None, gio::DBusCallFlags::NONE, 3000, gio::Cancellable::NONE)
        });
        if shown.is_err()
            && let Some(folder) = path.parent()
        {
            self.open_with_system(&folder.display().to_string()).ok();
        }
    }

    fn show_menu(&self, app: &AppHandle, label: &str, entries: Vec<Entry>) {
        let (app, label) = (app.clone(), label.to_string());
        post(move || {
            if let Some(open) = open_one(&label) {
                crate::ui::menu::context(&app, &open.page.root, &entries);
            }
        });
    }

    fn notices_file(&self) -> Option<PathBuf> {
        let beside = std::env::current_exe().ok()?.parent()?.join("THIRD-PARTY-NOTICES.md");
        [PathBuf::from("/usr/share/doc/openshot/THIRD-PARTY-NOTICES.md"), beside].into_iter().find(|file| file.exists())
    }

    fn quit(&self) {
        post(|| {
            if let Some(application) = gio::Application::default() {
                application.quit();
            }
        });
    }
}

/// Runs an action when its keys are pressed. Once for the app.
fn listen(app: &AppHandle, held: &Arc<Mutex<Vec<(HotKey, String)>>>) {
    static LISTENS: OnceLock<()> = OnceLock::new();
    LISTENS.get_or_init(|| {
        let (app, held) = (app.clone(), held.clone());
        GlobalHotKeyEvent::set_event_handler(Some(move |event: GlobalHotKeyEvent| {
            if event.state() != HotKeyState::Pressed {
                return;
            }
            let action = held.lock().unwrap_or_else(|e| e.into_inner()).iter().find(|(key, _)| key.id() == event.id()).map(|(_, action)| action.clone());
            if let Some(action) = action {
                openshot_shared::actions::act(&app, &action);
            }
        }));
    });
}

fn filter(name: &str, endings: &[&str]) -> (String, Vec<String>) {
    (name.into(), endings.iter().map(|ending| ending.to_string()).collect())
}

/// Shows the system's own file dialog and waits for its answer.
fn ask_for_file(action: gtk::FileChooserAction, folder: Option<PathBuf>, name: String, filter: Option<(String, Vec<String>)>) -> Option<PathBuf> {
    let (answer, answered) = mpsc::channel();
    post(move || {
        let parent = gtk::Window::list_toplevels().into_iter().filter_map(|w| w.downcast::<gtk::Window>().ok()).find(|w| w.is_active() && w.is_decorated());
        let dialog = gtk::FileChooserNative::new(None, parent.as_ref(), action, None, None);
        if let Some((kind, endings)) = filter {
            let filter = gtk::FileFilter::new();
            filter.set_name(Some(&kind));
            endings.iter().for_each(|ending| filter.add_suffix(ending));
            dialog.add_filter(&filter);
        }
        if let Some(folder) = folder.filter(|folder| folder.is_dir()) {
            dialog.set_current_folder(Some(&gio::File::for_path(folder))).ok();
        }
        if action == gtk::FileChooserAction::Save {
            dialog.set_current_name(&name);
        }
        // The dialog lives as long as something holds it.
        let held = Rc::new(RefCell::new(Some(dialog.clone())));
        dialog.connect_response(move |dialog, response| {
            let file = (response == gtk::ResponseType::Accept).then(|| dialog.file().and_then(|f| f.path())).flatten();
            answer.send(file).ok();
            held.take();
        });
        dialog.show();
    });
    answered.recv().ok().flatten()
}

fn drag(label: &str, file: &Path, picture: &[u8], dropped: Box<dyn Fn() + Send>) -> Option<()> {
    let window = window(label)?;
    let surface = window.surface()?;
    let pointer = surface.display().default_seat()?.pointer()?;
    let uri = format!("{}\r\n", gio::File::for_path(file).uri());
    let content = gdk::ContentProvider::for_bytes("text/uri-list", &glib::Bytes::from_owned(uri.into_bytes()));
    let drag = gdk::Drag::begin(&surface, &pointer, &content, gdk::DragAction::COPY, 0.0, 0.0)?;
    if let Ok(texture) = gdk::Texture::from_bytes(&glib::Bytes::from(picture)) {
        let image = gtk::Picture::for_paintable(&texture);
        image.set_opacity(0.85);
        gtk::DragIcon::for_drag(&drag).set_child(Some(&image));
        drag.set_hotspot(texture.width() / 2, texture.height() / 2);
    }
    // Kept until it ends.
    let held = Rc::new(RefCell::new(Some(drag.clone())));
    drag.connect_dnd_finished({
        let held = held.clone();
        move |_| {
            dropped();
            held.take();
        }
    });
    drag.connect_cancel(move |_, _| {
        held.take();
    });
    Some(())
}

fn autostart_file() -> Option<PathBuf> {
    Some(glib::user_config_dir().join("autostart/openshot.desktop"))
}

/// The program as a desktop entry wants it: in quotes, with some signs escaped.
fn quoted_program() -> String {
    let program = std::env::current_exe().map_or_else(|_| "openshot".into(), |path| path.display().to_string());
    let escaped: String = program.chars().flat_map(|c| if "\"`$\\".contains(c) { vec!['\\', c] } else { vec![c] }).collect();
    format!("\"{escaped}\"")
}

/// `openshot://` links come to this app, and KDE lets it take pictures of a
/// Wayland screen. A package brings its own entry.
pub fn install_link_handler() {
    if Path::new("/usr/share/applications/openshot.desktop").exists() {
        return;
    }
    let folder = glib::user_data_dir().join("applications");
    let entry = format!("[Desktop Entry]\nType=Application\nName=Openshot\nIcon=openshot\nExec={} %u\nNoDisplay=true\nMimeType=x-scheme-handler/openshot;\nX-KDE-Wayland-Interfaces=zkde_screencast_unstable_v1\n", quoted_program());
    let file = folder.join("openshot-links.desktop");
    if std::fs::read_to_string(&file).ok().as_deref() == Some(&entry) {
        return;
    }
    if std::fs::create_dir_all(&folder).and_then(|()| std::fs::write(&file, entry)).is_ok() {
        std::process::Command::new("xdg-mime").args(["default", "openshot-links.desktop", "x-scheme-handler/openshot"]).spawn().ok();
    }
}
