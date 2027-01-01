//! The Settings window: what each tab holds comes from `views::panes`.

use super::Page;
use super::welcome::app_icon;
use crate::ui::form::{answers, ask, check, list, slide, title};
use crate::ui::icon::icon;
use crate::ui::{button, clear, column, lines, on_keys, row, text_button, texture, words, work};
use gtk::prelude::*;
use gtk::{gdk, glib};
use openshot_shared::app::state;
use openshot_shared::settings_window as own;
use openshot_shared::shell::AppHandle;
use openshot_shared::shot::Shot;
use openshot_shared::strings::{filled, text};
use openshot_shared::views::panes::{self, Field, Part, Press, RECORDING, Sets, TABS};
use serde_json::{Value, json};
use std::cell::{Cell, RefCell};
use std::rc::Rc;

struct Settings {
    app: AppHandle,
    label: String,
    window: gtk::Window,
    over: gtk::Overlay,
    nav: gtk::Box,
    main: gtk::Box,
    scroll: gtk::ScrolledWindow,
    tab: Cell<&'static str>,
    recording: Cell<&'static str>,
    /// Takes the open question away.
    asked: RefCell<Option<Rc<dyn Fn()>>>,
    /// The action whose keys are awaited.
    hears: Cell<Option<&'static str>>,
}

fn known(tab: &str) -> &'static str {
    TABS.into_iter().find(|name| *name == tab).unwrap_or(TABS[0])
}

/// A key as the shortcuts write it; None for a modifier alone.
fn key_word(key: gdk::Key) -> Option<String> {
    let name = key.name()?.to_string();
    let word = match name.as_str() {
        "Print" | "Sys_Req" => "PrintScreen",
        "space" => "Space",
        "Left" => "ArrowLeft",
        "Right" => "ArrowRight",
        "Up" => "ArrowUp",
        "Down" => "ArrowDown",
        "Return" => "Enter",
        "Page_Up" => "PageUp",
        "Page_Down" => "PageDown",
        "minus" => "Minus",
        "equal" => "Equal",
        "comma" => "Comma",
        "period" => "Period",
        "slash" => "Slash",
        "semicolon" => "Semicolon",
        "apostrophe" => "Quote",
        "grave" => "Backquote",
        "bracketleft" => "BracketLeft",
        "bracketright" => "BracketRight",
        "backslash" => "Backslash",
        "Tab" | "Home" | "End" | "Insert" | "Pause" | "Delete" => &name,
        _ if name.len() == 1 && name.chars().all(|c| c.is_ascii_alphanumeric()) => return Some(name.to_uppercase()),
        _ if name.strip_prefix('F').is_some_and(|n| n.parse::<u8>().is_ok()) => &name,
        _ => return None,
    };
    Some(word.into())
}

fn shortcut(key: gdk::Key, held: gdk::ModifierType) -> Option<String> {
    let word = key_word(key)?;
    let mut parts: Vec<&str> = [(gdk::ModifierType::CONTROL_MASK, "Ctrl"), (gdk::ModifierType::SUPER_MASK, "Super"), (gdk::ModifierType::ALT_MASK, "Alt"), (gdk::ModifierType::SHIFT_MASK, "Shift")]
        .into_iter().filter(|(mask, _)| held.contains(*mask)).map(|(_, name)| name).collect();
    let alone = word == "PrintScreen" || word == "Pause" || (word.len() > 1 && word.starts_with('F'));
    if parts.is_empty() && !alone {
        return None;
    }
    parts.push(&word);
    Some(parts.join("+"))
}

fn labelled_row(label: &str) -> (gtk::Box, gtk::Box) {
    let whole = row(&["setting"], 17);
    let name = words(label, &[]);
    name.set_size_request(252, 25);
    name.set_xalign(1.0);
    name.set_wrap(true);
    name.set_max_width_chars(30);
    name.set_justify(gtk::Justification::Right);
    name.set_valign(gtk::Align::Start);
    let value = column(&[], 7);
    value.set_valign(gtk::Align::Center);
    whole.append(&name);
    whole.append(&value);
    (whole, value)
}

impl Settings {
    /// Draws the tab again, once the control that asked for it is done.
    fn again(self: &Rc<Self>) {
        let own = self.clone();
        glib::idle_add_local_once(move || own.show());
    }

    fn close(&self) {
        openshot_shared::windows::close(&self.app, &self.label);
    }

    fn setter(self: &Rc<Self>, sets: Sets) -> impl Fn(Value) + Clone + 'static {
        let own = self.clone();
        move |value| {
            panes::set(&own.app, sets, value);
            // These change what else is on the tab.
            if matches!(sets, Sets::Setting("autoCloseEnabled" | "windowBackground") | Sets::DriveFolder) {
                own.again();
            }
        }
    }

    fn field(self: &Rc<Self>, field: Field) -> gtk::Widget {
        match field {
            Field::Check { label, is_on, sets } => {
                let set = self.setter(sets);
                check(&label, is_on, move |on| set(json!(on))).upcast()
            }
            Field::List { options, chosen, is_wide, is_enabled, sets } => {
                let texts: Vec<String> = options.iter().map(|(_, text)| text.clone()).collect();
                let (set, own) = (self.setter(sets), self.clone());
                let list = list(&texts, chosen, move |index| match options.get(index) {
                    Some((Value::Null, _)) if sets == Sets::DriveFolder => own.name_folder(),
                    Some((value, _)) => set(value.clone()),
                    None => {}
                });
                list.set_sensitive(is_enabled);
                list.set_halign(gtk::Align::Start);
                if is_wide {
                    list.set_size_request(200, -1);
                }
                list.upcast()
            }
            Field::Slide { min, max, step, value, names, values, label, sets } => {
                let set = self.setter(sets);
                let slide = slide((min, max, step), value, &label, |_| {}, move |value| set(values.get(value as usize).cloned().unwrap_or(json!(value))));
                let whole = column(&["scale-field"], 2);
                whole.set_size_request(208, -1);
                whole.set_halign(gtk::Align::Start);
                whole.append(&slide);
                if !names.is_empty() {
                    let under = row(&["small"], 0);
                    let last = names.len() - 1;
                    for (index, name) in names.iter().enumerate() {
                        let slide = slide.clone();
                        let step = text_button(&["small"], name, move |_| slide.set_value(min + (max - min) * index as f64 / last as f64));
                        step.set_hexpand(true);
                        step.set_halign(if index == 0 { gtk::Align::Start } else if index == last { gtk::Align::End } else { gtk::Align::Center });
                        under.append(&step);
                    }
                    under.set_homogeneous(true);
                    whole.append(&under);
                }
                whole.upcast()
            }
            Field::Note(text) => lines(&text, &["soft", "small"], 42).upcast(),
            Field::Words(text) => {
                let said = words(&text, &[]);
                said.set_xalign(0.0);
                said.upcast()
            }
            Field::Under(text) => {
                let said = words(&text, &["soft", "small"]);
                said.set_xalign(0.0);
                said.set_size_request(48, -1);
                said.upcast()
            }
            Field::Button { text, press, is_link } => {
                let own = self.clone();
                let button = text_button(if is_link { &["link"] } else { &["plate"] }, &text, move |_| own.press(&press));
                button.set_halign(gtk::Align::Start);
                button.upcast()
            }
            Field::Together(fields) => {
                let together = row(&[], 10);
                fields.into_iter().for_each(|field| together.append(&self.field(field)));
                together.upcast()
            }
            Field::Looks(looks) => {
                let both = row(&[], 32);
                for (name, text, is_on) in looks {
                    let look = column(&[], 8);
                    let picture = column(&["look", name], 0);
                    if is_on {
                        picture.add_css_class("on");
                    }
                    picture.set_size_request(72, 54);
                    let small = column(&["small-window"], 0);
                    small.set_size_request(45, 32);
                    small.set_halign(gtk::Align::Center);
                    small.set_valign(gtk::Align::Center);
                    small.set_vexpand(true);
                    picture.append(&small);
                    // Not more than its own height, whatever is in it.
                    picture.set_vexpand(false);
                    look.append(&picture);
                    look.append(&words(&text, &[]));
                    let set = self.setter(Sets::Setting("windowBackground"));
                    both.append(&button(&[], &look, "", move |_| set(json!(name))));
                }
                both.upcast()
            }
        }
    }

    fn press(self: &Rc<Self>, press: &Press) {
        match press {
            Press::ExportFolder => {
                let own = self.clone();
                work(&self.app, own::choose_folder, move |folder| if folder.is_some() { own.again() });
            }
            Press::EditName => self.edit_name(),
            Press::Page(page) => own::open_page(&self.app, page),
            Press::Action(action) => own::run_action(&self.app, action.to_string()),
        }
    }

    fn part(self: &Rc<Self>, holder: &gtk::Box, part: Part) {
        match part {
            Part::Row(label, fields) => {
                let (whole, value) = labelled_row(&label);
                fields.into_iter().for_each(|field| value.append(&self.field(field)));
                holder.append(&whole);
            }
            Part::Rule => {
                let rule = crate::ui::line(gtk::Orientation::Horizontal);
                rule.set_margin_top(5);
                rule.set_margin_bottom(5);
                holder.append(&rule);
            }
            Part::After(actions) => holder.append(&self.after(actions)),
        }
    }

    fn after(self: &Rc<Self>, actions: Vec<(Option<&'static str>, Option<&'static str>, String)>) -> gtk::Grid {
        let table = gtk::Grid::new();
        table.add_css_class("after");
        table.set_halign(gtk::Align::Center);
        let head = [("settings.general.screenshotColumn", 0), ("settings.general.recordingColumn", 1), ("settings.general.action", 2)];
        for (key, column) in head {
            let name = words(&text(key), &["head"]);
            name.set_xalign(0.0);
            table.attach(&name, column, 0, 1, 1);
        }
        let settings = serde_json::to_value(state(&self.app).settings()).unwrap_or_default();
        for (index, (shot, movie, name)) in actions.into_iter().enumerate() {
            let line = index as i32 + 1;
            let shade = if index % 2 == 0 { "odd" } else { "even" };
            for (column, setting, key) in [(0, shot, "settings.general.actionScreenshots"), (1, movie, "settings.general.actionRecordings")] {
                let cell = row(&["cell", shade], 0);
                let inner: gtk::Widget = match setting {
                    Some(setting) => {
                        let set = self.setter(Sets::Setting(setting));
                        let box_ = check("", settings[setting] == true, move |on| set(json!(on)));
                        crate::ui::say(&box_, &filled(key, &[("action", &name)]));
                        box_.upcast()
                    }
                    None => words("–", &[]).upcast(),
                };
                inner.set_hexpand(true);
                inner.set_halign(gtk::Align::Center);
                cell.append(&inner);
                table.attach(&cell, column, line, 1, 1);
            }
            let said = words(&name, &["cell", shade]);
            said.set_xalign(0.0);
            table.attach(&said, 2, line, 1, 1);
        }
        table
    }

    fn rows(self: &Rc<Self>, tab: &str) -> gtk::Box {
        let rows = column(&["rows"], 14);
        panes::pane(&self.app, tab).into_iter().for_each(|part| self.part(&rows, part));
        rows
    }

    fn show(self: &Rc<Self>) {
        self.hears.set(None);
        let tab = self.tab.get();
        clear(&self.nav);
        for name in TABS {
            let both = column(&[], 3);
            both.append(&icon(panes::tab_icon(name), 20));
            both.append(&words(&panes::tab_name(name), &[]));
            let own = self.clone();
            let classes: &[&str] = if name == tab { &["on"] } else { &[] };
            self.nav.append(&button(classes, &both, "", move |_| own.go(name)));
        }
        clear(&self.main);
        match tab {
            "shortcuts" => self.shortcuts(),
            "recording" => {
                let segments = row(&["segments"], 0);
                segments.set_halign(gtk::Align::Center);
                for part in RECORDING {
                    let own = self.clone();
                    let classes: &[&str] = if part == self.recording.get() { &["on"] } else { &[] };
                    segments.append(&text_button(classes, &panes::recording_name(part), move |_| {
                        own.recording.set(part);
                        own.again();
                    }));
                }
                self.main.append(&segments);
                let rows = self.rows(&format!("recording/{}", self.recording.get()));
                rows.add_css_class("box");
                self.main.append(&rows);
            }
            "cloud" => {
                self.main.append(&self.cloud());
                self.main.append(&self.rows(tab));
                if !panes::drive(&self.app).is_built_in {
                    self.main.append(&self.own_client());
                }
            }
            "about" => {
                let head = row(&["about"], 16);
                head.set_halign(gtk::Align::Center);
                head.append(&app_icon(56));
                let told = column(&[], 2);
                told.set_valign(gtk::Align::Center);
                let name = words("Openshot", &["strong", "name"]);
                name.set_xalign(0.0);
                told.append(&name);
                told.append(&words(&filled("settings.about.version", &[("version", own::about_here(&self.app)["version"].as_str().unwrap_or(""))]), &["soft", "small"]));
                head.append(&told);
                self.main.append(&head);
                self.main.append(&self.rows(tab));
            }
            _ => self.main.append(&self.rows(tab)),
        }
    }

    fn go(self: &Rc<Self>, tab: &'static str) {
        if let Some(close) = self.asked.take() {
            close();
        }
        self.stop_hearing();
        self.tab.set(tab);
        let own = self.clone();
        glib::idle_add_local_once(move || {
            own.show();
            own.scroll.vadjustment().set_value(0.0);
        });
    }

    // --- the shortcuts

    fn stop_hearing(&self) {
        if self.hears.take().is_some() {
            own::listen_for_shortcuts(&self.app, true);
        }
    }

    fn shortcuts(self: &Rc<Self>) {
        if openshot_shared::desktop::is_wayland() {
            self.main.append(&lines(&text("desktop.wayland"), &["warn"], 90));
        }
        let list = column(&[], 0);
        let head = |sign: &str, name: &str| {
            let head = words(&format!("{sign}  {name}"), &["group"]);
            head.set_xalign(0.0);
            head
        };
        let line = |index: usize, name: &str, value: &gtk::Widget| {
            let line = row(&["key", if index % 2 == 0 { "odd" } else { "even" }], 0);
            let name = words(name, &[]);
            name.set_hexpand(true);
            name.set_xalign(0.0);
            line.append(&name);
            line.append(value);
            line
        };
        let shortcuts = state(&self.app).settings().shortcuts;
        for group in panes::shortcut_groups() {
            list.append(&head(group.sign, &group.title));
            for (index, (action, name)) in group.lines.into_iter().enumerate() {
                let now = shortcuts.get(action).filter(|keys| !keys.is_empty());
                let said = now.cloned().unwrap_or_else(|| text("desktop.recordShortcut"));
                let own = self.clone();
                let keys = text_button(&["keys"], &said, move |button| {
                    if own.hears.get().is_some() {
                        return;
                    }
                    own.hears.set(Some(action));
                    own::listen_for_shortcuts(&own.app, false);
                    button.set_child(Some(&words(&text("desktop.pressKeys"), &[])));
                    button.set_css_classes(&["bare", "keys", "hears"]);
                });
                if now.is_some() {
                    keys.add_css_class("set");
                }
                keys.set_tooltip_text(Some(&text("shortcutRecorder.hint")));
                list.append(&line(index, &name, keys.upcast_ref()));
            }
        }
        list.append(&head("✏️", &text("shortcutList.annotateTools")));
        for (index, (name, keys)) in panes::editor_keys().into_iter().enumerate() {
            let fixed = words(keys, &["soft"]);
            fixed.set_size_request(154, -1);
            list.append(&line(index, &name, fixed.upcast_ref()));
        }
        let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).height_request(440).child(&list).build();
        scroll.add_css_class("key-list");
        self.main.append(&scroll);
        let under = row(&["under"], 20);
        let set = self.setter(Sets::Setting("ignoreAfterCaptureInActionShortcuts"));
        let ignores = check(&text("settings.shortcuts.ignoreAfterCapture"), state(&self.app).settings().ignore_after_capture_in_action_shortcuts, move |on| set(json!(on)));
        ignores.set_hexpand(true);
        if let Some(label) = ignores.last_child().and_downcast::<gtk::Label>() {
            label.set_wrap(true);
        }
        under.append(&ignores);
        let (own, asked) = (self.clone(), Cell::new(false));
        let restore = text_button(&["plate"], &text("settings.shortcuts.restore"), move |button| {
            if !asked.replace(true) {
                button.set_child(Some(&words(&text("settings.shortcuts.restoreQuestion"), &[])));
                return;
            }
            own::restore_shortcuts(&own.app);
            own.again();
        });
        restore.set_tooltip_text(Some(&text("settings.shortcuts.restoreDetail")));
        under.append(&restore);
        self.main.append(&under);
    }

    /// A key while a shortcut is awaited. Escape keeps the old one.
    fn hear(self: &Rc<Self>, key: gdk::Key, code: u32, held: gdk::ModifierType) -> bool {
        let Some(action) = self.hears.get() else { return false };
        // The key as it is without Shift: "4" and not "$".
        let plain = WidgetExt::display(&self.window).translate_key(code, gdk::ModifierType::empty(), 0).map_or(key, |(plain, ..)| plain);
        let keys = match plain {
            gdk::Key::Escape => None,
            gdk::Key::BackSpace | gdk::Key::Delete if !held.intersects(gdk::ModifierType::CONTROL_MASK | gdk::ModifierType::ALT_MASK) => Some(String::new()),
            _ => match shortcut(plain, held) {
                Some(keys) => Some(keys),
                None => return true,
            },
        };
        let failed = keys.and_then(|keys| own::change_shortcut(&self.app, action, &keys).err());
        self.stop_hearing();
        self.show();
        if let Some(failed) = failed {
            self.main.prepend(&lines(&failed, &["warn"], 90));
        }
        true
    }

    // --- the file name

    fn edit_name(self: &Rc<Self>) {
        let content = column(&[], 13);
        content.append(&title(&text("settings.name.title")));
        let prompt = lines(&text("settings.name.prompt"), &[], 70);
        content.append(&prompt);
        let input = gtk::Entry::new();
        input.add_css_class("field");
        input.set_text(&state(&self.app).settings().name_template);
        content.append(&input);
        let tokens = gtk::FlowBox::builder().selection_mode(gtk::SelectionMode::None).max_children_per_line(7).column_spacing(6).row_spacing(6).build();
        for (token, name) in panes::name_tokens() {
            let input = input.clone();
            tokens.insert(&text_button(&["token"], &name, move |_| {
                if let Some((from, to)) = input.selection_bounds() {
                    input.delete_text(from, to);
                }
                let mut at = input.position();
                input.insert_text(token, &mut at);
                input.grab_focus_without_selecting();
                input.set_position(at);
            }), -1);
        }
        content.append(&tokens);
        let example = lines("", &["soft", "small"], 80);
        content.append(&example);
        let show = {
            let (app, example) = (self.app.clone(), example.clone());
            move |input: &gtk::Entry| example.set_label(&format!("{} {}.png", text("settings.name.example"), own::name_example(&app, input.text().into())))
        };
        show(&input);
        input.connect_changed(show);
        let settings = state(&self.app).settings();
        let both = row(&[], 10);
        for (name, key, is_on) in [("usesUtcInNames", "settings.name.useUtc", settings.uses_utc_in_names), ("removesIllegalCharacters", "settings.name.removeIllegal", settings.removes_illegal_characters)] {
            let set = self.setter(Sets::Setting(name));
            both.append(&check(&text(key), is_on, move |on| set(json!(on))));
        }
        content.append(&both);
        let own = self.clone();
        self.question(&content, &input, move |name| panes::set(&own.app, Sets::Setting("nameTemplate"), json!(name)));
    }

    /// The Google Drive folder that does not exist yet.
    fn name_folder(self: &Rc<Self>) {
        let content = column(&[], 13);
        content.append(&title(&text("settings.uploadFolderPrompt")));
        let input = gtk::Entry::new();
        input.add_css_class("field");
        input.set_max_length(100);
        input.set_placeholder_text(Some(&text("settings.uploadFolderName")));
        content.append(&input);
        let own = self.clone();
        self.question(&content, &input, move |name| openshot_shared::drive::drive_folder(&own.app, &name));
    }

    /// Asks for words; `done` gets them. The tab is drawn again after it.
    fn question(self: &Rc<Self>, content: &gtk::Box, input: &gtk::Entry, done: impl Fn(String) + 'static) {
        content.set_size_request(520, -1);
        let end = {
            let own = self.clone();
            Rc::new(move || {
                if let Some(close) = own.asked.take() {
                    close();
                }
                own.again();
            })
        };
        let cancel = text_button(&["pill"], &text("common.cancel"), {
            let end = end.clone();
            move |_| end()
        });
        let accept = text_button(&["pill", "main"], &text("common.done"), {
            let input = input.clone();
            move |_| {
                done(input.text().trim().to_string());
                end();
            }
        });
        accept.set_sensitive(!input.text().trim().is_empty());
        input.connect_changed({
            let accept = accept.clone();
            move |input| accept.set_sensitive(!input.text().trim().is_empty())
        });
        input.connect_activate({
            let accept = accept.clone();
            move |_| if accept.is_sensitive() { accept.emit_clicked() }
        });
        content.append(&answers(&[cancel, accept]));
        self.asked.replace(Some(ask(&self.over, content)));
        input.grab_focus();
    }

    // --- Google Drive

    fn cloud(self: &Rc<Self>) -> gtk::Box {
        let drive = panes::drive(&self.app);
        let head = column(&["cloud"], 16);
        head.set_halign(gtk::Align::Center);
        let logo = gtk::Image::new();
        if let Ok(shot) = Shot::decode(include_bytes!("../../../../core/crates/openshot-shared/icons/google-drive.png")) {
            logo.set_paintable(Some(&texture(&shot)));
        }
        logo.set_pixel_size(46);
        if drive.is_connected {
            crate::ui::say(&logo, &drive.status);
            logo.set_tooltip_text(Some(&drive.status));
        }
        head.append(&logo);
        if !drive.is_connected {
            let intro = lines(&text("cloud.driveIntro"), &[], 52);
            intro.set_justify(gtk::Justification::Center);
            intro.set_xalign(0.5);
            head.append(&intro);
        }
        let own = self.clone();
        let press = text_button(&["plate"], &drive.button, move |_| panes::drive_press(&own.app));
        press.set_sensitive(drive.is_enabled);
        press.set_halign(gtk::Align::Center);
        head.append(&press);
        if !drive.is_connected && !drive.status.is_empty() {
            head.append(&words(&drive.status, &["soft", "small"]));
        }
        head
    }

    /// For a build that brings no Google client.
    fn own_client(self: &Rc<Self>) -> gtk::Expander {
        let own_client = gtk::Expander::new(Some(&text("settings.cloud.advanced")));
        own_client.set_halign(gtk::Align::Center);
        let form = gtk::Grid::builder().row_spacing(12).column_spacing(12).margin_top(14).build();
        let id = gtk::Entry::new();
        id.add_css_class("field");
        id.set_text(&state(&self.app).settings().google_client_id);
        id.set_width_chars(44);
        let secret = gtk::PasswordEntry::new();
        for (line, key, field) in [(0, "settings.cloud.clientIdLabel", id.upcast_ref::<gtk::Widget>()), (1, "settings.cloud.clientSecretLabel", secret.upcast_ref())] {
            let name = words(&text(key), &[]);
            name.set_xalign(1.0);
            form.attach(&name, 0, line, 1, 1);
            form.attach(field, 1, line, 1, 1);
        }
        let ends = row(&[], 10);
        let own = self.clone();
        ends.append(&text_button(&["plate"], &text("common.saveShort"), move |_| {
            if let Err(error) = openshot_shared::drive::drive_client(&own.app, id.text().trim(), secret.text().trim()) {
                openshot_shared::notice::error(&own.app, &error);
            }
            own.again();
        }));
        let app = self.app.clone();
        ends.append(&text_button(&["link"], &text("settings.cloud.howToGet"), move |_| own::open_page(&app, "drive")));
        form.attach(&ends, 1, 2, 1, 1);
        own_client.set_child(Some(&form));
        own_client
    }
}

pub fn make(app: &AppHandle, window: &gtk::Window, label: &str, tab: &str) -> Page {
    let over = gtk::Overlay::new();
    let whole = column(&["settings"], 0);
    let nav = row(&["tabs"], 2);
    let tabs = row(&["tab-bar"], 0);
    nav.set_hexpand(true);
    nav.set_halign(gtk::Align::Center);
    tabs.append(&nav);
    let main = column(&["pane"], 0);
    let scroll = gtk::ScrolledWindow::builder().hscrollbar_policy(gtk::PolicyType::Never).vexpand(true).child(&main).build();
    whole.append(&tabs);
    whole.append(&scroll);
    over.set_child(Some(&whole));
    let settings = Rc::new(Settings {
        app: app.clone(), label: label.into(), window: window.clone(), over: over.clone(), nav, main, scroll,
        tab: Cell::new(known(tab)), recording: Cell::new(RECORDING[0]), asked: RefCell::default(), hears: Cell::new(None),
    });
    settings.show();
    let keys = gtk::EventControllerKey::new();
    keys.set_propagation_phase(gtk::PropagationPhase::Capture);
    keys.connect_key_pressed({
        let settings = settings.clone();
        move |_, key, code, held| if settings.hear(key, code, held) { glib::Propagation::Stop } else { glib::Propagation::Proceed }
    });
    window.add_controller(keys);
    on_keys(window, {
        let settings = settings.clone();
        move |key, held| match key {
            "escape" if settings.asked.borrow().is_some() => {
                if let Some(close) = settings.asked.take() {
                    close();
                }
                settings.again();
                true
            }
            "escape" => {
                settings.close();
                true
            }
            "w" if held.contains(gdk::ModifierType::CONTROL_MASK) => {
                settings.close();
                true
            }
            _ => false,
        }
    });
    window.connect_is_active_notify({
        let settings = settings.clone();
        move |window| if !window.is_active() && settings.hears.get().is_some() {
            settings.stop_hearing();
            settings.again();
        }
    });
    let presets = RefCell::new(state(app).settings().background_presets.len());
    Page::hearing(&over, move |event, payload| match event {
        "drive" if settings.tab.get() == "cloud" && settings.asked.borrow().is_none() => settings.show(),
        "tab" => settings.go(known(payload.as_str().unwrap_or(""))),
        "settings" => {
            let count = state(&settings.app).settings().background_presets.len();
            if presets.replace(count) != count && settings.tab.get() == "screenshots" {
                settings.again();
            }
        }
        _ => {}
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn keys_are_written_as_the_shortcuts_have_them() {
        let (shift, alt) = (gdk::ModifierType::SHIFT_MASK, gdk::ModifierType::ALT_MASK);
        assert_eq!(shortcut(gdk::Key::_4, shift | alt).as_deref(), Some("Alt+Shift+4"));
        assert_eq!(shortcut(gdk::Key::a, gdk::ModifierType::CONTROL_MASK).as_deref(), Some("Ctrl+A"));
        assert_eq!(shortcut(gdk::Key::Print, gdk::ModifierType::empty()).as_deref(), Some("PrintScreen"));
        // A letter alone would be taken from every app.
        assert_eq!(shortcut(gdk::Key::a, gdk::ModifierType::empty()), None);
        assert_eq!(shortcut(gdk::Key::Shift_L, shift), None);
    }

    #[test]
    fn every_shortcut_can_be_registered() {
        for keys in ["Alt+Shift+4", "PrintScreen", "Ctrl+ArrowLeft", "Super+F5", "Ctrl+Minus", "Alt+Space", "Ctrl+Backquote", "Alt+PageUp"] {
            assert!(keys.parse::<global_hotkey::hotkey::HotKey>().is_ok(), "{keys}");
        }
    }
}
