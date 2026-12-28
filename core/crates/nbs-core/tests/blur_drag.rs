//! Drawing a large blur on a 6K Retina capture must not stutter: after the
//! first step of the drag, each step renders the editor's 1200x800 viewport
//! in under 50 ms. Slow in debug builds: runs only with NBS_SLOW_TESTS=1.

use std::time::{Duration, Instant};

use nbs_core::editor::{EditorSession, Modifiers, RedactionStyle, Tool};
use nbs_core::render::{FontFallback, Viewport};
use nbs_core::{Point, Rect};

const NONE: Modifiers = Modifiers {
    shift: false,
    option: false,
    command: false,
};
const STEP_BUDGET: Duration = Duration::from_millis(50);

struct Timings {
    first: Duration,
    worst_step: Duration,
    mean_step: Duration,
    release: Duration,
}

/// Draws a blur from (1000, 800) to (3400, 2200) in `steps` drag events,
/// rendering `viewport` after each, as the canvas does.
fn drag_blur(viewport: Viewport, steps: usize) -> Timings {
    let (w, h) = (6016u32, 3384u32);
    let base: Vec<u8> = (0..w * h)
        .flat_map(|i| {
            let v = (i % 251) as u8;
            [v, v, v, 255]
        })
        .collect();
    let mut s = EditorSession::new(base, w, h, 2.0, FontFallback::BundledOnly).unwrap();
    // Something beneath the blur, so the effect has lower annotations to read.
    s.set_tool(Tool::Arrow);
    s.pointer_down(Point::new(200., 200.), NONE, 1.0, 1);
    s.pointer_drag(Point::new(5000., 3000.), NONE, 1.0);
    s.pointer_up(Point::new(5000., 3000.), NONE, 1.0);
    let mut out = vec![0u8; (viewport.out_width * viewport.out_height * 4) as usize];
    s.render_overlay(&viewport, &mut out).unwrap();

    s.set_redaction_style(RedactionStyle::Blur);
    s.set_tool(Tool::Redaction);
    let (from, to) = (Point::new(1000., 800.), Point::new(3400., 2200.));
    s.pointer_down(from, NONE, 1.0, 1);
    let mut times = Vec::with_capacity(steps);
    for i in 1..=steps {
        let t = i as f32 / steps as f32;
        let p = Point::new(from.x + (to.x - from.x) * t, from.y + (to.y - from.y) * t);
        let start = Instant::now();
        s.pointer_drag(p, NONE, 1.0);
        s.render_overlay(&viewport, &mut out).unwrap();
        times.push(start.elapsed());
    }
    let start = Instant::now();
    s.pointer_up(to, NONE, 1.0);
    s.render_overlay(&viewport, &mut out).unwrap();
    let release = start.elapsed();
    assert!(out.iter().any(|&b| b != 0));
    let rest = &times[1..];
    Timings {
        first: times[0],
        worst_step: rest.iter().copied().max().unwrap(),
        mean_step: rest.iter().sum::<Duration>() / rest.len() as u32,
        release,
    }
}

fn check(label: &str, viewport: Viewport) {
    let t = drag_blur(viewport, 30);
    eprintln!(
        "6K blur drag, {label}: first step {:?}, later steps mean {:?} worst {:?}, release {:?}",
        t.first, t.mean_step, t.worst_step, t.release
    );
    assert!(
        t.worst_step < STEP_BUDGET,
        "{label}: a drag step took {:?}",
        t.worst_step
    );
}

#[test]
fn blur_drag_on_a_6k_image_stays_responsive() {
    if std::env::var("NBS_SLOW_TESTS").as_deref() != Ok("1") {
        eprintln!("skipped: set NBS_SLOW_TESTS=1 to run");
        return;
    }
    // Fit to window: the whole image in 1200x800 output pixels.
    let zoom = 1200.0 / 6016.0;
    let fit_h = 800.0 / zoom;
    check(
        "fit",
        Viewport {
            source: Rect::new(0., (3384. - fit_h) / 2., 6016., fit_h),
            out_width: 1200,
            out_height: 800,
        },
    );
    // 100%: a 1200x800 part of the blur.
    check(
        "100%",
        Viewport {
            source: Rect::new(1600., 1000., 1200., 800.),
            out_width: 1200,
            out_height: 800,
        },
    );
}
