//! One window: what it shows, and what the pointer and the keys do in it.

use super::field::Fields;
use super::layout::{Scrolls, back, lay_out, under};
use super::node::{Align, Node, Turn, What, Words};
use super::paint::{AZURE, BLACK, Color, Paint, Rect, WHITE, factory};
use super::style;
use crate::keys;
use crate::later::post;
use openshot_shared::shell::AppHandle;
use serde_json::Value;
use std::cell::{Cell, OnceCell, RefCell};
use std::collections::{BTreeMap, HashMap};
use std::ffi::c_void;
use std::ops::Deref;
use std::rc::Rc;
use std::time::{Duration, Instant};
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Direct2D::Common::*;
use windows::Win32::Graphics::Direct2D::*;
use windows::Win32::Graphics::Dxgi::Common::DXGI_FORMAT_B8G8R8A8_UNORM;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::UI::Controls::*;
use windows::Win32::UI::HiDpi::GetDpiForWindow;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{PWSTR, w};
use windows_numerics::Matrix3x2;

/// Draw the window: posted, so that several changes are drawn once.
const WM_DRAW: u32 = WM_APP + 2;
const FRAME: usize = 1;

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Held {
    pub ctrl: bool,
    pub shift: bool,
    pub alt: bool,
}

impl Held {
    pub fn now() -> Held {
        // SAFETY: it only reads the keyboard.
        let down = |key: VIRTUAL_KEY| unsafe { GetKeyState(key.0 as i32) } < 0;
        Held { ctrl: down(VK_CONTROL), shift: down(VK_SHIFT), alt: down(VK_MENU) }
    }
}

#[derive(Clone, Copy, Debug, PartialEq)]
pub enum Moved {
    Down,
    Drag,
    Up,
    Hover,
}

/// What the pointer did on a node; `x` and `y` are from its corner.
#[derive(Clone, Copy, Debug)]
pub struct Pointer {
    pub what: Moved,
    pub x: f32,
    pub y: f32,
    pub w: f32,
    pub times: u32,
    pub held: Held,
}

/// A press that calls `run` with the page it is on.
pub fn on<T: 'static>(own: &Rc<T>, run: impl Fn(&Rc<T>, &Rc<Ui>) + 'static) -> impl Fn(&Rc<Ui>) + 'static {
    let own = own.clone();
    move |ui| run(&own, ui)
}

/// What a window is about.
pub trait Page {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node;
    /// `key` is lower case: a letter, a sign, "left", "enter", "escape" and
    /// so on. Whether it was used.
    fn key(self: Rc<Self>, _ui: &Rc<Ui>, _key: &str, _held: Held) -> bool {
        false
    }
    fn key_up(self: Rc<Self>, _ui: &Rc<Ui>, _key: &str) {}
    /// Before `key`, by the key's number.
    fn raw_key(self: Rc<Self>, _ui: &Rc<Ui>, _key: u16, _held: Held) -> bool {
        false
    }
    fn typed(self: Rc<Self>, _ui: &Rc<Ui>, _letter: char) {}
    /// Told what has changed: the name of it and its value.
    fn hears(self: Rc<Self>, _ui: &Rc<Ui>, _event: &str, _payload: &Value) {}
    /// Asked before the window is closed. Whether the page does it itself.
    fn closes(self: Rc<Self>, _ui: &Rc<Ui>) -> bool {
        false
    }
    /// Whether a click on it takes the keys from the app the user is in.
    fn takes_keys(&self) -> bool {
        true
    }
    fn active(self: Rc<Self>, _ui: &Rc<Ui>, _on: bool) {}
    /// A text field was changed; `ended` when it is left or Enter pressed.
    fn edited(self: Rc<Self>, _ui: &Rc<Ui>, _name: &'static str, _text: &str, _ended: bool) {}
}

struct Down {
    path: Vec<usize>,
    at: (f32, f32),
    times: u32,
}

#[derive(Clone, Copy)]
struct Ease {
    from: f32,
    to: f32,
    began: Instant,
    time: Duration,
}

impl Ease {
    fn now(&self) -> f32 {
        let part = (self.began.elapsed().as_secs_f32() / self.time.as_secs_f32().max(0.001)).min(1.0);
        self.from + (self.to - self.from) * (1.0 - (1.0 - part).powi(3))
    }
}

enum Surface {
    /// Seen through; Windows is given the finished picture.
    Clear { target: ID2D1DCRenderTarget, dc: HDC, bitmap: HBITMAP, old: HGDIOBJ, size: (i32, i32) },
    Solid(ID2D1HwndRenderTarget),
}

impl Drop for Surface {
    fn drop(&mut self) {
        if let Surface::Clear { dc, bitmap, old, .. } = self {
            // SAFETY: made by `clear_surface`, and nobody else has them.
            unsafe {
                SelectObject(*dc, *old);
                let _ = DeleteObject((*bitmap).into());
                let _ = DeleteDC(*dc);
            }
        }
    }
}

pub struct Ui {
    pub app: AppHandle,
    pub label: String,
    pub hwnd: HWND,
    is_clear: bool,
    page: OnceCell<Rc<dyn Page>>,
    tree: RefCell<Option<Rc<Node>>>,
    dots: Cell<f32>,
    surface: RefCell<Option<Surface>>,
    generation: Cell<usize>,
    asked: Cell<bool>,
    runs: Cell<bool>,
    at: Cell<Option<(f32, f32)>>,
    hover: RefCell<Vec<usize>>,
    names: RefCell<Vec<&'static str>>,
    down: RefCell<Option<Down>>,
    focus: RefCell<Option<Vec<usize>>>,
    eases: RefCell<HashMap<&'static str, Ease>>,
    pub scrolls: RefCell<Scrolls>,
    pub fields: Fields,
    tip: Cell<HWND>,
    said: RefCell<Vec<u16>>,
}

thread_local! {
    static WINDOWS: RefCell<BTreeMap<isize, Rc<Ui>>> = const { RefCell::new(BTreeMap::new()) };
    static GENERATION: Cell<usize> = const { Cell::new(0) };
}

pub fn ui_of(window: HWND) -> Option<Rc<Ui>> {
    WINDOWS.with_borrow(|all| all.get(&(window.0 as isize)).cloned())
}

pub fn find<'a>(node: &'a Node, path: &[usize]) -> Option<&'a Node> {
    match path {
        [] => Some(node),
        [first, rest @ ..] => find(node.children.get(*first)?, rest),
    }
}

/// The nodes on the way to `path`, the innermost first, with their paths.
fn chain<'a>(tree: &'a Node, path: &[usize]) -> Vec<(&'a Node, Vec<usize>)> {
    (0..=path.len()).rev().filter_map(|length| Some((find(tree, &path[..length])?, path[..length].to_vec()))).collect()
}

/// A point in the terms of the node at `path`.
fn within(tree: &Node, path: &[usize], (mut x, mut y): (f32, f32)) -> (f32, f32) {
    for length in 0..=path.len() {
        if let Some(node) = find(tree, &path[..length]) {
            (x, y) = back(node, x, y);
        }
    }
    (x, y)
}

fn low(l: LPARAM) -> i32 {
    (l.0 & 0xffff) as u16 as i16 as i32
}

fn high(l: LPARAM) -> i32 {
    ((l.0 >> 16) & 0xffff) as u16 as i16 as i32
}

impl Ui {
    pub fn new(app: &AppHandle, label: &str, hwnd: HWND, is_clear: bool) -> Rc<Ui> {
        let ui = Rc::new(Ui {
            app: app.clone(), label: label.into(), hwnd, is_clear, page: OnceCell::new(), tree: RefCell::default(), dots: Cell::new(1.0), surface: RefCell::default(), generation: Cell::new(0), asked: Cell::new(false), runs: Cell::new(false),
            at: Cell::new(None), hover: RefCell::default(), names: RefCell::default(), down: RefCell::default(), focus: RefCell::default(), eases: RefCell::default(), scrolls: RefCell::default(),
            fields: Fields::default(), tip: Cell::default(), said: RefCell::default(),
        });
        ui.read_dots();
        WINDOWS.with_borrow_mut(|all| all.insert(hwnd.0 as isize, ui.clone()));
        ui
    }

    pub fn set_page(self: &Rc<Self>, page: Rc<dyn Page>) {
        self.page.set(page).ok();
        self.again();
    }

    pub fn page(&self) -> Option<Rc<dyn Page>> {
        self.page.get().cloned()
    }

    fn read_dots(&self) {
        // SAFETY: the window is this one.
        self.dots.set(unsafe { GetDpiForWindow(self.hwnd) }.max(96) as f32 / 96.0);
    }

    /// Pixels in a point.
    pub fn dots(&self) -> f32 {
        self.dots.get()
    }

    /// The window's inside in points.
    pub fn size(&self) -> (f32, f32) {
        let (w, h) = self.pixels();
        (w as f32 / self.dots(), h as f32 / self.dots())
    }

    fn pixels(&self) -> (i32, i32) {
        let mut rect = RECT::default();
        // SAFETY: it only writes the rectangle.
        unsafe { GetClientRect(self.hwnd, &mut rect) }.ok();
        (rect.right, rect.bottom)
    }

    /// Has the window drawn again.
    pub fn again(&self) {
        if !self.asked.replace(true) {
            // SAFETY: a message to this window.
            unsafe { PostMessageW(Some(self.hwnd), WM_DRAW, WPARAM(0), LPARAM(0)) }.ok();
        }
    }

    /// Whether the pointer is on the node with this name, or in it.
    pub fn hovers(&self, name: &str) -> bool {
        self.names.borrow().contains(&name)
    }

    pub fn is_active(&self) -> bool {
        // SAFETY: it only reads.
        unsafe { GetForegroundWindow() == self.hwnd }
    }

    /// Goes to `to` over `time`, the first time from `first`. The window is
    /// drawn until it is there.
    pub fn ease(&self, name: &'static str, first: f32, to: f32, time: u64) -> f32 {
        let mut eases = self.eases.borrow_mut();
        let ease = eases.entry(name).or_insert(Ease { from: first, to: first, began: Instant::now(), time: Duration::ZERO });
        if ease.to != to {
            *ease = Ease { from: ease.now(), to, began: Instant::now(), time: Duration::from_millis(time) };
        }
        let now = ease.now();
        if ease.began.elapsed() < ease.time {
            self.next_frame();
        }
        now
    }

    /// Has the window drawn in a moment.
    pub fn next_frame(&self) {
        if !self.runs.replace(true) {
            // SAFETY: a timer of this window.
            unsafe { SetTimer(Some(self.hwnd), FRAME, 15, None) };
        }
    }

    /// Whether the window is still there, for what comes later.
    pub fn is_open(self: &Rc<Self>) -> bool {
        ui_of(self.hwnd).is_some_and(|now| Rc::ptr_eq(&now, self))
    }

    /// Runs `then` after `time`, if the window is still there.
    pub fn after(self: &Rc<Self>, time: u64, then: impl FnOnce(&Rc<Ui>) + 'static) -> usize {
        let ui = self.clone();
        crate::later::after(Duration::from_millis(time), move || if ui.is_open() { then(&ui) })
    }

    /// Does `work` beside the window, then `then` if it is still there.
    pub fn work<T: Send + 'static>(self: &Rc<Self>, work: impl FnOnce(&AppHandle) -> T + Send + 'static, then: impl FnOnce(&Rc<Ui>, T) + 'static) {
        let ui = self.clone();
        crate::later::work(&self.app, work, move |result| if ui.is_open() {
            then(&ui, result);
            ui.again();
        });
    }

    pub fn close(&self) {
        openshot_shared::windows::close(&self.app, &self.label);
    }

    /// The corner of the node under the pointer's press, on the screen, in
    /// pixels: a menu opens there.
    pub fn under_node(&self) -> (i32, i32) {
        let place = self.tree.borrow().as_ref().and_then(|tree| {
            let path = self.down.borrow().as_ref().map(|down| down.path.clone()).or_else(|| self.focus.borrow().clone())?;
            find(tree, &path).map(|node| node.place)
        });
        let place = place.unwrap_or_default();
        self.on_screen(place.x, place.y + place.h + 4.0)
    }

    pub fn on_screen(&self, x: f32, y: f32) -> (i32, i32) {
        let mut point = POINT { x: (x * self.dots()).round() as i32, y: (y * self.dots()).round() as i32 };
        // SAFETY: it only writes the point.
        unsafe { let _ = ClientToScreen(self.hwnd, &mut point); }
        (point.x, point.y)
    }

    // --- drawing

    fn update_hover(&self, tree: &Node) -> bool {
        let path = self.at.get().and_then(|(x, y)| under(tree, x, y)).unwrap_or_default();
        let is_over = self.at.get().is_some_and(|(x, y)| under(tree, x, y).is_some());
        let nodes = if is_over { chain(tree, &path) } else { vec![] };
        let names: Vec<&'static str> = nodes.iter().filter_map(|(node, _)| node.name).collect();
        let changed = *self.hover.borrow() != path || *self.names.borrow() != names;
        if changed {
            let hint = nodes.iter().find(|(node, _)| !node.hint.is_empty()).map_or("", |(node, _)| &node.hint);
            self.show_hint(hint);
            self.hover.replace(path);
            self.names.replace(names);
        }
        changed
    }

    pub fn draw(self: &Rc<Self>) {
        self.asked.set(false);
        let Some(page) = self.page() else { return };
        let (w, h) = self.size();
        if w < 1.0 || h < 1.0 {
            return;
        }
        let make = || {
            let mut tree = page.clone().view(self);
            lay_out(&mut tree, w, h, self.dots(), &mut self.scrolls.borrow_mut());
            tree
        };
        let mut tree = make();
        // What the pointer is on may have moved from under it.
        if self.update_hover(&tree) {
            tree = make();
        }
        let tree = Rc::new(tree);
        self.tree.replace(Some(tree.clone()));
        self.fields.follow(self, &tree);
        self.present(&tree);
    }

    fn present(self: &Rc<Self>, tree: &Node) {
        let size = self.pixels();
        let mut surface = self.surface.borrow_mut();
        let fits = match surface.as_ref() {
            Some(Surface::Clear { size: own, .. }) => *own == size,
            Some(Surface::Solid(target)) => {
                let wanted = D2D_SIZE_U { width: size.0 as u32, height: size.1 as u32 };
                // SAFETY: the target is this window's.
                unsafe { target.GetPixelSize() == wanted || target.Resize(&wanted).is_ok() }
            }
            None => false,
        };
        if !fits {
            surface.take();
            *surface = if self.is_clear { clear_surface(size) } else { solid_surface(self.hwnd, size) }.inspect_err(|error| eprintln!("no surface: {error}")).ok();
            self.generation.set(GENERATION.with(|last| last.replace(last.get() + 1)) + 1);
        }
        let Some(now) = surface.as_ref() else { return };
        // SAFETY: drawing on this window's own target, between begin and end.
        let ended = unsafe {
            let target: ID2D1RenderTarget = match now {
                Surface::Clear { target, dc, size, .. } => {
                    if target.BindDC(*dc, &RECT { left: 0, top: 0, right: size.0, bottom: size.1 }).is_err() {
                        return;
                    }
                    Deref::deref(target).clone()
                }
                Surface::Solid(target) => Deref::deref(target).clone(),
            };
            let dots = self.dots();
            target.SetDpi(96.0, 96.0);
            target.SetTransform(&Matrix3x2 { M11: dots, M12: 0.0, M21: 0.0, M22: dots, M31: 0.0, M32: 0.0 });
            target.SetTextAntialiasMode(D2D1_TEXT_ANTIALIAS_MODE_GRAYSCALE);
            target.BeginDraw();
            target.Clear(Some(&D2D1_COLOR_F::default()));
            let paint = Paint::new(target.clone(), self.generation.get(), dots);
            self.paint(&paint, tree, &mut vec![], WHITE, BLACK);
            target.EndDraw(None, None)
        };
        if ended.is_err() {
            // The graphics card was changed or lost: everything is made anew.
            surface.take();
            drop(surface);
            return self.again();
        }
        if let Surface::Clear { dc, size, .. } = now {
            let blend = BLENDFUNCTION { BlendOp: AC_SRC_OVER as u8, BlendFlags: 0, SourceConstantAlpha: 255, AlphaFormat: AC_SRC_ALPHA as u8 };
            // SAFETY: the bitmap in `dc` has this size.
            unsafe { UpdateLayeredWindow(self.hwnd, None, None, Some(&SIZE { cx: size.0, cy: size.1 }), Some(*dc), Some(&POINT::default()), COLORREF(0), Some(&blend), ULW_ALPHA) }.ok();
        }
    }

    fn paint(&self, paint: &Paint, node: &Node, path: &mut Vec<usize>, ink: Color, below: Color) {
        if node.opacity <= 0.0 {
            return;
        }
        let is_moved = node.shift != (0.0, 0.0) || node.zoom != 1.0;
        let opacity = node.opacity * if node.is_off { 0.4 } else { 1.0 };
        if is_moved {
            let (x, y) = (node.place.x, node.place.y);
            paint.transform(x - x * node.zoom + node.shift.0, y - y * node.zoom + node.shift.1, node.zoom, || paint.faint(opacity, || self.paint_one(paint, node, path, ink, below)));
        } else {
            paint.faint(opacity, || self.paint_one(paint, node, path, ink, below));
        }
    }

    fn paint_one(&self, paint: &Paint, node: &Node, path: &mut Vec<usize>, ink: Color, below: Color) {
        let place = node.place;
        let is_hovered = !node.is_off && self.at.get().is_some() && self.hover.borrow().starts_with(path) && !(path.is_empty() && self.hover.borrow().is_empty() && !node.is_solid());
        let ink = node.ink.unwrap_or(ink);
        if let Some(shadow) = node.shadow {
            paint.shadow(place, node.radius, shadow.blur, shadow.down, shadow.color);
        }
        let fill = node.hover.filter(|_| is_hovered).or(node.fill);
        if let Some(fill) = fill {
            paint.round(place, node.radius, fill);
        }
        let below = fill.filter(|fill| fill.a > 0.5).map_or(below, |fill| fill.alpha(1.0));
        if let Some((gap, width, color)) = node.ring {
            paint.border(place.grown(gap + width), node.radius + gap + width, width, color);
        }
        match &node.what {
            What::Words(words) => {
                let [top, right, bottom, left] = node.pad;
                let height = node.size.1 - top - bottom;
                let room = place.h - top - bottom;
                paint.words(words, Rect { x: place.x + left, y: place.y + top + ((room - height) / 2.0).max(0.0), w: place.w - left - right, h: height }, ink);
            }
            What::Draw(draw) => {
                paint.target_ink(ink, below, || if node.clips { paint.clipped(place, node.radius, || draw(paint, place)) } else { draw(paint, place) });
            }
            What::Entry(entry) if node.is_off => {
                let words = Words { text: if entry.secret { "•".repeat(entry.text.chars().count()) } else { entry.text.clone() }, lines: Some(1), ..plain("", 13.0, 400) };
                paint.words(&words, Rect { x: place.x + 8.0, y: place.y + (place.h - 17.0) / 2.0, w: place.w - 16.0, h: 17.0 }, ink);
            }
            What::Entry(entry) => {
                if self.fields.has_keys(entry.name) {
                    paint.border(place, node.radius, 2.0, AZURE);
                }
            }
            _ => {}
        }
        let mut inside = || {
            for (index, child) in node.children.iter().enumerate() {
                path.push(index);
                self.paint(paint, child, path, ink, below);
                path.pop();
            }
        };
        if node.clips { paint.clipped(place, node.radius, inside) } else { inside() }
        if let What::Scroll { name, across: false } = node.what
            && let Some(now) = self.scrolls.borrow().get(name)
            && now.full > now.view + 1.0
        {
            let length = (place.h * now.view / now.full).max(28.0);
            let at = place.y + 3.0 + (place.h - 6.0 - length) * now.at / (now.full - now.view);
            paint.round(Rect { x: place.x + place.w - 8.0, y: at, w: 5.0, h: length }, 2.5, ink.alpha(0.32));
        }
        if let Some((width, color)) = node.edge {
            paint.border(place, node.radius, width, color);
        }
        if self.focus.borrow().as_ref() == Some(path) && !matches!(node.what, What::Entry(_)) {
            paint.border(place.grown(3.0), node.radius + 3.0, 2.0, AZURE);
        }
    }

    // --- the hint

    fn show_hint(&self, hint: &str) {
        // SAFETY: a tooltip that is this window's; its text is kept in `said`
        // as long as the tooltip knows it.
        unsafe {
            let mut info = TTTOOLINFOW { cbSize: size_of::<TTTOOLINFOW>() as u32, uFlags: TTF_SUBCLASS | TTF_TRANSPARENT, hwnd: self.hwnd, uId: 1, ..Default::default() };
            let is_new = self.tip.get().is_invalid();
            if is_new {
                if hint.is_empty() {
                    return;
                }
                let style = WINDOW_STYLE(WS_POPUP.0 | TTS_ALWAYSTIP | TTS_NOPREFIX);
                let Ok(tip) = CreateWindowExW(WS_EX_TOPMOST | WS_EX_NOACTIVATE, w!("tooltips_class32"), None, style, 0, 0, 0, 0, Some(self.hwnd), None, None, None) else { return };
                self.tip.set(tip);
            }
            let tip = self.tip.get();
            let mut said: Vec<u16> = hint.encode_utf16().chain([0]).collect();
            info.lpszText = PWSTR(said.as_mut_ptr());
            info.rect = RECT { left: 0, top: 0, right: 32000, bottom: 32000 };
            SendMessageW(tip, TTM_POP, None, None);
            if is_new {
                SendMessageW(tip, TTM_SETMAXTIPWIDTH, None, Some(LPARAM((320.0 * self.dots()) as isize)));
                SendMessageW(tip, TTM_ADDTOOLW, None, Some(LPARAM(&raw const info as isize)));
            } else {
                SendMessageW(tip, TTM_UPDATETIPTEXTW, None, Some(LPARAM(&raw const info as isize)));
            }
            SendMessageW(tip, TTM_ACTIVATE, Some(WPARAM(!hint.is_empty() as usize)), None);
            self.said.replace(said);
        }
    }

    // --- the pointer

    fn point(&self, l: LPARAM) -> (f32, f32) {
        (low(l) as f32 / self.dots(), high(l) as f32 / self.dots())
    }

    fn tree(&self) -> Option<Rc<Node>> {
        self.tree.borrow().clone()
    }

    fn tell_pointer(self: &Rc<Self>, tree: &Node, path: &[usize], what: Moved, at: (f32, f32), times: u32) {
        let Some(node) = find(tree, path) else { return };
        if let Some(moves) = node.pointer.clone().filter(|_| !node.is_off) {
            let (x, y) = within(tree, path, at);
            moves(self, Pointer { what, x: x - node.place.x, y: y - node.place.y, w: node.place.w, times, held: Held::now() });
        }
    }

    fn pressed(self: &Rc<Self>, at: (f32, f32), times: u32) {
        let Some(tree) = self.tree() else { return };
        self.at.set(Some(at));
        self.update_hover(&tree);
        self.focus.take();
        self.fields.leave(self);
        let Some(path) = under(&tree, at.0, at.1) else { return };
        let Some((node, path)) = chain(&tree, &path).into_iter().find(|(node, _)| node.takes_presses()) else { return };
        if node.is_off {
            return;
        }
        self.down.replace(Some(Down { path: path.clone(), at, times }));
        // SAFETY: moves outside the window are heard until the release.
        unsafe { SetCapture(self.hwnd) };
        self.tell_pointer(&tree, &path, Moved::Down, at, times);
        if times == 2
            && let Some(twice) = node.twice.clone()
        {
            self.let_go();
            twice(self);
        }
        self.again();
    }

    /// Forgets the press.
    pub fn let_go(&self) {
        self.down.take();
        // SAFETY: this thread's own capture.
        unsafe { ReleaseCapture() }.ok();
    }

    fn moved(self: &Rc<Self>, at: (f32, f32)) {
        if self.at.replace(Some(at)).is_none() {
            let mut track = TRACKMOUSEEVENT { cbSize: size_of::<TRACKMOUSEEVENT>() as u32, dwFlags: TME_LEAVE, hwndTrack: self.hwnd, dwHoverTime: 0 };
            // SAFETY: Windows tells this window when the pointer leaves it.
            unsafe { TrackMouseEvent(&mut track) }.ok();
        }
        let Some(tree) = self.tree() else { return };
        let down = self.down.borrow().as_ref().map(|down| (down.path.clone(), down.at));
        if let Some((path, from)) = down {
            let Some(node) = find(&tree, &path) else { return };
            if node.pointer.is_some() {
                return self.tell_pointer(&tree, &path, Moved::Drag, at, 1);
            }
            let far = (at.0 - from.0).hypot(at.1 - from.1);
            if let Some(pull) = node.pull.clone().filter(|_| far > 5.0) {
                self.let_go();
                pull(self, Held::now());
            } else if node.moves_window && far > 2.0 {
                self.let_go();
                // SAFETY: Windows moves the window until the button is let go.
                unsafe { SendMessageW(self.hwnd, WM_NCLBUTTONDOWN, Some(WPARAM(HTCAPTION as usize)), None) };
            }
            return;
        }
        if self.update_hover(&tree) {
            self.again();
        }
        let path = self.hover.borrow().clone();
        if let Some((_, path)) = chain(&tree, &path).into_iter().find(|(node, _)| node.pointer.is_some()) {
            self.tell_pointer(&tree, &path, Moved::Hover, at, 0);
        }
    }

    fn released(self: &Rc<Self>, at: (f32, f32)) {
        let Some(down) = self.down.borrow().as_ref().map(|down| (down.path.clone(), down.times)) else { return };
        let Some(tree) = self.tree() else { return self.let_go() };
        let (path, times) = down;
        self.tell_pointer(&tree, &path, Moved::Up, at, times);
        let is_on = under(&tree, at.0, at.1).is_some_and(|now| now.starts_with(&path));
        if is_on
            && let Some(press) = find(&tree, &path).filter(|node| !node.is_off).and_then(|node| node.press.clone())
        {
            // A menu it opens has to know where it was pressed.
            // SAFETY: this thread's own capture.
            unsafe { ReleaseCapture() }.ok();
            press(self);
        }
        self.let_go();
        self.again();
    }

    fn other_pressed(self: &Rc<Self>, at: (f32, f32)) {
        let Some(tree) = self.tree() else { return };
        let Some(path) = under(&tree, at.0, at.1) else { return };
        if let Some(press) = chain(&tree, &path).into_iter().find_map(|(node, _)| node.other.clone()) {
            press(self);
            self.again();
        }
    }

    fn turned(self: &Rc<Self>, x: f32, y: f32, at: (f32, f32)) {
        let Some(tree) = self.tree() else { return };
        let Some(path) = under(&tree, at.0, at.1) else { return };
        let held = Held::now();
        for (node, path) in chain(&tree, &path) {
            if let Some(wheel) = &node.wheel {
                let (px, py) = within(&tree, &path, at);
                if wheel(self, Turn { x, y, at: (px - node.place.x, py - node.place.y), held }) {
                    return self.again();
                }
            }
            if let What::Scroll { name, across } = node.what {
                let mut scrolls = self.scrolls.borrow_mut();
                let now = scrolls.entry(name).or_default();
                let before = now.at;
                now.to(now.at + 56.0 * if across && x == 0.0 { y } else if across { x } else { y });
                if now.at != before {
                    drop(scrolls);
                    return self.again();
                }
            }
        }
    }

    fn cursor(&self) -> &'static str {
        let Some(tree) = self.tree() else { return "default" };
        let path = self.hover.borrow().clone();
        chain(&tree, &path).iter().find_map(|(node, _)| node.cursor).unwrap_or("default")
    }

    // --- the keys

    fn all_that_take_keys(tree: &Node) -> Vec<Vec<usize>> {
        fn walk(node: &Node, path: &mut Vec<usize>, found: &mut Vec<Vec<usize>>) {
            if node.opacity <= 0.0 || node.is_off {
                return;
            }
            if node.takes_keys() || matches!(node.what, What::Entry(_)) {
                found.push(path.clone());
            }
            for (index, child) in node.children.iter().enumerate() {
                path.push(index);
                walk(child, path, found);
                path.pop();
            }
        }
        let mut found = vec![];
        walk(tree, &mut vec![], &mut found);
        found
    }

    pub fn move_focus(self: &Rc<Self>, is_back: bool) {
        let Some(tree) = self.tree() else { return };
        let all = Self::all_that_take_keys(&tree);
        if all.is_empty() {
            return;
        }
        let now = self.fields.focused().and_then(|name| all.iter().position(|path| find(&tree, path).is_some_and(|node| matches!(&node.what, What::Entry(entry) if entry.name == name))));
        let now = now.or_else(|| self.focus.borrow().as_ref().and_then(|path| all.iter().position(|other| other == path)));
        let next = match (now, is_back) {
            (Some(now), false) => (now + 1) % all.len(),
            (Some(now), true) => (now + all.len() - 1) % all.len(),
            (None, false) => 0,
            (None, true) => all.len() - 1,
        };
        let path = all[next].clone();
        match find(&tree, &path).map(|node| &node.what) {
            Some(What::Entry(entry)) => {
                self.focus.take();
                self.fields.focus(entry.name);
            }
            _ => {
                self.fields.leave(self);
                self.focus.replace(Some(path));
            }
        }
        self.again();
    }

    /// Whether the key was used.
    pub fn key(self: &Rc<Self>, code: u16, scan: u32) -> bool {
        let Some(page) = self.page() else { return false };
        let held = Held::now();
        if page.clone().raw_key(self, code, held) {
            return true;
        }
        let Some(key) = keys::name_of(code, scan, held.shift) else { return false };
        let focused = self.tree().zip(self.focus.borrow().clone()).and_then(|(tree, path)| find(&tree, &path).map(|node| (node.press.clone(), node.step.clone())));
        if let Some((press, step)) = focused {
            if let Some(press) = press.filter(|_| key == "enter" || key == " ") {
                press(self);
                self.again();
                return true;
            }
            if let Some(step) = step.filter(|_| key == "left" || key == "right") {
                step(self, if key == "left" { -1.0 } else { 1.0 });
                self.again();
                return true;
            }
        }
        if page.key(self, &key, held) {
            self.again();
            return true;
        }
        if key == "tab" && !held.ctrl && !held.alt {
            self.move_focus(held.shift);
            return true;
        }
        false
    }
}

impl Paint {
    /// Drawings read the colour around them with `ink` and `below`.
    fn target_ink(&self, ink: Color, below: Color, inside: impl FnOnce()) {
        let before = INKS.replace((ink, below));
        inside();
        INKS.set(before);
    }

    pub fn ink(&self) -> Color {
        INKS.get().0
    }

    /// What the drawing lies on, for the parts cut out of it.
    pub fn below(&self) -> Color {
        INKS.get().1
    }
}

thread_local! {
    static INKS: Cell<(Color, Color)> = const { Cell::new((WHITE, BLACK)) };
}

fn pixel_format() -> D2D1_RENDER_TARGET_PROPERTIES {
    D2D1_RENDER_TARGET_PROPERTIES { pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_PREMULTIPLIED }, ..Default::default() }
}

fn clear_surface(size: (i32, i32)) -> windows::core::Result<Surface> {
    // SAFETY: each result is checked; `Surface` frees them.
    unsafe {
        let target = factory().CreateDCRenderTarget(&pixel_format())?;
        let dc = CreateCompatibleDC(None);
        let info = BITMAPINFO { bmiHeader: BITMAPINFOHEADER { biSize: size_of::<BITMAPINFOHEADER>() as u32, biWidth: size.0, biHeight: -size.1, biPlanes: 1, biBitCount: 32, ..Default::default() }, ..Default::default() };
        let mut bits: *mut c_void = std::ptr::null_mut();
        let bitmap = CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut bits, None, 0)?;
        let old = SelectObject(dc, bitmap.into());
        Ok(Surface::Clear { target, dc, bitmap, old, size })
    }
}

fn solid_surface(window: HWND, size: (i32, i32)) -> windows::core::Result<Surface> {
    let own = D2D1_HWND_RENDER_TARGET_PROPERTIES { hwnd: window, pixelSize: D2D_SIZE_U { width: size.0 as u32, height: size.1 as u32 }, presentOptions: D2D1_PRESENT_OPTIONS_NONE };
    let properties = D2D1_RENDER_TARGET_PROPERTIES { pixelFormat: D2D1_PIXEL_FORMAT { format: DXGI_FORMAT_B8G8R8A8_UNORM, alphaMode: D2D1_ALPHA_MODE_IGNORE }, ..Default::default() };
    // SAFETY: the window is alive.
    unsafe { factory().CreateHwndRenderTarget(&properties, &own) }.map(Surface::Solid)
}

fn load_cursor(name: &str) -> HCURSOR {
    let id = match name {
        "pointer" | "grab" | "grabbing" => IDC_HAND,
        "crosshair" | "cell" => IDC_CROSS,
        "text" => IDC_IBEAM,
        "move" | "all-scroll" => IDC_SIZEALL,
        "ew-resize" | "w-resize" | "e-resize" | "col-resize" => IDC_SIZEWE,
        "ns-resize" | "n-resize" | "s-resize" | "row-resize" => IDC_SIZENS,
        "nwse-resize" | "nw-resize" | "se-resize" => IDC_SIZENWSE,
        "nesw-resize" | "ne-resize" | "sw-resize" => IDC_SIZENESW,
        "not-allowed" => IDC_NO,
        "none" => return HCURSOR::default(),
        _ => IDC_ARROW,
    };
    // SAFETY: one of the system's own.
    unsafe { LoadCursorW(None, id) }.unwrap_or_default()
}

/// Every window of the app but the hidden one.
pub extern "system" fn window_proc(window: HWND, message: u32, w: WPARAM, l: LPARAM) -> LRESULT {
    let done = ui_of(window).and_then(|ui| heard(&ui, message, w, l));
    // SAFETY: what this window does not handle itself is Windows'.
    done.unwrap_or_else(|| unsafe { DefWindowProcW(window, message, w, l) })
}

fn heard(ui: &Rc<Ui>, message: u32, w: WPARAM, l: LPARAM) -> Option<LRESULT> {
    let done = Some(LRESULT(0));
    match message {
        WM_DRAW => {
            ui.draw();
            done
        }
        WM_TIMER if w.0 == FRAME => {
            ui.runs.set(false);
            // SAFETY: this window's timer.
            unsafe { KillTimer(Some(ui.hwnd), FRAME) }.ok();
            ui.draw();
            done
        }
        WM_PAINT if !ui.is_clear => {
            let mut paint = PAINTSTRUCT::default();
            // SAFETY: the two belong together.
            unsafe { BeginPaint(ui.hwnd, &mut paint) };
            ui.draw();
            unsafe { let _ = EndPaint(ui.hwnd, &paint); }
            done
        }
        WM_ERASEBKGND => Some(LRESULT(1)),
        WM_SIZE => {
            if ui.is_clear { ui.again() } else { ui.draw() }
            done
        }
        WM_DPICHANGED => {
            ui.read_dots();
            // SAFETY: Windows passes the rectangle it wants the window in.
            let rect = unsafe { *(l.0 as *const RECT) };
            if !ui.is_clear {
                unsafe { SetWindowPos(ui.hwnd, None, rect.left, rect.top, rect.right - rect.left, rect.bottom - rect.top, SWP_NOZORDER | SWP_NOACTIVATE) }.ok();
            }
            ui.again();
            done
        }
        WM_SETTINGCHANGE => {
            style::read();
            crate::shell::wear_theme(ui.hwnd);
            ui.again();
            None
        }
        WM_LBUTTONDOWN | WM_LBUTTONDBLCLK => {
            if !ui.is_active() && ui.page().is_some_and(|page| page.takes_keys()) {
                crate::shell::to_front(ui.hwnd);
            }
            ui.pressed(ui.point(l), if message == WM_LBUTTONDBLCLK { 2 } else { 1 });
            done
        }
        WM_MOUSEMOVE => {
            ui.moved(ui.point(l));
            done
        }
        WM_LBUTTONUP => {
            ui.released(ui.point(l));
            done
        }
        WM_RBUTTONUP => {
            ui.other_pressed(ui.point(l));
            done
        }
        WM_MOUSELEAVE => {
            ui.at.set(None);
            if let Some(tree) = ui.tree() {
                ui.update_hover(&tree);
            }
            ui.again();
            done
        }
        WM_MOUSEWHEEL | WM_MOUSEHWHEEL => {
            let notches = ((w.0 >> 16) & 0xffff) as u16 as i16 as f32 / WHEEL_DELTA as f32;
            let mut point = POINT { x: low(l), y: high(l) };
            // SAFETY: it only writes the point.
            unsafe { let _ = ScreenToClient(ui.hwnd, &mut point); }
            let at = (point.x as f32 / ui.dots(), point.y as f32 / ui.dots());
            if message == WM_MOUSEWHEEL { ui.turned(0.0, -notches, at) } else { ui.turned(notches, 0.0, at) }
            done
        }
        WM_SETCURSOR if low(l) == HTCLIENT as i32 => {
            // SAFETY: a cursor of the system's.
            unsafe { SetCursor(Some(load_cursor(ui.cursor()))) };
            Some(LRESULT(1))
        }
        WM_KEYDOWN | WM_SYSKEYDOWN => ui.key(w.0 as u16, ((l.0 >> 16) & 0xff) as u32).then_some(LRESULT(0)),
        // Windows tells only of its release.
        WM_KEYUP if w.0 as u16 == VK_SNAPSHOT.0 => {
            ui.key(w.0 as u16, 0);
            done
        }
        WM_MOUSEACTIVATE if ui.page().is_some_and(|page| !page.takes_keys()) => Some(LRESULT(MA_NOACTIVATE as isize)),
        WM_KEYUP => {
            if let (Some(page), Some(key)) = (ui.page(), keys::name_of(w.0 as u16, ((l.0 >> 16) & 0xff) as u32, false)) {
                page.key_up(ui, &key);
                ui.again();
            }
            done
        }
        // No menu, and no beep.
        WM_SYSCHAR if w.0 != 32 => done,
        WM_CHAR => {
            if let Some(page) = ui.page() {
                for letter in char::decode_utf16([w.0 as u16]).flatten() {
                    page.clone().typed(ui, letter);
                }
                ui.again();
            }
            done
        }
        WM_COMMAND => {
            ui.fields.heard(ui, (w.0 >> 16) as u32, HWND(l.0 as *mut _));
            done
        }
        WM_CTLCOLOREDIT | WM_CTLCOLORSTATIC => ui.fields.color(HDC(w.0 as *mut _), HWND(l.0 as *mut _)),
        WM_ACTIVATE => {
            let on = (w.0 & 0xffff) as u32 != WA_INACTIVE;
            // Not from inside the change of windows.
            let window = ui.hwnd.0 as isize;
            post(move || if let Some(ui) = ui_of(HWND(window as *mut _)) { page_active(&ui, on) });
            None
        }
        WM_CLOSE => {
            if ui.page().is_some_and(|page| page.closes(ui)) {
                return done;
            }
            ui.app.is_closed(&ui.label);
            crate::shell::destroy(&ui.label);
            done
        }
        WM_NCDESTROY => {
            WINDOWS.with_borrow_mut(|all| all.remove(&(ui.hwnd.0 as isize)));
            None
        }
        _ => None,
    }
}

fn page_active(ui: &Rc<Ui>, on: bool) {
    if let Some(page) = ui.page() {
        page.active(ui, on);
        ui.again();
    }
}

/// Where words go that stand alone in a drawing.
pub fn plain(text: &str, size: f32, weight: i32) -> Words {
    Words { text: text.into(), size, weight, lines: None, align: Align::Start, mono: false }
}
