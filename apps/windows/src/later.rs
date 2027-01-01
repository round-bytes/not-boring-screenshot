//! The windows live on the main thread. Work is handed over to it here, in
//! the order it was asked for, and done beside it where it takes long.

use openshot_shared::shell::AppHandle;
use std::any::Any;
use std::cell::{Cell, RefCell};
use std::collections::{HashMap, VecDeque};
use std::sync::Mutex;
use std::sync::atomic::{AtomicIsize, Ordering};
use std::time::Duration;
use windows::Win32::Foundation::{HWND, LPARAM, WPARAM};
use windows::Win32::UI::WindowsAndMessaging::{KillTimer, PostMessageW, SetTimer, WM_APP};

pub const WM_WORK: u32 = WM_APP + 1;

type Work = Box<dyn FnOnce() + Send>;
type Then = Box<dyn FnOnce(Box<dyn Any>)>;

static QUEUE: Mutex<VecDeque<Work>> = Mutex::new(VecDeque::new());
static MAIN: AtomicIsize = AtomicIsize::new(0);

thread_local! {
    static LAST: Cell<usize> = const { Cell::new(1) };
    static THEN: RefCell<HashMap<usize, Then>> = RefCell::default();
    static TIMERS: RefCell<HashMap<usize, Box<dyn FnOnce()>>> = RefCell::default();
}

pub fn main_window() -> HWND {
    HWND(MAIN.load(Ordering::Relaxed) as *mut _)
}

/// The hidden window that hears of new work.
pub fn begin(window: HWND) {
    MAIN.store(window.0 as isize, Ordering::Relaxed);
    wake();
}

fn wake() {
    let window = main_window();
    if !window.is_invalid() {
        // SAFETY: a message to a window that lives as long as the app.
        unsafe { PostMessageW(Some(window), WM_WORK, WPARAM(0), LPARAM(0)) }.ok();
    }
}

/// Runs `work` on the main thread, after what was asked for before.
pub fn post(work: impl FnOnce() + Send + 'static) {
    QUEUE.lock().unwrap_or_else(|e| e.into_inner()).push_back(Box::new(work));
    wake();
}

/// The hidden window got its message.
pub fn run_one() {
    let work = QUEUE.lock().unwrap_or_else(|e| e.into_inner()).pop_front();
    if let Some(work) = work {
        work();
    }
}

fn id() -> usize {
    LAST.with(|last| last.replace(last.get() + 1))
}

/// Does `work` beside the windows, then `then` with what came of it.
pub fn work<T: Send + 'static>(app: &AppHandle, work: impl FnOnce(&AppHandle) -> T + Send + 'static, then: impl FnOnce(T) + 'static) {
    let id = id();
    THEN.with_borrow_mut(|all| all.insert(id, Box::new(move |result| if let Ok(result) = result.downcast::<T>() { then(*result) })));
    let app = app.clone();
    std::thread::spawn(move || {
        let result = work(&app);
        post(move || {
            let then = THEN.with_borrow_mut(|all| all.remove(&id));
            if let Some(then) = then {
                then(Box::new(result));
            }
        });
    });
}

/// Runs `then` on the main thread after `time`. The number is for `cancel`.
pub fn after(time: Duration, then: impl FnOnce() + 'static) -> usize {
    let id = id();
    TIMERS.with_borrow_mut(|all| all.insert(id, Box::new(then)));
    // SAFETY: the window lives as long as the app.
    unsafe { SetTimer(Some(main_window()), id, time.as_millis() as u32, None) };
    id
}

pub fn cancel(id: usize) {
    // SAFETY: as above.
    unsafe { KillTimer(Some(main_window()), id) }.ok();
    TIMERS.with_borrow_mut(|all| all.remove(&id));
}

/// The hidden window's timer `id` is over.
pub fn ring(id: usize) {
    // SAFETY: as above.
    unsafe { KillTimer(Some(main_window()), id) }.ok();
    let then = TIMERS.with_borrow_mut(|all| all.remove(&id));
    if let Some(then) = then {
        then();
    }
}
