//! Windows' own text fields, placed where the page has an entry.

use super::node::{Entry, Node, What};
use super::paint::{Color, Rect, WHITE};
use super::window::Ui;
use std::cell::{Cell, RefCell};
use std::rc::Rc;
use windows::Win32::Foundation::*;
use windows::Win32::Graphics::Gdi::*;
use windows::Win32::UI::Controls::*;
use windows::Win32::UI::Input::KeyboardAndMouse::*;
use windows::Win32::UI::Shell::{DefSubclassProc, SetWindowSubclass};
use windows::Win32::UI::WindowsAndMessaging::*;
use windows::core::{HSTRING, w};

struct Field {
    name: &'static str,
    window: HWND,
    /// The text the page gave it last.
    given: RefCell<String>,
    /// What it had when it was entered.
    before: RefCell<String>,
    place: Cell<Rect>,
    ink: Cell<Color>,
    brush: Cell<HBRUSH>,
    fill: Cell<Color>,
    font: HFONT,
}

impl Drop for Field {
    fn drop(&mut self) {
        // SAFETY: made below, and nobody else has them.
        unsafe {
            DestroyWindow(self.window).ok();
            let _ = DeleteObject(self.font.into());
            let _ = DeleteObject(self.brush.get().into());
        }
    }
}

#[derive(Default)]
pub struct Fields {
    all: RefCell<Vec<Rc<Field>>>,
    /// Gets the keys once it is there.
    wanted: Cell<Option<&'static str>>,
}

fn color_ref(color: Color) -> COLORREF {
    let part = |v: f32| (v * 255.0).round() as u32;
    COLORREF(part(color.r) | part(color.g) << 8 | part(color.b) << 16)
}

fn text_of(window: HWND) -> String {
    // SAFETY: the buffer has room for the text and the end.
    unsafe {
        let mut text = vec![0u16; GetWindowTextLengthW(window) as usize + 1];
        let length = GetWindowTextW(window, &mut text) as usize;
        String::from_utf16_lossy(&text[..length])
    }
}

/// The entries of a page that are seen whole. Windows would draw the others
/// over what covers them.
fn entries<'a>(node: &'a Node, seen: Rect, found: &mut Vec<(&'a Entry, &'a Node)>) {
    if node.is_off {
        return;
    }
    let place = node.place;
    if let What::Entry(entry) = &node.what
        && place.y >= seen.y
        && place.y + place.h <= seen.y + seen.h
    {
        found.push((entry, node));
    }
    let seen = if matches!(node.what, What::Scroll { .. }) { place } else { seen };
    node.children.iter().for_each(|child| entries(child, seen, found));
}

/// The keys a field leaves to its window.
extern "system" fn field_proc(window: HWND, message: u32, w: WPARAM, l: LPARAM, _id: usize, _data: usize) -> LRESULT {
    // SAFETY: the parent is one of the app's windows.
    let ui = unsafe { GetParent(window) }.ok().and_then(super::window::ui_of);
    if let Some(ui) = ui {
        let key = VIRTUAL_KEY(w.0 as u16);
        match message {
            WM_KEYDOWN if key == VK_TAB => {
                // SAFETY: it only reads the keyboard.
                ui.move_focus(unsafe { GetKeyState(VK_SHIFT.0 as i32) } < 0);
                return LRESULT(0);
            }
            WM_KEYDOWN if key == VK_RETURN || key == VK_ESCAPE => {
                if key == VK_RETURN {
                    ui.fields.end(&ui, window, true);
                }
                ui.key(key.0, 0);
                return LRESULT(0);
            }
            // The letters of those keys would only beep.
            WM_CHAR if matches!(w.0, 9 | 13 | 27) => return LRESULT(0),
            _ => {}
        }
    }
    // SAFETY: the rest is the field's own.
    unsafe { DefSubclassProc(window, message, w, l) }
}

impl Fields {
    fn get(&self, name: &str) -> Option<Rc<Field>> {
        self.all.borrow().iter().find(|field| field.name == name).cloned()
    }

    fn by_window(&self, window: HWND) -> Option<Rc<Field>> {
        self.all.borrow().iter().find(|field| field.window == window).cloned()
    }

    pub fn focused(&self) -> Option<&'static str> {
        // SAFETY: it only reads.
        let now = unsafe { GetFocus() };
        self.by_window(now).map(|field| field.name)
    }

    pub fn has_keys(&self, name: &str) -> bool {
        self.focused() == Some(name)
    }

    /// Now, or as soon as the page shows it.
    pub fn focus(&self, name: &'static str) {
        if self.get(name).is_none() {
            self.wanted.set(Some(name));
        }
        if let Some(field) = self.get(name) {
            // SAFETY: a field of this window; all of it is chosen.
            unsafe {
                SetFocus(Some(field.window)).ok();
                SendMessageW(field.window, EM_SETSEL, Some(WPARAM(0)), Some(LPARAM(-1)));
            }
        }
    }

    /// Writes `text` over what is chosen in the field.
    pub fn insert(&self, name: &str, text: &str) {
        if let Some(field) = self.get(name) {
            let text = HSTRING::from(text);
            // SAFETY: the text lives through the call.
            unsafe {
                SendMessageW(field.window, EM_REPLACESEL, Some(WPARAM(1)), Some(LPARAM(text.as_ptr() as isize)));
                SetFocus(Some(field.window)).ok();
            }
        }
    }

    /// The keys go back to the window.
    pub fn leave(&self, ui: &Ui) {
        if self.focused().is_some() {
            // SAFETY: this thread's own window.
            unsafe { SetFocus(Some(ui.hwnd)) }.ok();
        }
    }

    /// Makes, moves and takes away the fields as the page has them now.
    pub fn follow(&self, ui: &Rc<Ui>, tree: &Node) {
        let mut wanted = vec![];
        entries(tree, tree.place, &mut wanted);
        let gone: Vec<Rc<Field>> = self.all.borrow_mut().extract_if(.., |field| !wanted.iter().any(|(entry, _)| entry.name == field.name)).collect();
        // Their last messages must not find them borrowed.
        drop(gone);
        for (entry, node) in wanted {
            let field = match self.get(entry.name) {
                Some(field) => field,
                None => {
                    let Some(field) = make(ui, entry) else { continue };
                    let field = Rc::new(field);
                    self.all.borrow_mut().push(field.clone());
                    field
                }
            };
            field.ink.set(node.ink.unwrap_or(WHITE));
            let fill = node.fill.unwrap_or_default();
            if field.fill.replace(fill) != fill {
                // SAFETY: the old brush is not in use between messages.
                let old = field.brush.replace(unsafe { CreateSolidBrush(color_ref(fill)) });
                unsafe { let _ = DeleteObject(old.into()); }
            }
            if *field.given.borrow() != entry.text && self.focused() != Some(entry.name) {
                field.given.replace(entry.text.clone());
                // SAFETY: the text lives through the call.
                unsafe { SetWindowTextW(field.window, &HSTRING::from(entry.text.as_str())) }.ok();
            }
            if field.place.replace(node.place) != node.place {
                let dots = ui.dots();
                let (line, side) = (17.0, if entry.digits { 3.0 } else { 8.0 });
                let place = node.place;
                let px = |v: f32| (v * dots).round() as i32;
                // SAFETY: a field of this window.
                unsafe { MoveWindow(field.window, px(place.x + side), px(place.y + (place.h - line) / 2.0), px(place.w - 2.0 * side), px(line), true) }.ok();
            }
        }
        self.focus_wanted();
    }

    fn focus_wanted(&self) {
        if let Some(name) = self.wanted.take() {
            self.focus(name);
        }
    }

    /// Tells the page if the field was changed since it was entered.
    fn end(&self, ui: &Rc<Ui>, window: HWND, always: bool) {
        let Some(field) = self.by_window(window) else { return };
        let text = text_of(window);
        if (always || *field.before.borrow() != text)
            && let Some(page) = ui.page()
        {
            field.before.replace(text.clone());
            field.given.replace(text.clone());
            page.edited(ui, field.name, &text, true);
        }
        ui.again();
    }

    pub fn heard(&self, ui: &Rc<Ui>, what: u32, window: HWND) {
        let Some(field) = self.by_window(window) else { return };
        match what {
            EN_SETFOCUS => {
                field.before.replace(text_of(window));
                ui.again();
            }
            EN_KILLFOCUS => self.end(ui, window, false),
            EN_CHANGE => {
                let text = text_of(window);
                // Not what the page wrote itself.
                if *field.given.borrow() != text
                    && let Some(page) = ui.page()
                {
                    page.edited(ui, field.name, &text, false);
                    ui.again();
                }
            }
            _ => {}
        }
    }

    pub fn color(&self, dc: HDC, window: HWND) -> Option<LRESULT> {
        let field = self.by_window(window)?;
        // SAFETY: Windows asks for the colours of a field it is about to draw.
        unsafe {
            SetTextColor(dc, color_ref(field.ink.get()));
            SetBkColor(dc, color_ref(field.fill.get()));
        }
        Some(LRESULT(field.brush.get().0 as isize))
    }
}

fn make(ui: &Ui, entry: &Entry) -> Option<Field> {
    let mut style = WS_CHILD | WS_VISIBLE | WINDOW_STYLE(ES_AUTOHSCROLL as u32);
    if entry.digits {
        style |= WINDOW_STYLE((ES_NUMBER | ES_CENTER) as u32);
    }
    if entry.secret {
        style |= WINDOW_STYLE(ES_PASSWORD as u32);
    }
    // SAFETY: a child of this window; its texts live through the calls.
    unsafe {
        let window = CreateWindowExW(WINDOW_EX_STYLE(0), w!("EDIT"), &HSTRING::from(entry.text.as_str()), style, 0, 0, 10, 10, Some(ui.hwnd), None, None, None).ok()?;
        let font = CreateFontW(-(13.0 * ui.dots()).round() as i32, 0, 0, 0, 400, 0, 0, 0, DEFAULT_CHARSET, OUT_DEFAULT_PRECIS, CLIP_DEFAULT_PRECIS, CLEARTYPE_QUALITY, 0, w!("Segoe UI"));
        SendMessageW(window, WM_SETFONT, Some(WPARAM(font.0 as usize)), Some(LPARAM(1)));
        SendMessageW(window, EM_SETLIMITTEXT, Some(WPARAM(entry.most as usize)), None);
        if !entry.hint.is_empty() {
            let hint = HSTRING::from(entry.hint.as_str());
            SendMessageW(window, EM_SETCUEBANNER, Some(WPARAM(1)), Some(LPARAM(hint.as_ptr() as isize)));
        }
        let _ = SetWindowSubclass(window, Some(field_proc), 1, 0);
        Some(Field { name: entry.name, window, given: RefCell::new(entry.text.clone()), before: RefCell::new(entry.text.clone()), place: Cell::default(), ink: Cell::new(WHITE), brush: Cell::default(), fill: Cell::default(), font })
    }
}
