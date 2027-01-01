//! Typing on the picture. The annotation itself is hidden meanwhile.

use super::Editor;
use gtk::prelude::*;
use openshot_shared::views::editor::hex;
use serde_json::{Value, json};
use std::rc::Rc;

pub struct Typing {
    field: gtk::TextView,
    look: gtk::CssProvider,
    id: Value,
    at: (f64, f64),
    style: Value,
}

fn written(field: &gtk::TextView) -> String {
    let buffer = field.buffer();
    buffer.text(&buffer.start_iter(), &buffer.end_iter(), false).to_string()
}

impl Editor {
    pub fn type_text(self: &Rc<Self>, edit: &Value) {
        let field = gtk::TextView::new();
        field.add_css_class("typing");
        field.set_accepts_tab(false);
        field.buffer().set_text(edit["text"].as_str().unwrap_or(""));
        let look = gtk::CssProvider::new();
        #[allow(deprecated)]
        field.style_context().add_provider(&look, gtk::STYLE_PROVIDER_PRIORITY_USER);
        self.canvas.sheet.put(&field, 0.0, 0.0);
        let number = |name: &str| edit[name].as_f64().unwrap_or(0.0);
        self.typing.replace(Some(Typing { field: field.clone(), look, id: edit["id"].clone(), at: (number("x"), number("y")), style: edit["style"].clone() }));
        let own = Rc::downgrade(self);
        field.buffer().connect_changed(move |_| if let Some(own) = own.upgrade() { own.place_typing() });
        self.place_typing();
        field.grab_focus();
        let buffer = field.buffer();
        buffer.select_range(&buffer.start_iter(), &buffer.end_iter());
    }

    /// The field in the size and the place the text will have.
    pub fn place_typing(&self) {
        let typing = self.typing.borrow();
        let Some(Typing { field, look, at, style, .. }) = typing.as_ref() else { return };
        let scale = self.state.borrow()["scale"].as_f64().unwrap_or(1.0);
        let size = style["font_size"].as_f64().unwrap_or(24.0) * scale * self.canvas.zoom();
        let is_mono = style["text_style"].as_str().is_some_and(|name| name.starts_with("mono"));
        let family = if is_mono { "monospace" } else { "Inter, sans-serif" };
        look.load_from_data(&format!("textview.typing, textview.typing text {{ font: 600 {size:.1}px {family}; color: #{}; background: none; caret-color: #1e88ff; }}", hex(&style["color"])));
        let layout = field.create_pango_layout(Some(&format!("{} ", written(field))));
        let mut font = gtk::pango::FontDescription::from_string(if is_mono { "monospace Semi-Bold" } else { "Inter, sans-serif Semi-Bold" });
        font.set_absolute_size(size * gtk::pango::SCALE as f64);
        layout.set_font_description(Some(&font));
        let (w, h) = layout.pixel_size();
        field.set_size_request(w + size as i32, h);
        let (x, y) = self.canvas.place_of(at.0, at.1);
        self.canvas.sheet.move_(field, x, y);
    }

    /// The colour or size chosen meanwhile.
    pub fn restyle_typing(&self, style: &Value) {
        if let Some(typing) = self.typing.borrow_mut().as_mut() {
            typing.style = style.clone();
        }
        self.place_typing();
    }

    /// Puts the text into the picture. Whether there was one.
    pub fn commit(self: &Rc<Self>) -> bool {
        let Some(typing) = self.typing.take() else { return false };
        let text = written(&typing.field);
        // Else the next button would have the keys.
        GtkWindowExt::set_focus(&self.window, None::<&gtk::Widget>);
        self.canvas.sheet.remove(&typing.field);
        self.op(json!({ "op": "commitText", "id": typing.id, "x": typing.at.0, "y": typing.at.1, "text": text }));
        true
    }
}
