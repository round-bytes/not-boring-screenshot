//! `Shell` with Windows' own windows. They live on the main thread; every
//! call from another thread is handed over to it, in order.

use crate::dialogs::{self, Asks, filter};
use crate::later::{main_window, post};
use crate::ui::menu;
use crate::ui::style::theme;
use crate::ui::window::{Ui, ui_of, window_proc};
use crate::{keys, pages, tray};
use openshot_shared::menus::Entry;
use openshot_shared::shell::{AppHandle, Filter, Kind, NewWindow, Page, Screen, Shell};
use openshot_shared::windows::{Frame, PANEL_TITLE};
use serde_json::Value;
use std::cell::{Cell, RefCell};
use std::collections::{BTreeMap, HashMap};
use std::path::{Path, PathBuf};
use std::rc::Rc;
use std::sync::{Arc, Mutex, Once, mpsc};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Dwm::{DWMWA_USE_IMMERSIVE_DARK_MODE, DwmSetWindowAttribute};
use windows::Win32::Graphics::Gdi::{EnumDisplayMonitors, GetMonitorInfoW, HDC, HMONITOR, MONITORINFO};
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Registry::*;
use windows::Win32::System::Threading::GetCurrentThreadId;
use windows::Win32::UI::HiDpi::{AdjustWindowRectExForDpi, GetDpiForMonitor, MDT_EFFECTIVE_DPI};
use windows::Win32::UI::Input::KeyboardAndMouse::SetFocus;
use windows::Win32::UI::Shell::{ILCreateFromPathW, ILFree, SHOpenFolderAndSelectItems, ShellExecuteW};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{BOOL, HSTRING, PCWSTR, w};

const CLASS: PCWSTR = w!("OpenshotWindow");
const LOGIN: PCWSTR = w!("Software\\Microsoft\\Windows\\CurrentVersion\\Run");

struct Open {
    window: HWND,
    takes_keys: bool,
}

thread_local! {
    static OPEN: RefCell<BTreeMap<String, Open>> = const { RefCell::new(BTreeMap::new()) };
    /// The window the user was in before one of the panels took the keys.
    static BEFORE: Cell<HWND> = const { Cell::new(HWND(std::ptr::null_mut())) };
}

type Handles = Arc<Mutex<HashMap<String, isize>>>;

/// The shell; other threads ask it for the windows' places.
pub struct Native {
    handles: Handles,
    main: u32,
}

fn with<T>(label: &str, run: impl FnOnce(&Open) -> T) -> Option<T> {
    let open = OPEN.with_borrow(|all| all.get(label).map(|open| Open { ..*open }));
    open.map(|open| run(&open))
}

/// Takes a window away for good.
pub fn destroy(label: &str) {
    let open = OPEN.with_borrow_mut(|all| all.remove(label));
    if let Some(open) = open {
        // SAFETY: this thread made it.
        unsafe {
            // Windows would give the keys to the next window of the app: a card.
            if is_panel(open.window) && GetForegroundWindow() == open.window {
                let before = BEFORE.get();
                if !IsWindow(Some(before)).as_bool() || !SetForegroundWindow(before).as_bool() {
                    let _ = SetForegroundWindow(main_window());
                }
            }
            DestroyWindow(open.window).ok();
        }
    }
}

/// Closes every window without asking: the app is leaving.
pub fn destroy_all() {
    let all: Vec<String> = OPEN.with_borrow(|all| all.keys().cloned().collect());
    all.iter().for_each(|label| destroy(label));
}

fn is_panel(window: HWND) -> bool {
    // SAFETY: it only reads.
    ui_of(window).is_some() && unsafe { GetWindowLongPtrW(window, GWL_EXSTYLE) } & WS_EX_TOOLWINDOW.0 as isize != 0
}

/// The title bar, light or dark as the user's apps are.
pub fn wear_theme(window: HWND) {
    let is_dark = BOOL::from(theme().is_dark);
    // SAFETY: four bytes, as Windows wants them. Older versions do not know it.
    unsafe { DwmSetWindowAttribute(window, DWMWA_USE_IMMERSIVE_DARK_MODE, (&raw const is_dark).cast(), 4) }.ok();
}

fn register_class() {
    static ONCE: Once = Once::new();
    ONCE.call_once(|| {
        // SAFETY: the procedure lives as long as the app.
        unsafe {
            let class = WNDCLASSEXW {
                cbSize: size_of::<WNDCLASSEXW>() as u32, style: CS_DBLCLKS, lpfnWndProc: Some(window_proc), hInstance: GetModuleHandleW(None).map(Into::into).unwrap_or_default(),
                hIcon: tray::icon(SM_CXICON), hIconSm: tray::icon(SM_CXSMICON), lpszClassName: CLASS, ..Default::default()
            };
            RegisterClassExW(&class);
        }
    });
}

fn monitors() -> Vec<Screen> {
    extern "system" fn found(monitor: HMONITOR, _: HDC, _: *mut RECT, to: LPARAM) -> BOOL {
        let mut info = MONITORINFO { cbSize: size_of::<MONITORINFO>() as u32, ..Default::default() };
        let (mut dpi, mut same) = (96, 96);
        // SAFETY: `to` is the list below, which waits for this.
        unsafe {
            if GetMonitorInfoW(monitor, &mut info).as_bool() {
                GetDpiForMonitor(monitor, MDT_EFFECTIVE_DPI, &mut dpi, &mut same).ok();
                let frame = |r: RECT| Frame { x: r.left as f64, y: r.top as f64, w: (r.right - r.left) as f64, h: (r.bottom - r.top) as f64 };
                (*(to.0 as *mut Vec<Screen>)).push(Screen { frame: frame(info.rcMonitor), work: frame(info.rcWork), scale: dpi as f64 / 96.0 });
            }
        }
        true.into()
    }
    let mut screens: Vec<Screen> = vec![];
    // SAFETY: the list outlives the call.
    unsafe { let _ = EnumDisplayMonitors(None, None, Some(found), LPARAM(&raw mut screens as isize)); }
    screens
}

fn pointer() -> (f64, f64) {
    let mut at = POINT::default();
    // SAFETY: it only writes the point.
    unsafe { GetCursorPos(&mut at) }.ok();
    (at.x as f64, at.y as f64)
}

/// Where a window of `size` points goes: the middle of the pointer's screen.
fn middle((w, h): (f64, f64), style: WINDOW_STYLE) -> (i32, i32, i32, i32) {
    let screens = monitors();
    let (x, y) = pointer();
    let screen = screens.iter().find(|s| s.frame.holds(x, y)).or(screens.first()).copied().unwrap_or(Screen { frame: Frame::default(), work: Frame { x: 0.0, y: 0.0, w: 1280.0, h: 720.0 }, scale: 1.0 });
    let mut rect = RECT { left: 0, top: 0, right: (w * screen.scale) as i32, bottom: (h * screen.scale) as i32 };
    // SAFETY: it only changes the rectangle.
    unsafe { AdjustWindowRectExForDpi(&mut rect, style, false, WINDOW_EX_STYLE(0), (screen.scale * 96.0) as u32) }.ok();
    let (w, h) = ((rect.right - rect.left).min(screen.work.w as i32), (rect.bottom - rect.top).min(screen.work.h as i32));
    ((screen.work.x + (screen.work.w - w as f64) / 2.0) as i32, (screen.work.y + (screen.work.h - h as f64) / 2.0) as i32, w, h)
}

fn build(app: &AppHandle, new: &NewWindow) -> Option<Rc<Ui>> {
    register_class();
    // The frozen screen is seen through nowhere, and drawn faster so.
    let is_overlay = matches!(new.page, Page::Overlay { .. });
    let (style, more, title, (x, y, w, h), takes_keys, is_private) = match &new.kind {
        Kind::Panel { frame, takes_keys, is_private } => {
            // One that asked for no keys gets them by a click only, never
            // because another window is closed.
            let more = WS_EX_TOPMOST | WS_EX_TOOLWINDOW | if is_overlay { WINDOW_EX_STYLE(0) } else { WS_EX_LAYERED } | if *takes_keys { WINDOW_EX_STYLE(0) } else { WS_EX_NOACTIVATE };
            (WS_POPUP | WS_CLIPCHILDREN, more, PANEL_TITLE, (frame.x.round() as i32, frame.y.round() as i32, frame.w.round() as i32, frame.h.round() as i32), *takes_keys, *is_private)
        }
        Kind::Ordinary { title, size, resizable } => {
            let style = WS_OVERLAPPED | WS_CAPTION | WS_SYSMENU | WS_MINIMIZEBOX | WS_CLIPCHILDREN | if *resizable { WS_THICKFRAME | WS_MAXIMIZEBOX } else { WINDOW_STYLE(0) };
            (style, WS_EX_APPWINDOW, title.as_str(), middle(*size, style), true, false)
        }
    };
    let is_panel = matches!(new.kind, Kind::Panel { .. });
    // SAFETY: the class is registered and the title lives through the call.
    let window = unsafe { CreateWindowExW(more, CLASS, &HSTRING::from(title), style, x, y, w, h, None, None, GetModuleHandleW(None).ok().map(Into::into), None) }.inspect_err(|error| eprintln!("no window: {error}")).ok()?;
    if is_private {
        // Older versions of Windows show it in pictures.
        // SAFETY: this thread's own window.
        unsafe { SetWindowDisplayAffinity(window, WDA_EXCLUDEFROMCAPTURE) }.ok();
    }
    wear_theme(window);
    let ui = Ui::new(app, &new.label, window, is_panel && !is_overlay);
    OPEN.with_borrow_mut(|all| all.insert(new.label.clone(), Open { window, takes_keys }));
    ui.set_page(pages::make(&ui, &new.page));
    Some(ui)
}

fn set_shown(open: &Open, shown: bool) {
    // SAFETY: this thread's own window.
    unsafe {
        let _ = ShowWindow(open.window, if !shown { SW_HIDE } else if open.takes_keys { SW_SHOW } else { SW_SHOWNOACTIVATE });
        if shown && open.takes_keys {
            // Over the panels that are there already.
            SetWindowPos(open.window, Some(HWND_TOP), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE).ok();
            to_front(open.window);
        }
    }
}

/// To the front with the keys. Windows allows it only to the app the user is
/// in, unless this thread shares its input with it for a moment.
pub fn to_front(window: HWND) {
    use windows::Win32::System::Threading::AttachThreadInput;
    // SAFETY: only while the call lasts.
    unsafe {
        let now = GetForegroundWindow();
        if !is_panel(now) {
            BEFORE.set(now);
        }
        let front = GetWindowThreadProcessId(now, None);
        let own = GetCurrentThreadId();
        let is_other = front != 0 && front != own && AttachThreadInput(own, front, true).as_bool();
        if IsIconic(window).as_bool() {
            let _ = ShowWindow(window, SW_RESTORE);
        }
        let _ = SetForegroundWindow(window);
        SetFocus(Some(window)).ok();
        if is_other {
            let _ = AttachThreadInput(own, front, false);
        }
    }
}

impl Native {
    /// On the main thread.
    pub fn new() -> Native {
        // SAFETY: it only reads.
        Native { handles: Arc::default(), main: unsafe { GetCurrentThreadId() } }
    }

    fn on(&self, label: &str, run: impl FnOnce(&Open) + Send + 'static) {
        let label = label.to_string();
        post(move || {
            with(&label, run);
        });
    }

    /// Runs `ask` on the main thread and waits for what comes of it.
    fn answer<T: Send + 'static>(&self, ask: impl FnOnce() -> T + Send + 'static) -> Option<T> {
        // SAFETY: it only reads.
        if unsafe { GetCurrentThreadId() } == self.main {
            return Some(ask());
        }
        let (answer, answered) = mpsc::channel();
        post(move || {
            answer.send(ask()).ok();
        });
        answered.recv().ok()
    }
}

impl Shell for Native {
    fn open(&self, app: &AppHandle, new: NewWindow) {
        let (app, handles) = (app.clone(), self.handles.clone());
        post(move || {
            // It may have been closed again already.
            if app.window(&new.label).is_none() {
                return;
            }
            destroy(&new.label);
            let Some(ui) = build(&app, &new) else { return app.is_closed(&new.label) };
            handles.lock().unwrap_or_else(|e| e.into_inner()).insert(new.label.clone(), ui.hwnd.0 as isize);
            // Drawn before it is seen.
            ui.draw();
            if app.window(&new.label).is_some_and(|window| window.is_visible()) {
                with(&new.label, |open| set_shown(open, true));
            }
        });
    }

    fn close(&self, label: &str) {
        let (label, handles) = (label.to_string(), self.handles.clone());
        post(move || {
            handles.lock().unwrap_or_else(|e| e.into_inner()).remove(&label);
            destroy(&label);
        });
    }

    fn place(&self, label: &str, frame: Frame) {
        self.on(label, move |open| {
            // SAFETY: this thread's own window.
            unsafe { SetWindowPos(open.window, None, frame.x.round() as i32, frame.y.round() as i32, frame.w.round() as i32, frame.h.round() as i32, SWP_NOZORDER | SWP_NOACTIVATE) }.ok();
            if let Some(ui) = ui_of(open.window) {
                ui.again();
            }
        });
    }

    fn set_shown(&self, label: &str, shown: bool) {
        self.on(label, move |open| set_shown(open, shown));
    }

    fn set_on_top(&self, label: &str, on: bool) {
        self.on(label, move |open| {
            // SAFETY: as above.
            unsafe { SetWindowPos(open.window, Some(if on { HWND_TOPMOST } else { HWND_NOTOPMOST }), 0, 0, 0, 0, SWP_NOMOVE | SWP_NOSIZE | SWP_NOACTIVATE) }.ok();
        });
    }

    fn set_click_through(&self, label: &str, on: bool) {
        self.on(label, move |open| {
            // SAFETY: as above.
            unsafe {
                let now = GetWindowLongPtrW(open.window, GWL_EXSTYLE);
                let through = WS_EX_TRANSPARENT.0 as isize;
                SetWindowLongPtrW(open.window, GWL_EXSTYLE, if on { now | through } else { now & !through });
            }
        });
    }

    fn focus(&self, label: &str) {
        self.on(label, |open| to_front(open.window));
    }

    fn frame(&self, label: &str) -> Option<Frame> {
        let window = *self.handles.lock().unwrap_or_else(|e| e.into_inner()).get(label)?;
        let mut rect = RECT::default();
        // SAFETY: it only writes the rectangle; a window that is gone is an error.
        unsafe { GetWindowRect(HWND(window as *mut _), &mut rect) }.ok()?;
        Some(Frame { x: rect.left as f64, y: rect.top as f64, w: (rect.right - rect.left) as f64, h: (rect.bottom - rect.top) as f64 })
    }

    fn tell(&self, event: &str, payload: Value) {
        let event = event.to_string();
        post(move || {
            let open: Vec<HWND> = OPEN.with_borrow(|all| all.values().map(|open| open.window).collect());
            for ui in open.into_iter().filter_map(ui_of) {
                if let Some(page) = ui.page() {
                    page.hears(&ui, &event, &payload);
                }
            }
        });
    }

    fn screens(&self) -> Vec<Screen> {
        monitors()
    }

    fn pointer(&self) -> (f64, f64) {
        pointer()
    }

    fn is_composited(&self) -> bool {
        true
    }

    fn pick_file(&self, kinds: Filter) -> Option<PathBuf> {
        let (kind, endings) = filter(kinds);
        dialogs::ask(Asks::File(kind, endings))
    }

    fn pick_folder(&self) -> Option<PathBuf> {
        dialogs::ask(Asks::Folder)
    }

    fn pick_new_file(&self, folder: &Path, name: &str, kinds: Filter) -> Option<PathBuf> {
        let (kind, endings) = filter(kinds);
        dialogs::ask(Asks::NewFile { folder: folder.into(), name: name.into(), kind, endings })
    }

    /// It is made each time it is opened.
    fn refresh_tray(&self) {}

    fn drag(&self, label: &str, file: PathBuf, picture: Vec<u8>, dropped: Box<dyn Fn() + Send>) {
        self.on(label, move |open| match dialogs::drag(open.window, &file, &picture) {
            Ok(true) => dropped(),
            Ok(false) => {}
            Err(error) => eprintln!("not dragged: {error}"),
        });
    }

    fn set_shortcuts(&self, _app: &AppHandle, shortcuts: &BTreeMap<String, String>) -> Vec<String> {
        let shortcuts = shortcuts.clone();
        self.answer(move || keys::take(&shortcuts)).unwrap_or_default()
    }

    fn starts_at_login(&self) -> bool {
        // SAFETY: it only looks whether the value is there.
        unsafe { RegGetValueW(HKEY_CURRENT_USER, LOGIN, w!("Openshot"), RRF_RT_REG_SZ, None, None, None) }.is_ok()
    }

    fn set_starts_at_login(&self, on: bool) -> Result<(), String> {
        if !on {
            // SAFETY: a value of the app's own.
            let gone = unsafe { RegDeleteKeyValueW(HKEY_CURRENT_USER, LOGIN, w!("Openshot")) };
            return if gone.is_ok() || gone == ERROR_FILE_NOT_FOUND { Ok(()) } else { Err(windows::core::Error::from(gone).message()) };
        }
        let program = std::env::current_exe().map_err(|error| error.to_string())?;
        let line: Vec<u16> = format!("\"{}\"", program.display()).encode_utf16().chain([0]).collect();
        // SAFETY: the text lives through the call, and its length is in bytes.
        unsafe { RegSetKeyValueW(HKEY_CURRENT_USER, LOGIN, w!("Openshot"), REG_SZ.0, Some(line.as_ptr().cast()), line.len() as u32 * 2) }.ok().map_err(|error| error.message())
    }

    fn open_with_system(&self, target: &str) -> Result<(), String> {
        // SAFETY: the texts live through the call. Above 32 it worked.
        let opened = unsafe { ShellExecuteW(None, w!("open"), &HSTRING::from(target), None, None, SW_SHOWNORMAL) };
        if opened.0 as isize > 32 { Ok(()) } else { Err(windows::core::Error::from_thread().message()) }
    }

    fn reveal(&self, path: &Path) {
        // SAFETY: the list is freed after its last use.
        unsafe {
            let item = ILCreateFromPathW(&HSTRING::from(path));
            if !item.is_null() {
                SHOpenFolderAndSelectItems(item, None, 0).ok();
                ILFree(Some(item));
            }
        }
    }

    fn show_menu(&self, app: &AppHandle, label: &str, entries: Vec<Entry>) {
        let app = app.clone();
        self.on(label, move |open| menu::context(&app, open.window, &entries));
    }

    fn notices_file(&self) -> Option<PathBuf> {
        Some(std::env::current_exe().ok()?.parent()?.join("THIRD-PARTY-NOTICES.txt")).filter(|file| file.exists())
    }

    fn quit(&self) {
        // SAFETY: the message loop ends.
        post(|| unsafe { PostQuitMessage(0) });
    }
}
