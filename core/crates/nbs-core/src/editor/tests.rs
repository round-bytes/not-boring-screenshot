//! Behaviour of the editing state machine. Each test builds a 400x300
//! session on a flat grey base, at zoom 1 unless it says otherwise.

use super::*;
use crate::document::{COUNTER_SIZES, Color, Shape, TextStyle};
use crate::geometry::{Point, Rect};
use crate::render::{FontFallback, RenderOptions, Viewport};

const Z: f32 = 1.0;
const NONE: Modifiers = Modifiers {
    shift: false,
    option: false,
    command: false,
};
const SHIFT: Modifiers = Modifiers {
    shift: true,
    option: false,
    command: false,
};

fn session() -> EditorSession {
    sized(400, 300)
}

/// A session on a flat grey `w` by `h` image.
fn sized(w: u32, h: u32) -> EditorSession {
    let base: Vec<u8> = (0..w * h).flat_map(|_| [128u8, 128, 128, 255]).collect();
    EditorSession::new(base, w, h, 1.0, FontFallback::BundledOnly).unwrap()
}

fn p(x: f32, y: f32) -> Point {
    Point::new(x, y)
}

fn drag(s: &mut EditorSession, from: Point, to: Point, m: Modifiers) -> EditorEvent {
    s.pointer_down(from, m, Z, 1);
    s.pointer_drag(to, m, Z);
    s.pointer_up(to, m, Z)
}

fn draw(s: &mut EditorSession, tool: Tool, from: Point, to: Point) -> AnnotationId {
    s.set_tool(tool);
    drag(s, from, to, NONE);
    s.selection().expect("the new annotation is selected")
}

/// The session's style with text of 16 points.
fn small_text(s: &EditorSession) -> Style {
    Style {
        font_size: 16.0,
        ..s.style()
    }
}

/// Draws with the Redaction tool in `style`.
fn redact(s: &mut EditorSession, style: RedactionStyle, from: Point, to: Point) -> AnnotationId {
    s.set_redaction_style(style);
    draw(s, Tool::Redaction, from, to)
}

fn shape(s: &EditorSession, id: AnnotationId) -> Shape {
    s.document().get(id).unwrap().shape.clone()
}

fn text_at(s: &mut EditorSession, at: Point, text: &str) -> AnnotationId {
    s.set_tool(Tool::Text);
    let EditorEvent::BeginTextEdit(req) = s.pointer_down(at, NONE, Z, 1) else {
        panic!("expected a text edit")
    };
    assert_eq!(req.id, None);
    s.commit_text(None, req.origin, text.to_string());
    s.selection().unwrap()
}

#[test]
fn dragging_with_rectangle_tool_adds_and_selects_a_rectangle() {
    let mut s = session();
    s.set_tool(Tool::Rectangle);
    s.pointer_down(p(10., 10.), NONE, Z, 1);
    assert_eq!(s.pointer_drag(p(110., 60.), NONE, Z), EditorEvent::Changed);
    assert_eq!(s.pointer_up(p(110., 60.), NONE, Z), EditorEvent::Changed);
    assert_eq!(s.document().annotations.len(), 1);
    let id = s.selection().unwrap();
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(10., 10., 100., 50.)
        }
    );
    assert_eq!(s.tool(), Tool::Rectangle);
    assert!(s.can_undo());
}

#[test]
fn click_without_drag_adds_nothing() {
    let others = [
        Tool::Arrow,
        Tool::Line,
        Tool::Rectangle,
        Tool::FilledRectangle,
        Tool::Ellipse,
        Tool::Pencil,
        Tool::Highlighter,
    ];
    let redactions = [
        RedactionStyle::Blur,
        RedactionStyle::Pixelate,
        RedactionStyle::BlackOut,
    ]
    .map(|r| (Tool::Redaction, r));
    for (tool, redaction) in others
        .map(|t| (t, RedactionStyle::default()))
        .into_iter()
        .chain(redactions)
    {
        let mut s = session();
        s.set_redaction_style(redaction);
        s.set_tool(tool);
        s.pointer_down(p(50., 50.), NONE, Z, 1);
        s.pointer_up(p(50., 50.), NONE, Z);
        assert!(!s.has_annotations(), "{tool:?} {redaction:?}");
        assert!(!s.can_undo(), "{tool:?} {redaction:?}");
        assert_eq!(s.selection(), None);
    }
}

#[test]
fn shift_constrains_rectangle_to_square_and_line_to_45_degrees() {
    let mut s = session();
    s.set_tool(Tool::Rectangle);
    drag(&mut s, p(0., 0.), p(100., 60.), SHIFT);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Rectangle {
            rect: Rect::new(0., 0., 60., 60.)
        }
    );
    s.delete_selection();
    s.set_tool(Tool::Line);
    drag(&mut s, p(0., 0.), p(100., 40.), SHIFT);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Line {
            from: p(0., 0.),
            to: p(100., 0.)
        }
    );
    s.delete_selection();
    drag(&mut s, p(0., 0.), p(100., 90.), SHIFT);
    let Shape::Line { to, .. } = shape(&s, s.selection().unwrap()) else {
        panic!()
    };
    assert!(
        (to.x - 95.).abs() < 0.01 && (to.y - 95.).abs() < 0.01,
        "projected onto 45°: {to:?}"
    );
}

#[test]
fn counter_commits_on_pointer_down() {
    let mut s = session();
    s.set_tool(Tool::Counter);
    assert_eq!(
        s.pointer_down(p(40., 40.), NONE, Z, 1),
        EditorEvent::Changed
    );
    assert_eq!(s.document().annotations.len(), 1);
    assert!(s.can_undo());
    s.pointer_up(p(40., 40.), NONE, Z);
    s.pointer_down(p(80., 40.), NONE, Z, 1);
    let second = s.selection().unwrap();
    assert_eq!(s.document().counter_number(second), Some(2));
    assert_eq!(s.tool(), Tool::Counter);
}

#[test]
fn select_tool_picks_front_most_and_moves_it() {
    let mut s = session();
    s.set_style(Style {
        filled: true,
        ..s.style()
    });
    let back = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(110., 110.));
    let front = draw(&mut s, Tool::FilledRectangle, p(150., 150.), p(50., 50.));
    s.set_tool(Tool::Select);
    drag(&mut s, p(80., 80.), p(100., 90.), NONE);
    assert_eq!(s.selection(), Some(front));
    assert_eq!(
        shape(&s, front),
        Shape::Rectangle {
            rect: Rect::new(70., 60., 100., 100.)
        }
    );
    assert_eq!(
        shape(&s, back),
        Shape::Rectangle {
            rect: Rect::new(10., 10., 100., 100.)
        }
    );
    // Clicking empty canvas clears the selection.
    s.pointer_down(p(300., 250.), NONE, Z, 1);
    s.pointer_up(p(300., 250.), NONE, Z);
    assert_eq!(s.selection(), None);
}

#[test]
fn stroked_rectangle_is_hit_on_its_edge_not_its_interior() {
    let mut s = session();
    let id = draw(&mut s, Tool::Rectangle, p(50., 50.), p(250., 200.));
    s.set_tool(Tool::Select);
    s.clear_selection();
    s.pointer_down(p(150., 120.), NONE, Z, 1);
    s.pointer_up(p(150., 120.), NONE, Z);
    assert_eq!(
        s.selection(),
        None,
        "the interior of a stroked rectangle is empty"
    );
    s.pointer_down(p(150., 51.), NONE, Z, 1);
    s.pointer_up(p(150., 51.), NONE, Z);
    assert_eq!(s.selection(), Some(id));
    // Once selected, its middle moves it: its edges resize.
    drag(&mut s, p(150., 120.), p(160., 130.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(60., 60., 200., 150.)
        }
    );
}

#[test]
fn hit_tolerance_scales_with_zoom() {
    let mut s = session();
    let id = draw(&mut s, Tool::Line, p(50., 100.), p(300., 100.));
    s.set_tool(Tool::Select);
    s.pointer_down(p(150., 108.), NONE, 1.0, 1);
    s.pointer_up(p(150., 108.), NONE, 1.0);
    assert_eq!(s.selection(), Some(id));
    s.pointer_down(p(300., 250.), NONE, 1.0, 1);
    s.pointer_up(p(300., 250.), NONE, 1.0);
    s.pointer_down(p(150., 108.), NONE, 4.0, 1);
    s.pointer_up(p(150., 108.), NONE, 4.0);
    assert_eq!(s.selection(), None);
}

#[test]
fn resize_by_bottom_right_handle() {
    let mut s = session();
    let id = draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    s.set_tool(Tool::Select);
    drag(&mut s, p(110., 60.), p(160., 90.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(10., 10., 150., 80.)
        }
    );
    assert_eq!(s.selection(), Some(id));
}

#[test]
fn line_endpoint_handles_move_one_end() {
    let mut s = session();
    let id = draw(&mut s, Tool::Arrow, p(20., 20.), p(120., 20.));
    s.set_tool(Tool::Select);
    drag(&mut s, p(120., 20.), p(150., 80.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Arrow {
            from: p(20., 20.),
            to: p(150., 80.),
            via: None
        }
    );
}

#[test]
fn move_with_shift_locks_axis() {
    let mut s = session();
    s.set_style(Style {
        filled: true,
        ..s.style()
    });
    let id = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(110., 60.));
    s.set_tool(Tool::Select);
    drag(&mut s, p(50., 30.), p(80., 34.), SHIFT);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(40., 10., 100., 50.)
        }
    );
}

#[test]
fn delete_and_duplicate_selection() {
    let mut s = session();
    let id = draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    assert_eq!(s.duplicate_selection(), EditorEvent::Changed);
    let copy = s.selection().unwrap();
    assert_ne!(copy, id);
    assert_eq!(
        shape(&s, copy),
        Shape::Rectangle {
            rect: Rect::new(20., 20., 100., 50.)
        }
    );
    assert_eq!(s.delete_selection(), EditorEvent::Changed);
    assert_eq!(s.selection(), None);
    assert_eq!(s.document().annotations.len(), 1);
    assert_eq!(s.delete_selection(), EditorEvent::None);
    // At scale 2 the duplicate offset is 20 pixels.
    let base: Vec<u8> = vec![255; 400 * 300 * 4];
    let mut s2 = EditorSession::new(base, 400, 300, 2.0, FontFallback::BundledOnly).unwrap();
    let id = draw(&mut s2, Tool::Rectangle, p(10., 10.), p(110., 60.));
    s2.duplicate_selection();
    let copy = s2.selection().unwrap();
    assert_ne!(copy, id);
    assert_eq!(
        shape(&s2, copy),
        Shape::Rectangle {
            rect: Rect::new(30., 30., 100., 50.)
        }
    );
}

#[test]
fn copy_without_a_selection_is_none() {
    let mut s = session();
    assert_eq!(s.copy_selection(), None);
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    s.clear_selection();
    assert_eq!(s.copy_selection(), None);
}

#[test]
fn paste_adds_the_copy_offset_selected_and_undoable() {
    let mut s = session();
    let red = Style {
        color: Color::rgb(200, 10, 10),
        stroke_width: 10.0,
        ..s.style()
    };
    s.set_style(red);
    let id = draw(&mut s, Tool::Arrow, p(20., 30.), p(120., 80.));
    let json = s.copy_selection().expect("a selection copies");
    s.set_tool(Tool::Rectangle);
    assert_eq!(s.paste(&json), EditorEvent::Changed);
    let copy = s.selection().unwrap();
    assert_ne!(copy, id);
    assert_eq!(
        s.document().annotations.last().unwrap().id,
        copy,
        "on top of the z-order"
    );
    assert_eq!(
        shape(&s, copy),
        Shape::Arrow {
            from: p(30., 40.),
            to: p(130., 90.),
            via: None
        }
    );
    assert_eq!(s.document().get(copy).unwrap().style, red);
    assert_eq!(s.tool(), Tool::Select);
    assert_eq!(s.undo(), EditorEvent::Changed);
    assert_eq!(s.document().annotations.len(), 1);
    assert_eq!(s.selection(), None);
    // At scale 2 the offset is 20 pixels.
    let mut s2 = EditorSession::new(
        vec![255; 400 * 300 * 4],
        400,
        300,
        2.0,
        FontFallback::BundledOnly,
    )
    .unwrap();
    draw(&mut s2, Tool::Rectangle, p(10., 10.), p(110., 60.));
    let json = s2.copy_selection().unwrap();
    s2.paste(&json);
    assert_eq!(
        shape(&s2, s2.selection().unwrap()),
        Shape::Rectangle {
            rect: Rect::new(30., 30., 100., 50.)
        }
    );
}

#[test]
fn a_pasted_pixelate_gets_a_fresh_seed() {
    let mut s = seeded([3; 32]);
    let id = redact(&mut s, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    let json = s.copy_selection().unwrap();
    s.paste(&json);
    let copy = s.selection().unwrap();
    assert_ne!(pixelate_seed(&s, copy), pixelate_seed(&s, id));
    s.paste(&json);
    assert_ne!(
        pixelate_seed(&s, s.selection().unwrap()),
        pixelate_seed(&s, copy),
        "each paste is new"
    );
}

#[test]
fn pasting_garbage_changes_nothing() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    let before = s.document().clone();
    let selection = s.selection();
    let degenerate = r#"{"shape":{"type":"rectangle","rect":{"x":0,"y":0,"w":0,"h":0}},"style":{"color":{"r":0,"g":0,"b":0,"a":255},"stroke":"small","filled":false,"text_style":"plain","font_size":18}}"#;
    for json in [
        "",
        "not json",
        "{}",
        r#"{"shape":{"type":"star"}}"#,
        degenerate,
    ] {
        assert_eq!(s.paste(json), EditorEvent::None, "{json}");
        assert_eq!(*s.document(), before);
        assert_eq!(s.selection(), selection);
        assert_eq!(s.tool(), Tool::Rectangle);
    }
    s.undo();
    assert!(!s.can_undo(), "no undo step was added");
}

#[test]
fn nudge_moves_the_selection() {
    let mut s = session();
    let id = draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    assert_eq!(s.nudge_selection(1., -10.), EditorEvent::Changed);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(11., 0., 100., 50.)
        }
    );
}

#[test]
fn text_tool_requests_edit_then_commit_adds_text_and_switches_to_select() {
    let mut s = session();
    s.set_tool(Tool::Text);
    let EditorEvent::BeginTextEdit(req) = s.pointer_down(p(40., 50.), NONE, Z, 1) else {
        panic!()
    };
    assert_eq!(req.id, None);
    assert_eq!(req.origin, p(40., 50.));
    assert_eq!(req.text, "");
    assert!(!s.has_annotations());
    assert_eq!(
        s.commit_text(None, p(40., 50.), "Hi".into()),
        EditorEvent::Changed
    );
    let id = s.selection().unwrap();
    assert_eq!(
        shape(&s, id),
        Shape::Text {
            origin: p(40., 50.),
            text: "Hi".into(),
            wrap: None
        }
    );
    assert_eq!(s.tool(), Tool::Select);
}

#[test]
fn only_a_double_click_reopens_text_for_editing() {
    let mut s = session();
    let id = text_at(&mut s, p(40., 50.), "Hello");
    s.pointer_down(p(300., 250.), NONE, Z, 1);
    s.pointer_up(p(300., 250.), NONE, Z);
    assert_eq!(
        s.pointer_down(p(50., 60.), NONE, Z, 1),
        EditorEvent::Changed
    );
    s.pointer_up(p(50., 60.), NONE, Z);
    assert_eq!(s.selection(), Some(id));
    let EditorEvent::BeginTextEdit(req) = s.pointer_down(p(50., 60.), NONE, Z, 2) else {
        panic!("double click edits")
    };
    assert_eq!(req.id, Some(id));
    assert_eq!(req.text, "Hello");
    assert_eq!(s.editing_text(), Some(id), "hidden while edited");
    s.pointer_up(p(50., 60.), NONE, Z);
    s.commit_text(Some(id), req.origin, "Hello there".into());
    assert_eq!(s.editing_text(), None);
}

#[test]
fn committing_empty_text_adds_nothing_and_editing_to_empty_removes() {
    let mut s = session();
    s.set_tool(Tool::Text);
    s.pointer_down(p(40., 50.), NONE, Z, 1);
    s.commit_text(None, p(40., 50.), "   ".into());
    assert!(!s.has_annotations());
    assert!(!s.can_undo());
    let id = text_at(&mut s, p(40., 50.), "abc");
    s.commit_text(Some(id), p(40., 50.), "".into());
    assert!(!s.has_annotations());
    assert_eq!(s.selection(), None);
}

#[test]
fn text_edit_is_one_undo_step() {
    let mut s = session();
    let id = text_at(&mut s, p(40., 50.), "abc");
    s.commit_text(Some(id), p(40., 50.), "abcdef".into());
    s.undo();
    assert_eq!(
        shape(&s, id),
        Shape::Text {
            origin: p(40., 50.),
            text: "abc".into(),
            wrap: None
        }
    );
    s.undo();
    assert!(!s.has_annotations());
}

#[test]
fn crop_apply_then_undo_restores_previous_crop() {
    let mut s = session();
    let a = Rect::new(10., 10., 200., 150.);
    // Starts outside `a`: inside it, a drag would move the frame.
    let b = Rect::new(220., 170., 100., 100.);
    for r in [a, b] {
        s.set_tool(Tool::Crop);
        drag(&mut s, p(r.x, r.y), p(r.right(), r.bottom()), NONE);
        // A drag outside the frame, or anywhere in a frame that is still
        // the whole image, draws a new one.
        assert_eq!(s.apply_crop(), EditorEvent::Changed);
        assert_eq!(s.tool(), Tool::Select);
    }
    assert_eq!(s.document().stage.canvas, Some(b));
    s.undo();
    assert_eq!(s.document().stage.canvas, Some(a));
    s.undo();
    assert_eq!(s.document().stage.canvas, None);
}

#[test]
fn crop_draft_starts_from_the_current_crop_and_can_be_resized() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    drag(&mut s, p(10., 10.), p(210., 160.), NONE);
    s.apply_crop();
    s.set_tool(Tool::Crop);
    assert_eq!(s.crop_draft(), Some(Rect::new(10., 10., 200., 150.)));
    drag(&mut s, p(210., 160.), p(300., 200.), NONE);
    assert_eq!(s.crop_draft(), Some(Rect::new(10., 10., 290., 190.)));
}

#[test]
fn cancel_crop_leaves_document_untouched() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    drag(&mut s, p(10., 10.), p(110., 60.), NONE);
    let before = s.document().clone();
    s.cancel_crop();
    assert_eq!(*s.document(), before);
    assert_eq!(s.document().stage.canvas, None);
    assert_eq!(s.crop_draft(), None);
    assert!(!s.can_undo());
}

#[test]
fn undo_clears_selection_of_a_removed_annotation() {
    let mut s = session();
    let id = draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    assert_eq!(s.selection(), Some(id));
    assert_eq!(s.undo(), EditorEvent::Changed);
    assert_eq!(s.selection(), None);
    assert_eq!(s.redo(), EditorEvent::Changed);
    assert!(s.has_annotations());
    assert_eq!(s.undo(), EditorEvent::Changed);
    assert_eq!(s.undo(), EditorEvent::None);
}

#[test]
fn set_style_restyles_selection_as_one_undo_step() {
    let mut s = session();
    let id = draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    let blue = Style {
        color: Color::rgb(0, 0, 255),
        stroke_width: 10.0,
        ..s.style()
    };
    assert_eq!(s.set_style(blue), EditorEvent::Changed);
    assert_eq!(s.document().get(id).unwrap().style, blue);
    assert_eq!(s.style(), blue);
    s.undo();
    assert_ne!(s.document().get(id).unwrap().style, blue);
    assert!(
        s.document().get(id).is_some(),
        "only the restyle was undone"
    );
}

#[test]
fn selecting_an_annotation_adopts_its_style() {
    let mut s = session();
    let boxed = Style {
        text_style: TextStyle::Boxed,
        ..s.style()
    };
    s.set_style(boxed);
    let id = text_at(&mut s, p(40., 50.), "Hi");
    s.set_style(Style {
        text_style: TextStyle::Plain,
        ..s.style()
    });
    s.pointer_down(p(300., 250.), NONE, Z, 1);
    s.pointer_up(p(300., 250.), NONE, Z);
    s.set_style(Style {
        color: Color::rgb(1, 2, 3),
        ..s.style()
    });
    s.pointer_down(p(45., 55.), NONE, Z, 1);
    assert_eq!(s.selection(), Some(id));
    assert_eq!(s.style(), s.document().get(id).unwrap().style);
}

#[test]
fn overlay_contains_handles_but_final_does_not() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    s.set_tool(Tool::Select);
    s.cursor_at(p(0., 0.), Z);
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    s.render_overlay(&viewport, &mut out).unwrap();
    let i = (60 * 400 + 110) * 4;
    assert_eq!(&out[i..i + 4], &[0x2F, 0x7B, 0xF6, 255], "handle centre");
    let (w, h) = s.final_size();
    let mut fin = vec![0u8; (w * h * 4) as usize];
    s.render_final(&mut fin).unwrap();
    assert_ne!(&fin[i..i + 3], &[255, 255, 255]);
    let mut without = session();
    draw(&mut without, Tool::Rectangle, p(10., 10.), p(110., 60.));
    let mut fin2 = vec![0u8; (w * h * 4) as usize];
    without.render_final(&mut fin2).unwrap();
    assert_eq!(fin, fin2);
}

#[test]
fn crop_tool_overlay_dims_outside_the_draft() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    drag(&mut s, p(100., 100.), p(300., 250.), NONE);
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    s.render_overlay(&viewport, &mut out).unwrap();
    assert_eq!(out[(20 * 400 + 20) * 4 + 3], 140, "55% black outside");
    assert_eq!(out[(170 * 400 + 150) * 4 + 3], 0);
}

#[test]
fn cursor_kinds() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    assert_eq!(s.cursor_at(p(300., 200.), Z), CursorKind::Crosshair);
    s.set_tool(Tool::Select);
    assert_eq!(s.cursor_at(p(110., 60.), Z), CursorKind::ResizeNwse);
    assert_eq!(s.cursor_at(p(110., 10.), Z), CursorKind::ResizeNesw);
    assert_eq!(s.cursor_at(p(60., 10.), Z), CursorKind::ResizeNs);
    assert_eq!(s.cursor_at(p(10., 35.), Z), CursorKind::ResizeEw);
    assert_eq!(s.cursor_at(p(60., 11.), Z), CursorKind::ResizeNs);
    assert_eq!(
        s.cursor_at(p(35., 11.), Z),
        CursorKind::ResizeNs,
        "the whole edge resizes"
    );
    assert_eq!(
        s.cursor_at(p(35., 30.), Z),
        CursorKind::Move,
        "the selected outline moves by its middle"
    );
    assert_eq!(s.cursor_at(p(300., 200.), Z), CursorKind::Arrow);
    s.set_tool(Tool::Text);
    assert_eq!(s.cursor_at(p(300., 200.), Z), CursorKind::Text);
}

#[test]
fn base_mask_rects_follow_redactions() {
    let mut s = session();
    assert!(s.base_mask_rects().is_empty());
    let id = redact(&mut s, RedactionStyle::Pixelate, p(10.5, 10.), p(60., 40.));
    assert_eq!(s.base_mask_rects(), vec![Rect::new(10., 10., 50., 30.)]);
    s.set_tool(Tool::Select);
    s.nudge_selection(5., 0.);
    assert_eq!(s.selection(), Some(id));
    assert_eq!(s.base_mask_rects(), vec![Rect::new(15., 10., 50., 30.)]);
}

fn seeded(seed: [u8; 32]) -> EditorSession {
    let base: Vec<u8> = (0..400 * 300)
        .flat_map(|_| [128u8, 128, 128, 255])
        .collect();
    EditorSession::with_seed(base, 400, 300, 1.0, FontFallback::BundledOnly, seed).unwrap()
}

fn pixelate_seed(s: &EditorSession, id: AnnotationId) -> u64 {
    let Shape::Pixelate { seed, .. } = shape(s, id) else {
        panic!("not a pixelate")
    };
    seed
}

#[test]
fn pixelate_seeds_from_new_are_unpredictable() {
    let mut a = session();
    let mut b = session();
    let ia = redact(&mut a, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    let ib = redact(&mut b, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    assert_ne!(
        pixelate_seed(&a, ia),
        pixelate_seed(&b, ib),
        "same image, same drag, different sessions"
    );
}

#[test]
fn pixelate_seeds_are_reproducible_with_a_fixed_seed() {
    let mut a = seeded([7; 32]);
    let mut b = seeded([7; 32]);
    let ia = redact(&mut a, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    let ib = redact(&mut b, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    assert_eq!(shape(&a, ia), shape(&b, ib));
    let ia2 = redact(&mut a, RedactionStyle::Pixelate, p(100., 10.), p(160., 40.));
    assert_ne!(pixelate_seed(&a, ia), pixelate_seed(&a, ia2));
    let mut c = seeded([8; 32]);
    let ic = redact(&mut c, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    assert_ne!(
        pixelate_seed(&a, ia),
        pixelate_seed(&c, ic),
        "a different seed gives different jitter"
    );
}

#[test]
fn invalid_images_are_rejected() {
    assert!(matches!(
        EditorSession::new(vec![0; 10], 400, 300, 1., FontFallback::BundledOnly),
        Err(EditorError::InvalidImage)
    ));
    assert!(matches!(
        EditorSession::new(vec![], 0, 0, 1., FontFallback::BundledOnly),
        Err(EditorError::InvalidImage)
    ));
    assert!(matches!(
        EditorSession::new(vec![0; 16], 2, 2, f32::NAN, FontFallback::BundledOnly),
        Err(EditorError::InvalidImage)
    ));
}

#[test]
fn a_session_with_a_scale_outside_the_range_is_refused() {
    for scale in [1e30, f32::INFINITY, 0.0, -1.0, 0.2, 9.0] {
        let session = EditorSession::new(vec![0; 16], 2, 2, scale, FontFallback::BundledOnly);
        assert!(matches!(session, Err(EditorError::InvalidImage)), "{scale}");
    }
    for scale in [1.0, 2.0, 0.25, 8.0] {
        assert!(
            EditorSession::new(vec![0; 16], 2, 2, scale, FontFallback::BundledOnly).is_ok(),
            "{scale}"
        );
    }
}

#[test]
fn degenerate_pencil_of_one_point_is_not_added() {
    let mut s = session();
    s.set_tool(Tool::Pencil);
    s.pointer_down(p(10., 10.), NONE, Z, 1);
    s.pointer_up(p(10., 10.), NONE, Z);
    assert!(!s.has_annotations());
    drag(&mut s, p(10., 10.), p(50., 50.), NONE);
    assert!(s.has_annotations());
}

#[test]
fn document_json_round_trips() {
    let mut s = session();
    draw(&mut s, Tool::Ellipse, p(10., 10.), p(110., 60.));
    let doc = crate::document::Document::from_json(&s.document_json()).unwrap();
    assert_eq!(doc, *s.document());
}

#[test]
fn chrome_scale_sizes_handles_in_view_points() {
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let pixel = |s: &mut EditorSession| {
        let mut out = vec![0u8; 400 * 300 * 4];
        s.render_overlay(&viewport, &mut out).unwrap();
        let i = (60 * 400 + 115) * 4;
        out[i..i + 4].to_vec()
    };
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    assert_ne!(
        pixel(&mut s),
        vec![0x2F, 0x7B, 0xF6, 255],
        "a 10 px handle does not reach 5 px out"
    );
    s.set_chrome_scale(2.0);
    assert_eq!(
        pixel(&mut s),
        vec![0x2F, 0x7B, 0xF6, 255],
        "a 20 px handle does"
    );
}

#[test]
fn clear_selection_deselects_without_touching_the_document() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    let before = s.document().clone();
    assert_eq!(s.clear_selection(), EditorEvent::Changed);
    assert_eq!(s.selection(), None);
    assert_eq!(*s.document(), before);
    assert_eq!(s.clear_selection(), EditorEvent::None);
}

// MARK: Blur preview while dragging

/// A 400x300 base of fine black-and-white stripes: detail a blur must hide.
fn striped_session() -> EditorSession {
    let base: Vec<u8> = (0..400 * 300)
        .flat_map(|i| {
            if (i % 400) % 2 == 0 {
                [255u8, 255, 255, 255]
            } else {
                [0, 0, 0, 255]
            }
        })
        .collect();
    EditorSession::new(base, 400, 300, 1.0, FontFallback::BundledOnly).unwrap()
}

fn full_view() -> Viewport {
    Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    }
}

fn render(s: &mut EditorSession) -> Vec<u8> {
    let mut out = vec![0u8; 400 * 300 * 4];
    s.render_overlay(&full_view(), &mut out).unwrap();
    out
}

fn pixel(out: &[u8], x: usize, y: usize) -> [u8; 4] {
    let i = (y * 400 + x) * 4;
    [out[i], out[i + 1], out[i + 2], out[i + 3]]
}

#[test]
fn a_blur_being_dragged_replaces_its_region_with_blurred_pixels() {
    let mut s = striped_session();
    s.set_redaction_style(RedactionStyle::Blur);
    s.set_tool(Tool::Redaction);
    s.pointer_down(p(40.3, 50.6), NONE, Z, 1);
    s.pointer_drag(p(200., 150.), NONE, Z);
    s.pointer_drag(p(240.2, 180.7), NONE, Z);
    let out = render(&mut s);
    // The snapped region 40...241 x 50...181 is opaque and grey: the stripes
    // are gone, nothing of the base shows through.
    for (x, y) in [(40, 50), (240, 180), (140, 115), (41, 51)] {
        let px = pixel(&out, x, y);
        assert_eq!(px[3], 255, "opaque at {x},{y}");
        assert!(
            (100..=155).contains(&px[0]),
            "blurred grey at {x},{y}: {px:?}"
        );
    }
    // No anti-aliased fringe: outside the snapped region nothing is drawn.
    for (x, y) in [(39, 100), (241, 100), (100, 49), (100, 181)] {
        assert_eq!(pixel(&out, x, y), [0, 0, 0, 0], "untouched at {x},{y}");
    }
    assert!(
        s.base_mask_rects()
            .contains(&Rect::new(40., 50., 201., 131.))
    );
}

#[test]
fn a_blur_being_dragged_reads_the_annotations_beneath_it() {
    let mut s = striped_session();
    s.set_style(Style {
        color: Color {
            r: 255,
            g: 0,
            b: 0,
            a: 255,
        },
        filled: true,
        ..Style::default()
    });
    draw(&mut s, Tool::FilledRectangle, p(100., 100.), p(300., 200.));
    s.set_redaction_style(RedactionStyle::Blur);
    s.set_tool(Tool::Redaction);
    s.pointer_down(p(120., 120.), NONE, Z, 1);
    s.pointer_drag(p(280., 180.), NONE, Z);
    let px = pixel(&render(&mut s), 200, 150);
    assert!(
        px[0] > 200 && px[1] < 40 && px[2] < 40,
        "the red beneath is blurred, not the stripes: {px:?}"
    );
}

#[test]
fn after_the_drag_the_overlay_is_the_exact_blur_again() {
    let mut s = striped_session();
    s.set_redaction_style(RedactionStyle::Blur);
    s.set_tool(Tool::Redaction);
    s.pointer_down(p(40., 50.), NONE, Z, 1);
    s.pointer_drag(p(150., 120.), NONE, Z);
    let _ = render(&mut s);
    s.pointer_drag(p(240., 180.), NONE, Z);
    let _ = render(&mut s);
    s.pointer_up(p(240., 180.), NONE, Z);
    let after = render(&mut s);
    // A fresh session with the same document, never dragged, renders the
    // exact effect; the dragged one must match it once the gesture ends.
    let mut fresh = striped_session();
    fresh.set_redaction_style(RedactionStyle::Blur);
    fresh.set_tool(Tool::Redaction);
    fresh.pointer_down(p(40., 50.), NONE, Z, 1);
    fresh.pointer_up(p(240., 180.), NONE, Z);
    assert_eq!(
        fresh.document().annotations[0].shape,
        s.document().annotations[0].shape
    );
    assert!(render(&mut fresh) == after);
}

#[test]
fn export_during_a_drag_never_uses_the_preview() {
    let mut s = striped_session();
    s.set_redaction_style(RedactionStyle::Blur);
    s.set_tool(Tool::Redaction);
    s.pointer_down(p(40., 50.), NONE, Z, 1);
    s.pointer_drag(p(240., 180.), NONE, Z);
    let _ = render(&mut s);
    let (w, h) = s.final_size();
    let mut during = vec![0u8; (w * h * 4) as usize];
    s.render_final(&mut during).unwrap();

    let mut fresh = striped_session();
    fresh.set_redaction_style(RedactionStyle::Blur);
    fresh.set_tool(Tool::Redaction);
    fresh.pointer_down(p(40., 50.), NONE, Z, 1);
    fresh.pointer_up(p(240., 180.), NONE, Z);
    let mut exact = vec![0u8; (w * h * 4) as usize];
    fresh.render_final(&mut exact).unwrap();
    assert!(during == exact);
}

#[test]
fn moving_a_blur_uses_the_preview_and_stays_a_redaction() {
    let mut s = striped_session();
    let id = redact(&mut s, RedactionStyle::Blur, p(40., 50.), p(140., 150.));
    s.set_tool(Tool::Select);
    s.pointer_down(p(90., 100.), NONE, Z, 1);
    s.pointer_drag(p(190., 120.), NONE, Z);
    let out = render(&mut s);
    assert_eq!(
        shape(&s, id).rect().unwrap(),
        Rect::new(140., 70., 100., 100.)
    );
    let px = pixel(&out, 190, 120);
    assert_eq!(px[3], 255);
    assert!((100..=155).contains(&px[0]), "{px:?}");
    assert_eq!(
        pixel(&out, 90, 100)[3],
        0,
        "the old place shows the base again"
    );
}

// MARK: Redaction tool, filled rectangle and tool size

#[test]
fn redaction_tool_draws_the_current_style() {
    assert_eq!(
        session().redaction_style(),
        RedactionStyle::Pixelate,
        "the default"
    );
    for style in [
        RedactionStyle::Pixelate,
        RedactionStyle::Blur,
        RedactionStyle::BlackOut,
    ] {
        let mut s = session();
        let id = redact(&mut s, style, p(10.5, 20.), p(110., 80.));
        let rect = Rect::new(10.5, 20., 99.5, 60.);
        match (style, shape(&s, id)) {
            (RedactionStyle::Pixelate, Shape::Pixelate { rect: r, .. })
            | (
                RedactionStyle::Blur,
                Shape::Blur {
                    rect: r,
                    seed: None,
                },
            )
            | (RedactionStyle::BlackOut, Shape::BlackOut { rect: r }) => assert_eq!(r, rect),
            (style, other) => panic!("{style:?} drew {other:?}"),
        }
        assert_eq!(s.redaction_style(), style);
        assert_eq!(s.document().annotations.len(), 1);
    }
}

/// A 400x300 base, transparent except a 50%-alpha secret checkerboard in
/// 100...200 x 100...200.
fn translucent_session() -> (EditorSession, Vec<u8>) {
    let base: Vec<u8> = (0..400 * 300)
        .flat_map(|i| {
            let (x, y) = (i % 400, i / 400);
            let inside = (100..200).contains(&x) && (100..200).contains(&y);
            if !inside {
                [0, 0, 0, 0]
            } else if (x / 2 + y / 2) % 2 == 0 {
                [100, 0, 0, 128]
            } else {
                [0, 100, 0, 128]
            }
        })
        .collect();
    let s = EditorSession::new(base.clone(), 400, 300, 1.0, FontFallback::BundledOnly).unwrap();
    (s, base)
}

#[test]
fn black_out_replaces_pixels_and_ignores_alpha_beneath() {
    let (mut s, base) = translucent_session();
    // Snapped outward to 90...161 x 120...181: over the translucent secret
    // and the transparent area beside it.
    redact(
        &mut s,
        RedactionStyle::BlackOut,
        p(90.5, 120.3),
        p(160.2, 180.7),
    );
    s.clear_selection();
    let mut fin = vec![0u8; 400 * 300 * 4];
    s.render_final(&mut fin).unwrap();
    let overlay = render(&mut s);
    for y in 0..300 {
        for x in 0..400 {
            let inside = (90..161).contains(&x) && (120..181).contains(&y);
            if inside {
                assert_eq!(pixel(&fin, x, y), [0, 0, 0, 255], "export at {x},{y}");
                assert_eq!(pixel(&overlay, x, y), [0, 0, 0, 255], "overlay at {x},{y}");
            } else {
                assert_eq!(
                    pixel(&fin, x, y),
                    pixel(&base, x, y),
                    "export untouched at {x},{y}"
                );
                assert_eq!(
                    pixel(&overlay, x, y),
                    [0, 0, 0, 0],
                    "overlay untouched at {x},{y}"
                );
            }
        }
    }
}

#[test]
fn effects_above_a_black_out_read_the_black() {
    let mut s = striped_session();
    redact(&mut s, RedactionStyle::BlackOut, p(50., 50.), p(250., 200.));
    // Deselect first, or the style change would convert the black-out.
    s.clear_selection();
    redact(&mut s, RedactionStyle::Blur, p(100., 100.), p(200., 150.));
    s.clear_selection();
    s.set_style(Style {
        color: Color::rgb(255, 230, 0),
        ..s.style()
    });
    draw(&mut s, Tool::Highlighter, p(60., 160.), p(240., 190.));
    s.clear_selection();
    let out = render(&mut s);
    assert_eq!(
        pixel(&out, 150, 125),
        [0, 0, 0, 255],
        "the blur sees only black"
    );
    assert_eq!(
        pixel(&out, 150, 175),
        [0, 0, 0, 255],
        "the highlighter multiplies black"
    );
}

#[test]
fn black_out_is_masked_on_the_base() {
    let mut s = session();
    let id = redact(&mut s, RedactionStyle::BlackOut, p(10.5, 10.), p(60., 40.));
    assert_eq!(s.base_mask_rects(), vec![Rect::new(10., 10., 50., 30.)]);
    // Selected, moved and resized like the other redactions.
    s.set_tool(Tool::Select);
    s.clear_selection();
    drag(&mut s, p(30., 25.), p(130., 25.), NONE);
    assert_eq!(s.selection(), Some(id));
    assert_eq!(s.base_mask_rects(), vec![Rect::new(110., 10., 50., 30.)]);
    drag(&mut s, p(159.5, 40.), p(209.5, 60.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::BlackOut {
            rect: Rect::new(110.5, 10., 99.5, 50.)
        }
    );
    assert!(
        s.base_mask_rects()
            .contains(&Rect::new(110., 10., 100., 50.))
    );
}

#[test]
fn converting_a_selected_redaction_is_one_undo_step() {
    let mut s = session();
    let below = draw(&mut s, Tool::Rectangle, p(300., 10.), p(390., 90.));
    let id = redact(&mut s, RedactionStyle::Blur, p(10., 10.), p(110., 60.));
    let above = draw(&mut s, Tool::Rectangle, p(300., 150.), p(390., 250.));
    s.set_tool(Tool::Select);
    drag(&mut s, p(50., 30.), p(50., 30.), NONE);
    assert_eq!(s.selection(), Some(id));
    let rect = shape(&s, id).rect().unwrap();
    assert_eq!(
        s.set_redaction_style(RedactionStyle::BlackOut),
        EditorEvent::Changed
    );
    assert_eq!(shape(&s, id), Shape::BlackOut { rect });
    let order: Vec<AnnotationId> = s.document().annotations.iter().map(|a| a.id).collect();
    assert_eq!(
        order,
        vec![below, id, above],
        "same id, same place in the z-order"
    );
    assert_eq!(s.selection(), Some(id));
    assert_eq!(s.redaction_style(), RedactionStyle::BlackOut);
    assert_eq!(
        s.set_redaction_style(RedactionStyle::BlackOut),
        EditorEvent::None,
        "already that style"
    );
    assert_eq!(s.undo(), EditorEvent::Changed);
    assert_eq!(shape(&s, id), Shape::Blur { rect, seed: None });
    assert!(s.document().get(above).is_some());
    s.undo();
    assert_eq!(
        s.document().get(above),
        None,
        "the step before the conversion"
    );
    assert_eq!(shape(&s, id), Shape::Blur { rect, seed: None });
    // Without a selected redaction only the tool's style changes.
    s.clear_selection();
    assert_eq!(
        s.set_redaction_style(RedactionStyle::Pixelate),
        EditorEvent::None
    );
    assert_eq!(s.redaction_style(), RedactionStyle::Pixelate);
}

#[test]
fn selecting_a_redaction_makes_the_tool_follow_its_style() {
    let mut s = session();
    let blur = redact(&mut s, RedactionStyle::Blur, p(10., 10.), p(110., 60.));
    s.clear_selection();
    s.set_redaction_style(RedactionStyle::BlackOut);
    assert_eq!(
        shape(&s, blur),
        Shape::Blur {
            rect: Rect::new(10., 10., 100., 50.),
            seed: None
        },
        "nothing selected, nothing converted"
    );
    s.set_tool(Tool::Select);
    drag(&mut s, p(50., 30.), p(50., 30.), NONE);
    assert_eq!(s.selection(), Some(blur));
    assert_eq!(s.redaction_style(), RedactionStyle::Blur);
    assert_eq!(s.selected_shape_kind(), Some(ShapeKind::Blur));
}

#[test]
fn selected_shape_kind_follows_the_selection() {
    let mut s = session();
    assert_eq!(s.selected_shape_kind(), None);
    draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(60., 60.));
    assert_eq!(s.selected_shape_kind(), Some(ShapeKind::Rectangle));
    redact(&mut s, RedactionStyle::BlackOut, p(100., 10.), p(160., 60.));
    assert_eq!(s.selected_shape_kind(), Some(ShapeKind::BlackOut));
    s.set_redaction_style(RedactionStyle::Pixelate);
    assert_eq!(s.selected_shape_kind(), Some(ShapeKind::Pixelate));
    s.clear_selection();
    assert_eq!(s.selected_shape_kind(), None);
}

const SECRET_A: [u8; 4] = [201, 17, 99, 255];
const SECRET_B: [u8; 4] = [13, 222, 150, 255];

/// A 400x300 base of a 2-pixel checkerboard of two secret colours, so no blur
/// or pixelate of it can equal either.
fn secret_session() -> (EditorSession, Vec<u8>) {
    let base: Vec<u8> = (0..400 * 300)
        .flat_map(|i| {
            if ((i % 400) / 2 + (i / 400) / 2) % 2 == 0 {
                SECRET_A
            } else {
                SECRET_B
            }
        })
        .collect();
    let s = EditorSession::new(base.clone(), 400, 300, 1.0, FontFallback::BundledOnly).unwrap();
    (s, base)
}

/// The overlay over the base with the base hidden under `base_mask_rects`,
/// as the canvas shows it.
fn as_the_canvas_shows(s: &mut EditorSession, base: &[u8]) -> Vec<u8> {
    let overlay = render(s);
    let mut under = base.to_vec();
    for m in s.base_mask_rects() {
        for y in m.y as usize..(m.y + m.h) as usize {
            for x in m.x as usize..(m.x + m.w) as usize {
                under[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4].fill(0);
            }
        }
    }
    overlay
        .chunks_exact(4)
        .zip(under.chunks_exact(4))
        .flat_map(|(o, u)| {
            let inv = 255 - o[3] as u32;
            std::array::from_fn::<u8, 4, _>(|c| {
                (o[c] as u32 + (u[c] as u32 * inv + 127) / 255).min(255) as u8
            })
        })
        .collect()
}

fn assert_no_secret_in(out: &[u8], rect: Rect, step: &str) {
    for y in rect.y as usize..(rect.y + rect.h) as usize {
        for x in rect.x as usize..(rect.x + rect.w) as usize {
            let px = pixel(out, x, y);
            assert!(
                px != SECRET_A && px != SECRET_B,
                "{step}: the secret shows at {x},{y}"
            );
        }
    }
}

#[test]
fn conversion_never_exposes_the_base() {
    let (mut s, base) = secret_session();
    let id = redact(&mut s, RedactionStyle::Blur, p(60.5, 40.2), p(300.3, 220.6));
    let rect = Rect::new(60., 40., 241., 181.);
    let zoomed = Viewport {
        source: Rect::new(50.25, 30.5, 140., 100.),
        out_width: 350,
        out_height: 250,
    };
    let check = |s: &mut EditorSession, step: &str| {
        assert!(s.base_mask_rects().contains(&rect), "{step}: masked");
        assert_no_secret_in(&as_the_canvas_shows(s, &base), rect, step);
        let mut fin = vec![0u8; 400 * 300 * 4];
        s.render_final(&mut fin).unwrap();
        assert_no_secret_in(&fin, rect, step);
        // Zoomed in, the overlay alone covers the masked area completely.
        let mut out = vec![0u8; 350 * 250 * 4];
        s.render_overlay(&zoomed, &mut out).unwrap();
        for y in 0..250 {
            for x in 0..350 {
                let image = Point::new(
                    50.25 + (x as f32 + 0.5) * 0.4,
                    30.5 + (y as f32 + 0.5) * 0.4,
                );
                if rect.contains(image) {
                    assert_eq!(
                        out[(y * 350 + x) * 4 + 3],
                        255,
                        "{step}: see-through at {x},{y}"
                    );
                }
            }
        }
    };
    check(&mut s, "blur");
    s.set_redaction_style(RedactionStyle::BlackOut);
    check(&mut s, "black-out");
    s.set_redaction_style(RedactionStyle::Pixelate);
    assert!(matches!(shape(&s, id), Shape::Pixelate { .. }));
    check(&mut s, "pixelate");
    s.undo();
    assert!(matches!(shape(&s, id), Shape::BlackOut { .. }));
    check(&mut s, "first undo");
    s.undo();
    assert!(matches!(shape(&s, id), Shape::Blur { .. }));
    check(&mut s, "second undo");
}

#[test]
fn converted_pixelate_gets_a_fresh_seed() {
    let mut s = seeded([5; 32]);
    let id = redact(&mut s, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    let first = pixelate_seed(&s, id);
    s.set_redaction_style(RedactionStyle::Blur);
    s.set_redaction_style(RedactionStyle::Pixelate);
    let second = pixelate_seed(&s, id);
    assert_ne!(first, second);
    s.set_redaction_style(RedactionStyle::BlackOut);
    s.set_redaction_style(RedactionStyle::Pixelate);
    assert_ne!(
        pixelate_seed(&s, id),
        second,
        "every conversion draws a new seed"
    );
}

#[test]
fn filled_rectangle_tool_sets_filled() {
    let mut s = session();
    assert!(!s.style().filled);
    let filled = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(60., 60.));
    assert!(s.document().get(filled).unwrap().style.filled);
    assert_eq!(
        shape(&s, filled),
        Shape::Rectangle {
            rect: Rect::new(10., 10., 50., 50.)
        }
    );
    assert!(!s.style().filled, "the session's own fill is untouched");
    s.set_style(Style {
        filled: true,
        ..s.style()
    });
    s.clear_selection();
    let outline = draw(&mut s, Tool::Rectangle, p(100., 10.), p(150., 60.));
    assert!(!s.document().get(outline).unwrap().style.filled);
    assert!(s.style().filled, "the session's own fill is untouched");
    let ellipse = draw(&mut s, Tool::Ellipse, p(200., 10.), p(250., 60.));
    assert!(
        s.document().get(ellipse).unwrap().style.filled,
        "the ellipse tool follows the style"
    );
}

#[test]
fn a_colour_change_keeps_a_drawn_filled_rectangle_filled() {
    let mut s = session();
    let id = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(60., 60.));
    let blue = Color::rgb(0, 0, 255);
    assert_eq!(
        s.set_style(Style {
            color: blue,
            ..s.style()
        }),
        EditorEvent::Changed
    );
    let style = s.document().get(id).unwrap().style;
    assert_eq!(style.color, blue);
    assert!(style.filled, "only the colour changed");
    assert!(!s.style().filled);
    s.set_style(Style {
        filled: true,
        ..s.style()
    });
    s.set_style(Style {
        filled: false,
        ..s.style()
    });
    assert!(
        !s.document().get(id).unwrap().style.filled,
        "the fill control still unfills it"
    );
}

// MARK: Render options and inverse arrows

const OPTION: Modifiers = Modifiers {
    shift: false,
    option: true,
    command: false,
};
const GREY: [u8; 4] = [128, 128, 128, 255];

fn final_render(s: &mut EditorSession) -> Vec<u8> {
    let (w, h) = s.final_size();
    let mut out = vec![0u8; (w * h * 4) as usize];
    s.render_final(&mut out).unwrap();
    out
}

#[test]
fn inverse_setting_swaps_arrow_ends() {
    let mut s = session();
    let id = draw(&mut s, Tool::Arrow, p(20., 30.), p(120., 80.));
    assert_eq!(
        shape(&s, id),
        Shape::Arrow {
            from: p(20., 30.),
            to: p(120., 80.),
            via: None
        },
        "off: the head at the end"
    );
    s.delete_selection();
    s.set_inverse_arrows(true);
    s.pointer_down(p(20., 30.), NONE, Z, 1);
    s.pointer_drag(p(70., 50.), NONE, Z);
    let draft = s.document().annotations.last().unwrap().shape.clone();
    assert_eq!(
        draft,
        Shape::Arrow {
            from: p(70., 50.),
            to: p(20., 30.),
            via: None
        },
        "the live draft is swapped too"
    );
    s.pointer_up(p(120., 80.), NONE, Z);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Arrow {
            from: p(120., 80.),
            to: p(20., 30.),
            via: None
        }
    );
    s.delete_selection();
    // Shift still snaps the free end around the drag start.
    drag(&mut s, p(0., 0.), p(100., 40.), SHIFT);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Arrow {
            from: p(100., 0.),
            to: p(0., 0.),
            via: None
        }
    );
    s.delete_selection();
    let line = draw(&mut s, Tool::Line, p(20., 30.), p(120., 80.));
    assert_eq!(
        shape(&s, line),
        Shape::Line {
            from: p(20., 30.),
            to: p(120., 80.)
        },
        "lines are never swapped"
    );
}

#[test]
fn option_inverts_the_setting_for_one_arrow() {
    let mut s = session();
    s.set_tool(Tool::Arrow);
    s.set_inverse_arrows(true);
    drag(&mut s, p(20., 30.), p(120., 80.), OPTION);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Arrow {
            from: p(20., 30.),
            to: p(120., 80.),
            via: None
        }
    );
    s.delete_selection();
    s.set_inverse_arrows(false);
    drag(&mut s, p(20., 30.), p(120., 80.), OPTION);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Arrow {
            from: p(120., 80.),
            to: p(20., 30.),
            via: None
        }
    );
    s.delete_selection();
    drag(&mut s, p(20., 30.), p(120., 80.), NONE);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Arrow {
            from: p(20., 30.),
            to: p(120., 80.),
            via: None
        },
        "for that arrow only"
    );
}

/// A filled rectangle over 100...200 x 100...150 on the flat grey base.
fn filled_rectangle_session(options: RenderOptions) -> EditorSession {
    let mut s = session();
    s.set_render_options(options);
    draw(&mut s, Tool::FilledRectangle, p(100., 100.), p(200., 150.));
    s.clear_selection();
    s
}

fn inside_the_rectangle(x: usize, y: usize) -> bool {
    (100..200).contains(&x) && (100..150).contains(&y)
}

#[test]
fn shadow_off_leaves_pixels_outside_the_stroke_untouched() {
    let off = final_render(&mut filled_rectangle_session(RenderOptions {
        object_shadow: false,
        smooth_pencil: true,
    }));
    let on = final_render(&mut filled_rectangle_session(RenderOptions::default()));
    for x in [110, 150, 190] {
        assert_eq!(pixel(&off, x, 150), GREY, "just below the shape at {x}");
        assert!(
            pixel(&on, x, 150)[0] < 120,
            "a shadow darkens it: {:?}",
            pixel(&on, x, 150)
        );
    }
    for y in 0..300 {
        for x in 0..400 {
            if !inside_the_rectangle(x, y) {
                assert_eq!(pixel(&off, x, y), GREY, "untouched at {x},{y}");
            }
        }
    }
    assert_eq!(
        pixel(&off, 150, 125),
        pixel(&on, 150, 125),
        "the shape itself is the same"
    );
}

#[test]
fn smooth_off_draws_straight_segments() {
    let l_shape = |smooth_pencil: bool| {
        let mut s = session();
        s.set_render_options(RenderOptions {
            object_shadow: false,
            smooth_pencil,
        });
        s.set_style(Style {
            stroke_width: 2.0,
            ..s.style()
        });
        s.set_tool(Tool::Pencil);
        s.pointer_down(p(50., 50.), NONE, Z, 1);
        s.pointer_drag(p(150., 50.), NONE, Z);
        s.pointer_drag(p(150., 150.), NONE, Z);
        s.pointer_up(p(150., 150.), NONE, Z);
        assert_eq!(
            shape(&s, s.selection().unwrap()),
            Shape::Pencil {
                points: vec![p(50., 50.), p(150., 50.), p(150., 150.)]
            }
        );
        final_render(&mut s)
    };
    let on_stroke = |px: [u8; 4]| px[0] > 220 && px[1] < 90 && px[3] == 255;
    let straight = l_shape(false);
    let smooth = l_shape(true);
    for (x, y) in [
        (150, 50),
        (100, 49),
        (100, 50),
        (120, 50),
        (150, 80),
        (149, 100),
    ] {
        assert!(
            on_stroke(pixel(&straight, x, y)),
            "straight, on the L at {x},{y}: {:?}",
            pixel(&straight, x, y)
        );
    }
    // The curve passes through the same points but bows outward between
    // them (7 px at the middle of each leg), off the straight legs.
    for (x, y) in [(100, 50), (120, 50), (150, 80)] {
        assert_eq!(pixel(&smooth, x, y), GREY, "smooth, off the L at {x},{y}");
    }
    assert!(
        on_stroke(pixel(&smooth, 100, 43)),
        "smooth, where it bows: {:?}",
        pixel(&smooth, 100, 43)
    );
    assert_eq!(pixel(&straight, 100, 43), GREY);
}

#[test]
fn export_matches_overlay_options() {
    let off = RenderOptions {
        object_shadow: false,
        smooth_pencil: true,
    };
    let mut s = filled_rectangle_session(off);
    let fin = final_render(&mut s);
    let overlay = render(&mut s);
    for y in 0..300 {
        for x in 0..400 {
            if !inside_the_rectangle(x, y) {
                assert_eq!(
                    pixel(&fin, x, y),
                    GREY,
                    "no shadow in the export at {x},{y}"
                );
                assert_eq!(
                    pixel(&overlay, x, y)[3],
                    0,
                    "no shadow in the overlay at {x},{y}"
                );
            } else {
                // The overlay over the base is the export, rounding aside
                // where the rounded corners are partly covered.
                let (o, f) = (pixel(&overlay, x, y), pixel(&fin, x, y));
                let seen: Vec<u8> = (0..4)
                    .map(|c| {
                        (o[c] as u32 + (GREY[c] as u32 * (255 - o[3] as u32) + 127) / 255) as u8
                    })
                    .collect();
                assert!(
                    seen.iter().zip(f).all(|(a, b)| a.abs_diff(b) <= 1),
                    "seen {seen:?}, exported {f:?} at {x},{y}"
                );
            }
        }
    }
    let mut shadowed = filled_rectangle_session(RenderOptions::default());
    assert!(
        pixel(&render(&mut shadowed), 150, 150)[3] > 0,
        "with the default the overlay has a shadow"
    );
}

/// A pencil zigzag and a filled rectangle with a blur over both.
fn shapes_under_a_blur(s: &mut EditorSession) -> AnnotationId {
    s.set_tool(Tool::Pencil);
    s.pointer_down(p(60., 60.), NONE, Z, 1);
    for (i, x) in [90., 120., 150., 180., 210.].into_iter().enumerate() {
        s.pointer_drag(p(x, if i % 2 == 0 { 140. } else { 60. }), NONE, Z);
    }
    s.pointer_up(p(210., 140.), NONE, Z);
    draw(s, Tool::FilledRectangle, p(230., 70.), p(300., 130.));
    s.clear_selection();
    let blur = redact(s, RedactionStyle::Blur, p(40., 40.), p(320., 160.));
    s.clear_selection();
    blur
}

#[test]
fn changing_the_options_refreshes_effects_that_read_what_lies_beneath() {
    let options = RenderOptions {
        object_shadow: false,
        smooth_pencil: false,
    };
    let mut stale = session();
    let blur = shapes_under_a_blur(&mut stale);
    let before = render(&mut stale);
    stale.set_render_options(options);
    let after = render(&mut stale);
    let mut fresh = session();
    fresh.set_render_options(options);
    shapes_under_a_blur(&mut fresh);
    assert!(before != after, "the options change what the blur reads");
    assert!(after == render(&mut fresh), "stale exact blur patch");
    assert!(final_render(&mut stale) == final_render(&mut fresh));
    // While the blur is moved its preview is rebuilt for the new options.
    stale.set_render_options(RenderOptions::default());
    let moved = |s: &mut EditorSession| {
        s.set_tool(Tool::Select);
        s.pointer_down(p(180., 100.), NONE, Z, 1);
        s.pointer_drag(p(190., 110.), NONE, Z);
    };
    moved(&mut stale);
    assert_eq!(stale.selection(), Some(blur));
    let _ = render(&mut stale);
    stale.set_render_options(options);
    moved(&mut fresh);
    assert!(
        render(&mut stale) == render(&mut fresh),
        "stale blur preview"
    );
}

// MARK: The clipboard is untrusted both ways

#[test]
fn copied_pixelate_json_carries_no_seed() {
    let mut s = seeded([9; 32]);
    let id = redact(&mut s, RedactionStyle::Pixelate, p(10., 10.), p(60., 40.));
    let original = pixelate_seed(&s, id);
    let json = s.copy_selection().unwrap();
    assert!(!json.contains(&original.to_string()), "{json}");
    assert!(json.contains(r#""seed":0"#), "{json}");
    assert_eq!(s.paste(&json), EditorEvent::Changed);
    let pasted = pixelate_seed(&s, s.selection().unwrap());
    assert_ne!(pasted, original);
    assert_ne!(pasted, 0);
}

/// Clipboard JSON for `shape` (a JSON object) with the default style at
/// `font_size`.
fn clip(shape: &str, font_size: &str) -> String {
    format!(
        r#"{{"shape":{shape},"style":{{"color":{{"r":242,"g":61,"b":61,"a":255}},"stroke":"medium","filled":false,"text_style":"plain","font_size":{font_size}}}}}"#
    )
}

#[test]
fn untrusted_pastes_change_nothing() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    let fine = clip(r#"{"type":"counter","center":{"x":50,"y":50}}"#, "18");
    let point = r#"{"x":1,"y":1},"#;
    let pencil = |n: usize| {
        clip(
            &format!(
                r#"{{"type":"pencil","points":[{}{{"x":2,"y":2}}]}}"#,
                point.repeat(n - 1)
            ),
            "18",
        )
    };
    let cases = [
        (
            "NaN",
            clip(r#"{"type":"counter","center":{"x":NaN,"y":50}}"#, "18"),
        ),
        (
            "infinite",
            clip(
                r#"{"type":"arrow","from":{"x":1e39,"y":0},"to":{"x":0,"y":0}}"#,
                "18",
            ),
        ),
        (
            "out of f64 range",
            clip(
                r#"{"type":"line","from":{"x":1e400,"y":0},"to":{"x":0,"y":0}}"#,
                "18",
            ),
        ),
        (
            "1e12 wide",
            clip(
                r#"{"type":"pixelate","rect":{"x":0,"y":0,"w":1e12,"h":50},"seed":1}"#,
                "18",
            ),
        ),
        (
            "far away",
            clip(
                r#"{"type":"black_out","rect":{"x":5000,"y":0,"w":50,"h":50}}"#,
                "18",
            ),
        ),
        ("10^7 pencil points", pencil(10_000_000)),
        ("100,001 pencil points", pencil(100_001)),
        (
            "oversized",
            clip(
                &format!(
                    r#"{{"type":"text","origin":{{"x":5,"y":5}},"text":"{}"}}"#,
                    "a".repeat(5 << 20)
                ),
                "18",
            ),
        ),
        (
            "100,001 characters",
            clip(
                &format!(
                    r#"{{"type":"text","origin":{{"x":5,"y":5}},"text":"{}"}}"#,
                    "a".repeat(100_001)
                ),
                "18",
            ),
        ),
        (
            "huge font",
            clip(r#"{"type":"counter","center":{"x":50,"y":50}}"#, "1e6"),
        ),
        (
            "tiny font",
            clip(r#"{"type":"counter","center":{"x":50,"y":50}}"#, "0.1"),
        ),
        (
            "colour out of range",
            fine.replace(r#""r":242"#, r#""r":300"#),
        ),
        ("unknown stroke", fine.replace(r#""medium""#, r#""huge""#)),
    ];
    let before = s.document().clone();
    let selection = s.selection();
    for (what, json) in &cases {
        assert_eq!(s.paste(json), EditorEvent::None, "{what}");
        assert_eq!(*s.document(), before, "{what}");
        assert_eq!(s.selection(), selection, "{what}");
        assert_eq!(s.tool(), Tool::Rectangle, "{what}");
    }
    s.undo();
    assert!(!s.can_undo(), "no undo step was added");
    s.redo();
    assert_eq!(
        s.paste(&fine),
        EditorEvent::Changed,
        "the same JSON within bounds pastes"
    );
}

#[test]
fn a_paste_may_hang_off_the_image() {
    let mut s = session();
    // 400x300: within -1600...2000 on both axes, after the 10-point offset.
    let json = clip(
        r#"{"type":"black_out","rect":{"x":-1610,"y":250,"w":3600,"h":100}}"#,
        "18",
    );
    assert_eq!(s.paste(&json), EditorEvent::Changed);
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::BlackOut {
            rect: Rect::new(-1600., 260., 3600., 100.)
        }
    );
    let past = clip(
        r#"{"type":"black_out","rect":{"x":-1611,"y":250,"w":3600,"h":100}}"#,
        "18",
    );
    assert_eq!(s.paste(&past), EditorEvent::None);
}

// MARK: Style model: widths in points, arrow styles, counter numbering

use crate::document::{
    ArrowStyle, CounterStyle, DOCUMENT_FORMAT, Document, DocumentError, counter_label,
};

/// A style as format 1 wrote it.
fn legacy_style(stroke: &str, text_style: &str) -> String {
    format!(
        r#"{{"color":{{"r":230,"g":40,"b":40,"a":255}},"stroke":"{stroke}","filled":false,"text_style":"{text_style}","font_size":18.0}}"#
    )
}

fn format_1_json() -> String {
    format!(
        r#"{{"format":1,"image_size":{{"w":400.0,"h":300.0}},"scale":1.0,"annotations":[
        {{"id":1,"shape":{{"type":"arrow","from":{{"x":40.0,"y":40.0}},"to":{{"x":300.0,"y":200.0}}}},"style":{}}},
        {{"id":2,"shape":{{"type":"text","origin":{{"x":30.0,"y":240.0}},"text":"Hi"}},"style":{}}},
        {{"id":3,"shape":{{"type":"counter","center":{{"x":350.0,"y":60.0}}}},"style":{}}},
        {{"id":4,"shape":{{"type":"rectangle","rect":{{"x":200.0,"y":20.0,"w":60.0,"h":40.0}}}},"style":{}}}
        ],"crop":null,"next_id":5}}"#,
        legacy_style("large", "plain"),
        legacy_style("small", "plain"),
        legacy_style("large", "plain"),
        legacy_style("medium", "boxed"),
    )
}

#[test]
fn format_1_document_opens_with_the_same_look() {
    let doc = Document::from_json(&format_1_json()).unwrap();
    assert_eq!(doc.format, DOCUMENT_FORMAT);
    let style = |i: usize| doc.annotations[i].style;
    assert_eq!(style(0).stroke_width, 8.0, "large");
    assert_eq!(
        style(0).arrow_style,
        ArrowStyle::Straight,
        "how its arrows were drawn"
    );
    assert_eq!(style(1).stroke_width, 2.0, "small");
    assert_eq!(style(1).text_style, TextStyle::Plain, "plain stays plain");
    assert_eq!(
        style(2).stroke_width,
        4.0,
        "a counter keeps the size it had, whatever its stroke said"
    );
    assert_eq!(style(3).stroke_width, 4.0, "medium");
    assert_eq!(style(3).text_style, TextStyle::Boxed);
    for i in 0..4 {
        assert_eq!(style(i).counter_style, CounterStyle::Numbers);
        assert_eq!(style(i).effect_strength, 0.0);
        assert_eq!(style(i).color, Color::rgb(230, 40, 40));
    }
    assert_eq!(
        doc.annotations[2].shape,
        Shape::Counter {
            center: p(350., 60.),
            restart: false,
            first: None,
            size: None,
        }
    );
    assert_eq!(doc.counter_label(3).as_deref(), Some("1"));
    let saved = doc.to_json();
    assert!(saved.contains(r#""format":3"#), "{saved}");
    assert!(
        saved.contains(r#""stroke_width":8.0"#) && !saved.contains(r#""stroke":"#),
        "{saved}"
    );
}

#[test]
fn format_3_round_trips() {
    let mut s = session();
    let style = Style {
        stroke_width: 10.0,
        arrow_style: ArrowStyle::Double,
        counter_style: CounterStyle::Roman,
        text_style: TextStyle::Outlined,
        font_size: 24.0,
        effect_strength: 0.5,
        ..s.style()
    };
    s.set_style(style);
    assert_eq!(s.style(), style);
    draw(&mut s, Tool::Arrow, p(10., 10.), p(200., 100.));
    s.set_next_counter_number(3);
    s.set_tool(Tool::Counter);
    s.pointer_down(p(300., 40.), NONE, Z, 1);
    text_at(&mut s, p(50., 200.), "Hello");
    redact(
        &mut s,
        RedactionStyle::Pixelate,
        p(200., 150.),
        p(300., 250.),
    );
    let json = s.document_json();
    let doc = Document::from_json(&json).unwrap();
    assert_eq!(doc, *s.document());
    for field in [
        r#""format":3"#,
        r#""stage":"#,
        "stroke_width",
        r#""arrow_style":"double""#,
        r#""counter_style":"roman""#,
        "effect_strength",
        r#""restart":true,"first":3"#,
        r#""text_style":"outlined""#,
    ] {
        assert!(json.contains(field), "{field} in {json}");
    }
}

#[test]
fn unknown_format_is_rejected() {
    let json = format_1_json().replacen(r#""format":1"#, r#""format":4"#, 1);
    assert!(matches!(
        Document::from_json(&json),
        Err(DocumentError::UnsupportedFormat(4))
    ));
    let zero = format_1_json().replacen(r#""format":1"#, r#""format":0"#, 1);
    assert!(matches!(
        Document::from_json(&zero),
        Err(DocumentError::UnsupportedFormat(0))
    ));
}

#[test]
fn a_stored_document_with_a_field_out_of_range_is_refused() {
    let mut s = session();
    draw(&mut s, Tool::Arrow, p(10., 10.), p(200., 100.));
    let json = s.document_json();
    assert!(Document::from_json(&json).is_ok());
    let cases = [
        (
            "width",
            json.replace(r#""stroke_width":7.0"#, r#""stroke_width":1e9"#),
        ),
        (
            "thin width",
            json.replace(r#""stroke_width":7.0"#, r#""stroke_width":0.5"#),
        ),
        (
            "strength",
            json.replace(r#""effect_strength":0.0"#, r#""effect_strength":7.0"#),
        ),
        (
            "font",
            json.replace(r#""font_size":30.0"#, r#""font_size":0.0"#),
        ),
        (
            "arrow style",
            json.replace(r#""arrow_style":"tapered""#, r#""arrow_style":"curly""#),
        ),
        ("far away", json.replace(r#""x":200.0"#, r#""x":1e30"#)),
        ("image size", json.replace(r#""w":400.0"#, r#""w":-1.0"#)),
    ];
    for (what, bad) in cases {
        assert_ne!(bad, json, "{what}: the case changes something");
        assert!(Document::from_json(&bad).is_err(), "{what}");
    }
}

#[test]
fn step_tool_size_walks_the_width_table_and_clamps() {
    let mut s = session();
    assert_eq!(s.style().stroke_width, 7.0);
    let mut seen = vec![];
    while s.step_tool_size(true) == EditorEvent::Changed {
        seen.push(s.style().stroke_width);
    }
    assert_eq!(seen, [10.0, 15.0, 25.0]);
    assert_eq!(
        s.step_tool_size(true),
        EditorEvent::None,
        "clamped at the top"
    );
    seen.clear();
    while s.step_tool_size(false) == EditorEvent::Changed {
        seen.push(s.style().stroke_width);
    }
    assert_eq!(seen, [15.0, 10.0, 7.0, 3.0, 1.0]);
    assert_eq!(
        s.step_tool_size(false),
        EditorEvent::None,
        "clamped at the bottom"
    );
    assert_eq!(
        s.style().font_size,
        30.0,
        "the font size is not a drawing tool's size"
    );
    assert!(!s.can_undo(), "without a selection nothing is recorded");
    // With a selection: its width steps too, one undo step each.
    let id = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(60., 60.));
    assert_eq!(s.step_tool_size(true), EditorEvent::Changed);
    let style = s.document().get(id).unwrap().style;
    assert_eq!(style.stroke_width, 3.0);
    assert!(style.filled, "nothing but the width changes");
    s.step_tool_size(true);
    assert_eq!(s.document().get(id).unwrap().style.stroke_width, 7.0);
    s.undo();
    assert_eq!(s.document().get(id).unwrap().style.stroke_width, 3.0);
    s.undo();
    assert_eq!(s.document().get(id).unwrap().style.stroke_width, 1.0);
    s.undo();
    assert!(!s.has_annotations());
}

#[test]
fn step_tool_size_walks_font_sizes_for_text() {
    let mut s = session();
    s.set_tool(Tool::Text);
    assert_eq!(s.step_tool_size(true), EditorEvent::Changed);
    assert_eq!(s.style().font_size, 36.0);
    assert_eq!(
        s.style().stroke_width,
        7.0,
        "the width is not the text's size"
    );
    for _ in 0..10 {
        s.step_tool_size(true);
    }
    assert_eq!(s.style().font_size, 288.0);
    assert_eq!(s.step_tool_size(true), EditorEvent::None);
    let mut seen = vec![];
    while s.step_tool_size(false) == EditorEvent::Changed {
        seen.push(s.style().font_size);
    }
    assert_eq!(
        seen,
        [
            216.0, 144.0, 96.0, 72.0, 48.0, 36.0, 30.0, 24.0, 20.0, 16.0, 13.0, 10.0
        ]
    );
    // A selected text with the Move tool steps its font size, one undo step.
    s.set_style(Style {
        font_size: 20.0,
        ..s.style()
    });
    let id = text_at(&mut s, p(50., 50.), "Hi");
    s.set_tool(Tool::Select);
    s.pointer_down(p(55., 55.), NONE, Z, 1);
    s.pointer_up(p(55., 55.), NONE, Z);
    assert_eq!(s.selection(), Some(id));
    assert_eq!(s.step_tool_size(true), EditorEvent::Changed);
    assert_eq!(s.document().get(id).unwrap().style.font_size, 24.0);
    assert_eq!(s.document().get(id).unwrap().style.stroke_width, 7.0);
    s.undo();
    assert_eq!(s.document().get(id).unwrap().style.font_size, 20.0);
}

#[test]
fn counter_labels() {
    assert_eq!(counter_label(1, CounterStyle::Numbers), "1");
    assert_eq!(counter_label(12, CounterStyle::Numbers), "12");
    assert_eq!(counter_label(1, CounterStyle::UpperLetters), "A");
    assert_eq!(counter_label(26, CounterStyle::UpperLetters), "Z");
    assert_eq!(counter_label(27, CounterStyle::UpperLetters), "AA");
    assert_eq!(counter_label(52, CounterStyle::UpperLetters), "AZ");
    assert_eq!(counter_label(53, CounterStyle::UpperLetters), "BA");
    assert_eq!(counter_label(703, CounterStyle::UpperLetters), "AAA");
    assert_eq!(counter_label(2, CounterStyle::LowerLetters), "b");
    assert_eq!(counter_label(28, CounterStyle::LowerLetters), "ab");
    assert_eq!(counter_label(1, CounterStyle::Roman), "I");
    assert_eq!(counter_label(4, CounterStyle::Roman), "IV");
    assert_eq!(counter_label(14, CounterStyle::Roman), "XIV");
    assert_eq!(counter_label(1994, CounterStyle::Roman), "MCMXCIV");
    assert_eq!(counter_label(3999, CounterStyle::Roman), "MMMCMXCIX");
    assert_eq!(counter_label(4000, CounterStyle::Roman), "4000");
    assert_eq!(
        counter_label(u32::MAX, CounterStyle::UpperLetters).len(),
        7,
        "no overflow"
    );
}

fn place_counter(s: &mut EditorSession, at: Point) -> AnnotationId {
    s.set_tool(Tool::Counter);
    s.pointer_down(at, NONE, Z, 1);
    s.pointer_up(at, NONE, Z);
    s.selection().unwrap()
}

#[test]
fn restart_begins_a_new_run() {
    let mut s = session();
    let a = place_counter(&mut s, p(20., 50.));
    let b = place_counter(&mut s, p(60., 50.));
    assert_eq!(s.next_counter_number(), 3);
    s.set_next_counter_number(1);
    assert_eq!(s.next_counter_number(), 1);
    let c = place_counter(&mut s, p(100., 50.));
    let d = place_counter(&mut s, p(140., 50.));
    let labels = |s: &EditorSession| {
        [a, b, c, d].map(|id| s.document().counter_label(id).unwrap_or_default())
    };
    assert_eq!(labels(&s), ["1", "2", "1", "2"]);
    assert_eq!(
        shape(&s, c),
        Shape::Counter {
            center: p(100., 50.),
            restart: true,
            first: Some(1),
            size: Some(20.0),
        }
    );
    assert_eq!(
        shape(&s, d),
        Shape::Counter {
            center: p(140., 50.),
            restart: false,
            first: None,
            size: Some(20.0),
        },
        "the number clears after one counter"
    );
    // Without the restarting counter the runs join again.
    s.select(c);
    s.delete_selection();
    assert_eq!(s.document().counter_number(d), Some(3));
    // Going back to the number that is next anyway cancels it.
    s.set_next_counter_number(9);
    s.set_next_counter_number(4);
    let e = place_counter(&mut s, p(180., 50.));
    assert_eq!(s.document().counter_number(e), Some(4));
    // Each counter shows its own numbering style.
    s.clear_selection();
    s.set_style(Style {
        counter_style: CounterStyle::UpperLetters,
        ..s.style()
    });
    let f = place_counter(&mut s, p(220., 50.));
    assert_eq!(s.document().counter_label(f).as_deref(), Some("E"));
    assert_eq!(s.document().counter_label(e).as_deref(), Some("4"));
}

#[test]
fn a_long_counter_label_widens_the_disc() {
    let mut s = session();
    s.set_style(Style {
        counter_style: CounterStyle::Roman,
        ..s.style()
    });
    let mut ids = vec![];
    for i in 0..8 {
        ids.push(place_counter(&mut s, p(20. + i as f32 * 40., 100.)));
    }
    let doc = s.document();
    let width = |id| doc.bounds(id).unwrap().w;
    assert_eq!(doc.counter_label(ids[1]).as_deref(), Some("II"));
    assert_eq!(
        width(ids[0]),
        width(ids[1]),
        "one and two characters fit the circle"
    );
    assert_eq!(doc.counter_label(ids[7]).as_deref(), Some("VIII"));
    assert!(
        width(ids[7]) > width(ids[1]) + 10.0,
        "{} vs {}",
        width(ids[7]),
        width(ids[1])
    );
    assert_eq!(
        doc.bounds(ids[7]).unwrap().h,
        doc.bounds(ids[1]).unwrap().h,
        "only wider"
    );
}

#[test]
fn a_counter_grows_with_the_stroke_width() {
    let mut s = session();
    let standard = place_counter(&mut s, p(50., 50.));
    s.clear_selection();
    s.set_style(Style {
        stroke_width: 25.0,
        ..s.style()
    });
    let thick = place_counter(&mut s, p(150., 50.));
    let doc = s.document();
    let d = |id| doc.bounds(id).unwrap().h;
    // Labels of 20 and 45 points: 1.4 times that across plus the 1.5-point ring each side.
    assert!((d(standard) - 31.0).abs() < 0.01, "{}", d(standard));
    assert!((d(thick) - 66.0).abs() < 0.01, "{}", d(thick));
}

#[test]
fn a_width_outside_the_table_snaps_to_the_nearest() {
    let mut s = session();
    for (asked, got) in [
        (5.0, 7.0),
        (2.5, 3.0),
        (100.0, 25.0),
        (0.0, 1.0),
        (-3.0, 1.0),
        (f32::NAN, 7.0),
        (f32::INFINITY, 25.0),
        (3.0, 3.0),
    ] {
        s.set_style(Style {
            stroke_width: 10.0,
            ..s.style()
        });
        s.set_style(Style {
            stroke_width: asked,
            ..s.style()
        });
        assert_eq!(s.style().stroke_width, got, "{asked}");
    }
    for (asked, got) in [
        (21.0, 20.0),
        (22.0, 24.0),
        (1000.0, 288.0),
        (0.0, 10.0),
        (f32::NAN, 30.0),
    ] {
        s.set_style(Style {
            font_size: 13.0,
            ..s.style()
        });
        s.set_style(Style {
            font_size: asked,
            ..s.style()
        });
        assert_eq!(s.style().font_size, got, "font {asked}");
    }
    // A selection gets the snapped value too.
    let id = draw(&mut s, Tool::Line, p(10., 10.), p(100., 10.));
    s.set_style(Style {
        stroke_width: 9.0,
        ..s.style()
    });
    assert_eq!(s.document().get(id).unwrap().style.stroke_width, 10.0);
}

#[test]
fn a_colour_change_keeps_a_size_outside_the_table() {
    // A pasted text may carry a font size the table does not have; changing
    // only its colour must not resize it.
    let mut s = session();
    let json = r#"{"shape":{"type":"text","origin":{"x":20,"y":20},"text":"Hi"},"style":{"color":{"r":0,"g":0,"b":0,"a":255},"stroke_width":5.0,"filled":false,"text_style":"plain","font_size":22.5,"arrow_style":"tapered","counter_style":"numbers","effect_strength":0.0}}"#;
    assert_eq!(s.paste(json), EditorEvent::Changed);
    let id = s.selection().unwrap();
    assert_eq!(
        s.style().font_size,
        22.5,
        "selecting adopts the style as it is"
    );
    s.set_style(Style {
        color: Color::rgb(0, 0, 255),
        ..s.style()
    });
    let style = s.document().get(id).unwrap().style;
    assert_eq!((style.font_size, style.stroke_width), (22.5, 5.0));
    assert_eq!(style.color, Color::rgb(0, 0, 255));
}

/// A session with a fixed jitter seed, so pixelate blocks are reproducible.
fn seeded_session(base: Vec<u8>) -> EditorSession {
    EditorSession::with_seed(base, 400, 300, 1.0, FontFallback::BundledOnly, [7; 32]).unwrap()
}

fn flat_grey() -> Vec<u8> {
    (0..400 * 300).flat_map(|_| GREY).collect()
}

#[test]
fn effect_strength_only_strengthens() {
    // Pixelate: at 0 the block is today's 10 points, at 1 four times that.
    let blocks = |strength: f32| {
        let mut s = seeded_session(flat_grey());
        s.set_style(Style {
            effect_strength: strength,
            ..s.style()
        });
        redact(&mut s, RedactionStyle::Pixelate, p(0., 0.), p(80., 80.));
        final_render(&mut s)
    };
    let standard = blocks(0.0);
    assert_ne!(
        pixel(&standard, 5, 5),
        pixel(&standard, 15, 5),
        "10-pixel blocks"
    );
    assert_eq!(pixel(&standard, 1, 1), pixel(&standard, 9, 9));
    let strongest = blocks(1.0);
    for (x, y) in [(1, 1), (39, 1), (1, 39), (39, 39), (20, 20)] {
        assert_eq!(
            pixel(&strongest, x, y),
            pixel(&strongest, 5, 5),
            "one 40-pixel block at {x},{y}"
        );
    }
    assert_ne!(
        pixel(&strongest, 41, 5),
        pixel(&strongest, 5, 5),
        "the next block"
    );
    // Blur: a strength of 1 reaches four times as far.
    let blur = |strength: f32| {
        let mut base = flat_grey();
        for y in 90..130 {
            for x in 200..240 {
                base[(y * 400 + x) * 4..(y * 400 + x) * 4 + 3].copy_from_slice(&[0, 0, 0]);
            }
        }
        let mut s = seeded_session(base);
        s.set_style(Style {
            effect_strength: strength,
            ..s.style()
        });
        redact(&mut s, RedactionStyle::Blur, p(100., 100.), p(160., 120.));
        final_render(&mut s)
    };
    assert_eq!(
        pixel(&blur(0.0), 158, 110),
        GREY,
        "40 pixels is beyond today's reach"
    );
    assert!(
        pixel(&blur(1.0), 158, 110)[0] < GREY[0],
        "and within four times it"
    );
    // No value is weaker than today's: below 0 and not a number become 0.
    let mut s = session();
    for (asked, got) in [(-1.0, 0.0), (f32::NAN, 0.0), (7.0, 1.0), (0.25, 0.25)] {
        s.set_style(Style {
            effect_strength: 0.5,
            ..s.style()
        });
        s.set_style(Style {
            effect_strength: asked,
            ..s.style()
        });
        assert_eq!(s.style().effect_strength, got, "{asked}");
    }
    // Black-out ignores it.
    let black = |strength: f32| {
        let mut s = session();
        s.set_style(Style {
            effect_strength: strength,
            ..s.style()
        });
        redact(&mut s, RedactionStyle::BlackOut, p(10., 10.), p(60., 60.));
        final_render(&mut s)
    };
    assert!(black(0.0) == black(1.0));
}

#[test]
fn changing_the_strength_of_a_drawn_blur_redraws_it() {
    let mut s = seeded_session(flat_grey());
    redact(&mut s, RedactionStyle::Pixelate, p(0., 0.), p(80., 80.));
    let before = final_render(&mut s);
    assert_eq!(
        s.set_style(Style {
            effect_strength: 1.0,
            ..s.style()
        }),
        EditorEvent::Changed
    );
    let after = final_render(&mut s);
    assert!(before != after, "the cached patch is not reused");
    s.undo();
    assert!(final_render(&mut s) == before);
}

#[test]
fn selection_tool_names_the_kind() {
    let mut s = session();
    assert_eq!(s.selection_tool(), None);
    let cases = [
        (Tool::Arrow, Tool::Arrow),
        (Tool::Line, Tool::Line),
        (Tool::Rectangle, Tool::Rectangle),
        (Tool::FilledRectangle, Tool::FilledRectangle),
        (Tool::Ellipse, Tool::Ellipse),
        (Tool::Pencil, Tool::Pencil),
        (Tool::Highlighter, Tool::Highlighter),
    ];
    for (drawn, named) in cases {
        draw(&mut s, drawn, p(10., 10.), p(100., 80.));
        assert_eq!(s.selection_tool(), Some(named), "{drawn:?}");
        s.delete_selection();
    }
    for style in [
        RedactionStyle::Blur,
        RedactionStyle::Pixelate,
        RedactionStyle::BlackOut,
    ] {
        redact(&mut s, style, p(10., 10.), p(100., 80.));
        assert_eq!(s.selection_tool(), Some(Tool::Redaction), "{style:?}");
        s.delete_selection();
    }
    place_counter(&mut s, p(200., 200.));
    assert_eq!(s.selection_tool(), Some(Tool::Counter));
    text_at(&mut s, p(250., 250.), "Hi");
    assert_eq!(s.selection_tool(), Some(Tool::Text));
    s.clear_selection();
    assert_eq!(s.selection_tool(), None);
}

/// Clipboard JSON for a counter with a format 2 style; `field` replaces
/// one `"name":value` pair of the valid style.
fn clip2(field: (&str, &str)) -> String {
    let fields = [
        ("color", r#"{"r":242,"g":61,"b":61,"a":255}"#),
        ("stroke_width", "6.0"),
        ("filled", "false"),
        ("text_style", r#""outlined""#),
        ("font_size", "18.0"),
        ("arrow_style", r#""double""#),
        ("counter_style", r#""roman""#),
        ("effect_strength", "0.5"),
    ];
    let style: Vec<String> = fields
        .iter()
        .map(|(name, value)| {
            format!(
                r#""{name}":{}"#,
                if *name == field.0 { field.1 } else { value }
            )
        })
        .collect();
    format!(
        r#"{{"shape":{{"type":"counter","center":{{"x":50,"y":50}}}},"style":{{{}}}}}"#,
        style.join(",")
    )
}

#[test]
fn pasted_style_fields_are_validated() {
    let mut s = session();
    let cases = [
        ("width not a number", clip2(("stroke_width", "NaN"))),
        ("width 1e9", clip2(("stroke_width", "1e9"))),
        ("width infinite", clip2(("stroke_width", "1e39"))),
        ("width below the table", clip2(("stroke_width", "0.5"))),
        ("width negative", clip2(("stroke_width", "-4"))),
        ("font 0", clip2(("font_size", "0"))),
        ("strength 7", clip2(("effect_strength", "7"))),
        ("strength negative", clip2(("effect_strength", "-0.5"))),
        ("unknown arrow style", clip2(("arrow_style", r#""curly""#))),
        (
            "unknown counter style",
            clip2(("counter_style", r#""greek""#)),
        ),
        ("unknown text style", clip2(("text_style", r#""shadowed""#))),
        ("width as text", clip2(("stroke_width", r#""6""#))),
    ];
    for (what, json) in &cases {
        assert_eq!(s.paste(json), EditorEvent::None, "{what}: {json}");
        assert!(!s.has_annotations(), "{what}");
    }
    assert_eq!(
        s.paste(&clip2(("filled", "false"))),
        EditorEvent::Changed,
        "the valid style pastes"
    );
    let style = s.document().annotations[0].style;
    assert_eq!(
        (
            style.stroke_width,
            style.arrow_style,
            style.counter_style,
            style.effect_strength
        ),
        (6.0, ArrowStyle::Double, CounterStyle::Roman, 0.5)
    );
}

#[test]
fn every_style_option_changes_what_is_drawn() {
    // Each option the bars show for a tool must reach the pixels.
    let render = |tool: Tool, style: Style, from: Point, to: Point| {
        let mut s = seeded_session(flat_grey());
        s.set_render_options(RenderOptions {
            object_shadow: false,
            smooth_pencil: true,
        });
        s.set_style(style);
        match tool {
            Tool::Text => {
                text_at(&mut s, from, "Hello");
            }
            Tool::Counter => {
                place_counter(&mut s, from);
            }
            Tool::Redaction => {
                // Over a gradient, so blocks and blur differ.
                draw(&mut s, tool, from, to);
            }
            _ => {
                draw(&mut s, tool, from, to);
            }
        }
        final_render(&mut s)
    };
    let base = Style::default();
    let (a, b) = (p(40., 60.), p(300., 200.));
    let cases: Vec<(&str, Tool, Style, Style)> = vec![
        (
            "arrow width",
            Tool::Arrow,
            base,
            Style {
                stroke_width: 15.0,
                ..base
            },
        ),
        (
            "arrow straight",
            Tool::Arrow,
            base,
            Style {
                arrow_style: ArrowStyle::Straight,
                ..base
            },
        ),
        (
            "arrow double",
            Tool::Arrow,
            Style {
                arrow_style: ArrowStyle::Straight,
                ..base
            },
            Style {
                arrow_style: ArrowStyle::Double,
                ..base
            },
        ),
        (
            "arrow colour",
            Tool::Arrow,
            base,
            Style {
                color: Color::rgb(0, 0, 255),
                ..base
            },
        ),
        (
            "line width",
            Tool::Line,
            base,
            Style {
                stroke_width: 12.0,
                ..base
            },
        ),
        (
            "rectangle width",
            Tool::Rectangle,
            base,
            Style {
                stroke_width: 2.0,
                ..base
            },
        ),
        (
            "ellipse width",
            Tool::Ellipse,
            base,
            Style {
                stroke_width: 2.0,
                ..base
            },
        ),
        (
            "pencil width",
            Tool::Pencil,
            base,
            Style {
                stroke_width: 2.0,
                ..base
            },
        ),
        (
            "highlighter colour",
            Tool::Highlighter,
            base,
            Style {
                color: Color::rgb(255, 214, 10),
                ..base
            },
        ),
        (
            "text size",
            Tool::Text,
            base,
            Style {
                font_size: 48.0,
                ..base
            },
        ),
        (
            "text outlined",
            Tool::Text,
            base,
            Style {
                text_style: TextStyle::Outlined,
                ..base
            },
        ),
        (
            "text boxed",
            Tool::Text,
            base,
            Style {
                text_style: TextStyle::Boxed,
                ..base
            },
        ),
        (
            "counter letters",
            Tool::Counter,
            base,
            Style {
                counter_style: CounterStyle::UpperLetters,
                ..base
            },
        ),
        (
            "counter size",
            Tool::Counter,
            base,
            Style {
                stroke_width: 15.0,
                ..base
            },
        ),
    ];
    for (what, tool, one, other) in cases {
        assert!(
            render(tool, one, a, b) != render(tool, other, a, b),
            "{what}"
        );
    }
    for redaction in [RedactionStyle::Pixelate, RedactionStyle::Blur] {
        let strength = |s: f32| {
            let mut gradient: Vec<u8> = Vec::with_capacity(400 * 300 * 4);
            for y in 0..300u32 {
                for x in 0..400u32 {
                    let v = ((x * 7 + y * 3) % 256) as u8;
                    gradient.extend_from_slice(&[v, 255 - v, v / 2, 255]);
                }
            }
            let mut session = seeded_session(gradient);
            session.set_style(Style {
                effect_strength: s,
                ..session.style()
            });
            redact(&mut session, redaction, a, b);
            final_render(&mut session)
        };
        assert!(strength(0.0) != strength(1.0), "{redaction:?} strength");
    }
}

// MARK: Spotlight

use crate::document::{SPOTLIGHT_DEFAULT_STRENGTH, SpotlightForm};

const NO_SHADOW: RenderOptions = RenderOptions {
    object_shadow: false,
    smooth_pencil: true,
};

/// `GREY` darkened by a dim of `strength`, as source-over black.
fn dimmed(strength: f32) -> u8 {
    (128.0 * (1.0 - strength)).round() as u8
}

fn near_grey(px: [u8; 4], v: u8) -> bool {
    px[..3].iter().all(|c| c.abs_diff(v) <= 1) && px[3] == 255
}

#[test]
fn spotlight_dims_outside_and_leaves_inside() {
    let mut s = session();
    s.set_render_options(NO_SHADOW);
    assert_eq!(
        s.spotlight_form(),
        SpotlightForm::RoundedRect,
        "the default shape"
    );
    assert_eq!(s.spotlight_strength(), SPOTLIGHT_DEFAULT_STRENGTH);
    s.set_spotlight_form(SpotlightForm::Rect);
    let id = draw(&mut s, Tool::Spotlight, p(100., 100.), p(200., 180.));
    assert_eq!(
        shape(&s, id),
        Shape::Spotlight {
            rect: Rect::new(100., 100., 100., 80.),
            form: SpotlightForm::Rect,
            strength: 0.5
        }
    );
    let out = final_render(&mut s);
    for (x, y) in [(150, 140), (101, 101), (198, 178)] {
        assert_eq!(pixel(&out, x, y), GREY, "inside at {x},{y}");
    }
    for (x, y) in [(50, 50), (0, 0), (399, 299), (150, 190), (98, 140)] {
        assert!(
            near_grey(pixel(&out, x, y), dimmed(0.5)),
            "outside at {x},{y}: {:?}",
            pixel(&out, x, y)
        );
    }
    // In the overlay: translucent black outside, nothing inside.
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    s.clear_selection();
    let mut over = vec![0u8; 400 * 300 * 4];
    s.render_overlay(&viewport, &mut over).unwrap();
    assert_eq!(pixel(&over, 150, 140), [0, 0, 0, 0]);
    let outside = pixel(&over, 20, 20);
    assert!(
        outside[..3] == [0, 0, 0] && outside[3].abs_diff(128) <= 1,
        "{outside:?}"
    );
}

#[test]
fn two_spotlights_make_one_layer() {
    let mut s = session();
    s.set_render_options(NO_SHADOW);
    s.set_spotlight_form(SpotlightForm::Rect);
    s.set_spotlight_strength(0.3);
    draw(&mut s, Tool::Spotlight, p(50., 50.), p(150., 150.));
    s.clear_selection();
    s.set_spotlight_strength(0.7);
    draw(&mut s, Tool::Spotlight, p(250., 200.), p(100., 100.));
    let out = final_render(&mut s);
    for (x, y) in [(120, 120), (60, 60), (240, 190)] {
        assert_eq!(pixel(&out, x, y), GREY, "inside one or both at {x},{y}");
    }
    for (x, y) in [(20, 20), (300, 250), (60, 180)] {
        assert!(
            near_grey(pixel(&out, x, y), dimmed(0.7)),
            "the larger strength, once, at {x},{y}: {:?}",
            pixel(&out, x, y)
        );
    }
}

#[test]
fn annotation_above_a_spotlight_is_not_dimmed() {
    let mut s = session();
    s.set_render_options(NO_SHADOW);
    let below = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(60., 60.));
    draw(&mut s, Tool::Spotlight, p(100., 100.), p(200., 200.));
    draw(&mut s, Tool::FilledRectangle, p(300., 10.), p(350., 60.));
    let red = s.document().get(below).unwrap().style.color;
    let out = final_render(&mut s);
    assert_eq!(
        pixel(&out, 320, 30),
        [red.r, red.g, red.b, 255],
        "above: full colour"
    );
    let dim = pixel(&out, 30, 30);
    let expect = |c: u8| (c as f32 * 0.5).round() as u8;
    assert!(
        dim[0].abs_diff(expect(red.r)) <= 1 && dim[1].abs_diff(expect(red.g)) <= 1,
        "below: dimmed {dim:?}"
    );
}

#[test]
fn spotlight_wholly_outside_the_image_dims_everything() {
    let mut s = session();
    s.set_render_options(NO_SHADOW);
    draw(&mut s, Tool::Spotlight, p(-300., -300.), p(-200., -200.));
    let out = final_render(&mut s);
    for (x, y) in [(0, 0), (399, 0), (0, 299), (399, 299), (200, 150)] {
        assert!(
            near_grey(pixel(&out, x, y), dimmed(0.5)),
            "at {x},{y}: {:?}",
            pixel(&out, x, y)
        );
    }
}

#[test]
fn strength_is_clamped() {
    let mut s = session();
    for (asked, got) in [
        (0.0, 0.2),
        (2.0, 0.9),
        (0.6, 0.6),
        (f32::NAN, SPOTLIGHT_DEFAULT_STRENGTH),
        (f32::NEG_INFINITY, 0.2),
    ] {
        s.set_spotlight_strength(asked);
        assert_eq!(s.spotlight_strength(), got, "{asked}");
    }
    // A selected spotlight takes the strength and the shape, one undo step each.
    s.set_spotlight_strength(0.5);
    let id = draw(&mut s, Tool::Spotlight, p(10., 10.), p(100., 100.));
    assert_eq!(s.set_spotlight_strength(0.8), EditorEvent::Changed);
    assert_eq!(
        s.set_spotlight_form(SpotlightForm::Ellipse),
        EditorEvent::Changed
    );
    assert_eq!(
        shape(&s, id),
        Shape::Spotlight {
            rect: Rect::new(10., 10., 90., 90.),
            form: SpotlightForm::Ellipse,
            strength: 0.8
        }
    );
    assert_eq!(
        s.set_spotlight_form(SpotlightForm::Ellipse),
        EditorEvent::None,
        "no change, no step"
    );
    s.undo();
    assert_eq!(
        shape(&s, id),
        Shape::Spotlight {
            rect: Rect::new(10., 10., 90., 90.),
            form: SpotlightForm::RoundedRect,
            strength: 0.8
        }
    );
    s.undo();
    assert_eq!(
        shape(&s, id),
        Shape::Spotlight {
            rect: Rect::new(10., 10., 90., 90.),
            form: SpotlightForm::RoundedRect,
            strength: 0.5
        }
    );
    // Selecting a spotlight adopts its shape and strength.
    s.redo();
    s.redo();
    s.clear_selection();
    s.set_spotlight_strength(0.3);
    s.set_spotlight_form(SpotlightForm::Rect);
    s.set_tool(Tool::Select);
    s.pointer_down(p(50., 50.), NONE, Z, 1);
    s.pointer_up(p(50., 50.), NONE, Z);
    assert_eq!(s.selection(), Some(id), "a click inside selects it");
    assert_eq!(
        (s.spotlight_form(), s.spotlight_strength()),
        (SpotlightForm::Ellipse, 0.8)
    );
    assert_eq!(s.selection_tool(), Some(Tool::Spotlight));
}

#[test]
fn spotlight_is_not_a_redaction() {
    let mut s = session();
    draw(&mut s, Tool::Spotlight, p(10., 10.), p(100., 100.));
    assert!(s.base_mask_rects().is_empty());
    assert!(crate::render::redaction_rects(s.document()).is_empty());
    // A click without a drag makes none.
    s.set_tool(Tool::Spotlight);
    s.pointer_down(p(200., 200.), NONE, Z, 1);
    s.pointer_up(p(200., 200.), NONE, Z);
    assert_eq!(s.document().annotations.len(), 1);
}

#[test]
fn a_pasted_spotlight_with_a_hostile_strength_or_rect_is_refused() {
    let mut s = session();
    let style = r#"{"color":{"r":242,"g":61,"b":61,"a":255},"stroke_width":4.0,"filled":false,"text_style":"plain","font_size":18.0,"arrow_style":"tapered","counter_style":"numbers","effect_strength":0.0}"#;
    let clip = |shape: &str| format!(r#"{{"shape":{shape},"style":{style}}}"#);
    let spot = |rect: &str, form: &str, strength: &str| {
        clip(&format!(
            r#"{{"type":"spotlight","rect":{rect},"form":{form},"strength":{strength}}}"#
        ))
    };
    let fine_rect = r#"{"x":10,"y":10,"w":100,"h":80}"#;
    let cases = [
        ("strength NaN", spot(fine_rect, r#""ellipse""#, "NaN")),
        ("strength infinite", spot(fine_rect, r#""ellipse""#, "1e39")),
        ("strength 1e30", spot(fine_rect, r#""ellipse""#, "1e30")),
        (
            "strength below range",
            spot(fine_rect, r#""ellipse""#, "0.1"),
        ),
        (
            "strength above range",
            spot(fine_rect, r#""ellipse""#, "0.95"),
        ),
        (
            "rect 1e30 wide",
            spot(r#"{"x":10,"y":10,"w":1e30,"h":80}"#, r#""ellipse""#, "0.5"),
        ),
        (
            "rect NaN",
            spot(r#"{"x":NaN,"y":10,"w":100,"h":80}"#, r#""ellipse""#, "0.5"),
        ),
        (
            "rect infinite",
            spot(r#"{"x":1e39,"y":10,"w":100,"h":80}"#, r#""ellipse""#, "0.5"),
        ),
        ("unknown form", spot(fine_rect, r#""star""#, "0.5")),
    ];
    for (what, json) in &cases {
        assert_eq!(s.paste(json), EditorEvent::None, "{what}");
        assert!(!s.has_annotations(), "{what}");
    }
    assert_eq!(
        s.paste(&spot(fine_rect, r#""ellipse""#, "0.5")),
        EditorEvent::Changed
    );
    assert_eq!(
        shape(&s, s.selection().unwrap()),
        Shape::Spotlight {
            rect: Rect::new(20., 20., 100., 80.),
            form: SpotlightForm::Ellipse,
            strength: 0.5
        }
    );
    // A stored document is held to the same ranges.
    let json = s.document_json();
    assert!(Document::from_json(&json).is_ok());
    assert!(Document::from_json(&json.replace(r#""strength":0.5"#, r#""strength":7.0"#)).is_err());
}

#[test]
fn a_blur_above_a_spotlight_follows_every_spotlight() {
    // The dim under a blur depends on all spotlights, also ones far away
    // and above it: their strength sets the layer's opacity.
    let mut s = session();
    s.set_render_options(NO_SHADOW);
    s.set_spotlight_strength(0.3);
    draw(&mut s, Tool::Spotlight, p(0., 0.), p(50., 50.));
    redact(&mut s, RedactionStyle::Blur, p(200., 100.), p(300., 200.));
    s.clear_selection();
    let far = draw(&mut s, Tool::Spotlight, p(350., 250.), p(390., 290.));
    let before = final_render(&mut s);
    assert!(
        near_grey(pixel(&before, 250, 150), dimmed(0.3)),
        "{:?}",
        pixel(&before, 250, 150)
    );
    s.select(far);
    assert_eq!(s.set_spotlight_strength(0.9), EditorEvent::Changed);
    let after = final_render(&mut s);
    assert!(
        near_grey(pixel(&after, 250, 150), dimmed(0.9)),
        "the cached blur is not reused: {:?}",
        pixel(&after, 250, 150)
    );
}

#[test]
fn a_spotlight_round_trips_and_resizes_like_a_rectangle() {
    let mut s = session();
    let id = draw(&mut s, Tool::Spotlight, p(100., 100.), p(200., 200.));
    let doc = Document::from_json(&s.document_json()).unwrap();
    assert_eq!(doc, *s.document());
    // Drag the bottom-right handle.
    s.set_tool(Tool::Select);
    s.pointer_down(p(200., 200.), NONE, Z, 1);
    s.pointer_drag(p(250., 220.), NONE, Z);
    s.pointer_up(p(250., 220.), NONE, Z);
    assert_eq!(
        shape(&s, id),
        Shape::Spotlight {
            rect: Rect::new(100., 100., 150., 120.),
            form: SpotlightForm::RoundedRect,
            strength: 0.5
        }
    );
    // Shift draws a square.
    s.set_tool(Tool::Spotlight);
    drag(&mut s, p(10., 10.), p(60., 30.), SHIFT);
    assert_eq!(
        s.document().annotations.last().unwrap().shape.rect(),
        Some(Rect::new(10., 10., 20., 20.))
    );
}

// MARK: Selection handles

#[test]
fn rect_selection_has_four_corner_handles() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(110., 60.));
    assert_eq!(
        s.chrome().handles,
        vec![p(10., 10.), p(110., 10.), p(110., 60.), p(10., 60.)],
        "corners only"
    );
    let mut a = session();
    draw(&mut a, Tool::Arrow, p(20., 20.), p(120., 80.));
    assert_eq!(
        a.chrome().handles,
        vec![p(20., 20.), p(120., 80.)],
        "a line or arrow shows its two ends"
    );

    // Round, accent, with a white rim; the outline is the accent too.
    // Drawn at 2 px per point, so a 20 px disc with a 3 px rim.
    s.set_tool(Tool::Select);
    s.set_chrome_scale(2.0);
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    s.render_overlay(&viewport, &mut out).unwrap();
    let at = |x: usize, y: usize| out[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4].to_vec();
    assert_eq!(
        at(110, 60),
        vec![0x2F, 0x7B, 0xF6, 255],
        "accent at the corner"
    );
    assert_eq!(
        at(114, 60),
        vec![0x2F, 0x7B, 0xF6, 255],
        "accent 4.5 px out"
    );
    assert_eq!(
        at(118, 60),
        vec![255, 255, 255, 255],
        "white rim 8.5 px out"
    );
    assert_eq!(
        at(118, 68),
        vec![0, 0, 0, 0],
        "round: the square's corner is not covered"
    );
    assert_eq!(at(121, 60), vec![0, 0, 0, 0], "nothing past the rim");
    let outline = at(60, 10);
    assert!(
        outline[2] > outline[0] + 80,
        "the outline is the accent: {outline:?}"
    );
    let edge_middle = at(60, 60);
    assert!(
        edge_middle[2] > edge_middle[0] + 80,
        "an edge's middle has only the outline: {edge_middle:?}"
    );
    assert_eq!(
        at(60, 65),
        at(30, 65),
        "no handle at an edge's middle: below it looks like the rest of the edge"
    );
}

#[test]
fn edge_drag_still_resizes() {
    let mut s = session();
    let id = draw(&mut s, Tool::FilledRectangle, p(10., 10.), p(110., 60.));
    s.set_tool(Tool::Select);
    assert_eq!(s.cursor_at(p(60., 10.), Z), CursorKind::ResizeNs);
    assert_eq!(s.cursor_at(p(110., 35.), Z), CursorKind::ResizeEw);
    assert_eq!(
        s.cursor_at(p(60., 35.), Z),
        CursorKind::Move,
        "the middle still moves"
    );
    drag(&mut s, p(60., 12.), p(60., 2.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(10., 0., 100., 60.)
        },
        "the top edge moved up"
    );
    drag(&mut s, p(113., 30.), p(143., 30.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(10., 0., 130., 60.)
        },
        "the right edge, from just outside"
    );
    drag(&mut s, p(60., 30.), p(70., 40.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(20., 10., 130., 60.)
        },
        "dragging inside moves"
    );

    // At 4x the reach is 6 view points: 1.5 image pixels.
    assert_eq!(s.cursor_at(p(80., 8.7), 4.0), CursorKind::ResizeNs);
    assert_ne!(
        s.cursor_at(p(80., 7.), 4.0),
        CursorKind::ResizeNs,
        "beyond the reach"
    );

    // A thin shape keeps a middle to move it by.
    let mut t = session();
    let thin = draw(&mut t, Tool::FilledRectangle, p(10., 100.), p(110., 108.));
    t.set_tool(Tool::Select);
    assert_eq!(t.cursor_at(p(60., 104.), Z), CursorKind::Move);
    drag(&mut t, p(60., 104.), p(60., 124.), NONE);
    assert_eq!(
        shape(&t, thin),
        Shape::Rectangle {
            rect: Rect::new(10., 120., 100., 8.)
        }
    );
}

// MARK: Crop mode

#[test]
fn crop_frame_starts_as_the_whole_image_and_freeform() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 0., 400., 300.)));
    assert_eq!(s.crop_aspect(), CropAspect::Freeform);
    assert!(!s.is_cropped());
    // Pressing Crop on the whole image crops nothing.
    assert_eq!(s.apply_crop(), EditorEvent::Changed);
    assert_eq!(s.document().stage.canvas, None);
    assert!(!s.can_undo());
    // The shape chosen last time does not carry into the next crop.
    s.set_tool(Tool::Crop);
    s.set_crop_aspect(CropAspect::Ratio { w: 1, h: 1 });
    s.cancel_crop();
    s.set_tool(Tool::Crop);
    assert_eq!(s.crop_aspect(), CropAspect::Freeform);
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 0., 400., 300.)));
}

#[test]
fn aspect_reshapes_the_draft_inside_the_image() {
    let mut s = sized(1000, 1000);
    s.set_tool(Tool::Crop);
    assert_eq!(
        s.set_crop_aspect(CropAspect::Ratio { w: 16, h: 9 }),
        EditorEvent::Changed
    );
    let d = s.crop_draft().unwrap();
    assert_eq!(
        (d.x, d.w, d.h),
        (0., 1000., 563.),
        "the longer side kept, 562.5 rounded up"
    );
    assert!((d.center().y - 500.).abs() <= 0.5, "centred: {d:?}");
    // 9:16 from there keeps the width, 1778 tall, then shrinks to fit.
    s.set_crop_aspect(CropAspect::Ratio { w: 9, h: 16 });
    let d = s.crop_draft().unwrap();
    assert_eq!((d.y, d.w, d.h), (0., 563., 1000.));
    assert!((d.center().x - 500.).abs() <= 0.5, "centred: {d:?}");

    // Original is the image's own shape.
    let mut s = session();
    s.set_tool(Tool::Crop);
    s.set_crop_size(200, 200);
    s.set_crop_aspect(CropAspect::Original);
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 25., 200., 150.)));
    // Freeform keeps the frame as it is.
    assert_eq!(
        s.set_crop_aspect(CropAspect::Freeform),
        EditorEvent::Changed
    );
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 25., 200., 150.)));
    // A ratio with a zero or too large term changes nothing.
    for bad in [
        CropAspect::Ratio { w: 0, h: 9 },
        CropAspect::Ratio { w: 16, h: 0 },
        CropAspect::Ratio { w: u32::MAX, h: 1 },
        CropAspect::Ratio {
            w: 1,
            h: MAX_RATIO_TERM + 1,
        },
    ] {
        assert_eq!(s.set_crop_aspect(bad), EditorEvent::None, "{bad:?}");
        assert_eq!(s.crop_aspect(), CropAspect::Freeform);
    }
    // The largest allowed ratio still gives a frame inside the image.
    s.set_crop_aspect(CropAspect::Ratio {
        w: MAX_RATIO_TERM,
        h: 1,
    });
    let d = s.crop_draft().unwrap();
    assert!(
        d.w >= 1. && d.h >= 1. && d.right() <= 400. && d.bottom() <= 300.,
        "{d:?}"
    );
}

#[test]
fn resizing_keeps_the_aspect() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    s.set_crop_aspect(CropAspect::Ratio { w: 1, h: 1 });
    assert_eq!(s.crop_draft(), Some(Rect::new(50., 0., 300., 300.)));
    // The bottom-right corner dragged to within 6 of the centre guide
    // (x 200): the edge snaps, and the ratio still holds.
    drag(&mut s, p(350., 300.), p(203., 240.), NONE);
    let d = s.crop_draft().unwrap();
    assert_eq!(d.w, d.h, "{d:?}");
    assert_eq!((d.x, d.y), (50., 0.), "the opposite corner stays");
    // An edge dragged far out: the other side follows about the centre,
    // past the image, and the frame stops at the crop limit.
    drag(
        &mut s,
        p(d.right(), d.y + d.h / 2.),
        p(d.right() + 300., d.y + d.h / 2.),
        NONE,
    );
    let e = s.crop_draft().unwrap();
    assert_eq!(e.w, e.h, "{e:?}");
    assert!(
        e.x >= -400. && e.y >= -300. && e.right() <= 800. && e.bottom() <= 600.,
        "{e:?}"
    );
    drag(
        &mut s,
        p(e.right(), e.y + e.h / 2.),
        p(e.right() + 3000., e.y + e.h / 2.),
        NONE,
    );
    let e = s.crop_draft().unwrap();
    assert_eq!(e.w, e.h, "{e:?}");
    assert!(
        e.x >= -400. && e.y >= -300. && e.right() <= 800. && e.bottom() <= 600.,
        "{e:?}"
    );
    // A new frame drawn outside keeps the ratio too.
    s.set_crop_size(100, 100);
    drag(&mut s, p(250., 120.), p(330., 260.), NONE);
    let f = s.crop_draft().unwrap();
    assert_eq!(f.w, f.h, "{f:?}");
    // Shift keeps a freeform frame's own shape.
    s.set_crop_aspect(CropAspect::Freeform);
    s.set_crop_size(200, 100);
    let g = s.crop_draft().unwrap();
    drag(
        &mut s,
        p(g.right(), g.bottom()),
        p(g.right() - 100., g.bottom() - 40.),
        SHIFT,
    );
    let g = s.crop_draft().unwrap();
    assert_eq!((g.w, g.h), (120., 60.), "{g:?}");
}

#[test]
fn set_crop_size_clamps_and_stays_inside() {
    let mut s = sized(1000, 800);
    assert_eq!(
        s.set_crop_size(10, 10),
        EditorEvent::None,
        "outside crop mode"
    );
    s.set_tool(Tool::Crop);
    s.set_crop_size(0, 5);
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 0., 1., 5.)));
    // Larger than the capture reaches past it, up to three times its size.
    s.set_crop_size(5000, 5000);
    assert_eq!(s.crop_draft(), Some(Rect::new(-1000., -800., 3000., 2400.)));
    s.set_crop_size(u32::MAX, u32::MAX);
    assert_eq!(s.crop_draft(), Some(Rect::new(-1000., -800., 3000., 2400.)));
    // The top-left stays where the size fits, and moves in where not.
    s.set_crop_size(200, 100);
    drag(&mut s, p(100., 50.), p(800., 650.), NONE);
    assert_eq!(s.crop_draft(), Some(Rect::new(700., 600., 200., 100.)));
    s.set_crop_size(500, 300);
    assert_eq!(s.crop_draft(), Some(Rect::new(500., 500., 500., 300.)));
    // With a fixed shape the side that changed sets the other.
    s.set_crop_aspect(CropAspect::Ratio { w: 2, h: 1 });
    let d = s.crop_draft().unwrap();
    s.set_crop_size(300, d.h as u32);
    assert_eq!(
        (s.crop_draft().unwrap().w, s.crop_draft().unwrap().h),
        (300., 150.)
    );
    s.set_crop_size(300, 100);
    assert_eq!(
        (s.crop_draft().unwrap().w, s.crop_draft().unwrap().h),
        (200., 100.)
    );
    // A typed one-pixel crop applies.
    s.set_crop_aspect(CropAspect::Freeform);
    s.set_crop_size(1, 5);
    let d = s.crop_draft().unwrap();
    assert_eq!(s.apply_crop(), EditorEvent::Changed);
    assert_eq!(s.document().stage.canvas, Some(d));
    assert_eq!(s.final_size(), (1, 5));
}

#[test]
fn snapping_pulls_an_edge_to_the_image_edge_within_threshold() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    assert!(s.crop_snapping(), "on by default");
    s.set_crop_size(100, 100);
    drag(&mut s, p(100., 50.), p(395., 50.), NONE);
    assert_eq!(s.crop_draft().unwrap().right(), 400.);
    drag(&mut s, p(400., 50.), p(380., 50.), NONE);
    assert_eq!(s.crop_draft().unwrap().right(), 380., "no guide within 6");
    // The reach is 6 points on screen: 1.5 pixels at zoom 4.
    s.pointer_down(p(380., 50.), NONE, 4.0, 1);
    s.pointer_drag(p(397., 50.), NONE, 4.0);
    s.pointer_up(p(397., 50.), NONE, 4.0);
    assert_eq!(s.crop_draft().unwrap().right(), 397.);
    // A moved frame snaps by an edge or its centre.
    s.set_crop_size(100, 100);
    drag(&mut s, p(340., 50.), p(98., 50.), NONE);
    assert_eq!(s.crop_draft().unwrap().x, 0., "{:?}", s.crop_draft());
    // An annotation's bounds are guides too.
    let mut s = session();
    draw(&mut s, Tool::FilledRectangle, p(250., 200.), p(330., 260.));
    s.set_tool(Tool::Crop);
    s.set_crop_size(100, 100);
    drag(&mut s, p(50., 100.), p(50., 257.), NONE);
    assert_eq!(s.crop_draft().unwrap().bottom(), 260.);
}

#[test]
fn command_disables_snapping_for_the_drag() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    s.set_crop_size(100, 100);
    let command = Modifiers {
        command: true,
        ..NONE
    };
    drag(&mut s, p(100., 50.), p(395., 50.), command);
    assert_eq!(s.crop_draft().unwrap().right(), 395.);
    drag(&mut s, p(395., 50.), p(396., 50.), NONE);
    assert_eq!(
        s.crop_draft().unwrap().right(),
        400.,
        "the next drag snaps again"
    );
    s.set_crop_snapping(false);
    drag(&mut s, p(400., 50.), p(396., 50.), NONE);
    assert_eq!(s.crop_draft().unwrap().right(), 396., "snapping off");
}

#[test]
fn dragging_inside_the_frame_moves_it_and_keeps_it_inside() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    s.set_crop_size(100, 80);
    assert_eq!(s.cursor_at(p(50., 40.), Z), CursorKind::Move);
    assert_eq!(s.cursor_at(p(300., 200.), Z), CursorKind::Crosshair);
    assert_eq!(s.cursor_at(p(100., 40.), Z), CursorKind::ResizeEw);
    assert_eq!(
        s.cursor_at(p(100., 70.), Z),
        CursorKind::ResizeNwse,
        "along the corner's bracket"
    );
    drag(&mut s, p(50., 40.), p(120., 100.), NONE);
    assert_eq!(s.crop_draft(), Some(Rect::new(70., 60., 100., 80.)));
    drag(&mut s, p(120., 100.), p(1000., 1000.), NONE);
    assert_eq!(
        s.crop_draft(),
        Some(Rect::new(300., 220., 100., 80.)),
        "stopped at the image's edges"
    );
    // A drag that ends where it began leaves the frame.
    drag(&mut s, p(350., 260.), p(350., 260.), NONE);
    assert_eq!(s.crop_draft(), Some(Rect::new(300., 220., 100., 80.)));
    // A click outside (no drag) keeps the frame too.
    drag(&mut s, p(20., 20.), p(20., 20.), NONE);
    assert_eq!(s.crop_draft(), Some(Rect::new(300., 220., 100., 80.)));
}

#[test]
fn revert_removes_the_crop_and_is_undoable() {
    let mut s = session();
    assert_eq!(s.revert_to_original(), EditorEvent::None);
    s.set_tool(Tool::Crop);
    drag(&mut s, p(10., 10.), p(210., 160.), NONE);
    s.apply_crop();
    assert!(s.is_cropped());
    s.set_tool(Tool::Crop);
    assert_eq!(s.crop_draft(), Some(Rect::new(10., 10., 200., 150.)));
    assert_eq!(s.revert_to_original(), EditorEvent::Changed);
    assert!(!s.is_cropped());
    assert_eq!(
        s.crop_draft(),
        Some(Rect::new(0., 0., 400., 300.)),
        "the frame is the whole image again"
    );
    assert_eq!(s.tool(), Tool::Crop, "still cropping");
    assert_eq!(
        s.revert_to_original(),
        EditorEvent::None,
        "nothing left to revert"
    );
    s.undo();
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(10., 10., 200., 150.))
    );
    assert_eq!(s.crop_draft(), Some(Rect::new(10., 10., 200., 150.)));
    s.undo();
    assert_eq!(s.document().stage.canvas, None);
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 0., 400., 300.)));
}

#[test]
fn snap_picks_the_nearest_guide() {
    assert_eq!(snap(10., &[0., 12., 20.], 6.), 12.);
    assert_eq!(snap(10., &[0., 20.], 6.), 10., "none within reach");
    assert_eq!(snap(10., &[8., 12.], 6.), 8., "a tie goes to the first");
    assert_eq!(snap(10., &[16.], 6.), 16., "the reach is inclusive");
    assert_eq!(snap(10., &[f32::NAN, f32::INFINITY, 11.], 6.), 11.);
    assert_eq!(snap(10., &[], 6.), 10.);
}

#[test]
fn crop_frame_has_brackets_bars_thirds_and_a_dimmed_outside() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    s.set_crop_size(300, 240);
    drag(&mut s, p(150., 120.), p(200., 150.), NONE);
    assert_eq!(s.crop_draft(), Some(Rect::new(50., 30., 300., 240.)));
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut out = vec![0u8; 400 * 300 * 4];
    s.set_chrome_scale(1.0);
    s.render_overlay(&viewport, &mut out).unwrap();
    let px = |x: usize, y: usize| out[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4].to_vec();
    assert_eq!(px(10, 10), [0, 0, 0, 140], "55% black outside");
    assert_eq!(px(100, 100), [0, 0, 0, 0], "clear inside");
    assert_eq!(
        px(50, 200),
        [255, 255, 255, 255],
        "the 1-point frame, inside the edge"
    );
    assert_eq!(
        px(150, 200),
        [153, 153, 153, 153],
        "a thirds line, 60% white"
    );
    assert_eq!(
        px(60, 28),
        [255, 255, 255, 255],
        "the top-left bracket, 3 points thick, just outside"
    );
    assert_eq!(
        px(48, 44),
        [255, 255, 255, 255],
        "its arm down the left edge, 16 long"
    );
    assert!(
        px(48, 46)[3] > 170,
        "a faint dark edge past the arm's end, over the dimming: {:?}",
        px(48, 46)
    );
    assert_eq!(px(48, 47)[3], 140, "and only one pixel of it");
    assert_eq!(px(200, 28), [255, 255, 255, 255], "the top edge's bar");
    assert_eq!(px(351, 150), [255, 255, 255, 255], "the right edge's bar");
    assert_eq!(
        px(200, 32),
        [0, 0, 0, 0],
        "nothing inside the frame but the outline"
    );
    // A frame that is the whole image keeps its brackets in view.
    s.set_crop_size(400, 300);
    s.render_overlay(&viewport, &mut out).unwrap();
    let px = |x: usize, y: usize| out[(y * 400 + x) * 4..(y * 400 + x) * 4 + 4].to_vec();
    assert_eq!(
        px(0, 0),
        [255, 255, 255, 255],
        "slid inside where the overlay ends"
    );
    assert_eq!(px(399, 299), [255, 255, 255, 255]);
    assert_eq!(px(2, 17), [255, 255, 255, 255]);
}

// ---- the stage ----

/// Sets the stage as one undo step, as the stage's own calls will.
fn set_stage(s: &mut EditorSession, change: impl FnOnce(&mut crate::stage::Stage)) {
    change(&mut s.doc.stage);
    s.commit();
}

fn px_at(buf: &[u8], w: u32, x: u32, y: u32) -> [u8; 4] {
    let i = ((y * w + x) * 4) as usize;
    [buf[i], buf[i + 1], buf[i + 2], buf[i + 3]]
}

fn final_image(s: &mut EditorSession) -> (Vec<u8>, u32, u32) {
    let (w, h) = s.final_size();
    let mut out = vec![0u8; (w * h * 4) as usize];
    s.render_final(&mut out).unwrap();
    (out, w, h)
}

fn stage_image(s: &mut EditorSession) -> (Vec<u8>, u32, u32) {
    let (w, h) = s.stage_size();
    let mut out = vec![0u8; (w * h * 4) as usize];
    s.render_stage(&mut out).unwrap();
    (out, w, h)
}

fn plain_background(padding: f32) -> crate::stage::Background {
    crate::stage::Background {
        fill: crate::stage::Fill::Color(Color::WHITE),
        padding,
        shadow: 0.0,
        corners: 0.0,
        ..crate::stage::Background::default()
    }
}

#[test]
fn canvas_past_the_capture_is_filled() {
    let mut s = session();
    let red = Color::rgb(200, 0, 0);
    set_stage(&mut s, |st| {
        st.canvas = Some(Rect::new(-50., 0., 500., 300.));
        st.canvas_fill = red;
    });
    assert_eq!(s.frame_rect(), Rect::new(-50., 0., 500., 300.));
    assert_eq!(s.stage_size(), (500, 300));
    let (fin, w, h) = final_image(&mut s);
    assert_eq!((w, h), (500, 300));
    assert_eq!(
        px_at(&fin, w, 10, 150),
        [200, 0, 0, 255],
        "the extension on the left"
    );
    assert_eq!(px_at(&fin, w, 49, 150), [200, 0, 0, 255]);
    assert_eq!(
        px_at(&fin, w, 50, 150),
        [128, 128, 128, 255],
        "the capture starts at x = 0"
    );
    assert_eq!(
        px_at(&fin, w, 460, 150),
        [200, 0, 0, 255],
        "and on the right"
    );
    let (stage, sw, _) = stage_image(&mut s);
    assert_eq!(stage, fin, "nothing drawn: the stage is the export");
    assert_eq!(sw, 500);
}

#[test]
fn stage_revision_changes_only_when_the_stage_does() {
    let mut s = session();
    let start = s.stage_revision();
    draw(&mut s, Tool::Arrow, p(10., 10.), p(200., 100.));
    assert_eq!(s.stage_revision(), start, "an annotation is not the stage");
    set_stage(&mut s, |st| st.background = Some(plain_background(20.)));
    let padded = s.stage_revision();
    assert_ne!(padded, start);
    set_stage(&mut s, |st| st.background.as_mut().unwrap().padding = 30.);
    assert_ne!(s.stage_revision(), padded);
    s.undo();
    assert_eq!(s.stage_revision(), padded);
    s.undo();
    assert_eq!(s.stage_revision(), start);
}

#[test]
fn annotations_draw_over_the_padding() {
    let mut s = session();
    set_stage(&mut s, |st| st.background = Some(plain_background(40.)));
    assert_eq!(s.frame_rect(), Rect::new(-40., -40., 480., 380.));
    // A rectangle wholly in the left padding.
    s.set_style(Style {
        color: Color::rgb(0, 0, 255),
        filled: true,
        ..s.style()
    });
    draw(&mut s, Tool::FilledRectangle, p(-35., 100.), p(-5., 140.));
    let (fin, w, h) = final_image(&mut s);
    assert_eq!((w, h), (480, 380));
    assert_eq!(
        px_at(&fin, w, 20, 160),
        [0, 0, 255, 255],
        "drawn in the padding"
    );
    assert_eq!(px_at(&fin, w, 20, 20), [255, 255, 255, 255], "the fill");
    assert_eq!(
        px_at(&fin, w, 240, 190),
        [128, 128, 128, 255],
        "the capture"
    );
    // The overlay, for a view of the frame's left part, draws it too.
    let viewport = Viewport {
        source: Rect::new(-40., 0., 100., 300.),
        out_width: 100,
        out_height: 300,
    };
    let mut overlay = vec![0u8; 100 * 300 * 4];
    s.render_overlay(&viewport, &mut overlay).unwrap();
    assert_eq!(px_at(&overlay, 100, 20, 120), [0, 0, 255, 255]);
    assert_eq!(
        px_at(&overlay, 100, 60, 120)[3],
        0,
        "only annotations are in the overlay"
    );
}

#[test]
fn a_black_out_reaching_into_the_padding_is_drawn_and_masked_there() {
    let mut s = session();
    set_stage(&mut s, |st| st.background = Some(plain_background(40.)));
    redact(
        &mut s,
        RedactionStyle::BlackOut,
        p(380., 100.),
        p(430., 150.),
    );
    assert_eq!(
        s.base_mask_rects(),
        vec![Rect::new(380., 100., 50., 50.)],
        "clamped to the frame, not the capture"
    );
    let (fin, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&fin, w, 40 + 390, 40 + 120),
        [0, 0, 0, 255],
        "over the capture"
    );
    assert_eq!(
        px_at(&fin, w, 40 + 420, 40 + 120),
        [0, 0, 0, 255],
        "over the padding"
    );
    assert_eq!(
        px_at(&fin, w, 40 + 435, 40 + 120),
        [255, 255, 255, 255],
        "past it, the fill"
    );
}

#[test]
fn a_blur_over_the_capture_edge_reads_the_stage() {
    let mut s = session();
    set_stage(&mut s, |st| st.background = Some(plain_background(40.)));
    redact(&mut s, RedactionStyle::Blur, p(360., 100.), p(430., 160.));
    let (fin, w, _) = final_image(&mut s);
    // Blurred across the edge: grey and white mix on both sides of it.
    let left = px_at(&fin, w, 40 + 398, 40 + 130);
    let right = px_at(&fin, w, 40 + 402, 40 + 130);
    assert!(left[0] > 128 && left[0] < 255, "{left:?}");
    assert!(right[0] > 128 && right[0] < 255, "{right:?}");
}

#[test]
fn a_capped_frame_exports() {
    // Padding at its maximum round a capture as wide as the cap.
    let mut s = sized(16000, 100);
    set_stage(&mut s, |st| {
        st.background = Some(crate::stage::Background {
            padding: 240.,
            inset: 96.,
            ..plain_background(240.)
        })
    });
    let r = s.frame_rect();
    assert!(
        r.w <= crate::stage::MAX_FRAME_SIDE && r.h <= crate::stage::MAX_FRAME_SIDE,
        "{r:?}"
    );
    let (fin, w, h) = final_image(&mut s);
    assert_eq!((w as f32, h as f32), (r.w, r.h));
    assert!(fin.chunks(4).any(|px| px == [128, 128, 128, 255]));
}

#[test]
fn a_trivial_stage_renders_as_before() {
    let mut s = session();
    draw(&mut s, Tool::Arrow, p(10., 10.), p(200., 100.));
    redact(&mut s, RedactionStyle::Blur, p(100., 100.), p(200., 200.));
    set_stage(&mut s, |st| {
        st.canvas = Some(Rect::new(20., 20., 300., 200.))
    });
    assert!(s.stage().is_trivial(Size::new(400., 300.)));
    assert_eq!(s.stage_geometry().frame, Rect::new(20., 20., 300., 200.));
    assert_eq!(
        s.frame_rect(),
        Rect::new(0., 0., 400., 300.),
        "the view shows the capture, dimmed outside the canvas"
    );
    let (fin, w, h) = final_image(&mut s);
    let base: Vec<u8> = (0..400 * 300)
        .flat_map(|_| [128u8, 128, 128, 255])
        .collect();
    let mut direct = vec![0u8; (w * h * 4) as usize];
    let mut renderer = Renderer::new(FontFallback::BundledOnly);
    renderer
        .render_final(
            &Image {
                data: &base,
                width: 400,
                height: 300,
            },
            s.document(),
            &mut direct,
        )
        .unwrap();
    assert!(fin == direct);
    assert_eq!(s.base_mask_rects(), vec![Rect::new(100., 100., 100., 100.)]);
}

// ---- turn, flip and output scale ----

/// A 400x300 session whose pixels each say where they are: red and green
/// are x and y modulo 256, blue their high bits.
fn located_session() -> EditorSession {
    let at = |i: u32| {
        let (x, y) = (i % 400, i / 400);
        [
            (x & 255) as u8,
            (y & 255) as u8,
            ((x >> 8) | ((y >> 8) << 4)) as u8,
            255,
        ]
    };
    let base: Vec<u8> = (0..400 * 300).flat_map(at).collect();
    EditorSession::new(base, 400, 300, 1.0, FontFallback::BundledOnly).unwrap()
}

/// One of every kind of annotation, at quarter-pixel positions.
fn one_of_each(s: &mut EditorSession) {
    draw(s, Tool::Arrow, p(10.25, 20.5), p(150.75, 90.));
    draw(s, Tool::Line, p(300., 10.), p(390.5, 200.25));
    draw(s, Tool::Rectangle, p(20., 150.), p(120.5, 250.));
    draw(s, Tool::Ellipse, p(200., 150.), p(260., 280.75));
    draw(s, Tool::Highlighter, p(130., 30.), p(230., 50.));
    s.set_tool(Tool::Pencil);
    s.pointer_down(p(50., 50.), NONE, Z, 1);
    s.pointer_drag(p(60.5, 70.25), NONE, Z);
    s.pointer_up(p(80., 75.), NONE, Z);
    redact(s, RedactionStyle::Pixelate, p(250., 60.), p(330., 120.));
    redact(s, RedactionStyle::Blur, p(10., 260.), p(60., 290.));
    redact(s, RedactionStyle::BlackOut, p(340., 250.), p(380., 290.));
    s.set_tool(Tool::Counter);
    s.pointer_down(p(355.5, 140.), NONE, Z, 1);
    text_at(s, p(140., 200.), "Upright");
    draw(s, Tool::Spotlight, p(150., 100.), p(250., 140.));
}

fn assert_same_annotations(a: &Document, b: &Document) {
    assert_eq!(a.annotations.len(), b.annotations.len());
    let close = |x: f32, y: f32| (x - y).abs() < 1e-3;
    for (x, y) in a.annotations.iter().zip(&b.annotations) {
        let (ja, jb) = (
            serde_json::to_value(x).unwrap(),
            serde_json::to_value(y).unwrap(),
        );
        fn numbers(v: &serde_json::Value, out: &mut Vec<f64>) {
            match v {
                serde_json::Value::Number(n) => out.push(n.as_f64().unwrap()),
                serde_json::Value::Array(a) => a.iter().for_each(|v| numbers(v, out)),
                serde_json::Value::Object(o) => o.values().for_each(|v| numbers(v, out)),
                _ => {}
            }
        }
        let (mut na, mut nb) = (Vec::new(), Vec::new());
        numbers(&ja, &mut na);
        numbers(&jb, &mut nb);
        assert_eq!(na.len(), nb.len());
        assert!(
            na.iter().zip(&nb).all(|(p, q)| close(*p as f32, *q as f32)),
            "{ja} vs {jb}"
        );
    }
}

#[test]
fn four_left_turns_return_every_annotation_home() {
    let mut s = session();
    one_of_each(&mut s);
    set_stage(&mut s, |st| {
        st.canvas = Some(Rect::new(-20., 10., 300., 250.))
    });
    let home = s.document().clone();
    let before = s.stage();
    for turn in 1..=4u8 {
        assert_eq!(s.rotate_left(), EditorEvent::Changed);
        assert_eq!(s.stage().quarter_turns, turn % 4);
        let size = s.document().image_size;
        assert_eq!(
            (size.w, size.h),
            if turn % 2 == 1 {
                (300., 400.)
            } else {
                (400., 300.)
            }
        );
    }
    assert_same_annotations(s.document(), &home);
    let canvas = s.stage().canvas.unwrap();
    let want = before.canvas.unwrap();
    assert!(
        (canvas.x - want.x).abs() < 1e-3 && (canvas.w - want.w).abs() < 1e-3,
        "{canvas:?}"
    );
    // Each turn is one undo step.
    for _ in 0..4 {
        assert_eq!(s.undo(), EditorEvent::Changed);
    }
    assert_eq!(s.document(), &home);
}

#[test]
fn two_flips_return_home() {
    for vertical in [false, true] {
        let mut s = session();
        one_of_each(&mut s);
        let home = s.document().clone();
        s.flip(vertical);
        assert!(s.stage().flipped);
        assert_eq!(s.stage().quarter_turns, if vertical { 2 } else { 0 });
        s.flip(vertical);
        assert_eq!((s.stage().quarter_turns, s.stage().flipped), (0, false));
        assert_same_annotations(s.document(), &home);
    }
    // A flip each way is half a turn.
    let mut s = session();
    s.flip(false);
    s.flip(true);
    assert_eq!((s.stage().quarter_turns, s.stage().flipped), (2, false));
}

#[test]
fn a_turn_keeps_each_annotation_over_the_same_content() {
    let ops: [fn(&mut EditorSession); 4] = [
        |s| {
            s.rotate_left();
        },
        |s| {
            s.flip(false);
        },
        |s| {
            s.flip(true);
        },
        |s| {
            s.rotate_left();
            s.flip(false);
            s.rotate_left();
        },
    ];
    for (n, op) in ops.iter().enumerate() {
        let mut s = located_session();
        let arrow = draw(&mut s, Tool::Arrow, p(30., 40.), p(300.5, 50.5));
        let counter = {
            s.set_tool(Tool::Counter);
            s.pointer_down(p(120.5, 250.5), NONE, Z, 1);
            s.selection().unwrap()
        };
        op(&mut s);
        let (stage, w, _) = stage_image(&mut s);
        let under = |q: Point| px_at(&stage, w, q.x.floor() as u32, q.y.floor() as u32);
        let Shape::Arrow { to, .. } = shape(&s, arrow) else {
            panic!()
        };
        assert_eq!(
            under(to),
            [44, 50, 1, 255],
            "case {n}: the arrow's tip is still over pixel (300, 50)"
        );
        let Shape::Counter { center, .. } = shape(&s, counter) else {
            panic!()
        };
        assert_eq!(
            under(center),
            [120, 250, 0, 255],
            "case {n}: the counter is still over pixel (120, 250)"
        );
    }
}

#[test]
fn a_turn_keeps_text_upright_over_its_place() {
    let mut s = session();
    let id = text_at(&mut s, p(100., 50.), "Upright");
    let before = s.bounds(s.document().get(id).unwrap());
    s.rotate_left();
    let after = s.bounds(s.document().get(id).unwrap());
    assert_eq!(
        (after.w, after.h),
        (before.w, before.h),
        "the text is not turned"
    );
    let c = before.center();
    let want = Point::new(c.y, 400. - c.x);
    assert!(
        (after.center().x - want.x).abs() < 1e-3 && (after.center().y - want.y).abs() < 1e-3,
        "{after:?}"
    );
    let Shape::Text { text, .. } = shape(&s, id) else {
        panic!()
    };
    assert_eq!(text, "Upright");
}

#[test]
fn a_redaction_still_covers_what_it_covered() {
    // Annotations, a crop and a redaction, then a turn and flips.
    for op in 0..3 {
        let secret = [1u8, 2, 3, 255];
        let mut base: Vec<u8> = (0..400 * 300)
            .flat_map(|_| [128u8, 128, 128, 255])
            .collect();
        for y in 100..140 {
            for x in 250..330 {
                base[(y * 400 + x) * 4..][..4].copy_from_slice(&secret);
            }
        }
        // A fixed seed: over a flat colour the jitter is nothing for about one
        // redaction in a hundred, and a block then has the secret's own colour.
        let mut s =
            EditorSession::with_seed(base, 400, 300, 1.0, FontFallback::BundledOnly, [7; 32])
                .unwrap();
        draw(&mut s, Tool::Arrow, p(10., 10.), p(100., 100.));
        redact(
            &mut s,
            RedactionStyle::Pixelate,
            p(245.5, 95.5),
            p(335., 145.),
        );
        set_stage(&mut s, |st| {
            st.canvas = Some(Rect::new(200., 50., 180., 200.))
        });
        let mask = s.base_mask_rects()[0];
        match op {
            0 => s.rotate_left(),
            1 => s.flip(false),
            _ => s.flip(true),
        };
        let size = Size::new(s.width as f32, s.height as f32);
        let mapped = s.base_mask_rects()[0];
        let want = match op {
            0 => Rect::new(mask.y, size.h - mask.right(), mask.h, mask.w),
            1 => Rect::new(size.w - mask.right(), mask.y, mask.w, mask.h),
            _ => Rect::new(mask.x, size.h - mask.bottom(), mask.w, mask.h),
        };
        assert_eq!(mapped, want, "op {op}");
        let (fin, _, _) = final_image(&mut s);
        assert!(
            !fin.chunks(4).any(|px| px == secret),
            "op {op}: the secret shows in the export"
        );
        let (stage, w, _) = stage_image(&mut s);
        // The view's base layer has the secret, under the mask.
        for (i, px) in stage.chunks(4).enumerate() {
            if px == secret {
                let q = p((i as u32 % w) as f32 + 0.5, (i as u32 / w) as f32 + 0.5);
                assert!(
                    mapped.contains(q),
                    "op {op}: secret pixel at {q:?} outside the mask {mapped:?}"
                );
            }
        }
    }
}

#[test]
fn turn_and_undo_restore_geometry_and_pixels() {
    let mut s = located_session();
    one_of_each(&mut s);
    let doc = s.document().clone();
    let (raw, _, _) = stage_image(&mut s);
    let (before_fin, bw, bh) = final_image(&mut s);
    s.rotate_left();
    assert_eq!(s.stage_size(), (300, 400));
    let (turned, w, h) = stage_image(&mut s);
    assert_eq!((w, h), (300, 400));
    // Raw pixel (x, y) is at (y, 399 - x) after the turn.
    assert_eq!(px_at(&turned, w, 50, 399 - 300), px_at(&raw, 400, 300, 50));
    assert_eq!(s.final_size(), (300, 400));
    assert_eq!(s.undo(), EditorEvent::Changed);
    assert_eq!(s.document(), &doc);
    let (back, _, _) = stage_image(&mut s);
    assert!(back == raw);
    let (fin, w, h) = final_image(&mut s);
    assert_eq!((w, h), (bw, bh));
    assert!(fin == before_fin, "the export is as before the turn");
    s.redo();
    let (again, _, _) = stage_image(&mut s);
    assert!(again == turned);
}

#[test]
fn output_scale_sets_the_final_size_and_clamps() {
    let mut s = sized(890, 572);
    assert_eq!(s.set_output_scale(0.5), EditorEvent::Changed);
    assert_eq!(s.final_size(), (445, 286));
    let (fin, _, _) = final_image(&mut s);
    assert_eq!(
        px_at(&fin, 445, 200, 100),
        [128, 128, 128, 255],
        "scaled, not cut"
    );
    assert_eq!(s.set_output_scale(0.5), EditorEvent::None, "unchanged");
    s.set_output_scale(0.0);
    assert_eq!(s.stage().output_scale, 0.05);
    assert_eq!(s.final_size(), (45, 29));
    s.set_output_scale(3.0);
    assert_eq!(s.stage().output_scale, 1.0);
    assert_eq!(s.final_size(), (890, 572));
    assert_eq!(s.set_output_scale(f32::NAN), EditorEvent::None);
    assert_eq!(s.stage().output_scale, 1.0);
    s.undo();
    assert_eq!(s.stage().output_scale, 0.05, "each change is one undo step");
}

#[test]
fn revert_clears_turn_flip_scale_and_canvas_but_keeps_the_background() {
    let mut s = located_session();
    let arrow = draw(&mut s, Tool::Arrow, p(30., 40.), p(300.5, 50.5));
    let home = shape(&s, arrow);
    assert!(!s.is_modified_from_original());
    set_stage(&mut s, |st| st.background = Some(plain_background(20.)));
    assert!(
        !s.is_modified_from_original(),
        "a background is not a change to the capture"
    );
    s.rotate_left();
    assert!(s.is_modified_from_original());
    s.flip(false);
    s.set_output_scale(0.5);
    set_stage(&mut s, |st| {
        st.canvas = Some(Rect::new(10., 10., 200., 200.))
    });
    assert_eq!(s.revert_to_original(), EditorEvent::Changed);
    let st = s.stage();
    assert_eq!(
        (st.quarter_turns, st.flipped, st.output_scale, st.canvas),
        (0, false, 1.0, None)
    );
    assert_eq!(st.background, Some(plain_background(20.)));
    assert!(!s.is_modified_from_original());
    let Shape::Arrow { from, to, .. } = shape(&s, arrow) else {
        panic!()
    };
    let Shape::Arrow {
        from: f0, to: t0, ..
    } = home
    else {
        panic!()
    };
    assert!(
        from.distance(f0) < 1e-3 && to.distance(t0) < 1e-3,
        "back over the same content"
    );
    assert_eq!(s.revert_to_original(), EditorEvent::None);
    s.undo();
    assert!(s.is_modified_from_original(), "revert is one undo step");
}

// ---- backgrounds ----

use crate::stage::{Background, Fill, Tone};

fn background(fill: Fill) -> Background {
    Background {
        fill,
        padding: 40.,
        shadow: 0.,
        corners: 0.,
        ..Background::default()
    }
}

/// The checker of 4-pixel squares: text-like detail a blur must destroy.
fn checker_session() -> EditorSession {
    let base: Vec<u8> = (0..400 * 300)
        .flat_map(|i| {
            let (x, y) = (i % 400, i / 400);
            if (x / 4 + y / 4) % 2 == 0 {
                [0u8, 0, 0, 255]
            } else {
                [255, 255, 255, 255]
            }
        })
        .collect();
    EditorSession::new(base, 400, 300, 1.0, FontFallback::BundledOnly).unwrap()
}

#[test]
fn colour_fill_fills_the_frame() {
    let mut s = session();
    assert_eq!(
        s.set_background(Some(background(Fill::Color(Color::rgb(10, 200, 30))))),
        EditorEvent::Changed
    );
    let (fin, w, h) = final_image(&mut s);
    assert_eq!((w, h), (480, 380));
    for (x, y) in [
        (0, 0),
        (479, 0),
        (0, 379),
        (479, 379),
        (20, 190),
        (460, 190),
    ] {
        assert_eq!(px_at(&fin, w, x, y), [10, 200, 30, 255], "({x}, {y})");
    }
    assert_eq!(px_at(&fin, w, 240, 190), [128, 128, 128, 255]);
    // The capture is copied exactly inside the card.
    let mut exact = true;
    for y in 40..340 {
        for x in 40..440 {
            exact &= px_at(&fin, w, x, y) == [128, 128, 128, 255];
        }
    }
    assert!(exact);
}

#[test]
fn transparent_fill_leaves_the_padding_clear() {
    let mut s = session();
    s.set_background(Some(Background {
        shadow: 0.4,
        corners: 12.,
        ..background(Fill::Transparent)
    }));
    let (fin, w, h) = final_image(&mut s);
    assert_eq!(px_at(&fin, w, 0, 0)[3], 0, "a frame corner");
    assert_eq!(px_at(&fin, w, w - 1, 0)[3], 0);
    assert_eq!(
        px_at(&fin, w, w / 2, h / 2),
        [128, 128, 128, 255],
        "the card's centre"
    );
    // The shadow darkens the padding below the card, translucently.
    let below = px_at(&fin, w, w / 2, 340 + 8);
    assert!(below[3] > 0 && below[3] < 255 && below[0] == 0, "{below:?}");
}

#[test]
fn corners_round_the_card() {
    let mut s = session();
    let red = Color::rgb(255, 0, 0);
    s.set_background(Some(Background {
        corners: 24.,
        ..background(Fill::Color(red))
    }));
    let (fin, w, _) = final_image(&mut s);
    // The card's corner pixel, the capture's (0, 0), shows the fill.
    assert_eq!(px_at(&fin, w, 40, 40), [255, 0, 0, 255]);
    assert_eq!(px_at(&fin, w, 439, 339), [255, 0, 0, 255]);
    assert_eq!(
        px_at(&fin, w, 40 + 38, 40),
        [128, 128, 128, 255],
        "past the curve, the capture"
    );
    assert_eq!(px_at(&fin, w, 240, 190), [128, 128, 128, 255]);
}

#[test]
fn shadow_zero_draws_none() {
    let mut s = session();
    let blue = Color::rgb(0, 0, 255);
    s.set_background(Some(Background {
        shadow: 0.,
        corners: 12.,
        ..background(Fill::Color(blue))
    }));
    let (fin, w, h) = final_image(&mut s);
    let mut untouched = true;
    for y in 0..h {
        for x in 0..w {
            let card = (40..440).contains(&x) && (40..340).contains(&y);
            if !card {
                untouched &= px_at(&fin, w, x, y) == [0, 0, 255, 255];
            }
        }
    }
    assert!(untouched, "nothing but the fill outside the card");
    // And with a shadow, the padding under the card darkens.
    s.set_background(Some(Background {
        shadow: 1.,
        corners: 12.,
        ..background(Fill::Color(blue))
    }));
    let (fin, w, _) = final_image(&mut s);
    assert!(px_at(&fin, w, 240, 350)[2] < 255);
}

#[test]
fn blurred_fill_cannot_be_read_back() {
    let mut s = checker_session();
    s.set_background(Some(Background {
        padding: 120.,
        ..background(Fill::Blurred { tone: Tone::Mid })
    }));
    let (fin, w, h) = final_image(&mut s);
    assert_eq!((w, h), (640, 540));
    // Local contrast in the padding: the spread of 8 x 8 neighbourhoods.
    let mut worst = 0f32;
    for (bx, by) in [(10, 10), (300, 20), (600, 500), (20, 400), (500, 60)] {
        let (mut lo, mut hi) = (255u8, 0u8);
        for y in by..by + 8 {
            for x in bx..bx + 8 {
                let v = px_at(&fin, w, x, y)[1];
                lo = lo.min(v);
                hi = hi.max(v);
            }
        }
        worst = worst.max((hi - lo) as f32 / 255.0);
    }
    assert!(worst < 0.02, "local contrast {worst}");
    // Light is lighter than Mid, Dark darker.
    let at = |s: &mut EditorSession, tone| {
        s.set_background(Some(Background {
            padding: 120.,
            ..background(Fill::Blurred { tone })
        }));
        let (fin, w, _) = final_image(s);
        px_at(&fin, w, 10, 10)[1]
    };
    let (light, mid, dark) = (
        at(&mut s, Tone::Light),
        at(&mut s, Tone::Mid),
        at(&mut s, Tone::Dark),
    );
    assert!(light > mid && mid > dark, "{light} {mid} {dark}");
}

#[test]
fn no_fill_shows_what_a_crop_or_a_redaction_removed() {
    // Rule: a background never exposes pixels a crop or a redaction took
    // away. Two captures differing only outside the canvas and under a
    // black-out give the same export and the same stage, for every fill.
    let make = |secret: bool| {
        let mut base: Vec<u8> = (0..400 * 300)
            .flat_map(|_| [128u8, 128, 128, 255])
            .collect();
        if secret {
            for y in 0..300 {
                for x in 0..400 {
                    let outside = x >= 300;
                    let redacted = (100..150).contains(&x) && (100..150).contains(&y);
                    if outside || redacted {
                        base[(y * 400 + x) * 4..][..4].copy_from_slice(&[250, 0, 250, 255]);
                    }
                }
            }
        }
        let mut s = EditorSession::new(base, 400, 300, 1.0, FontFallback::BundledOnly).unwrap();
        redact(&mut s, RedactionStyle::BlackOut, p(90., 90.), p(160., 160.));
        set_stage(&mut s, |st| st.canvas = Some(Rect::new(0., 0., 300., 300.)));
        s
    };
    for fill in [
        Fill::Gradient { id: 3 },
        Fill::Color(Color::WHITE),
        Fill::Transparent,
        Fill::Blurred { tone: Tone::Light },
        Fill::Blurred { tone: Tone::Dark },
        Fill::Image {
            id: "nothing".into(),
        },
    ] {
        let b = Background {
            inset: 20.,
            shadow: 0.5,
            corners: 10.,
            ..background(fill.clone())
        };
        let (mut plain, mut secret) = (make(false), make(true));
        plain.set_background(Some(b.clone()));
        secret.set_background(Some(b));
        assert!(
            final_image(&mut plain).0 == final_image(&mut secret).0,
            "{fill:?}: the export differs"
        );
        let (a, b) = (stage_image(&mut plain).0, stage_image(&mut secret).0);
        // The view's base layer has the secret only under the mask.
        let masks = secret.base_mask_rects();
        let frame = secret.frame_rect();
        let w = frame.w as u32;
        for (i, (pa, pb)) in a.chunks(4).zip(b.chunks(4)).enumerate() {
            if pa != pb {
                let q = p(
                    (i as u32 % w) as f32 + frame.x + 0.5,
                    (i as u32 / w) as f32 + frame.y + 0.5,
                );
                assert!(
                    masks.iter().any(|m| m.contains(q)),
                    "{fill:?}: the stage shows a removed pixel at {q:?}"
                );
            }
        }
    }
}

#[test]
fn inset_is_filled_with_the_edge_colour() {
    let mut base: Vec<u8> = (0..400 * 300)
        .flat_map(|_| [240u8, 240, 240, 255])
        .collect();
    for y in 100..200 {
        for x in 100..300 {
            base[(y * 400 + x) * 4..][..4].copy_from_slice(&[0, 0, 0, 255]);
        }
    }
    let mut s = EditorSession::new(base, 400, 300, 1.0, FontFallback::BundledOnly).unwrap();
    assert_eq!(s.edge_color(), Color::rgb(240, 240, 240));
    assert_eq!(s.content_bounds(), Some(Rect::new(100., 100., 200., 100.)));
    s.set_background(Some(Background {
        inset: 30.,
        ..background(Fill::Color(Color::rgb(255, 0, 0)))
    }));
    let (fin, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&fin, w, 40 + 10, 40 + 10),
        [240, 240, 240, 255],
        "the inset"
    );
    assert_eq!(px_at(&fin, w, 10, 10), [255, 0, 0, 255], "the padding");
}

#[test]
fn auto_balance_centres_the_content_without_cropping() {
    // Content nearer the left and top edges.
    let mut base: Vec<u8> = (0..400 * 300)
        .flat_map(|_| [255u8, 255, 255, 255])
        .collect();
    for y in 20..120 {
        for x in 30..230 {
            base[(y * 400 + x) * 4..][..4].copy_from_slice(&[0, 0, 200, 255]);
        }
    }
    let mut s = EditorSession::new(base, 400, 300, 1.0, FontFallback::BundledOnly).unwrap();
    s.set_background(Some(Background {
        inset: 10.,
        auto_balance: true,
        ..background(Fill::Color(Color::BLACK))
    }));
    let g = s.stage_geometry();
    assert_eq!(g.canvas, Rect::new(0., 0., 400., 300.), "never crops");
    let content = Rect::new(30., 20., 200., 100.);
    let (left, right) = (content.x - g.card.x, g.card.right() - content.right());
    let (top, bottom) = (content.y - g.card.y, g.card.bottom() - content.bottom());
    assert_eq!(left, right, "{g:?}");
    assert_eq!(top, bottom, "{g:?}");
    assert_eq!(s.final_size(), (g.frame.w as u32, g.frame.h as u32));
    let (_, w, h) = final_image(&mut s);
    assert_eq!((w as f32, h as f32), (g.frame.w, g.frame.h));
    // Without a clear edge colour, auto-balance does nothing.
    let mut noisy = checker_session();
    noisy.set_background(Some(Background {
        inset: 10.,
        auto_balance: true,
        ..background(Fill::Color(Color::BLACK))
    }));
    assert_eq!(noisy.content_bounds(), None);
    assert_eq!(
        noisy.stage_geometry().card,
        Rect::new(-10., -10., 420., 320.)
    );
}

#[test]
fn a_slider_drag_is_one_undo_step() {
    let mut s = session();
    s.set_background(Some(background(Fill::Gradient { id: 3 })));
    let start = s.stage();
    s.begin_background_adjust();
    for i in 0..30 {
        assert_eq!(
            s.adjust_background(Background {
                padding: 41. + i as f32,
                ..background(Fill::Gradient { id: 3 })
            }),
            EditorEvent::Changed
        );
    }
    assert_eq!(s.stage().background.unwrap().padding, 70.);
    s.end_background_adjust();
    s.undo();
    assert_eq!(s.stage(), start);
    s.redo();
    assert_eq!(s.stage().background.unwrap().padding, 70.);
    // Out-of-range values are brought into range.
    s.set_background(Some(Background {
        padding: 1e9,
        shadow: -3.,
        corners: f32::NAN,
        ..background(Fill::Gradient { id: 3 })
    }));
    let b = s.stage().background.unwrap();
    assert_eq!((b.padding, b.shadow, b.corners), (300., 0., 16.));
    assert_eq!(
        s.set_background(Some(background(Fill::Gradient { id: 20 }))),
        EditorEvent::None,
        "no such gradient"
    );
    assert_eq!(
        s.set_background(Some(background(Fill::Image { id: "../x".into() }))),
        EditorEvent::None
    );
    assert_eq!(s.set_background(None), EditorEvent::Changed);
    assert_eq!(s.stage().background, None);
    assert_eq!(s.set_background(None), EditorEvent::None);
}

#[test]
fn an_unknown_image_id_draws_as_transparent() {
    let mut s = session();
    s.set_background(Some(background(Fill::Image {
        id: "wallpaper-1".into(),
    })));
    let (fin, w, _) = final_image(&mut s);
    assert_eq!(px_at(&fin, w, 5, 5)[3], 0);
    // Once the pixels are there, they cover the frame.
    let green: Vec<u8> = (0..64 * 32).flat_map(|_| [0u8, 255, 0, 255]).collect();
    assert!(!s.has_background_image("wallpaper-1"));
    let before = s.stage_revision();
    s.set_background_image("wallpaper-1".into(), green, 64, 32)
        .unwrap();
    assert!(s.has_background_image("wallpaper-1"));
    assert_ne!(s.stage_revision(), before, "the stage is drawn again");
    let (fin, w, _) = final_image(&mut s);
    assert_eq!(px_at(&fin, w, 5, 5), [0, 255, 0, 255]);
}

#[test]
fn an_oversized_background_image_is_rejected() {
    let mut s = session();
    let side = crate::render::MAX_BACKGROUND_IMAGE_SIDE;
    assert_eq!(
        s.set_background_image("big".into(), vec![0; 4], side + 1, 1),
        Err(EditorError::InvalidImage)
    );
    assert_eq!(
        s.set_background_image("empty".into(), Vec::new(), 0, 0),
        Err(EditorError::InvalidImage)
    );
    assert_eq!(
        s.set_background_image("short".into(), vec![0; 7], 2, 1),
        Err(EditorError::InvalidImage)
    );
    assert_eq!(
        s.set_background_image("../bad".into(), vec![0; 4], 1, 1),
        Err(EditorError::InvalidImage)
    );
    assert!(
        s.set_background_image("fine".into(), vec![0; 4], 1, 1)
            .is_ok()
    );
    // The store keeps a bounded number of images, never the one in use.
    s.set_background(Some(background(Fill::Image { id: "fine".into() })));
    for i in 0..20 {
        s.set_background_image(format!("other-{i}"), vec![0; 4], 1, 1)
            .unwrap();
    }
    assert!(s.has_background_image("fine"));
    assert!(!s.has_background_image("other-0"));
    assert!(s.has_background_image("other-19"));
}

#[test]
fn blurred_swatches_come_from_the_capture() {
    let mut s = checker_session();
    let mut out = vec![0u8; 44 * 44 * 4];
    s.render_blurred_swatch(Tone::Mid, 44, 44, &mut out)
        .unwrap();
    assert!(out.chunks(4).all(|p| p[3] == 255));
    assert_eq!(
        s.render_blurred_swatch(Tone::Mid, 44, 43, &mut out),
        Err(RenderError::BufferSizeMismatch {
            expected: 44 * 43 * 4,
            actual: out.len()
        })
    );
}

// MARK: Crop outward, canvas fill, automatic expansion

#[test]
fn crop_draft_may_pass_the_capture_but_not_the_limit() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    // The right edge dragged out: past the capture, stopped at three times
    // its size (the capture centred in the limit).
    drag(
        &mut s,
        p(400., 150.),
        p(560., 150.),
        Modifiers {
            command: true,
            ..NONE
        },
    );
    assert_eq!(s.crop_draft(), Some(Rect::new(0., 0., 560., 300.)));
    drag(&mut s, p(560., 150.), p(5000., 150.), NONE);
    assert_eq!(s.crop_draft().unwrap().right(), 800.);
    drag(&mut s, p(0., 150.), p(-5000., 150.), NONE);
    assert_eq!(s.crop_draft().unwrap().x, -400.);
    // A typed size is held to the limit too.
    s.set_crop_size(100_000, 100_000);
    let d = s.crop_draft().unwrap();
    assert_eq!((d.w, d.h), (1200., 900.));
    assert_eq!((d.x, d.y), (-400., -300.));
    // A frame drawn wholly outside the capture is refused: the canvas must
    // keep some of it.
    s.set_crop_size(300, 200);
    let before = s.crop_draft();
    drag(&mut s, p(-350., -250.), p(-100., -100.), NONE);
    assert_eq!(s.crop_draft(), before);
    // Moving a frame inside the capture keeps it inside.
    s.set_crop_size(100, 100);
    let start = s.crop_draft().unwrap();
    drag(
        &mut s,
        start.center(),
        p(start.center().x - 2000., start.center().y),
        NONE,
    );
    assert!(s.crop_draft().unwrap().x >= 0., "{:?}", s.crop_draft());
    // Applied, the canvas is the frame, filled past the capture.
    s.set_crop_size(300, 200);
    drag(
        &mut s,
        p(300., 100.),
        p(500., 100.),
        Modifiers {
            command: true,
            ..NONE
        },
    );
    let d = s.crop_draft().unwrap();
    assert!(d.right() > 400., "{d:?}");
    s.apply_crop();
    assert_eq!(s.document().stage.canvas, Some(d));
    assert_eq!(s.frame_rect(), d);
    assert_eq!(s.final_size(), (d.w as u32, d.h as u32));
    // A capture so wide that three times it would pass the frame cap.
    let mut s = sized(6000, 10);
    s.set_tool(Tool::Crop);
    drag(&mut s, p(6000., 5.), p(40_000., 5.), NONE);
    drag(&mut s, p(0., 5.), p(-40_000., 5.), NONE);
    let d = s.crop_draft().unwrap();
    assert_eq!(d.w, crate::stage::MAX_FRAME_SIDE, "{d:?}");
}

#[test]
fn crop_mode_shows_the_capture_and_canvas_only() {
    let mut s = session();
    s.set_background(Some(plain_background(40.)));
    let framed = s.frame_rect();
    assert!(framed.x < 0., "padding shows outside crop mode: {framed:?}");
    s.set_tool(Tool::Crop);
    let capture = Rect::new(0., 0., 400., 300.);
    assert_eq!(s.frame_rect(), capture, "no background while cropping");
    assert_eq!(s.stage_rect(), capture);
    let revision = s.stage_revision();
    drag(
        &mut s,
        p(400., 150.),
        p(500., 150.),
        Modifiers {
            command: true,
            ..NONE
        },
    );
    assert_eq!(
        s.frame_rect(),
        Rect::new(0., 0., 500., 300.),
        "the draft past the capture shows"
    );
    // The capture is drawn once; the view fills the reach past it.
    assert_eq!(s.stage_rect(), capture);
    assert_eq!(s.stage_size(), (400, 300));
    assert_eq!(
        s.stage_revision(),
        revision,
        "nothing is drawn again while the crop frame moves"
    );
    let mut out = vec![0u8; 400 * 300 * 4];
    s.render_stage(&mut out).unwrap();
    s.cancel_crop();
    assert_eq!(s.frame_rect(), framed);
    assert_eq!(s.stage_rect(), framed);
    // A canvas already reaching past the capture is shown as the capture
    // and the reach, too.
    s.set_background(None);
    s.set_tool(Tool::Crop);
    drag(
        &mut s,
        p(400., 150.),
        p(500., 150.),
        Modifiers {
            command: true,
            ..NONE
        },
    );
    s.apply_crop();
    assert_eq!(s.stage_rect(), Rect::new(0., 0., 500., 300.));
    s.set_tool(Tool::Crop);
    assert_eq!(s.stage_rect(), capture);
    assert_eq!(s.frame_rect(), Rect::new(0., 0., 500., 300.));
}

#[test]
fn auto_expand_grows_the_canvas_for_a_committed_text() {
    let mut s = session();
    s.set_auto_expand(true);
    text_at(&mut s, p(380., 150.), "A line running past the edge");
    let c = s.document().stage.canvas.expect("the canvas grew");
    assert!(c.right() > 400., "{c:?}");
    s.undo();
    assert_eq!(
        s.document().stage.canvas,
        None,
        "the text and the growth are one undo step"
    );
}

#[test]
fn stretched_canvases_open_again() {
    // A crop at the limit.
    let mut s = session();
    s.set_tool(Tool::Crop);
    s.set_crop_size(u32::MAX, u32::MAX);
    s.apply_crop();
    let canvas = s.document().stage.canvas.expect("cropped outward");
    let doc = crate::document::Document::from_json(&s.document_json())
        .expect("the limit is within reach");
    assert_eq!(doc.stage.canvas, Some(canvas));
    // Growth toward the far edge of the reach a document may have.
    let mut s = sized(100, 4);
    s.set_auto_expand(true);
    draw(&mut s, Tool::FilledRectangle, p(10., 0.), p(50., 499.));
    let doc = crate::document::Document::from_json(&s.document_json())
        .expect("the growth is within reach");
    assert_eq!(doc.stage.canvas, s.document().stage.canvas);
    assert!(
        s.document()
            .stage
            .canvas
            .is_some_and(|c| c.bottom() <= 500.)
    );
}

#[test]
fn canvas_fill_is_one_undo_step() {
    let mut s = session();
    let red = Color {
        r: 255,
        g: 0,
        b: 0,
        a: 255,
    };
    assert_eq!(s.set_canvas_fill(red), EditorEvent::Changed);
    assert_eq!(s.document().stage.canvas_fill, red);
    assert_eq!(s.set_canvas_fill(red), EditorEvent::None);
    s.undo();
    assert_eq!(s.document().stage.canvas_fill, Color::BLACK);
}

#[test]
fn auto_expand_grows_the_canvas_on_pointer_up() {
    let mut s = session();
    s.set_auto_expand(true);
    draw(&mut s, Tool::Arrow, p(300., 150.), p(500., 150.));
    let c = s.document().stage.canvas.expect("the canvas grew");
    assert!(c.right() >= 500., "{c:?}");
    assert_eq!((c.x, c.y), (0., 0.));
    assert!(c.bottom() >= 300., "{c:?}");
    assert_eq!(s.frame_rect(), c);
    // The annotation and the growth are one undo step.
    s.undo();
    assert_eq!(s.document().stage.canvas, None);
    assert!(!s.has_annotations());
    // A move past the canvas grows it too.
    s.redo();
    let id = draw(&mut s, Tool::FilledRectangle, p(50., 50.), p(150., 150.));
    s.set_tool(Tool::Select);
    drag(&mut s, p(100., 100.), p(100., 350.), NONE);
    assert_eq!(
        shape(&s, id),
        Shape::Rectangle {
            rect: Rect::new(50., 300., 100., 100.)
        }
    );
    let c = s.document().stage.canvas.unwrap();
    assert!(c.bottom() >= 400., "{c:?}");
    // Inside the canvas nothing grows.
    let before = s.document().stage.canvas;
    draw(&mut s, Tool::Rectangle, p(10., 10.), p(40., 40.));
    assert_eq!(s.document().stage.canvas, before);
    // Growth stops at the frame cap.
    let mut s = session();
    s.set_auto_expand(true);
    draw(&mut s, Tool::Line, p(10., 10.), p(90_000., 10.));
    let c = s.document().stage.canvas.unwrap();
    assert!(
        c.w <= crate::stage::MAX_FRAME_SIDE && c.x <= 0. && c.right() >= 400.,
        "{c:?}"
    );
}

#[test]
fn auto_expand_off_leaves_the_canvas() {
    let mut s = session();
    draw(&mut s, Tool::Arrow, p(300., 150.), p(500., 150.));
    assert_eq!(s.document().stage.canvas, None);
    assert_eq!(s.frame_rect(), Rect::new(0., 0., 400., 300.));
    assert_eq!(s.final_size(), (400, 300));
}

// ---- automatic expansion and crops ----

/// A 400x300 session: grey inside `keep`, magenta everywhere a crop to
/// `keep` removes, so any cropped-out pixel that comes back is seen.
fn marked(keep: Rect) -> EditorSession {
    let (w, h) = (400u32, 300u32);
    let base: Vec<u8> = (0..h)
        .flat_map(|y| (0..w).map(move |x| (x as f32, y as f32)))
        .flat_map(|(x, y)| {
            if x >= keep.x && x < keep.right() && y >= keep.y && y < keep.bottom() {
                [128u8, 128, 128, 255]
            } else {
                [255, 0, 255, 255]
            }
        })
        .collect();
    EditorSession::new(base, w, h, 1.0, FontFallback::BundledOnly).unwrap()
}

fn shows_magenta(out: &[u8]) -> bool {
    out.chunks(4)
        .any(|px| px[0] > 200 && px[1] < 80 && px[2] > 200)
}

#[test]
fn auto_expand_never_uncovers_cropped_pixels() {
    let keep = Rect::new(60., 50., 280., 200.);
    let mut s = marked(keep);
    set_stage(&mut s, |st| st.canvas = Some(keep));
    s.set_auto_expand(true);
    let across = [
        ("left", p(100., 150.), p(20., 150.)),
        ("right", p(300., 150.), p(380., 150.)),
        ("top", p(200., 100.), p(200., 20.)),
        ("bottom", p(200., 200.), p(200., 290.)),
    ];
    for (side, from, to) in across {
        draw(&mut s, Tool::Arrow, from, to);
        assert_eq!(
            s.document().stage.canvas,
            Some(keep),
            "the {side} side cropped inside the capture stays"
        );
    }
    let (out, w, h) = final_image(&mut s);
    assert_eq!((w, h), (280, 200));
    assert!(!shows_magenta(&out), "no cropped-out pixel comes back");
}

#[test]
fn auto_expand_still_grows_past_the_capture_edge() {
    let mut s = session();
    s.set_auto_expand(true);
    draw(&mut s, Tool::FilledRectangle, p(350., 20.), p(500., 60.));
    let c = s.document().stage.canvas.expect("the canvas grew");
    assert!(c.right() >= 500., "{c:?}");
    assert_eq!((c.x, c.y, c.h), (0., 0., 300.));
    let (out, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&out, w, 450, 250),
        [0, 0, 0, 255],
        "the new area is the canvas fill"
    );
}

#[test]
fn auto_expand_grows_only_the_uncropped_side() {
    let keep = Rect::new(60., 0., 340., 300.);
    let mut s = marked(keep);
    set_stage(&mut s, |st| st.canvas = Some(keep));
    s.set_auto_expand(true);
    draw(&mut s, Tool::FilledRectangle, p(20., 100.), p(460., 140.));
    let c = s.document().stage.canvas.expect("a canvas");
    assert_eq!(c.x, 60., "the cropped left side stays: {c:?}");
    assert!(
        c.right() >= 460.,
        "the right side, at the capture's edge, grows: {c:?}"
    );
    assert_eq!((c.y, c.h), (0., 300.));
    let (out, _, _) = final_image(&mut s);
    assert!(!shows_magenta(&out));
}

// ---- added screenshots ----

/// `w` x `h` pixels of one premultiplied colour.
fn solid(w: u32, h: u32, px: [u8; 4]) -> Vec<u8> {
    px.repeat((w * h) as usize)
}

const BLUE: [u8; 4] = [0, 0, 255, 255];
const RED: [u8; 4] = [255, 0, 0, 255];

fn image_shape(rect: Rect, id: &str, quarter_turns: u8, flipped: bool) -> Shape {
    Shape::Image {
        rect,
        image: id.into(),
        quarter_turns,
        flipped,
    }
}

#[test]
fn add_image_places_it_beside_the_canvas_and_grows_it() {
    // A 400x300 capture at 2x; the image 100x80 pixels at 1x is 100x80
    // points: 200x160 pixels here, 24 points (48 pixels) right of the canvas.
    let base = solid(400, 300, [128, 128, 128, 255]);
    let mut s = EditorSession::new(base, 400, 300, 2.0, FontFallback::BundledOnly).unwrap();
    s.set_tool(Tool::Arrow);
    assert_eq!(
        s.add_image("a".into(), solid(100, 80, BLUE), 100, 80, 1.0),
        Ok(EditorEvent::Changed)
    );
    let id = s.selection().expect("the image is selected");
    assert_eq!(s.tool(), Tool::Select, "with the Move tool");
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(448., 0., 200., 160.), "a", 0, false)
    );
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(0., 0., 648., 300.)),
        "the canvas grows, auto-expand off"
    );
    let (out, w, h) = final_image(&mut s);
    assert_eq!((w, h), (648, 300));
    assert_eq!(
        px_at(&out, w, 420, 100),
        [0, 0, 0, 255],
        "the gap is the canvas fill"
    );
    assert_eq!(px_at(&out, w, 500, 50), BLUE, "the image at its own size");
    assert_eq!(
        px_at(&out, w, 500, 220),
        [0, 0, 0, 255],
        "under the image, fill"
    );
    assert_eq!(
        px_at(&out, w, 100, 100),
        [128, 128, 128, 255],
        "the capture"
    );
    // One undo step takes back the image and the growth.
    s.undo();
    assert!(s.document().annotations.is_empty());
    assert_eq!(s.document().stage.canvas, None);
    // A taller image grows the canvas down too, top-aligned with it.
    s.add_image("b".into(), solid(50, 400, BLUE), 50, 400, 2.0)
        .unwrap();
    let id = s.selection().unwrap();
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(448., 0., 50., 400.), "b", 0, false)
    );
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(0., 0., 498., 400.))
    );
    // Beside a canvas that already reaches out, under a background: still
    // right of the canvas, not of the frame.
    let mut s = session();
    set_stage(&mut s, |st| {
        st.canvas = Some(Rect::new(-20., 10., 300., 200.));
        st.background = Some(plain_background(40.));
    });
    s.add_image("c".into(), solid(30, 20, BLUE), 30, 20, 1.0)
        .unwrap();
    let id = s.selection().unwrap();
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(304., 10., 30., 20.), "c", 0, false)
    );
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(-20., 10., 354., 200.))
    );
}

#[test]
fn a_pasted_image_object_with_an_unknown_id_is_refused() {
    let mut a = session();
    a.add_image("shot".into(), solid(20, 20, BLUE), 20, 20, 1.0)
        .unwrap();
    let json = a.copy_selection().unwrap();
    let mut b = session();
    assert_eq!(
        b.paste(&json),
        EditorEvent::None,
        "this session holds no pixels for it"
    );
    assert!(b.document().annotations.is_empty());
    assert_eq!(
        a.paste(&json),
        EditorEvent::Changed,
        "the session that holds them pastes it"
    );
    assert_eq!(a.document().annotations.len(), 2);
    // Hostile values are refused even where the id is held.
    let hostile = [
        json.replace(r#""image":"shot""#, r#""image":"../shot""#),
        json.replace(r#""image":"shot""#, r#""image":"""#),
        json.replace(r#""quarter_turns":0"#, r#""quarter_turns":9"#),
        json.replace(r#""x":424.0"#, r#""x":1e30"#),
    ];
    for bad in hostile {
        assert_ne!(bad, json, "the case changes something");
        assert_eq!(a.paste(&bad), EditorEvent::None, "{bad}");
    }
    assert_eq!(a.document().annotations.len(), 2);
}

#[test]
fn image_objects_are_capped() {
    use crate::document::MAX_IMAGE_OBJECTS;
    let mut s = session();
    for i in 0..MAX_IMAGE_OBJECTS {
        assert!(
            s.add_image(format!("i{i}"), solid(4, 4, BLUE), 4, 4, 1.0)
                .is_ok(),
            "image {i}"
        );
    }
    assert_eq!(
        s.add_image("more".into(), solid(4, 4, BLUE), 4, 4, 1.0),
        Err(EditorError::TooManyImages)
    );
    assert_eq!(
        s.add_image("i0".into(), solid(4, 4, BLUE), 4, 4, 1.0),
        Err(EditorError::TooManyImages),
        "a repeat counts too"
    );
    let n = s.document().annotations.len();
    assert_eq!(
        s.duplicate_selection(),
        EditorEvent::None,
        "nor a duplicate"
    );
    let json = s.copy_selection().unwrap();
    assert_eq!(s.paste(&json), EditorEvent::None, "nor a paste");
    assert_eq!(s.document().annotations.len(), n);
    let c = s.document().stage.canvas.unwrap();
    assert!(c.w <= crate::stage::MAX_FRAME_SIDE && c.h <= crate::stage::MAX_FRAME_SIDE);
    // Memory is bounded: the same capture added again and again is held
    // once, and images let go stay few however many come and go.
    let mut s = session();
    for _ in 0..MAX_IMAGE_OBJECTS {
        s.add_image("same".into(), solid(4, 4, BLUE), 4, 4, 1.0)
            .unwrap();
    }
    assert_eq!(s.held_images(), 1);
    let mut s = session();
    for i in 0..20 {
        s.add_image(format!("n{i}"), solid(4, 4, BLUE), 4, 4, 1.0)
            .unwrap();
        s.delete_selection();
    }
    assert!(s.held_images() <= MAX_IMAGE_OBJECTS, "{}", s.held_images());
    // Back before the last delete: the newest image, still held.
    s.undo();
    assert!(s.missing_images().is_empty());
    // Far back, the first image was let go: the document names it as
    // missing until it is supplied again.
    while s.can_undo() {
        s.undo();
    }
    s.redo();
    assert_eq!(s.missing_images(), vec!["n0".to_string()]);
    assert_eq!(
        s.set_image_pixels("n0".into(), solid(4, 4, BLUE), 4, 4),
        Ok(())
    );
    assert!(s.missing_images().is_empty());
}

#[test]
fn oversized_image_is_refused() {
    let mut s = session();
    assert_eq!(
        s.add_image("big".into(), vec![0; 8193 * 2 * 4], 8193, 2, 1.0),
        Err(EditorError::ImageTooLarge)
    );
    assert_eq!(
        s.add_image("big".into(), vec![0; 2 * 8193 * 4], 2, 8193, 1.0),
        Err(EditorError::ImageTooLarge)
    );
    assert_eq!(
        s.add_image("bad".into(), vec![0; 3], 2, 2, 1.0),
        Err(EditorError::InvalidImage),
        "the buffer must match"
    );
    assert_eq!(
        s.add_image("bad".into(), Vec::new(), 0, 0, 1.0),
        Err(EditorError::InvalidImage)
    );
    assert_eq!(
        s.add_image("../x".into(), solid(2, 2, BLUE), 2, 2, 1.0),
        Err(EditorError::InvalidImage),
        "a plain id only"
    );
    assert_eq!(
        s.add_image("x".into(), solid(2, 2, BLUE), 2, 2, f32::NAN),
        Err(EditorError::InvalidImage)
    );
    assert_eq!(
        s.add_image("x".into(), solid(2, 2, BLUE), 2, 2, 0.0),
        Err(EditorError::InvalidImage)
    );
    assert_eq!(
        s.set_image_pixels("big".into(), vec![0; 8193 * 2 * 4], 8193, 2),
        Err(EditorError::ImageTooLarge)
    );
    assert!(
        s.document().annotations.is_empty() && s.document().stage.canvas.is_none() && !s.can_undo()
    );
    assert_eq!(s.held_images(), 0);
    // 8192 a side is allowed. Too large for the room beside the canvas, it
    // is made smaller to fit, its ratio kept.
    s.add_image("edge".into(), solid(8192, 64, BLUE), 8192, 64, 2.0)
        .unwrap();
    let r = s.document().bounds(s.selection().unwrap()).unwrap();
    let c = s.document().stage.canvas.unwrap();
    let reach = crate::document::limits::reach(Size::new(400., 300.));
    assert!(
        c.right() <= *reach.end() && r.right() <= c.right(),
        "{r:?} in {c:?}"
    );
    assert!((r.w / r.h - 128.).abs() < 1.0, "{r:?}");
}

#[test]
fn a_redaction_over_an_image_object_replaces_its_pixels() {
    let mut s = session();
    // Columns of magenta and green: any pixel left as it was is pure one.
    let stripes: Vec<u8> = (0..100 * 100)
        .flat_map(|i| {
            if (i % 100) % 2 == 0 {
                [255, 0, 255, 255]
            } else {
                [0, 255, 0, 255]
            }
        })
        .collect();
    s.add_image("a".into(), stripes, 100, 100, 1.0).unwrap();
    let r = s.document().bounds(s.selection().unwrap()).unwrap();
    assert_eq!(r, Rect::new(424., 0., 100., 100.));
    redact(&mut s, RedactionStyle::BlackOut, p(430., 10.), p(470., 40.));
    // Deselected, or choosing Pixelate would convert the black-out.
    s.clear_selection();
    redact(&mut s, RedactionStyle::Pixelate, p(480., 50.), p(520., 90.));
    let (out, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&out, w, 450, 25),
        [0, 0, 0, 255],
        "black-out over the image"
    );
    let pure = |px: [u8; 4]| px == [255, 0, 255, 255] || px == [0, 255, 0, 255];
    for y in 52..88 {
        for x in 482..518 {
            assert!(
                !pure(px_at(&out, w, x, y)),
                "pixelated ({x}, {y}) {:?}",
                px_at(&out, w, x, y)
            );
        }
    }
    assert!(
        pure(px_at(&out, w, 500, 20)),
        "the rest of the image is untouched"
    );
    // The view: the overlay over the stage image does the same.
    let frame = s.frame_rect();
    let viewport = Viewport {
        source: frame,
        out_width: frame.w as u32,
        out_height: frame.h as u32,
    };
    let mut overlay = vec![0u8; (frame.w * frame.h * 4.0) as usize];
    s.clear_selection();
    s.render_overlay(&viewport, &mut overlay).unwrap();
    let ow = frame.w as u32;
    assert_eq!(
        px_at(&overlay, ow, 450 - frame.x as u32, 25 - frame.y as u32),
        [0, 0, 0, 255]
    );
    assert!(!pure(px_at(
        &overlay,
        ow,
        500 - frame.x as u32,
        70 - frame.y as u32
    )));
}

#[test]
fn image_object_survives_turn_and_undo() {
    let mut s = session();
    // 40x20, red in its top left 4x4, blue elsewhere.
    let marked_image: Vec<u8> = (0..20u32)
        .flat_map(|y| (0..40u32).map(move |x| if x < 4 && y < 4 { RED } else { BLUE }))
        .flatten()
        .collect();
    s.add_image("t".into(), marked_image, 40, 20, 1.0).unwrap();
    let id = s.selection().unwrap();
    let (out, w, _) = final_image(&mut s);
    assert_eq!(px_at(&out, w, 425, 1), RED);
    assert_eq!(px_at(&out, w, 460, 15), BLUE);
    // A quarter turn anticlockwise turns the image with everything else:
    // its top left corner goes to its bottom left.
    s.rotate_left();
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(0., -64., 20., 40.), "t", 1, false)
    );
    let (out, w, h) = final_image(&mut s);
    assert_eq!((w, h), (300, 464));
    assert_eq!(px_at(&out, w, 1, 37), RED, "frame origin (0, -64)");
    assert_eq!(px_at(&out, w, 15, 2), BLUE);
    // Flipped left to right after it.
    s.flip(false);
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(280., -64., 20., 40.), "t", 1, true)
    );
    let (out, w, _) = final_image(&mut s);
    assert_eq!(px_at(&out, w, 298, 37), RED);
    // Undo and redo bring each back exactly.
    s.undo();
    s.undo();
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(424., 0., 40., 20.), "t", 0, false)
    );
    let (out, w, _) = final_image(&mut s);
    assert_eq!(px_at(&out, w, 425, 1), RED);
    s.redo();
    let (out, w, _) = final_image(&mut s);
    assert_eq!(px_at(&out, w, 1, 37), RED);
    // Revert to Original turns it back as well.
    s.revert_to_original();
    assert_eq!(
        shape(&s, id),
        image_shape(Rect::new(424., 0., 40., 20.), "t", 0, false)
    );
}

#[test]
fn added_screenshot_never_uncovers_cropped_pixels() {
    // Cropped inside the capture on the right; the band and the image land
    // inside the capture's width, where the cropped-out pixels are.
    let keep = Rect::new(0., 0., 250., 300.);
    let mut s = marked(keep);
    set_stage(&mut s, |st| st.canvas = Some(keep));
    // Its left half clear, so whatever lies under it shows through.
    let image: Vec<u8> = (0..40u32)
        .flat_map(|_| {
            (0..60u32).map(|x| {
                if x < 30 {
                    [0, 0, 0, 0]
                } else {
                    [128, 128, 128, 255]
                }
            })
        })
        .flatten()
        .collect();
    s.add_image("t".into(), image, 60, 40, 1.0).unwrap();
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(0., 0., 334., 300.))
    );
    let check = |s: &mut EditorSession, what: &str| {
        let (out, _, _) = final_image(s);
        assert!(
            !shows_magenta(&out),
            "{what}: the export shows a cropped-out pixel"
        );
        let (out, _, _) = stage_image(s);
        assert!(
            !shows_magenta(&out),
            "{what}: the view shows a cropped-out pixel"
        );
    };
    check(&mut s, "added");
    let (out, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&out, w, 262, 100),
        [0, 0, 0, 255],
        "the band is the canvas fill"
    );
    assert_eq!(
        px_at(&out, w, 285, 20),
        [0, 0, 0, 255],
        "fill through the image's clear pixels"
    );
    s.nudge_selection(-30., 100.);
    check(&mut s, "moved");
    s.delete_selection();
    check(&mut s, "deleted");
    s.rotate_left();
    check(&mut s, "turned");
    s.flip(false);
    check(&mut s, "flipped");
    s.set_auto_expand(true);
    let past = s.document().stage.canvas.unwrap();
    draw(
        &mut s,
        Tool::FilledRectangle,
        p(past.x + 10., past.bottom() - 20.),
        p(past.x + 40., past.bottom() + 60.),
    );
    check(&mut s, "expanded");
    s.undo();
    s.undo();
    s.undo();
    check(&mut s, "undone");
    // A crop the user applies keeps the clip: it never widens what shows.
    // Only Revert to Original, the user's own act, clears it.
    s.set_tool(Tool::Crop);
    s.set_crop_size(400, 300);
    s.apply_crop();
    assert!(s.document().stage.capture_clip.is_some());
    check(&mut s, "cropped");
    s.undo();
    assert!(s.document().stage.capture_clip.is_some());
    s.revert_to_original();
    assert_eq!(s.document().stage.capture_clip, None);
}

#[test]
fn an_image_object_is_moved_resized_with_its_ratio_and_ordered() {
    let mut s = session();
    s.add_image("a".into(), solid(40, 20, BLUE), 40, 20, 1.0)
        .unwrap();
    let id = s.selection().unwrap();
    // Resizing by a corner keeps the ratio.
    drag(&mut s, p(464., 20.), p(504., 25.), NONE);
    let r = s.document().bounds(id).unwrap();
    assert!((r.w / r.h - 2.0).abs() < 0.01, "{r:?}");
    assert_eq!((r.x, r.y), (424., 0.));
    // By an edge too, about the centre.
    drag(
        &mut s,
        p(r.right(), r.center().y),
        p(r.right() + 20., r.center().y),
        NONE,
    );
    let r2 = s.document().bounds(id).unwrap();
    assert!((r2.w / r2.h - 2.0).abs() < 0.01 && r2.w > r.w, "{r2:?}");
    // Moved by its middle.
    let c = r2.center();
    drag(&mut s, c, p(c.x - 100., c.y + 50.), NONE);
    let r3 = s.document().bounds(id).unwrap();
    assert_eq!((r3.x, r3.y), (r2.x - 100., r2.y + 50.));
    assert_eq!(s.selected_shape_kind(), Some(ShapeKind::Image));
    assert_eq!(s.selection_tool(), None, "no tool draws it");
    // Duplicated, then deleted.
    s.duplicate_selection();
    assert_eq!(s.document().annotations.len(), 2);
    s.delete_selection();
    assert_eq!(s.document().annotations.len(), 1);
    // It takes its place in the stacking order like any object: one drawn
    // later lies over it and is picked first; its uncovered part picks it.
    let c3 = r3.center();
    let over = draw(&mut s, Tool::FilledRectangle, c3, p(c3.x + 20., c3.y + 20.));
    let order: Vec<_> = s.document().annotations.iter().map(|a| a.id).collect();
    assert_eq!(order, vec![id, over]);
    s.set_tool(Tool::Select);
    s.pointer_down(p(c3.x + 5., c3.y + 5.), NONE, Z, 1);
    s.pointer_up(p(c3.x + 5., c3.y + 5.), NONE, Z);
    assert_eq!(s.selection(), Some(over));
    s.pointer_down(p(r3.x + 2., r3.y + 2.), NONE, Z, 1);
    s.pointer_up(p(r3.x + 2., r3.y + 2.), NONE, Z);
    assert_eq!(s.selection(), Some(id));
}

/// Cropped inside the capture on the right at x 250, with a 60x40 image
/// added: the canvas reaches 334 and the capture past 250 (magenta) is
/// hidden by the clip.
fn clipped_session() -> EditorSession {
    let keep = Rect::new(0., 0., 250., 300.);
    let mut s = marked(keep);
    set_stage(&mut s, |st| st.canvas = Some(keep));
    s.add_image("t".into(), solid(60, 40, BLUE), 60, 40, 1.0)
        .unwrap();
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(0., 0., 334., 300.))
    );
    assert_eq!(s.document().stage.capture_clip, Some(keep));
    s
}

fn no_cropped_pixel(s: &mut EditorSession, what: &str) {
    let (out, _, _) = final_image(s);
    assert!(
        !shows_magenta(&out),
        "{what}: the export shows a cropped-out pixel"
    );
    let (out, _, _) = stage_image(s);
    assert!(
        !shows_magenta(&out),
        "{what}: the view shows a cropped-out pixel"
    );
}

#[test]
fn applying_a_tighter_crop_keeps_the_clip() {
    let mut s = clipped_session();
    s.set_tool(Tool::Crop);
    drag(&mut s, p(0., 150.), p(20., 150.), NONE);
    s.apply_crop();
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(20., 0., 314., 300.))
    );
    no_cropped_pixel(&mut s, "tightened");
    let (out, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&out, w, 242, 100),
        [0, 0, 0, 255],
        "the band is the canvas fill"
    );
    // Widening again does not bring back the strip the tighter crop took.
    s.set_tool(Tool::Crop);
    drag(&mut s, p(20., 150.), p(0., 150.), NONE);
    s.apply_crop();
    assert_eq!(
        s.document().stage.canvas,
        Some(Rect::new(0., 0., 334., 300.))
    );
    no_cropped_pixel(&mut s, "widened");
    let (out, w, _) = final_image(&mut s);
    assert_eq!(
        px_at(&out, w, 10, 100),
        [0, 0, 0, 255],
        "the strip a crop removed stays fill"
    );
    assert_eq!(
        px_at(&out, w, 100, 100),
        [128, 128, 128, 255],
        "the capture still shows where it was kept"
    );
    // A crop dragged outward on the right stays fill past the clip too.
    s.set_tool(Tool::Crop);
    s.set_crop_size(400, 300);
    s.apply_crop();
    no_cropped_pixel(&mut s, "outward");
}

#[test]
fn an_untouched_crop_changes_nothing() {
    // A canvas off whole pixels (an image at 3x in a 1x capture), and one
    // past the crop limit (an image wider than the capture).
    for (w, h, scale) in [(100u32, 40u32, 3.0f32), (600, 40, 1.0)] {
        let keep = Rect::new(0., 0., 250., 300.);
        let mut s = marked(keep);
        set_stage(&mut s, |st| st.canvas = Some(keep));
        s.add_image("t".into(), solid(w, h, BLUE), w, h, scale)
            .unwrap();
        let before = s.document().clone();
        s.set_tool(Tool::Crop);
        assert_eq!(s.apply_crop(), EditorEvent::Changed);
        assert_eq!(s.tool(), Tool::Select, "crop mode ends");
        assert_eq!(
            s.document(),
            &before,
            "{w}x{h} at {scale}x: the document is unchanged"
        );
        no_cropped_pixel(&mut s, "applied untouched");
        s.undo();
        assert!(
            s.document().annotations.is_empty(),
            "{w}x{h} at {scale}x: no undo step was added"
        );
    }
}

#[test]
fn revert_to_original_clears_the_clip() {
    let mut s = clipped_session();
    s.set_tool(Tool::Crop);
    drag(&mut s, p(0., 150.), p(20., 150.), NONE);
    s.apply_crop();
    assert!(
        s.document().stage.capture_clip.is_some(),
        "a crop keeps the clip"
    );
    assert!(s.is_modified_from_original());
    s.revert_to_original();
    assert_eq!(s.document().stage.capture_clip, None);
    assert_eq!(s.document().stage.canvas, None);
    // Revert is the user's own act: the whole capture shows again.
    let (out, _, _) = final_image(&mut s);
    assert!(shows_magenta(&out));
    s.undo();
    assert!(
        s.document().stage.capture_clip.is_some(),
        "undo brings the clip back"
    );
    no_cropped_pixel(&mut s, "undone");
}

#[test]
fn crop_mode_shows_hidden_capture_as_fill() {
    let mut s = clipped_session();
    // A pixelate wholly over hidden capture in the band.
    s.clear_selection();
    redact(
        &mut s,
        RedactionStyle::Pixelate,
        p(254., 100.),
        p(270., 140.),
    );
    s.clear_selection();
    no_cropped_pixel(&mut s, "pixelated");
    s.set_tool(Tool::Crop);
    assert!(
        !s.shows_capture(),
        "crop mode draws the hidden capture as fill, not the capture"
    );
    assert_eq!(
        s.stage_rect(),
        Rect::new(0., 0., 400., 300.),
        "the stage image covers the capture"
    );
    let (rev, size) = (s.stage_revision(), s.stage_size());
    assert_eq!(size, (400, 300));
    let (out, w, _) = stage_image(&mut s);
    assert!(
        !shows_magenta(&out),
        "crop mode's stage shows a cropped-out pixel"
    );
    assert_eq!(px_at(&out, w, 262, 100), [0, 0, 0, 255]);
    assert_eq!(px_at(&out, w, 380, 200), [0, 0, 0, 255]);
    assert_eq!(px_at(&out, w, 100, 100), [128, 128, 128, 255]);
    // The overlay's effects read no hidden capture either.
    let frame = s.frame_rect();
    let viewport = Viewport {
        source: frame,
        out_width: frame.w as u32,
        out_height: frame.h as u32,
    };
    let mut ov = vec![0u8; (frame.w * frame.h * 4.0) as usize];
    s.render_overlay(&viewport, &mut ov).unwrap();
    assert!(
        !shows_magenta(&ov),
        "crop mode's overlay shows a cropped-out pixel"
    );
    // The draft moving draws nothing again; the frame follows it.
    drag(&mut s, p(334., 300.), p(380., 320.), NONE);
    assert_eq!((s.stage_revision(), s.stage_size()), (rev, size));
    assert!(s.frame_rect().bottom() > 300.);
    let frame = s.frame_rect();
    let viewport = Viewport {
        source: frame,
        out_width: frame.w as u32,
        out_height: frame.h as u32,
    };
    let mut ov = vec![0u8; (frame.w * frame.h * 4.0) as usize];
    s.render_overlay(&viewport, &mut ov).unwrap();
    assert!(!shows_magenta(&ov));
    // A new canvas fill shows at once, as the result will.
    s.set_canvas_fill(Color::WHITE);
    assert_ne!(s.stage_revision(), rev);
    let (out, w, _) = stage_image(&mut s);
    assert_eq!(px_at(&out, w, 262, 100), [255, 255, 255, 255]);
    s.cancel_crop();
    assert!(!s.shows_capture() || s.document().stage.capture_clip.is_none());
    no_cropped_pixel(&mut s, "after crop mode");
}

#[test]
fn the_clip_survives_turn_flip_and_undo() {
    let mut s = clipped_session();
    no_cropped_pixel(&mut s, "added");
    s.rotate_left();
    no_cropped_pixel(&mut s, "turned");
    s.set_tool(Tool::Crop);
    no_cropped_pixel(&mut s, "turned, cropping");
    s.cancel_crop();
    s.flip(false);
    no_cropped_pixel(&mut s, "flipped");
    s.undo();
    no_cropped_pixel(&mut s, "undo 1");
    s.undo();
    no_cropped_pixel(&mut s, "undo 2");
    s.redo();
    no_cropped_pixel(&mut s, "redo 1");
    s.redo();
    no_cropped_pixel(&mut s, "redo 2");
    s.set_tool(Tool::Crop);
    no_cropped_pixel(&mut s, "turned and flipped, cropping");
    s.apply_crop();
    no_cropped_pixel(&mut s, "turned and flipped, applied");
}

/// The export's pixel at the middle of image object `id`.
fn image_pixel(s: &mut EditorSession, id: AnnotationId) -> [u8; 4] {
    let c = s.document().bounds(id).unwrap().center();
    let (out, w, _) = final_image(s);
    px_at(&out, w, c.x as u32, c.y as u32)
}

fn image_id(s: &EditorSession, id: AnnotationId) -> String {
    let Shape::Image { image, .. } = shape(s, id) else {
        panic!("an image")
    };
    image
}

#[test]
fn adding_changed_pixels_under_the_same_id_uses_the_new_pixels() {
    let mut s = session();
    let add = |s: &mut EditorSession, id: &str, px: [u8; 4]| {
        s.add_image(id.into(), solid(20, 20, px), 20, 20, 1.0)
            .unwrap();
        s.selection().unwrap()
    };
    let old = add(&mut s, "a", BLUE);
    let new = add(&mut s, "a", RED);
    assert_eq!(image_pixel(&mut s, new), RED, "the pixels passed now");
    assert_eq!(
        image_pixel(&mut s, old),
        BLUE,
        "one already placed keeps its own"
    );
    // Identical pixels are shared, whichever version they are.
    let again = add(&mut s, "a", RED);
    assert_eq!(image_id(&s, again), image_id(&s, new));
    let first = add(&mut s, "a", BLUE);
    assert_eq!(image_id(&s, first), "a");
    assert_eq!(s.held_images(), 2);
    // The longest id allowed still gives a valid second one.
    let long = "x".repeat(128);
    let one = add(&mut s, &long, BLUE);
    let two = add(&mut s, &long, RED);
    assert_eq!(
        (image_pixel(&mut s, one), image_pixel(&mut s, two)),
        (BLUE, RED)
    );
    assert!(crate::stage::is_valid_image_id(&image_id(&s, two)));
    assert!(Document::from_json(&s.document_json()).is_ok());
}

#[test]
fn an_image_let_go_takes_back_only_its_own_pixels() {
    use crate::document::MAX_IMAGE_OBJECTS;
    let mut s = session();
    s.add_image("a".into(), solid(4, 4, BLUE), 4, 4, 1.0)
        .unwrap();
    s.delete_selection();
    for i in 0..MAX_IMAGE_OBJECTS {
        s.add_image(format!("n{i}"), solid(4, 4, BLUE), 4, 4, 1.0)
            .unwrap();
        s.delete_selection();
    }
    assert!(!s.has_image("a"), "let go");
    // Added again with other pixels, it does not take the old id.
    s.add_image("a".into(), solid(4, 4, RED), 4, 4, 1.0)
        .unwrap();
    assert_ne!(image_id(&s, s.selection().unwrap()), "a");
    while s.can_undo() {
        s.undo();
    }
    s.redo();
    assert_eq!(s.missing_images(), vec!["a".to_string()]);
    assert_eq!(
        s.set_image_pixels("a".into(), solid(4, 4, RED), 4, 4),
        Err(EditorError::InvalidImage),
        "not what was placed"
    );
    assert_eq!(
        s.set_image_pixels("a".into(), solid(4, 4, BLUE), 4, 4),
        Ok(())
    );
}

// MARK: chrome past the frame

/// The overlay of a 400 x 300 frame with 20 pixels to spare on every side.
fn overlay_with_margin(s: &mut EditorSession) -> Vec<u8> {
    let viewport = Viewport {
        source: Rect::new(-20., -20., 440., 340.),
        out_width: 440,
        out_height: 340,
    };
    let mut out = vec![0u8; 440 * 340 * 4];
    s.render_overlay(&viewport, &mut out).unwrap();
    out
}

/// The pixel at image point (x, y) of `overlay_with_margin`'s output.
fn margin_pixel(out: &[u8], x: i32, y: i32) -> [u8; 4] {
    let i = ((y + 20) * 440 + x + 20) as usize * 4;
    out[i..i + 4].try_into().unwrap()
}

fn margin_is_clear(out: &[u8]) -> bool {
    (-20..320).all(|y| {
        (-20..420).all(|x| {
            ((0..400).contains(&x) && (0..300).contains(&y)) || margin_pixel(out, x, y) == [0; 4]
        })
    })
}

#[test]
fn a_handle_on_the_frames_edge_is_drawn_whole() {
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(300., 0.), p(400., 100.));
    let out = overlay_with_margin(&mut s);
    let accent = [0x2F, 0x7B, 0xF6, 255];
    // The corner at (400, 0): the disc shows on all four sides of its centre.
    for (dx, dy) in [(-2, -2), (1, -2), (-2, 1), (1, 1)] {
        assert_eq!(
            margin_pixel(&out, 400 + dx, dy),
            accent,
            "({dx}, {dy}) from the corner"
        );
    }
}

#[test]
fn past_the_frame_only_chrome_is_drawn() {
    // An arrow and a rectangle reaching past the edges, nothing selected.
    let mut s = session();
    draw(&mut s, Tool::Rectangle, p(350., 250.), p(415., 315.));
    draw(&mut s, Tool::Arrow, p(100., 100.), p(-15., -15.));
    let selected = overlay_with_margin(&mut s);
    assert!(
        !margin_is_clear(&selected),
        "the selected arrow's handles show past the edge"
    );
    s.clear_selection();
    assert!(
        margin_is_clear(&overlay_with_margin(&mut s)),
        "the annotations stop at the edge"
    );
}

#[test]
fn an_overhanging_image_never_shows_past_the_frame() {
    let mut s = session();
    s.add_image("a".into(), [0, 0, 255, 255].repeat(100 * 80), 100, 80, 1.0)
        .unwrap();
    let id = s.selection().unwrap();
    let r = s.document().get(id).unwrap().shape.rect().unwrap();
    s.nudge_selection(-r.x - 10., -r.y - 10.);
    s.clear_selection();
    let frame = s.frame_rect();
    let (w, h) = ((frame.w + 40.) as u32, (frame.h + 40.) as u32);
    let source = Rect::new(frame.x - 20., frame.y - 20., w as f32, h as f32);
    let mut out = vec![0u8; (w * h * 4) as usize];
    s.render_overlay(
        &Viewport {
            source,
            out_width: w,
            out_height: h,
        },
        &mut out,
    )
    .unwrap();
    for y in 0..h {
        for x in 0..w {
            let inside = (20..w - 20).contains(&x) && (20..h - 20).contains(&y);
            let alpha = out[((y * w + x) * 4 + 3) as usize];
            assert!(inside || alpha == 0, "alpha {alpha} at {x}, {y}");
        }
    }
}

#[test]
fn no_dim_reaches_past_the_frame() {
    // The crop tool's, an applied crop's and a spotlight's.
    let mut s = session();
    s.set_tool(Tool::Crop);
    drag(&mut s, p(100., 100.), p(300., 250.), NONE);
    let out = overlay_with_margin(&mut s);
    assert!(margin_is_clear(&out));
    assert_eq!(margin_pixel(&out, 20, 20)[3], 140, "dimmed inside");
    s.apply_crop();
    let out = overlay_with_margin(&mut s);
    assert!(margin_is_clear(&out));
    assert_eq!(margin_pixel(&out, 20, 20)[3], 128);
    let mut s = session();
    draw(&mut s, Tool::Spotlight, p(100., 100.), p(200., 200.));
    s.clear_selection();
    let out = overlay_with_margin(&mut s);
    assert!(margin_is_clear(&out));
    assert!(margin_pixel(&out, 20, 20)[3] > 0);
}

#[test]
fn a_margin_does_not_move_the_crop_frames_brackets() {
    let mut s = session();
    s.set_tool(Tool::Crop);
    let viewport = Viewport {
        source: Rect::new(0., 0., 400., 300.),
        out_width: 400,
        out_height: 300,
    };
    let mut plain = vec![0u8; 400 * 300 * 4];
    s.render_overlay(&viewport, &mut plain).unwrap();
    let wide = overlay_with_margin(&mut s);
    for y in 0..300 {
        let from = ((y + 20) * 440 + 20) * 4;
        assert_eq!(
            plain[y * 1600..(y + 1) * 1600],
            wide[from..from + 1600],
            "row {y}"
        );
    }
}

// Curved arrows.

fn curved(s: &mut EditorSession, from: Point, to: Point) -> AnnotationId {
    s.set_style(Style {
        arrow_style: ArrowStyle::Curved,
        ..s.style()
    });
    draw(s, Tool::Arrow, from, to)
}

fn via(s: &EditorSession, id: AnnotationId) -> Option<Point> {
    match shape(s, id) {
        Shape::Arrow { via, .. } => via,
        other => panic!("not an arrow: {other:?}"),
    }
}

#[test]
fn a_curved_arrow_starts_straight_with_a_handle_in_its_middle() {
    let mut s = session();
    let id = curved(&mut s, p(50., 200.), p(250., 200.));
    assert_eq!(via(&s, id), Some(p(150., 200.)));
    assert_eq!(
        s.chrome().handles,
        [p(50., 200.), p(250., 200.), p(150., 200.)]
    );
}

#[test]
fn dragging_the_middle_handle_bends_it_and_undo_straightens_it() {
    let mut s = session();
    let id = curved(&mut s, p(50., 200.), p(250., 200.));
    s.set_tool(Tool::Select);
    s.pointer_down(p(150., 100.), NONE, Z, 1);
    s.pointer_up(p(150., 100.), NONE, Z);
    drag(&mut s, p(50., 200.), p(50., 200.), NONE);
    drag(&mut s, p(150., 200.), p(150., 120.), NONE);
    assert_eq!(via(&s, id), Some(p(150., 120.)));
    // It is hit on the curve and no longer on the straight line under it.
    s.clear_selection();
    drag(&mut s, p(150., 200.), p(150., 200.), NONE);
    assert_eq!(s.selection(), None);
    drag(&mut s, p(150., 120.), p(150., 120.), NONE);
    assert_eq!(s.selection(), Some(id));
    s.undo();
    assert_eq!(via(&s, id), Some(p(150., 200.)));
}

#[test]
fn moving_an_end_keeps_the_bend_and_moving_the_arrow_moves_it() {
    let mut s = session();
    let id = curved(&mut s, p(50., 200.), p(250., 200.));
    drag(&mut s, p(150., 200.), p(150., 140.), NONE);
    s.set_tool(Tool::Select);
    drag(&mut s, p(250., 200.), p(250., 200.), NONE);
    drag(&mut s, p(250., 200.), p(250., 240.), NONE);
    assert_eq!(via(&s, id), Some(p(150., 160.)));
    s.nudge_selection(10., -5.);
    assert_eq!(via(&s, id), Some(p(160., 155.)));
}

#[test]
fn changing_the_arrow_style_adds_and_removes_the_bend() {
    let mut s = session();
    s.set_style(Style {
        arrow_style: ArrowStyle::Tapered,
        ..s.style()
    });
    let id = draw(&mut s, Tool::Arrow, p(50., 100.), p(250., 100.));
    assert_eq!(via(&s, id), None);
    s.set_style(Style {
        arrow_style: ArrowStyle::Curved,
        ..s.style()
    });
    assert_eq!(via(&s, id), Some(p(150., 100.)));
    s.set_style(Style {
        arrow_style: ArrowStyle::Double,
        ..s.style()
    });
    assert_eq!(via(&s, id), Some(p(150., 100.)), "a double arrow bends too");
    s.set_style(Style {
        arrow_style: ArrowStyle::Fancy,
        ..s.style()
    });
    assert_eq!(via(&s, id), None);
}

#[test]
fn a_curved_arrow_is_drawn_along_its_curve_and_survives_a_round_trip() {
    let mut s = session();
    let id = curved(&mut s, p(50., 200.), p(350., 200.));
    drag(&mut s, p(200., 200.), p(200., 100.), NONE);
    let (w, h) = s.final_size();
    let mut out = vec![0u8; (w * h * 4) as usize];
    s.render_final(&mut out).unwrap();
    let grey = |x: u32, y: u32| out[((y * w + x) * 4) as usize..][..3] == [128, 128, 128];
    assert!(!grey(200, 100), "the middle of the curve is painted");
    assert!(grey(200, 200), "the straight line under it is not");
    let read = Document::from_json(&s.document_json()).unwrap();
    assert_eq!(read.get(id).unwrap().shape, shape(&s, id));
}

#[test]
fn rotating_turns_the_bend_with_the_arrow() {
    let mut s = session();
    let id = curved(&mut s, p(50., 150.), p(250., 150.));
    drag(&mut s, p(150., 150.), p(150., 90.), NONE);
    s.rotate_left();
    let Shape::Arrow {
        from,
        to,
        via: Some(mid),
    } = shape(&s, id)
    else {
        panic!()
    };
    let chord = p((from.x + to.x) / 2., (from.y + to.y) / 2.);
    assert_eq!((chord.x - mid.x, chord.y - mid.y), (60., 0.));
}

// Text styles and paragraphs.

const PARAGRAPH: &str = "one two three four five six seven eight nine ten eleven twelve";

fn text_bounds(s: &EditorSession, id: AnnotationId) -> Rect {
    s.bounds(&s.doc.get(id).unwrap().clone())
}

#[test]
fn long_text_wraps_at_the_images_edge_and_short_text_does_not() {
    let mut s = session();
    s.set_style(small_text(&s));
    let short = text_at(&mut s, p(40., 50.), "Hi");
    assert!(matches!(shape(&s, short), Shape::Text { wrap: None, .. }));
    let long = text_at(&mut s, p(200., 100.), PARAGRAPH);
    assert!(matches!(shape(&s, long), Shape::Text { wrap: Some(w), .. } if w == 200.));
    let b = text_bounds(&s, long);
    assert!(b.w <= 200. && b.h > 2. * text_bounds(&s, short).h, "{b:?}");
    assert_eq!(s.final_size(), (400, 300), "the canvas is not widened");
    let read = Document::from_json(&s.document_json()).unwrap();
    assert_eq!(read.get(long).unwrap().shape, shape(&s, long));
}

#[test]
fn editing_a_paragraph_keeps_its_column_and_the_request_carries_it() {
    let mut s = session();
    s.set_style(small_text(&s));
    let id = text_at(&mut s, p(200., 100.), PARAGRAPH);
    s.set_tool(Tool::Select);
    let inside = p(210., 110.);
    s.pointer_down(inside, NONE, Z, 1);
    s.pointer_up(inside, NONE, Z);
    let EditorEvent::BeginTextEdit(req) = s.pointer_down(inside, NONE, Z, 2) else {
        panic!("no edit")
    };
    assert_eq!(req.wrap_width, 200.);
    s.commit_text(req.id, req.origin, "short now".into());
    assert!(matches!(shape(&s, id), Shape::Text { wrap: Some(w), .. } if w == 200.));
}

#[test]
fn text_typed_at_the_right_edge_still_gets_a_readable_column() {
    let mut s = session();
    let id = text_at(&mut s, p(390., 100.), PARAGRAPH);
    let font = s.style().font_size;
    assert!(matches!(shape(&s, id), Shape::Text { wrap: Some(w), .. } if w == 8. * font));
}

#[test]
fn every_text_style_round_trips_and_the_boxed_ones_have_a_block() {
    let mut s = session();
    let id = text_at(&mut s, p(100., 100.), "Note");
    let plain = text_bounds(&s, id);
    for style in [
        TextStyle::Rounded,
        TextStyle::Monospaced,
        TextStyle::Outlined,
        TextStyle::Boxed,
        TextStyle::RoundedBoxed,
        TextStyle::MonospacedBoxed,
    ] {
        s.set_style(Style {
            text_style: style,
            ..s.style()
        });
        let read = Document::from_json(&s.document_json()).unwrap();
        assert_eq!(read.get(id).unwrap().style.text_style, style);
        let boxed = matches!(
            style,
            TextStyle::Boxed | TextStyle::RoundedBoxed | TextStyle::MonospacedBoxed
        );
        assert_eq!(text_bounds(&s, id).h > plain.h + 6., boxed, "{style:?}");
    }
}

// Secure blur, and dragging a copy with Option.

/// A session on a grey image with a dark stripe at column `stripe`, and the
/// final render after `style` redacts the square from (20, 20) to (120, 120).
fn redacted_stripe(style: RedactionStyle, stripe: u32) -> Vec<u8> {
    let base: Vec<u8> = (0..200 * 200)
        .flat_map(|i| {
            if i % 200 == stripe {
                [0u8, 0, 0, 255]
            } else {
                [200, 200, 200, 255]
            }
        })
        .collect();
    let mut s =
        EditorSession::with_seed(base, 200, 200, 1.0, FontFallback::BundledOnly, [5; 32]).unwrap();
    redact(&mut s, style, p(20., 20.), p(120., 120.));
    let mut out = vec![0u8; 200 * 200 * 4];
    s.render_final(&mut out).unwrap();
    // Only the redacted square: the stripe shows above and below it.
    (20..120)
        .flat_map(|y| out[(y * 200 + 20) * 4..(y * 200 + 120) * 4].to_vec())
        .collect()
}

#[test]
fn a_secure_blur_keeps_nothing_finer_than_its_blocks() {
    // Both columns are in the first block, so their averages are the same.
    assert_eq!(
        redacted_stripe(RedactionStyle::SecureBlur, 22),
        redacted_stripe(RedactionStyle::SecureBlur, 27)
    );
    assert_ne!(
        redacted_stripe(RedactionStyle::Blur, 22),
        redacted_stripe(RedactionStyle::Blur, 27)
    );
}

#[test]
fn the_two_blurs_convert_into_each_other() {
    let mut s = session();
    let id = redact(
        &mut s,
        RedactionStyle::SecureBlur,
        p(10., 10.),
        p(110., 60.),
    );
    assert!(matches!(shape(&s, id), Shape::Blur { seed: Some(_), .. }));
    assert_eq!(s.redaction_style(), RedactionStyle::SecureBlur);
    s.set_redaction_style(RedactionStyle::Blur);
    assert!(matches!(shape(&s, id), Shape::Blur { seed: None, .. }));
    s.undo();
    assert_eq!(
        RedactionStyle::of(&shape(&s, id)),
        Some(RedactionStyle::SecureBlur)
    );
    let read = Document::from_json(&s.document_json()).unwrap();
    assert_eq!(read.get(id).unwrap().shape, shape(&s, id));
}

#[test]
fn option_dragging_an_object_leaves_it_and_moves_a_copy() {
    let mut s = session();
    let id = draw(&mut s, Tool::FilledRectangle, p(20., 20.), p(180., 140.));
    s.set_tool(Tool::Select);
    let home = shape(&s, id);
    drag(
        &mut s,
        p(100., 80.),
        p(200., 180.),
        Modifiers {
            option: true,
            ..NONE
        },
    );
    let copy = s.selection().unwrap();
    assert_ne!(copy, id);
    assert_eq!(shape(&s, id), home);
    assert_eq!(
        shape(&s, copy).rect().unwrap().x,
        home.rect().unwrap().x + 100.
    );
    s.undo();
    assert_eq!(
        s.document().annotations.len(),
        1,
        "one undo step takes the copy away"
    );
}

#[test]
fn option_clicking_without_dragging_makes_no_copy() {
    let mut s = session();
    draw(&mut s, Tool::FilledRectangle, p(20., 20.), p(180., 140.));
    s.set_tool(Tool::Select);
    drag(
        &mut s,
        p(100., 80.),
        p(100., 80.),
        Modifiers {
            option: true,
            ..NONE
        },
    );
    assert_eq!(s.document().annotations.len(), 1);
}

// The highlighter and the lines of text under it.

/// A session with two lines of text, 20 pixels high, at y 100 and 130.
fn with_lines() -> EditorSession {
    let mut s = session();
    s.set_text_lines(vec![
        Rect::new(50., 100., 200., 20.),
        Rect::new(50., 130., 200., 20.),
    ]);
    s
}

fn highlight(s: &mut EditorSession, from: Point, to: Point, m: Modifiers) -> Option<Rect> {
    s.set_tool(Tool::Highlighter);
    let before = s.document().annotations.len();
    drag(s, from, to, m);
    let added = s.document().annotations.get(before)?;
    added.shape.rect()
}

#[test]
fn the_highlighter_takes_the_height_of_the_line_it_runs_along() {
    let mut s = with_lines();
    // A nearly flat stroke, with room left above and below the letters.
    assert_eq!(
        highlight(&mut s, p(60., 110.), p(180., 112.), NONE),
        Some(Rect::new(60., 98., 120., 24.))
    );
    // Dragged down onto the next line, it covers both.
    assert_eq!(
        highlight(&mut s, p(60., 110.), p(180., 142.), NONE),
        Some(Rect::new(60., 98., 120., 54.))
    );
}

#[test]
fn command_and_a_stroke_off_the_text_leave_a_marker() {
    let command = Modifiers {
        command: true,
        ..NONE
    };
    for (from, to, m) in [
        (p(60., 110.), p(180., 115.), command),
        (p(60., 200.), p(180., 240.), NONE),
    ] {
        let mut s = with_lines();
        assert_eq!(highlight(&mut s, from, to, m), None);
        assert_eq!(
            shape(&s, s.selection().unwrap()),
            Shape::Marker {
                points: vec![from, to]
            }
        );
    }
}

#[test]
fn the_lines_turn_with_the_picture_and_are_left_alone_on_its_side() {
    let mut s = with_lines();
    s.flip(true);
    // The first line is now at y 180 to 200.
    assert_eq!(
        highlight(&mut s, p(60., 190.), p(180., 191.), NONE),
        Some(Rect::new(60., 178., 120., 24.))
    );
    s.flip(true);
    s.rotate_left();
    assert_eq!(
        highlight(&mut s, p(110., 200.), p(115., 300.), NONE),
        None,
        "a marker"
    );
}

// Images dropped onto the canvas.

fn drop_image(s: &mut EditorSession, at: Point) -> Rect {
    let pixels: Vec<u8> = std::iter::repeat_n([0u8, 0, 255, 255], 100 * 50)
        .flatten()
        .collect();
    assert_eq!(
        s.add_image_at("a".into(), pixels, 100, 50, 1.0, Some(at)),
        Ok(EditorEvent::Changed)
    );
    shape(s, s.selection().unwrap()).rect().unwrap()
}

#[test]
fn a_dropped_image_is_centred_where_it_was_dropped() {
    let mut s = session();
    assert_eq!(
        drop_image(&mut s, p(200., 150.)),
        Rect::new(150., 125., 100., 50.)
    );
    assert_eq!(
        s.final_size(),
        (400, 300),
        "inside the picture, nothing grows"
    );
}

#[test]
fn dropped_over_an_edge_it_grows_the_canvas_that_way() {
    let mut s = session();
    assert_eq!(
        drop_image(&mut s, p(0., 290.)),
        Rect::new(-50., 265., 100., 50.)
    );
    assert_eq!(s.final_size(), (450, 315));
    s.undo();
    assert_eq!(s.final_size(), (400, 300));
}

#[test]
fn a_drop_far_outside_stays_within_reach() {
    let mut s = session();
    let r = drop_image(&mut s, p(1e9, -1e9));
    let (w, h) = s.final_size();
    assert!(
        r.x.is_finite() && w <= MAX_FRAME_SIDE as u32 && h <= MAX_FRAME_SIDE as u32,
        "{r:?} {w}x{h}"
    );
    assert!(
        Document::from_json(&s.document_json()).is_ok(),
        "it opens again"
    );
}

// Project files: a saved document opens again in a new session.

#[test]
fn a_saved_document_opens_again_with_its_pictures() {
    let mut first = session();
    drop_image(&mut first, p(0., 290.));
    first.set_tool(Tool::Rectangle);
    drag(&mut first, p(40., 40.), p(120., 90.), Modifiers::default());
    let json = first.document_json();
    let id = first.image_ids().remove(0);
    let (width, height, pixels) = first
        .image_pixels(&id)
        .map(|(w, h, d)| (w, h, d.to_vec()))
        .unwrap();

    let mut again = session();
    assert_eq!(again.load_document(&json), Ok(()));
    assert_eq!(again.missing_images(), vec![id.clone()]);
    again.set_image_pixels(id, pixels, width, height).unwrap();
    assert_eq!(again.document_json(), json);
    assert_eq!(again.final_size(), first.final_size());
    let render = |s: &mut EditorSession| {
        let (w, h) = s.final_size();
        let mut out = vec![0; (w * h * 4) as usize];
        s.render_final(&mut out).unwrap();
        out
    };
    assert_eq!(render(&mut again), render(&mut first));
    assert!(!again.can_undo(), "opening is not an edit");
}

#[test]
fn a_document_of_another_picture_is_refused() {
    let mut s = session();
    let before = s.document_json();
    let other = Document::new(Size::new(10.0, 10.0), 1.0).unwrap().to_json();
    assert_eq!(s.load_document(&other), Err(EditorError::InvalidDocument));
    assert_eq!(s.load_document("{}"), Err(EditorError::InvalidDocument));
    assert_eq!(s.document_json(), before);
}

fn marker(s: &mut EditorSession, points: &[Point]) -> AnnotationId {
    s.set_tool(Tool::Highlighter);
    s.pointer_down(points[0], NONE, Z, 1);
    for at in &points[1..] {
        s.pointer_drag(*at, NONE, Z);
    }
    s.pointer_up(points[points.len() - 1], NONE, Z);
    s.selection().unwrap()
}

#[test]
fn the_highlighter_follows_the_pointer() {
    let mut s = session();
    let path = [p(40., 40.), p(80., 60.), p(140., 40.)];
    let id = marker(&mut s, &path);
    assert_eq!(
        shape(&s, id),
        Shape::Marker {
            points: path.to_vec()
        }
    );
    assert_eq!(s.selection_tool(), Some(Tool::Highlighter));
    let json = s.document_json();
    assert_eq!(Document::from_json(&json).unwrap(), *s.document());
}

#[test]
fn a_marker_is_twice_as_wide_as_a_pencil_and_tints_what_is_beneath() {
    let mut s = EditorSession::new(
        vec![255; 400 * 300 * 4],
        400,
        300,
        1.0,
        FontFallback::BundledOnly,
    )
    .unwrap();
    s.set_style(Style {
        stroke_width: 15.0,
        ..s.style()
    });
    marker(&mut s, &[p(100., 100.), p(150., 100.), p(200., 100.)]);
    s.clear_selection();
    let out = final_render(&mut s);
    let [r, g, b, a] = pixel(&out, 150, 100);
    assert!(r > 240 && a == 255, "{r} {a}");
    assert!(
        (186..=202).contains(&g) && (190..=206).contains(&b),
        "{g} {b}"
    );
    let tinted = |x: usize, y: usize| pixel(&out, x, y)[1] < 250;
    let high = (0..300).filter(|y| tinted(150, *y)).count();
    assert!((29..=31).contains(&high), "{high}");
    // The ends reach past the stroke by the corners' radius.
    let wide = (0..400).filter(|x| tinted(*x, 100)).count();
    assert!((114..=117).contains(&wide), "{wide}");
    assert!(!tinted(93, 86), "the corners are round");
}

#[test]
fn a_drawing_tool_picks_up_what_is_there() {
    let mut s = session();
    let arrow = draw(&mut s, Tool::Arrow, p(50., 50.), p(150., 50.));
    let blue = Style {
        color: Color::rgb(0, 0, 255),
        ..s.style()
    };
    s.set_style(blue);
    s.set_tool(Tool::Rectangle);
    s.clear_selection();
    let red = Style {
        color: Color::rgb(255, 0, 0),
        ..s.style()
    };
    s.set_style(red);
    assert_eq!(s.cursor_at(p(100., 50.), Z), CursorKind::Move);
    drag(&mut s, p(100., 50.), p(100., 90.), NONE);
    assert_eq!(s.document().annotations.len(), 1);
    assert_eq!(s.selection(), Some(arrow));
    assert_eq!(s.tool(), Tool::Rectangle);
    assert_eq!(
        s.style(),
        blue,
        "the options are those of what was picked up"
    );
    let Shape::Arrow { from, .. } = shape(&s, arrow) else {
        panic!("still an arrow")
    };
    assert_eq!(from, p(50., 90.));
    // On an empty place the tool draws, in its own style.
    drag(&mut s, p(200., 150.), p(260., 200.), NONE);
    assert_eq!(s.document().annotations.len(), 2);
    let drawn = &s.document().annotations[1];
    assert_eq!(drawn.style.color, red.color);
}

#[test]
fn the_pencil_and_highlighter_draw_over_until_unlocked() {
    for tool in [Tool::Pencil, Tool::Highlighter] {
        let mut s = session();
        assert!(s.draws_over());
        let line = draw(&mut s, Tool::Line, p(50., 50.), p(150., 50.));
        s.set_tool(tool);
        drag(&mut s, p(100., 50.), p(100., 90.), NONE);
        assert_eq!(s.document().annotations.len(), 2, "{tool:?}");
        s.undo();
        s.set_draws_over(false);
        drag(&mut s, p(100., 50.), p(100., 90.), NONE);
        assert_eq!(s.document().annotations.len(), 1, "{tool:?}");
        assert_eq!(s.selection(), Some(line));
    }
}

#[test]
fn a_counters_size_goes_with_its_width() {
    let mut s = session();
    let id = place_counter(&mut s, p(100., 100.));
    for (width, size) in STROKE_WIDTHS.into_iter().zip(COUNTER_SIZES) {
        s.set_style(Style {
            stroke_width: width,
            ..s.style()
        });
        let Shape::Counter { size: got, .. } = shape(&s, id) else {
            panic!("a counter")
        };
        assert_eq!(got, Some(size));
    }
}

#[test]
fn a_counter_without_a_size_keeps_the_one_it_had() {
    let json = r#"{"center":{"x":10.0,"y":10.0},"restart":false,"type":"counter"}"#;
    let old: Shape = serde_json::from_str(json).unwrap();
    let style = Style {
        stroke_width: 4.0,
        font_size: 18.0,
        ..Style::default()
    };
    let bounds = shape_bounds(&old, &style, 1.0, None, 1);
    assert!((bounds.w - 31.8).abs() < 0.01, "{}", bounds.w);
}

#[test]
fn the_options_are_those_of_a_drawing_that_was_picked_up() {
    let mut s = session();
    assert_eq!(s.options_tool(), None, "nothing selected in the Move tool");
    draw(&mut s, Tool::Arrow, p(50., 100.), p(250., 100.));
    assert_eq!(s.options_tool(), Some(Tool::Arrow));
    s.set_tool(Tool::Rectangle);
    assert_eq!(s.options_tool(), Some(Tool::Rectangle));
    drag(&mut s, p(150., 100.), p(150., 100.), NONE);
    assert_eq!(s.options_tool(), Some(Tool::Arrow), "picked up");
    s.clear_selection();
    assert_eq!(s.options_tool(), Some(Tool::Rectangle));
}
