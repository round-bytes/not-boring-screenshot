//! The Settings window: what each tab holds comes from `views::panes`.

use super::welcome::app_icon;
use crate::keys;
use crate::ui::form::{answers, ask, check, field, icon, image, link, list, pill, plate, rule, slide, title};
use crate::ui::node::{Align, Node, column, draw, row, scroll, stack, words};
use crate::ui::paint::{AZURE, BLACK, Paint, Picture, Rect, WHITE, picture, rgb};
use crate::ui::style::theme;
use crate::ui::window::{Held, Page, Ui, on};
use openshot_shared::app::state;
use openshot_shared::settings_window as own;
use openshot_shared::shot::Shot;
use openshot_shared::strings::{filled, text};
use openshot_shared::views::panes::{self, Field, Part, Press, RECORDING, Sets, TABS};
use openshot_shared::{drive, notice};
use serde_json::{Value, json};
use std::cell::{Cell, OnceCell, RefCell};
use std::rc::Rc;
use windows::Win32::UI::Input::KeyboardAndMouse::{GetKeyState, VK_BACK, VK_DELETE, VK_ESCAPE, VK_LWIN, VK_RWIN};

/// Something the user types in over the tab.
#[derive(Clone, Copy, PartialEq)]
enum Asked {
    /// How files are named.
    Name,
    /// The Google Drive folder that does not exist yet.
    Folder,
}

struct Settings {
    tab: Cell<&'static str>,
    recording: Cell<&'static str>,
    asked: Cell<Option<Asked>>,
    /// What is typed as the answer.
    typed: RefCell<String>,
    /// The action whose keys are awaited.
    hears: Cell<Option<&'static str>>,
    /// Why a shortcut was refused.
    warning: RefCell<Option<String>>,
    asks_to_restore: Cell<bool>,
    shows_client: Cell<bool>,
    /// The user's own Google client, as typed.
    client: RefCell<(String, String)>,
    logo: OnceCell<Option<Picture>>,
}

fn known(tab: &str) -> &'static str {
    TABS.into_iter().find(|name| *name == tab).unwrap_or(TABS[0])
}

fn small(text: impl Into<String>) -> Node {
    words(text).text_size(11.0).ink(theme().soft)
}

fn band(index: usize) -> crate::ui::paint::Color {
    rgb(0x7f7f7f).alpha(if index.is_multiple_of(2) { 0.09 } else { 0.0 })
}

/// A little window on a wallpaper, or on squares where it is seen through.
fn draw_look(paint: &Paint, place: Rect, name: &str) {
    let part = |x: f32, y: f32, w: f32, h: f32| Rect { x: place.x + x, y: place.y + y, w, h };
    if name == "transparent" {
        paint.fill(place, WHITE);
        for (row, y) in (0..8).map(|row| (row, row as f32 * 7.0)) {
            for x in (row % 2..12).step_by(2) {
                paint.fill(part(x as f32 * 7.0, y, 7.0, 7.0), rgb(0xcccccc));
            }
        }
    } else {
        for step in 0..18 {
            let at = step as f32 / 17.0;
            let mix = |a: f32, b: f32| a + (b - a) * at;
            let color = crate::ui::paint::Color { r: mix(0.949, 0.627), g: mix(0.651, 0.373), b: mix(0.353, 0.753), a: 1.0 };
            paint.fill(part(step as f32 * 4.0, 0.0, 4.5, 54.0), color);
        }
    }
    let window = part(13.5, 11.0, 45.0, 32.0);
    paint.shadow(window, 4.0, 4.0, 1.0, BLACK.alpha(0.35));
    paint.round(window, 4.0, WHITE);
    for (x, color) in [(5.0, 0xff5f57), (10.0, 0xfebc2e), (15.0, 0x28c840)] {
        paint.round(Rect { x: window.x + x - 1.5, y: window.y + 3.5, w: 3.0, h: 3.0 }, 1.5, rgb(color));
    }
}

impl Settings {
    fn set(&self, ui: &Ui, sets: Sets, value: Value) {
        panes::set(&ui.app, sets, value);
        ui.again();
    }

    fn setter(self: &Rc<Self>, sets: Sets) -> impl Fn(&Rc<Ui>, Value) + Clone + 'static {
        let own = self.clone();
        move |ui, value| own.set(ui, sets, value)
    }

    fn ask(&self, ui: &Ui, asked: Asked, typed: String) {
        self.typed.replace(typed);
        self.asked.set(Some(asked));
        ui.fields.focus("answer");
        ui.again();
    }

    fn field(self: &Rc<Self>, part: Field) -> Node {
        let theme = theme();
        match part {
            Field::Check { label, is_on, sets } => {
                let set = self.setter(sets);
                check(&label, is_on, move |ui, on| set(ui, json!(on)))
            }
            Field::List { options, chosen, is_wide, is_enabled, sets } => {
                let texts = options.iter().map(|(_, text)| text.clone()).collect();
                let (set, own) = (self.setter(sets), self.clone());
                list(texts, chosen, move |ui, index| match options.get(index) {
                    Some((Value::Null, _)) if sets == Sets::DriveFolder => own.ask(ui, Asked::Folder, String::new()),
                    Some((value, _)) => set(ui, value.clone()),
                    None => {}
                }).off(!is_enabled).when(is_wide, |list| list.min(200.0, 0.0)).across(Align::Start)
            }
            Field::Slide { min, max, step, value, names, values, label, sets } => {
                let set = self.setter(sets);
                let chosen = move |ui: &Rc<Ui>, value: f64| set(ui, values.get(value as usize).cloned().unwrap_or(json!(value)));
                let settle = chosen.clone();
                let mut parts = vec![slide((min, max, step), value, &label, chosen, move |_, _| {})];
                let last = names.len().saturating_sub(1);
                if last > 0 {
                    parts.push(row(names.iter().enumerate().map(|(index, name)| {
                        let settle = settle.clone();
                        let align = if index == 0 { Align::Start } else if index == last { Align::End } else { Align::Center };
                        words(&**name).text_size(11.0).text_align(align).w(208.0 / names.len() as f32).press(move |ui| settle(ui, min + (max - min) * index as f64 / last as f64))
                    }).collect()));
                }
                column(parts).gap(2.0).w(208.0)
            }
            Field::Note(text) => small(text).lines(0).most(290.0),
            Field::Words(text) => words(text),
            Field::Under(text) => small(text).min(48.0, 0.0),
            Field::Button { text, press, is_link } => {
                let own = self.clone();
                let run = move |ui: &Rc<Ui>| own.press(ui, &press);
                if is_link { link(&text, run) } else { plate(&text, run) }.across(Align::Start)
            }
            Field::Together(fields) => row(fields.into_iter().map(|part| self.field(part)).collect()).gap(10.0),
            Field::Looks(looks) => row(looks.into_iter().map(|(name, text, is_on)| {
                let set = self.setter(Sets::Setting("windowBackground"));
                let look = draw(move |paint, place| draw_look(paint, place, name)).clip().size(72.0, 54.0).round(7.0).edge(1.0, theme.rule).when(is_on, |look| look.ring(1.0, 2.0, AZURE));
                column(vec![look.across(Align::Center), words(text).text_align(Align::Center)]).gap(8.0).press(move |ui| set(ui, json!(name)))
            }).collect()).gap(32.0),
        }
    }

    fn press(self: &Rc<Self>, ui: &Rc<Ui>, press: &Press) {
        match press {
            Press::ExportFolder => ui.work(own::choose_folder, |_, _| {}),
            Press::EditName => self.ask(ui, Asked::Name, state(&ui.app).settings().name_template),
            Press::Page(page) => own::open_page(&ui.app, page),
            Press::Action(action) => own::run_action(&ui.app, action.to_string()),
        }
    }

    fn part(self: &Rc<Self>, ui: &Ui, part: Part) -> Node {
        match part {
            Part::Row(label, fields) => {
                // On a line with the first of its values.
                let high = if matches!(fields.first(), Some(Field::Note(_) | Field::Looks(_))) { 0.0 } else { 25.0 };
                let name = row(vec![words(label).lines(0).text_align(Align::End).w(252.0)]).min(0.0, high).across(Align::Start);
                let value = column(fields.into_iter().map(|part| self.field(part)).collect()).gap(7.0).grow();
                row(vec![name, value]).gap(17.0).pads([0.0, 28.0, 0.0, 0.0])
            }
            Part::Rule => column(vec![rule()]).pad(5.0, 0.0),
            Part::After(actions) => self.after(ui, actions),
        }
    }

    fn after(self: &Rc<Self>, ui: &Ui, actions: Vec<(Option<&'static str>, Option<&'static str>, String)>) -> Node {
        const WIDE: [f32; 3] = [100.0, 100.0, 230.0];
        let head = ["settings.general.screenshotColumn", "settings.general.recordingColumn", "settings.general.action"];
        let head = head.iter().zip(WIDE).map(|(key, w)| words(text(key)).text_size(11.0).weight(600).pad(6.0, 11.0).w(w));
        let settings = serde_json::to_value(state(&ui.app).settings()).unwrap_or_default();
        let mut rows = vec![row(head.collect()), rule()];
        for (index, (shot, movie, name)) in actions.into_iter().enumerate() {
            let cell = |setting: Option<&'static str>, key: &str, w: f32| {
                let inner = match setting {
                    Some(setting) => {
                        let set = self.setter(Sets::Setting(setting));
                        check("", settings[setting] == true, move |ui, on| set(ui, json!(on))).hint(filled(key, &[("action", &name)]))
                    }
                    None => words("–"),
                };
                row(vec![inner]).main(Align::Center).w(w)
            };
            rows.push(row(vec![cell(shot, "settings.general.actionScreenshots", WIDE[0]), cell(movie, "settings.general.actionRecordings", WIDE[1]), words(&*name).text_size(12.0).pad(0.0, 11.0).w(WIDE[2])]).h(25.0).fill(band(index)));
        }
        column(rows).edge(1.0, theme().rule).across(Align::Center)
    }

    fn rows(self: &Rc<Self>, ui: &Ui, tab: &str) -> Node {
        column(panes::pane(&ui.app, tab).into_iter().map(|part| self.part(ui, part)).collect()).gap(14.0)
    }

    fn content(self: &Rc<Self>, ui: &Ui) -> Vec<Node> {
        let theme = theme();
        let tab = self.tab.get();
        match tab {
            "shortcuts" => self.shortcuts(ui),
            "recording" => {
                let segments = RECORDING.map(|part| {
                    let segment = row(vec![words(panes::recording_name(part))]).h(24.0).pad(0.0, 18.0).round(6.0).press(on(self, move |own, ui| {
                        own.recording.set(part);
                        ui.again();
                    }));
                    segment.when(part == self.recording.get(), |segment| segment.fill(rgb(0x7f7f7f).alpha(0.6)))
                });
                let rows = self.rows(ui, &format!("recording/{}", self.recording.get())).pads([30.0, 8.0, 18.0, 0.0]).round(6.0).edge(1.0, theme.rule);
                // The choice stands on the box's upper edge.
                vec![stack(vec![column(vec![rows]).pads([13.0, 20.0, 0.0, 20.0]), row(segments.into()).pad(1.0, 1.0).round(7.0).fill(theme.segments).at(Align::Center, Align::Start)])]
            }
            "cloud" => {
                let mut parts = vec![self.cloud(ui), self.rows(ui, tab)];
                if !panes::drive(&ui.app).is_built_in {
                    parts.push(self.own_client());
                }
                parts
            }
            "about" => {
                let version = filled("settings.about.version", &[("version", own::about_here(&ui.app)["version"].as_str().unwrap_or(""))]);
                let told = column(vec![words("Openshot").text_size(15.0).weight(600), small(version)]).gap(2.0);
                vec![row(vec![app_icon(56.0), told]).gap(16.0).main(Align::Center).pads([0.0, 0.0, 26.0, 0.0]), self.rows(ui, tab)]
            }
            _ => vec![self.rows(ui, tab)],
        }
    }

    fn go(&self, ui: &Ui, tab: &'static str) {
        self.stop_hearing(ui);
        self.asked.set(None);
        self.asks_to_restore.set(false);
        self.warning.take();
        self.tab.set(tab);
        ui.scrolls.borrow_mut().remove("pane");
        ui.again();
    }

    // --- the shortcuts

    fn stop_hearing(&self, ui: &Ui) {
        if self.hears.take().is_some() {
            own::listen_for_shortcuts(&ui.app, true);
        }
    }

    fn shortcuts(self: &Rc<Self>, ui: &Ui) -> Vec<Node> {
        let theme = theme();
        let head = |sign: &str, name: &str| {
            column(vec![row(vec![words(format!("{sign}  {name}")).text_size(14.0).weight(700)]).h(46.0).pad(0.0, 17.0), rule()]).fill(rgb(0x7f8f8a).alpha(0.12))
        };
        let line = |index: usize, name: String, value: Node| row(vec![words(name).grow(), value]).h(39.0).pad(0.0, 46.0).fill(band(index));
        let settings = state(&ui.app).settings();
        let mut lines = vec![];
        for group in panes::shortcut_groups() {
            lines.push(head(group.sign, &group.title));
            for (index, (action, name)) in group.lines.into_iter().enumerate() {
                let now = settings.shortcuts.get(action).filter(|keys| !keys.is_empty()).cloned();
                let hears = self.hears.get() == Some(action);
                let said = if hears { text("desktop.pressKeys") } else { now.clone().unwrap_or_else(|| text("desktop.recordShortcut")) };
                let keys = row(vec![words(said).weight(if now.is_some() { 500 } else { 400 })]).main(Align::Center).size(154.0, 27.0).round(6.0).hint(text("shortcutRecorder.hint")).press(on(self, move |own, ui| {
                    if own.hears.get().is_none() {
                        own.hears.set(Some(action));
                        own::listen_for_shortcuts(&ui.app, false);
                    }
                }));
                let keys = if hears { keys.fill(AZURE).ink(WHITE) } else if now.is_some() { keys.fill(rgb(0x7f7f7f).alpha(0.75)).ink(WHITE) } else { keys.fill(theme.plate).ink(theme.soft) };
                lines.push(line(index, name, keys));
            }
        }
        lines.push(head("✏️", &text("shortcutList.annotateTools")));
        for (index, (name, keys)) in panes::editor_keys().into_iter().enumerate() {
            lines.push(line(index, name, words(keys).ink(theme.soft).text_align(Align::Center).w(154.0)));
        }
        let all = column(vec![scroll("shortcuts", column(lines)).h(440.0).edge(1.0, theme.rule)]).pad(0.0, 20.0);
        let set = self.setter(Sets::Setting("ignoreAfterCaptureInActionShortcuts"));
        let ignores = check(&text("settings.shortcuts.ignoreAfterCapture"), settings.ignore_after_capture_in_action_shortcuts, move |ui, on| set(ui, json!(on))).grow();
        let asks = self.asks_to_restore.get();
        let restore = plate(&text(if asks { "settings.shortcuts.restoreQuestion" } else { "settings.shortcuts.restore" }), on(self, move |own, ui| {
            own.asks_to_restore.set(!asks);
            if asks {
                own::restore_shortcuts(&ui.app);
            }
        })).hint(text("settings.shortcuts.restoreDetail"));
        let mut parts = vec![];
        if let Some(warning) = self.warning.borrow().as_ref() {
            parts.push(words(&**warning).text_size(12.0).lines(0).ink(rgb(0xffb340)).pads([0.0, 20.0, 12.0, 20.0]));
        }
        parts.extend([all, row(vec![ignores, restore]).gap(20.0).pads([13.0, 20.0, 0.0, 20.0])]);
        parts
    }

    // --- Google Drive

    fn cloud(self: &Rc<Self>, ui: &Ui) -> Node {
        let theme = theme();
        let drive = panes::drive(&ui.app);
        let logo = self.logo.get_or_init(|| Shot::decode(include_bytes!("../../../../core/crates/openshot-shared/icons/google-drive.png")).ok().map(|shot| picture(&shot))).clone();
        let logo = logo.map_or_else(|| row(vec![]), image).size(46.0, 46.0).across(Align::Center);
        let mut head = vec![if drive.is_connected { logo.hint(&*drive.status) } else { logo }];
        if !drive.is_connected {
            head.push(words(text("cloud.driveIntro")).lines(0).most(360.0).text_align(Align::Center).across(Align::Center));
        }
        head.push(plate(&drive.button, |ui| panes::drive_press(&ui.app)).off(!drive.is_enabled).across(Align::Center));
        if !drive.is_connected && !drive.status.is_empty() {
            head.push(words(&*drive.status).text_size(11.0).lines(0).most(400.0).ink(theme.soft).text_align(Align::Center).across(Align::Center));
        }
        column(head).gap(16.0).pads([6.0, 60.0, 20.0, 60.0])
    }

    /// For a build that brings no Google client.
    fn own_client(self: &Rc<Self>) -> Node {
        let is_open = self.shows_client.get();
        let open = row(vec![words(if is_open { "▾" } else { "▸" }), words(text("settings.cloud.advanced"))]).gap(6.0).across(Align::Center).press(on(self, |own, _| own.shows_client.set(!own.shows_client.get())));
        if !is_open {
            return column(vec![open]).pad(14.0, 0.0);
        }
        let client = self.client.borrow();
        let line = |key: &str, input: Node| row(vec![words(text(key)).text_align(Align::End).w(110.0), input.w(330.0)]).gap(12.0);
        let mut secret = field("clientSecret", &client.1, "", 200);
        if let crate::ui::node::What::Entry(entry) = &mut secret.what {
            entry.secret = true;
        }
        let save = plate(&text("common.saveShort"), on(self, |own, ui| {
            let (id, secret) = own.client.take();
            if let Err(error) = drive::drive_client(&ui.app, id.trim(), secret.trim()) {
                notice::error(&ui.app, &error);
            }
            own.client.borrow_mut().0 = id;
        }));
        let ends = row(vec![save, link(&text("settings.cloud.howToGet"), |ui| own::open_page(&ui.app, "drive"))]).gap(10.0).pads([0.0, 0.0, 0.0, 122.0]);
        column(vec![open, line("settings.cloud.clientIdLabel", field("clientId", &client.0, "", 200)), line("settings.cloud.clientSecretLabel", secret), ends]).gap(12.0).pad(14.0, 0.0).across(Align::Center)
    }

    // --- what is asked over the tab

    fn question(self: &Rc<Self>, ui: &Ui, asked: Asked) -> Node {
        let theme = theme();
        let typed = self.typed.borrow().clone();
        let mut parts = match asked {
            Asked::Folder => vec![title(&text("settings.uploadFolderPrompt")), field("answer", &typed, &text("settings.uploadFolderName"), 100)],
            Asked::Name => {
                let tokens: Vec<Node> = panes::name_tokens().into_iter().map(|(token, name)| {
                    row(vec![words(name).text_size(12.0)]).h(23.0).pad(0.0, 10.0).round(11.5).fill(AZURE.alpha(0.24)).hover(AZURE.alpha(0.4)).press(move |ui| ui.fields.insert("answer", token))
                }).collect();
                let settings = state(&ui.app).settings();
                let choice = |name: &'static str, key: &str, is_on: bool| {
                    let set = self.setter(Sets::Setting(name));
                    check(&text(key), is_on, move |ui, on| set(ui, json!(on)))
                };
                vec![
                    title(&text("settings.name.title")),
                    words(text("settings.name.prompt")).lines(0),
                    field("answer", &typed, "", 200),
                    column(in_rows(tokens, 520.0)).gap(6.0).items(Align::Start),
                    words(format!("{} {}.png", text("settings.name.example"), own::name_example(&ui.app, typed.clone()))).text_size(11.0).ink(theme.soft).lines(0),
                    row(vec![choice("usesUtcInNames", "settings.name.useUtc", settings.uses_utc_in_names), choice("removesIllegalCharacters", "settings.name.removeIllegal", settings.removes_illegal_characters)]).gap(16.0),
                ]
            }
        };
        let accept = pill(&text("common.done"), true, on(self, |own, ui| own.accept(ui))).off(typed.trim().is_empty());
        parts.push(answers(vec![pill(&text("common.cancel"), false, on(self, |own, _| own.asked.set(None))), accept]));
        ask(column(parts).gap(13.0).w(560.0))
    }

    fn accept(&self, ui: &Rc<Ui>) {
        let answer = self.typed.borrow().trim().to_string();
        if answer.is_empty() {
            return;
        }
        match self.asked.take() {
            Some(Asked::Name) => self.set(ui, Sets::Setting("nameTemplate"), json!(answer)),
            Some(Asked::Folder) => drive::drive_folder(&ui.app, &answer),
            None => {}
        }
        ui.again();
    }
}

/// `nodes` in as many rows as they need at `width`.
fn in_rows(nodes: Vec<Node>, width: f32) -> Vec<Node> {
    const GAP: f32 = 6.0;
    let mut rows: Vec<(f32, Vec<Node>)> = vec![];
    for mut node in nodes {
        let w = crate::ui::layout::natural(&mut node).0;
        match rows.last_mut().filter(|(used, _)| used + GAP + w <= width) {
            Some((used, row)) => {
                *used += GAP + w;
                row.push(node);
            }
            None => rows.push((w, vec![node])),
        }
    }
    rows.into_iter().map(|(_, nodes)| row(nodes).gap(GAP)).collect()
}

impl Page for Settings {
    fn view(self: Rc<Self>, ui: &Rc<Ui>) -> Node {
        let theme = theme();
        let tabs = TABS.map(|name| {
            let is_on = name == self.tab.get();
            let tab = column(vec![icon(panes::tab_icon(name), 20.0).across(Align::Center), words(panes::tab_name(name)).text_size(11.0).text_align(Align::Center)])
                .gap(3.0).min(44.0, 0.0).pads([5.0, 5.0, 4.0, 5.0]).round(7.0).ink(theme.soft).press(on(&self, move |own, ui| own.go(ui, name)));
            tab.when(is_on, |tab| tab.fill(theme.pill).ink(if theme.is_dark { rgb(0x4aa3ff) } else { rgb(0x0a66d0) }))
        });
        let asked = self.asked.get();
        let whole = column(vec![
            row(tabs.into()).gap(2.0).main(Align::Center).pads([8.0, 6.0, 7.0, 6.0]).fill(theme.bar),
            row(vec![]).h(1.0).fill(BLACK.alpha(0.3)),
            scroll("pane", column(self.content(ui)).pad(18.0, 0.0)).grow(),
        ]).fill(theme.ground).ink(theme.ink);
        let mut parts = vec![whole];
        parts.extend(asked.map(|asked| self.question(ui, asked)));
        stack(parts)
    }

    /// A key while a shortcut is awaited. Escape keeps the old one.
    fn raw_key(self: Rc<Self>, ui: &Rc<Ui>, key: u16, held: Held) -> bool {
        let Some(action) = self.hears.get() else { return false };
        // SAFETY: it only reads the keyboard.
        let windows = [VK_LWIN, VK_RWIN].iter().any(|key| unsafe { GetKeyState(key.0 as i32) } < 0);
        let chosen = if key == VK_ESCAPE.0 {
            None
        } else if (key == VK_BACK.0 || key == VK_DELETE.0) && !held.ctrl && !held.alt {
            Some(String::new())
        } else {
            match keys::shortcut(key, held, windows) {
                Some(keys) => Some(keys),
                None => return true,
            }
        };
        self.warning.replace(chosen.and_then(|keys| own::change_shortcut(&ui.app, action, &keys).err()));
        self.stop_hearing(ui);
        ui.again();
        true
    }

    fn key(self: Rc<Self>, ui: &Rc<Ui>, key: &str, held: Held) -> bool {
        match key {
            "escape" if self.asked.take().is_some() => {}
            "enter" if self.asked.get().is_some() => self.accept(ui),
            "escape" => ui.close(),
            "w" if held.ctrl => ui.close(),
            _ => return false,
        }
        true
    }

    fn active(self: Rc<Self>, ui: &Rc<Ui>, on: bool) {
        if !on {
            self.stop_hearing(ui);
        }
    }

    fn edited(self: Rc<Self>, _: &Rc<Ui>, name: &'static str, text: &str, _: bool) {
        match name {
            "answer" => *self.typed.borrow_mut() = text.into(),
            "clientId" => self.client.borrow_mut().0 = text.into(),
            _ => self.client.borrow_mut().1 = text.into(),
        }
    }

    fn hears(self: Rc<Self>, ui: &Rc<Ui>, event: &str, payload: &Value) {
        match event {
            "tab" => self.go(ui, known(payload.as_str().unwrap_or(""))),
            "drive" | "settings" => ui.again(),
            _ => {}
        }
    }
}

pub fn make(ui: &Rc<Ui>, tab: &str) -> Rc<dyn Page> {
    Rc::new(Settings {
        tab: Cell::new(known(tab)), recording: Cell::new(RECORDING[0]), asked: Cell::new(None), typed: RefCell::default(), hears: Cell::new(None), warning: RefCell::default(), asks_to_restore: Cell::new(false),
        shows_client: Cell::new(false), client: RefCell::new((state(&ui.app).settings().google_client_id, String::new())), logo: OnceCell::new(),
    })
}
