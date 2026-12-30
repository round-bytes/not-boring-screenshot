//! The surface the native apps call. Thin wrappers only: logic lives in `nbs-core`.

uniffi::setup_scaffolding!();

mod cloud;
mod editor;
mod gif;
mod stitch;
mod webp;

pub use cloud::*;
pub use editor::*;
pub use gif::*;
pub use stitch::*;
pub use webp::*;

/// The core library's version.
#[uniffi::export]
pub fn core_version() -> String {
    nbs_core::core_version()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn editor() -> std::sync::Arc<Editor> {
        Editor::new(&vec![0u8; 400 * 300 * 4], 400, 300, 1.0).unwrap()
    }

    #[test]
    fn invalid_images_are_rejected() {
        assert_eq!(
            Editor::new(&[0u8; 10], 400, 300, 1.0).err(),
            Some(EditorError::InvalidImage)
        );
        assert_eq!(
            Editor::new(&[], 0, 0, 1.0).err(),
            Some(EditorError::InvalidImage)
        );
        assert_eq!(
            Editor::new(&[0u8; 16], 2, 2, f32::NAN).err(),
            Some(EditorError::InvalidImage)
        );
    }

    #[test]
    fn a_scale_outside_the_range_is_refused() {
        for scale in [1e30, f32::INFINITY, 0.0, -2.0, 8.5] {
            assert_eq!(
                Editor::new(&[0u8; 16], 2, 2, scale).err(),
                Some(EditorError::InvalidImage),
                "{scale}"
            );
        }
        for scale in [1.0, 2.0] {
            assert!(Editor::new(&[0u8; 16], 2, 2, scale).is_ok(), "{scale}");
        }
    }

    #[test]
    fn a_wrong_buffer_size_is_an_error_and_writes_nothing() {
        let e = editor();
        let mut small = [7u8; 16];
        let viewport = FfiViewport {
            source: FfiRect {
                x: 0.,
                y: 0.,
                w: 400.,
                h: 300.,
            },
            out_width: 400,
            out_height: 300,
        };
        assert_eq!(
            editor_render_overlay(e.clone(), viewport, &mut small),
            Err(EditorError::BufferSizeMismatch)
        );
        assert_eq!(small, [7u8; 16]);
        assert_eq!(
            editor_render_final(e.clone(), &mut small),
            Err(EditorError::BufferSizeMismatch)
        );
        assert_eq!(small, [7u8; 16]);
        let empty = FfiViewport {
            source: FfiRect {
                x: 0.,
                y: 0.,
                w: 0.,
                h: 300.,
            },
            out_width: 1,
            out_height: 1,
        };
        assert_eq!(
            editor_render_overlay(e.clone(), empty, &mut [0u8; 4]),
            Err(EditorError::EmptyViewport)
        );
    }

    #[test]
    fn events_and_mask_rects_cross_the_boundary() {
        let e = editor();
        let none = Modifiers::default();
        e.set_tool(Tool::Redaction);
        e.pointer_down(FfiPoint { x: 10., y: 10. }, none, 1., 1);
        e.pointer_drag(FfiPoint { x: 60., y: 40. }, none, 1.);
        assert_eq!(
            e.pointer_up(FfiPoint { x: 60., y: 40. }, none, 1.),
            EditorEvent::Changed
        );
        assert_eq!(
            e.base_mask_rects(),
            vec![FfiRect {
                x: 10.,
                y: 10.,
                w: 50.,
                h: 30.
            }]
        );
        e.set_tool(Tool::Text);
        let EditorEvent::BeginTextEdit { request } =
            e.pointer_down(FfiPoint { x: 100., y: 100. }, none, 1., 1)
        else {
            panic!("expected a text edit")
        };
        assert_eq!(request.id, None);
        assert_eq!(e.style(), request.style);
    }

    #[test]
    fn copy_and_paste_cross_the_boundary() {
        let e = editor();
        let none = Modifiers::default();
        assert_eq!(e.copy_selection(), None);
        e.set_tool(Tool::Rectangle);
        e.pointer_down(FfiPoint { x: 10., y: 10. }, none, 1., 1);
        e.pointer_up(FfiPoint { x: 60., y: 40. }, none, 1.);
        let json = e.copy_selection().expect("the new rectangle is selected");
        assert_eq!(e.paste(json), EditorEvent::Changed);
        assert_eq!(e.tool(), Tool::Select);
        assert_eq!(e.paste("nonsense".into()), EditorEvent::None);
    }

    #[test]
    fn redaction_styles_shape_kinds_and_tool_size_cross_the_boundary() {
        let e = editor();
        let none = Modifiers::default();
        assert_eq!(e.redaction_style(), RedactionStyle::Pixelate);
        assert_eq!(e.selected_shape_kind(), None);
        e.set_redaction_style(RedactionStyle::BlackOut);
        e.set_tool(Tool::Redaction);
        e.pointer_down(FfiPoint { x: 10., y: 10. }, none, 1., 1);
        e.pointer_up(FfiPoint { x: 60., y: 40. }, none, 1.);
        assert_eq!(e.selected_shape_kind(), Some(ShapeKind::BlackOut));
        assert_eq!(
            e.set_redaction_style(RedactionStyle::Blur),
            EditorEvent::Changed
        );
        assert_eq!(e.selected_shape_kind(), Some(ShapeKind::Blur));
        assert_eq!(e.redaction_style(), RedactionStyle::Blur);
        e.set_tool(Tool::FilledRectangle);
        assert_eq!(e.tool(), Tool::FilledRectangle);
        assert_eq!(e.step_tool_size(true), EditorEvent::Changed);
        assert_eq!(e.style().stroke_width, 10.0);
        e.step_tool_size(true);
        e.step_tool_size(true);
        assert_eq!(e.style().stroke_width, 25.0);
        assert_eq!(e.step_tool_size(true), EditorEvent::None);
    }

    #[test]
    fn style_fields_tables_and_counter_labels_cross_the_boundary() {
        let e = editor();
        let none = Modifiers::default();
        assert_eq!(stroke_widths(), vec![1.0, 3.0, 7.0, 10.0, 15.0, 25.0]);
        assert_eq!(
            font_sizes(),
            vec![
                10.0, 13.0, 16.0, 20.0, 24.0, 30.0, 36.0, 48.0, 72.0, 96.0, 144.0, 216.0, 288.0
            ]
        );
        assert_eq!(counter_label(27, CounterStyle::UpperLetters), "AA");
        assert_eq!(counter_label(4, CounterStyle::Roman), "IV");
        let style = e.style();
        assert_eq!(
            (style.stroke_width, style.font_size, style.effect_strength),
            (7.0, 30.0, 0.0)
        );
        assert_eq!(
            (style.arrow_style, style.counter_style, style.text_style),
            (ArrowStyle::Tapered, CounterStyle::Numbers, TextStyle::Plain)
        );
        let wanted = FfiStyle {
            stroke_width: 5.5,
            arrow_style: ArrowStyle::Double,
            counter_style: CounterStyle::Roman,
            text_style: TextStyle::Outlined,
            effect_strength: 0.5,
            ..style
        };
        e.set_style(wanted);
        assert_eq!(
            e.style(),
            FfiStyle {
                stroke_width: 7.0,
                ..wanted
            },
            "the width snaps to the table"
        );
        assert_eq!(e.next_counter_number(), 1);
        e.set_next_counter_number(5);
        assert_eq!(e.next_counter_number(), 5);
        e.set_tool(Tool::Counter);
        e.pointer_down(FfiPoint { x: 50., y: 50. }, none, 1., 1);
        assert_eq!(e.next_counter_number(), 6, "the run goes on");
        assert!(e.draws_over());
        e.set_draws_over(false);
        assert!(!e.draws_over());
        assert_eq!(e.selection_tool(), Some(Tool::Counter));
        assert!(e.document_json().contains(r#""first":5"#));
    }

    #[test]
    fn spotlights_cross_the_boundary() {
        let e = editor();
        let none = Modifiers::default();
        assert_eq!(e.spotlight_form(), SpotlightForm::RoundedRect);
        assert_eq!(e.spotlight_strength(), spotlight_default_strength());
        e.set_spotlight_form(SpotlightForm::Ellipse);
        e.set_spotlight_strength(5.0);
        assert_eq!(e.spotlight_strength(), 0.9, "clamped");
        e.set_tool(Tool::Spotlight);
        e.pointer_down(FfiPoint { x: 10., y: 10. }, none, 1., 1);
        e.pointer_up(FfiPoint { x: 60., y: 40. }, none, 1.);
        assert_eq!(e.selected_shape_kind(), Some(ShapeKind::Spotlight));
        assert_eq!(e.selection_tool(), Some(Tool::Spotlight));
        assert!(e.base_mask_rects().is_empty());
        assert_eq!(
            e.set_spotlight_form(SpotlightForm::Rect),
            EditorEvent::Changed
        );
        assert!(
            e.document_json()
                .contains(r#""form":"rect","strength":0.9"#)
        );
    }

    #[test]
    fn render_options_and_inverse_arrows_cross_the_boundary() {
        let e = editor();
        let none = Modifiers::default();
        e.set_render_options(FfiRenderOptions {
            object_shadow: false,
            smooth_pencil: false,
        });
        e.set_inverse_arrows(true);
        e.set_tool(Tool::Arrow);
        e.pointer_down(FfiPoint { x: 10., y: 10. }, none, 1., 1);
        e.pointer_up(FfiPoint { x: 60., y: 40. }, none, 1.);
        assert!(
            e.document_json()
                .contains(r#""from":{"x":60.0,"y":40.0},"to":{"x":10.0,"y":10.0}"#)
        );
    }

    #[test]
    fn crop_mode_crosses_the_boundary_and_refuses_bad_values() {
        let e = editor();
        e.set_tool(Tool::Crop);
        assert_eq!(
            e.crop_draft(),
            Some(FfiRect {
                x: 0.,
                y: 0.,
                w: 400.,
                h: 300.
            })
        );
        assert_eq!(e.crop_aspect(), CropAspect::Freeform);
        assert!(e.crop_snapping());
        for bad in [
            CropAspect::Ratio { w: 0, h: 1 },
            CropAspect::Ratio { w: 1, h: u32::MAX },
        ] {
            assert_eq!(e.set_crop_aspect(bad), EditorEvent::None);
            assert_eq!(e.crop_aspect(), CropAspect::Freeform);
        }
        assert_eq!(
            e.set_crop_aspect(CropAspect::Ratio { w: 1, h: 1 }),
            EditorEvent::Changed
        );
        assert_eq!(e.crop_aspect(), CropAspect::Ratio { w: 1, h: 1 });
        assert_eq!(
            e.crop_draft(),
            Some(FfiRect {
                x: 50.,
                y: 0.,
                w: 300.,
                h: 300.
            })
        );
        e.set_crop_aspect(CropAspect::Freeform);
        // Taller than the capture reaches past it, up to three times.
        e.set_crop_size(0, u32::MAX);
        assert_eq!(
            e.crop_draft(),
            Some(FfiRect {
                x: 50.,
                y: -300.,
                w: 1.,
                h: 900.
            })
        );
        e.set_crop_size(120, 80);
        e.set_crop_snapping(false);
        assert!(!e.crop_snapping());
        assert!(!e.is_cropped());
        assert_eq!(e.apply_crop(), EditorEvent::Changed);
        assert!(e.is_cropped());
        assert_eq!(
            e.final_size(),
            FfiSize {
                width: 120,
                height: 80
            }
        );
        assert_eq!(e.revert_to_original(), EditorEvent::Changed);
        assert!(!e.is_cropped());
        assert!(e.can_undo());
    }

    #[test]
    fn a_stored_background_crosses_the_boundary_and_hostile_ones_are_refused() {
        let mut b = default_background();
        b.fill = FfiFill::Image {
            id: "desktop".into(),
        };
        b.padding = 32.;
        assert_eq!(background_from_json(background_to_json(b.clone())), Some(b));
        for json in [
            r#"{"fill":{"type":"gradient","id":200}}"#,
            r#"{"fill":{"type":"image","id":"../x"}}"#,
            r#"{"padding":1e999}"#,
            "[]",
        ] {
            assert_eq!(background_from_json(json.into()), None, "{json}");
        }
    }

    #[test]
    fn an_added_image_crosses_the_boundary_and_refusals_say_why() {
        let e = editor();
        let blue = [0u8, 0, 255, 255].repeat(20 * 10);
        assert_eq!(
            e.add_image("shot".into(), &blue, 20, 10, 1.0),
            Ok(EditorEvent::Changed)
        );
        assert_eq!(e.selected_shape_kind(), Some(ShapeKind::Image));
        assert_eq!(e.tool(), Tool::Select);
        assert!(e.has_image("shot".into()));
        assert!(e.missing_images().is_empty());
        assert!(e.stage().canvas.is_some(), "the canvas grew");
        assert_eq!(
            e.add_image("big".into(), &vec![0; 8193 * 4], 8193, 1, 1.0),
            Err(EditorError::ImageTooLarge)
        );
        assert_eq!(
            e.add_image("../x".into(), &blue, 20, 10, 1.0),
            Err(EditorError::InvalidImage)
        );
        assert_eq!(
            e.set_image_pixels("shot".into(), &blue, 20, 9),
            Err(EditorError::InvalidImage)
        );
        for i in 1..12 {
            assert!(e.add_image(format!("s{i}"), &blue, 20, 10, 1.0).is_ok());
        }
        assert_eq!(
            e.add_image("more".into(), &blue, 20, 10, 1.0),
            Err(EditorError::TooManyImages)
        );
    }

    #[test]
    fn canvas_fill_and_auto_expand_cross_the_boundary() {
        let e = editor();
        assert!(e.shows_capture());
        assert!(!e.auto_expand());
        e.set_auto_expand(true);
        assert!(e.auto_expand());
        let red = FfiColor {
            r: 255,
            g: 0,
            b: 0,
            a: 255,
        };
        assert_eq!(e.set_canvas_fill(red), EditorEvent::Changed);
        assert_eq!(e.stage().canvas_fill, red);
        e.rotate_left();
        assert!(!e.shows_capture(), "a turned capture is drawn by the core");
    }

    #[test]
    fn the_stage_crosses_the_boundary() {
        let e = editor();
        let stage = e.stage();
        assert_eq!(stage.canvas, None);
        assert_eq!(
            stage.canvas_fill,
            FfiColor {
                r: 0,
                g: 0,
                b: 0,
                a: 255
            }
        );
        assert_eq!(
            (stage.quarter_turns, stage.flipped, stage.output_scale),
            (0, false, 1.0)
        );
        assert_eq!(stage.background, None);
        assert!(e.stage_is_trivial());
        let whole = FfiRect {
            x: 0.,
            y: 0.,
            w: 400.,
            h: 300.,
        };
        assert_eq!(e.frame_rect(), whole);
        assert_eq!(e.stage_rect(), whole);
        assert_eq!(
            e.stage_size(),
            FfiSize {
                width: 400,
                height: 300
            }
        );
        let g = e.stage_geometry();
        assert_eq!(
            (g.capture, g.canvas, g.card, g.frame),
            (whole, whole, whole, whole)
        );
        assert_eq!(
            g.insets,
            FfiEdgeInsets {
                left: 0.,
                top: 0.,
                right: 0.,
                bottom: 0.
            }
        );
        let mut out = vec![1u8; 400 * 300 * 4];
        editor_render_stage(e.clone(), &mut out).unwrap();
        assert!(out.iter().all(|&b| b == 0), "the capture itself");
        assert_eq!(
            editor_render_stage(e.clone(), &mut [0u8; 4]),
            Err(EditorError::BufferSizeMismatch)
        );
        let before = e.stage_revision();
        e.set_tool(Tool::Arrow);
        e.pointer_down(FfiPoint { x: 10., y: 10. }, Modifiers::default(), 1., 1);
        e.pointer_up(FfiPoint { x: 60., y: 40. }, Modifiers::default(), 1.);
        assert_eq!(e.stage_revision(), before);
        // Every background field mirrors the core's and back.
        for fill in [
            FfiFill::Gradient { id: 7 },
            FfiFill::Color {
                color: FfiColor {
                    r: 1,
                    g: 2,
                    b: 3,
                    a: 4,
                },
            },
            FfiFill::Transparent,
            FfiFill::Blurred {
                tone: BackgroundTone::Mid,
            },
            FfiFill::Image { id: "a.png".into() },
        ] {
            let b = FfiBackground {
                fill,
                padding: 10.,
                inset: 2.,
                auto_balance: true,
                shadow: 0.5,
                corners: 4.,
                alignment: FfiAlignment {
                    h: StagePlace::End,
                    v: StagePlace::Start,
                },
                ratio: FrameRatio::Ratio { w: 4, h: 3 },
            };
            let core: nbs_core::stage::Background = b.clone().into();
            assert_eq!(FfiBackground::from(core), b);
        }
        assert_eq!(
            FfiBackground::from(nbs_core::stage::Background::default()),
            default_background()
        );
    }

    #[test]
    fn turn_flip_and_image_size_cross_the_boundary() {
        let e = editor();
        assert!(!e.is_modified_from_original());
        assert_eq!(e.rotate_left(), EditorEvent::Changed);
        assert_eq!(e.stage().quarter_turns, 1);
        assert_eq!(
            e.frame_rect(),
            FfiRect {
                x: 0.,
                y: 0.,
                w: 300.,
                h: 400.
            }
        );
        assert!(e.is_modified_from_original());
        assert!(!e.stage_is_trivial());
        e.flip(true);
        assert_eq!((e.stage().quarter_turns, e.stage().flipped), (3, true));
        assert_eq!(e.set_output_scale(0.5), EditorEvent::Changed);
        assert_eq!(
            e.final_size(),
            FfiSize {
                width: 150,
                height: 200
            }
        );
        let mut out = vec![0u8; 150 * 200 * 4];
        editor_render_final(e.clone(), &mut out).unwrap();
        assert_eq!(e.revert_to_original(), EditorEvent::Changed);
        assert!(!e.is_modified_from_original());
        assert_eq!(
            e.final_size(),
            FfiSize {
                width: 400,
                height: 300
            }
        );
    }

    #[test]
    fn backgrounds_cross_the_boundary() {
        let e = editor();
        assert_eq!(gradient_count(), 20);
        let mut swatch = vec![0u8; 8 * 8 * 4];
        gradient_swatch(3, 8, &mut swatch);
        assert!(swatch.chunks(4).all(|p| p[3] == 255));
        assert_eq!(
            e.set_background(Some(default_background())),
            EditorEvent::Changed
        );
        assert_eq!(
            e.frame_rect(),
            FfiRect {
                x: -80.,
                y: -80.,
                w: 560.,
                h: 460.
            }
        );
        assert!(!e.stage_is_trivial());
        e.begin_background_adjust();
        for padding in [10., 20., 30.] {
            e.adjust_background(FfiBackground {
                padding,
                ..default_background()
            });
        }
        e.end_background_adjust();
        assert_eq!(e.stage().background.unwrap().padding, 30.);
        e.undo();
        assert_eq!(
            e.stage().background,
            Some(default_background()),
            "the drag was one step"
        );
        assert_eq!(
            e.set_background_image("w-1".into(), &[0, 255, 0, 255], 1, 1),
            Ok(())
        );
        assert!(e.has_background_image("w-1".into()));
        assert_eq!(
            e.set_background_image("w-2".into(), &[0; 4], 9000, 1),
            Err(EditorError::InvalidImage)
        );
        assert_eq!(
            e.edge_color(),
            FfiColor {
                r: 0,
                g: 0,
                b: 0,
                a: 0
            }
        );
        assert_eq!(e.content_bounds(), None, "all one colour: no content");
        let mut blurred = vec![0u8; 10 * 10 * 4];
        editor_render_blurred_swatch(e.clone(), BackgroundTone::Light, 10, 10, &mut blurred)
            .unwrap();
        assert_eq!(
            editor_render_blurred_swatch(e.clone(), BackgroundTone::Light, 10, 11, &mut blurred),
            Err(EditorError::BufferSizeMismatch)
        );
        let size = e.stage_size();
        let mut stage = vec![0u8; (size.width * size.height * 4) as usize];
        editor_render_stage(e.clone(), &mut stage).unwrap();
        assert_eq!(e.set_background(None), EditorEvent::Changed);
        assert!(e.stage_is_trivial());
    }

    #[test]
    fn a_stitcher_round_trips_and_refuses_a_wrong_buffer() {
        // A page of 300 × 400 whose rows are runs of random colour, so every
        // row is distinct; BGRA.
        let (w, h) = (300usize, 200usize);
        let mut state = 0x2545_F491_4F6C_DD1Du64;
        let mut next = move || {
            state ^= state << 13;
            state ^= state >> 7;
            state ^= state << 17;
            state as u8
        };
        let mut page = Vec::with_capacity(w * 400 * 4);
        for _ in 0..400 {
            for _ in 0..w / 6 {
                let px = [next(), next(), next(), 255];
                for _ in 0..6 {
                    page.extend_from_slice(&px);
                }
            }
        }
        let frame = |y: usize| page[y * w * 4..(y + h) * w * 4].to_vec();

        assert_eq!(
            StitcherHandle::new(0, 200, 400).err(),
            Some(StitchError::BadSize)
        );
        let s = StitcherHandle::new(w as u32, h as u32, 16_384).unwrap();
        assert_eq!(s.push(&vec![0; 10]), Err(StitchError::BadBuffer));
        assert_eq!(s.push(&frame(0)), Ok(Push::First));
        assert_eq!(s.axis(), None);
        assert_eq!(s.push(&frame(50)), Ok(Push::Appended { added: 50 }));
        assert_eq!(s.axis(), Some(Axis::Vertical));
        assert_eq!(s.length(), 250);
        assert_eq!(s.preview(100).map(|p| (p.width, p.height)), Some((100, 83)));

        let out = s.finish().unwrap();
        assert_eq!((out.width, out.height), (300, 250));
        let want: Vec<u8> = page[..250 * w * 4]
            .chunks_exact(4)
            .flat_map(|p| [p[2], p[1], p[0], 255])
            .collect();
        assert!(out.rgba == want);

        // Spent.
        assert_eq!(s.push(&frame(100)), Err(StitchError::Finished));
        assert_eq!((s.length(), s.axis(), s.finish()), (0, None, None));
        assert_eq!(s.preview(100), None);
    }
}
