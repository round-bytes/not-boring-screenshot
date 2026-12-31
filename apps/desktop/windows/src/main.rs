//! Openshot for Windows: Windows' own windows, drawn with Direct2D, around
//! what `openshot-shared` does.
#![windows_subsystem = "windows"]

mod dialogs;
mod keys;
mod later;
mod pages;
mod shell;
mod tray;
mod ui;

use openshot_shared as shared;
use shared::shell::AppHandle;
use std::cell::OnceCell;
use std::sync::LazyLock;
use windows::Win32::Foundation::*;
use windows::Win32::System::DataExchange::COPYDATASTRUCT;
use windows::Win32::System::LibraryLoader::GetModuleHandleW;
use windows::Win32::System::Ole::{OleInitialize, OleUninitialize};
use windows::Win32::System::Threading::{CreateMutexW, GetCurrentProcess, TerminateProcess};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PCWSTR, w};

const CLASS: PCWSTR = w!("OpenshotMain");

thread_local! {
    static APP: OnceCell<AppHandle> = const { OnceCell::new() };
    /// Sent to every window when the taskbar was started again.
    static TASKBAR: u32 = unsafe { RegisterWindowMessageW(w!("TaskbarCreated")) };
}

fn app() -> Option<AppHandle> {
    APP.with(|app| app.get().cloned())
}

/// The hidden window's: work from other threads, the tray, the shortcuts, and
/// a second start of the app.
extern "system" fn main_proc(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    match message {
        later::WM_WORK => later::run_one(),
        WM_TIMER => later::ring(w.0),
        tray::WM_TRAY => {
            if let Some(app) = app() {
                tray::heard(&app, l);
            }
        }
        WM_HOTKEY => {
            if let (Some(app), Some(action)) = (app(), keys::action(w.0)) {
                shared::actions::act(&app, &action);
            }
        }
        WM_COPYDATA => {
            // SAFETY: Windows keeps what the other copy sent until this returns.
            let sent = unsafe {
                let sent = &*(l.0 as *const COPYDATASTRUCT);
                std::slice::from_raw_parts(sent.lpData.cast::<u8>(), sent.cbData as usize)
            };
            let arguments: Vec<String> = String::from_utf8_lossy(sent).split('\0').map(String::from).collect();
            if let Some(app) = app() {
                later::post(move || shared::started_again(&app, &arguments));
            }
        }
        // The installer asks for this before it replaces the app.
        WM_CLOSE => {
            if let Some(app) = app() {
                app.shell().quit();
            }
        }
        _ if message == TASKBAR.with(|message| *message) => tray::show(),
        // SAFETY: the rest is Windows'.
        _ => return unsafe { DefWindowProcW(window, message, w, l) },
    }
    LRESULT(0)
}

/// Hands the arguments to the copy that runs already.
fn hand_over(arguments: &[String]) {
    let sent = arguments.join("\0");
    let data = COPYDATASTRUCT { dwData: 1, cbData: sent.len() as u32, lpData: sent.as_ptr().cast_mut().cast() };
    // SAFETY: the text lives through the call. The other copy may come to the front.
    unsafe {
        for _ in 0..20 {
            if let Ok(window) = FindWindowW(CLASS, None) {
                let mut other = 0;
                GetWindowThreadProcessId(window, Some(&mut other));
                AllowSetForegroundWindow(other).ok();
                SendMessageW(window, WM_COPYDATA, None, Some(LPARAM(&raw const data as isize)));
                return;
            }
            // It may just be starting.
            std::thread::sleep(std::time::Duration::from_millis(100));
        }
    }
}

fn run(arguments: Vec<String>) -> windows::core::Result<()> {
    // SAFETY: the window procedure lives as long as the app; each call is checked.
    unsafe {
        OleInitialize(None)?;
        let instance = GetModuleHandleW(None)?;
        RegisterClassW(&WNDCLASSW { lpfnWndProc: Some(main_proc), hInstance: instance.into(), lpszClassName: CLASS, ..Default::default() });
        // Not a window for messages only: those are not told of the taskbar.
        let window = CreateWindowExW(WS_EX_TOOLWINDOW, CLASS, w!("Openshot"), WS_POPUP, 0, 0, 0, 0, None, None, Some(instance.into()), None)?;
        later::begin(window);
        ui::style::read();
        let app = AppHandle::new(shell::Native::new());
        APP.with(|own| own.set(app.clone()).ok());
        tray::show();
        shared::start(&app, arguments);
        let mut message = MSG::default();
        while GetMessageW(&mut message, None, 0, 0).as_bool() {
            let _ = TranslateMessage(&message);
            DispatchMessageW(&message);
        }
        shared::actions::stop_all(&app);
        tray::hide();
        shell::destroy_all();
        OleUninitialize();
    }
    Ok(())
}

fn main() {
    LazyLock::force(&shared::LOCAL_OFFSET);
    let arguments: Vec<String> = std::env::args().collect();
    // SAFETY: Windows frees the name when the app ends.
    let is_second = unsafe { CreateMutexW(None, true, w!("Local\\com.roundbytes.Openshot")).is_ok() && GetLastError() == ERROR_ALREADY_EXISTS };
    if is_second {
        return hand_over(&arguments);
    }
    if let Err(error) = run(arguments) {
        eprintln!("{error}");
        std::process::exit(1);
    }
    // Work beside the windows must not keep the app alive. Nor must the graphics
    // libraries: cleaning up after them as the app ends can take for ever.
    // SAFETY: nothing of ours is left to do.
    unsafe { TerminateProcess(GetCurrentProcess(), 0) }.ok();
}
