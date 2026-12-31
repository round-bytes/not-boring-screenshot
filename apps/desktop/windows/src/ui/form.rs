//! Buttons, icons, boxes to tick, lists, slides and questions.

use super::menu;
use super::node::{Align, Entry, Node, column, draw, entry, row, space, stack, words};
use super::paint::{AZURE, BLACK, Paint, Picture, Rect, WHITE, rgb};
use super::style::{PALE, PANEL, theme};
use super::window::{Moved, Ui};
use openshot_shared::views::Choice;
use openshot_shared::views::icons::{GRID, Paint as Part, icon as strokes};
use std::rc::Rc;

pub fn draw_icon(paint: &Paint, name: &str, place: Rect) {
    let scale = place.w / GRID as f32;
    for stroke in strokes(name) {
        let color = |part: Part| {
            let color = if part == Part::Ink { paint.ink() } else { paint.below() };
            color.alpha(color.a * stroke.opacity as f32)
        };
        paint.path(&stroke.path, (place.x, place.y), scale, stroke.fill.map(color), stroke.line.map(|line| (stroke.width as f32, color(line))));
    }
}

pub fn icon(name: &str, size: f32) -> Node {
    let name = name.to_string();
    draw(move |paint, place| draw_icon(paint, &name, place)).size(size, size)
}

/// A picture in its own shape, as large as it fits.
pub fn image(picture: Picture) -> Node {
    draw(move |paint, place| paint.picture(&picture, place.fitted(picture.width as f32, picture.height as f32)))
}

fn pill_shape(node: Node, is_main: bool) -> Node {
    let theme = theme();
    let node = node.h(26.0).pad(0.0, 12.0).round(13.0).main(Align::Center);
    if is_main { node.fill(AZURE).hover(AZURE.alpha(0.88)).ink(WHITE) } else { node.fill(theme.pill).hover(theme.pill_over) }
}

pub fn pill(text: &str, is_main: bool, press: impl Fn(&Rc<Ui>) + 'static) -> Node {
    pill_shape(row(vec![words(text).weight(500)]), is_main).press(press)
}

/// One that floats over the screen by itself.
pub fn solid_pill(parts: Vec<Node>, is_main: bool, press: impl Fn(&Rc<Ui>) + 'static) -> Node {
    let (fill, over, ink) = if is_main { (rgb(0xf0f0f0), WHITE, rgb(0x1b1b1b)) } else { (rgb(0x2b2c2d), rgb(0x3a3b3c), PALE) };
    row(parts).gap(6.0).h(32.0).pad(0.0, 14.0).round(16.0).fill(fill).hover(over).ink(ink).shadow(3.0, 12.0, BLACK.alpha(0.4)).press(press)
}

/// A square button, as Windows' own.
pub fn plate(text: &str, press: impl Fn(&Rc<Ui>) + 'static) -> Node {
    let theme = theme();
    row(vec![words(text)]).main(Align::Center).h(25.0).pad(0.0, 12.0).round(6.0).fill(theme.plate).hover(theme.pill_over).edge(0.5, theme.rule).press(press)
}

pub fn link(text: &str, press: impl Fn(&Rc<Ui>) + 'static) -> Node {
    words(text).ink(rgb(0x4aa3ff)).cursor("pointer").press(press)
}

pub fn rule() -> Node {
    row(vec![]).h(1.0).fill(theme().rule)
}

/// The dark plate everything that floats lies on.
pub fn panel(node: Node) -> Node {
    node.fill(PANEL).ink(PALE).round(14.0).edge(0.5, WHITE.alpha(0.14)).shadow(6.0, 24.0, BLACK.alpha(0.35))
}

pub fn check(label: &str, is_on: bool, change: impl Fn(&Rc<Ui>, bool) + 'static) -> Node {
    let theme = theme();
    let mark = draw(move |paint, place| if is_on {
        let mut tick = openshot_shared::kurbo::BezPath::new();
        tick.move_to((4.0, 8.2));
        tick.line_to((6.8, 11.0));
        tick.line_to((11.6, 4.8));
        paint.path(&tick, (place.x, place.y), 1.0, None, Some((1.8, WHITE)));
    });
    let tick = stack(vec![mark]).size(15.5, 15.5).round(4.0).fill(if is_on { AZURE } else { theme.plate }).edge(0.5, theme.rule).across(Align::Start);
    let mut parts = vec![column(vec![tick]).pads([1.0, 0.0, 0.0, 0.0]).across(Align::Start)];
    if !label.is_empty() {
        parts.push(words(label).lines(0));
    }
    row(parts).gap(7.0).press(move |ui| change(ui, !is_on))
}

/// The button of a list, with what is chosen on it.
pub fn list(options: Vec<String>, chosen: usize, change: impl Fn(&Rc<Ui>, usize) + 'static) -> Node {
    let theme = theme();
    let now = options.get(chosen).cloned().unwrap_or_default();
    row(vec![words(now), space(), icon("chevron", 10.0)]).gap(12.0).h(25.0).pads([0.0, 8.0, 0.0, 10.0]).round(6.0).fill(theme.plate).hover(theme.pill_over).edge(0.5, theme.rule).press(move |ui| {
        let entries = options.iter().enumerate().map(|(index, text)| Some(Choice::new(text.clone(), index == chosen, index))).collect();
        if let Some(index) = menu::list(ui, entries).filter(|index| *index != chosen) {
            change(ui, index);
        }
    })
}

/// `change` hears every step, and `settle` where the slide is let go.
pub fn slide((min, max, step): (f64, f64, f64), value: f64, hint: &str, change: impl Fn(&Rc<Ui>, f64) + 'static, settle: impl Fn(&Rc<Ui>, f64) + 'static) -> Node {
    const KNOB: f32 = 16.0;
    let (faint, part) = (theme().faint, ((value - min) / (max - min).max(1e-9)).clamp(0.0, 1.0) as f32);
    let (change, settle) = (Rc::new(change), Rc::new(settle));
    let (stepped, stepped_settle) = (change.clone(), settle.clone());
    let near = move |value: f64| (min + ((value - min) / step).round() * step).clamp(min, max);
    draw(move |paint, place| {
        let y = place.y + place.h / 2.0;
        let knob = place.x + part * (place.w - KNOB);
        paint.round(Rect { x: place.x, y: y - 2.0, w: place.w, h: 4.0 }, 2.0, faint);
        paint.round(Rect { x: place.x, y: y - 2.0, w: knob - place.x + KNOB / 2.0, h: 4.0 }, 2.0, AZURE);
        let round = Rect { x: knob, y: y - 6.0, w: KNOB, h: 12.0 };
        paint.shadow(round, 6.0, 2.0, 0.5, BLACK.alpha(0.45));
        paint.round(round, 6.0, WHITE);
    })
    .h(16.0)
    .hint(hint)
    .pointer(move |ui, pointer| {
        let at = near(min + ((pointer.x - KNOB / 2.0) / (pointer.w - KNOB)).clamp(0.0, 1.0) as f64 * (max - min));
        match pointer.what {
            Moved::Down | Moved::Drag if at != value => change(ui, at),
            Moved::Up => settle(ui, at),
            _ => {}
        }
    })
    .step(move |ui, by| {
        let to = near(value + by * step);
        stepped(ui, to);
        stepped_settle(ui, to);
    })
}

/// A field for a whole number.
pub fn number(name: &'static str, value: f64, hint: &str) -> Node {
    entry(Entry { name, text: format!("{value:.0}"), digits: true, secret: false, most: 5, hint: String::new() }).size(46.0, 22.0).round(5.0).hint(hint).cursor("text")
}

pub fn field(name: &'static str, text: &str, hint: &str, most: u32) -> Node {
    let theme = theme();
    entry(Entry { name, text: text.into(), digits: false, secret: false, most, hint: hint.into() }).h(28.0).round(5.0).fill(theme.well).ink(theme.ink).edge(0.5, theme.rule)
}

/// Something asked over the window.
pub fn ask(content: Node) -> Node {
    let theme = theme();
    let content = content.pad(20.0, 20.0).round(13.0).fill(theme.ground).ink(theme.ink).edge(1.0, theme.rule).shadow(16.0, 50.0, BLACK.alpha(0.6)).at(Align::Center, Align::Center);
    stack(vec![content]).fill(BLACK.alpha(0.4)).press(|_| {})
}

pub fn title(text: &str) -> Node {
    words(text).weight(600).lines(0)
}

/// The buttons at the end of a question.
pub fn answers(mut buttons: Vec<Node>) -> Node {
    buttons.insert(0, space());
    row(buttons).gap(8.0)
}
