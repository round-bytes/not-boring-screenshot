//! A second opinion from the pixels themselves, for frames whose lines are
//! too much alike to be told apart by their descriptions: the rows of a list
//! or a table, lines of code.
//!
//! A line's description is the mean of a few wide cells, in which one short
//! word looks like another. Here some thousands of single pixels at the edges
//! of what is drawn are looked up in the reference at every displacement. At
//! the true one nearly all are there; at any other the edges of the words
//! fall elsewhere. As everywhere, a displacement is reported only when it is
//! clearly the best: content that really is the same again a row further on
//! fits there as well, and then nothing is.

use std::ops::Range;

use super::estimate::{Bands, Estimate, Motion};
use super::lines::Axis;

/// The pixels looked up, at most, and the fewest that say anything.
const POINTS: usize = 4096;
const MIN_POINTS: usize = 200;
/// Looked up first; a displacement at which few of them fit is dropped.
const FIRST_LOOK: usize = 256;
const FIRST_SHARE: f32 = 0.4;
/// A pixel is at an edge when its luma differs this much from the line
/// before...
const EDGE: u8 = 24;
/// ...and is found again when it differs this much or less.
const TOLERANCE: u8 = 10;
/// About as long as a word: what goes on for longer in one colour is a rule or
/// the side of a box.
const WORD: usize = 48;
/// Pixels left out at both ends of a long line: a scroll bar, a window edge.
const MARGIN: usize = 32;
/// Every this many pixels of a line are looked at, from a place that moves on
/// with each line.
const STRIDE: usize = 3;
/// An overlap holds at least this share of the frame's lines, and of the
/// pixels looked up.
const MIN_OVERLAP: usize = 8;
/// With no more than this share missing, a page that only scrolled...
const CLEAN: f32 = 0.05;
/// ...is placed when anywhere else this much more is missing.
const CLEAN_LEAD: f32 = 0.02;
/// Where part of the page changed as well, this much has to be found, and
/// no more than this share of it anywhere else.
const PARTLY: f32 = 0.6;
const PARTLY_RIVAL: f32 = 0.6;
/// ...and this part of the frame has to be shared: with less, the places it
/// could be mistaken for are out of reach, and nothing speaks against it.
const PARTLY_OVERLAP: usize = 3;
/// A displacement found by the lines is in doubt when this share of what is
/// found at it is found somewhere else.
const DOUBT: f32 = 0.8;
/// Displacements this close are the same place.
const SAME_PLACE: i32 = 2;
/// When a header or a footer came, went or changed between two frames, what it
/// covers speaks against every displacement. This part of the frame is then
/// left out at each end.
const END_DIVISOR: usize = 6;
/// Each fixed band is at most this part of the frame.
const BAND_DIVISOR: usize = 3;

/// One frame seen as lines along an axis.
struct View<'a> {
    pixels: &'a [[u8; 4]],
    lines: usize,
    across: usize,
    /// The lines that are looked at.
    free: Range<usize>,
    /// From a line to the next, and from a pixel of a line to the next.
    line_step: usize,
    pixel_step: usize,
}

impl<'a> View<'a> {
    fn of(bgra: &'a [u8], w: usize, h: usize, axis: Axis) -> View<'a> {
        let pixels = bgra.as_chunks::<4>().0;
        match axis {
            Axis::Vertical => View {
                pixels,
                lines: h,
                free: 0..h,
                across: w,
                line_step: w,
                pixel_step: 1,
            },
            Axis::Horizontal => View {
                pixels,
                lines: w,
                free: 0..w,
                across: h,
                line_step: 1,
                pixel_step: w,
            },
        }
    }

    /// Without what a header or a footer may cover.
    fn middle(self) -> View<'a> {
        let end = self.lines / END_DIVISOR;
        View {
            free: end..self.lines - end,
            ..self
        }
    }

    fn luma(&self, line: usize, x: usize) -> u8 {
        let [b, g, r, _] = self.pixels[line * self.line_step + x * self.pixel_step];
        ((19 * u32::from(b) + 183 * u32::from(g) + 54 * u32::from(r)) >> 8) as u8
    }

    fn margin(&self) -> usize {
        if self.across > 8 * MARGIN { MARGIN } else { 0 }
    }
}

/// How the content moved from `reference` to `cur`, two BGRA frames of
/// `w` x `h`; `Some` only for a movement that is certain.
pub(super) fn estimate_by_edges(
    reference: &[u8],
    cur: &[u8],
    w: usize,
    h: usize,
    axis: Axis,
) -> Option<Estimate> {
    let (reference, cur) = (View::of(reference, w, h, axis), View::of(cur, w, h, axis));
    let bands = bands(&reference, &cur);
    let (d, score) = displacement(&reference, &cur)
        .or_else(|| displacement(&reference.middle(), &cur.middle()))?;
    Some(Estimate {
        bands,
        motion: Motion::By(d),
        score,
        fallback: false,
    })
}

/// The movement the lines found, `d`, to the exact line: theirs can be one
/// off, which adds up. None when the pixels do not allow it, being found as
/// well somewhere else, as in a table whose rows differ in a word or two.
pub(super) fn confirmed(
    d: i32,
    reference: &[u8],
    cur: &[u8],
    w: usize,
    h: usize,
    axis: Axis,
) -> Option<i32> {
    let (reference, cur) = (View::of(reference, w, h, axis), View::of(cur, w, h, axis));
    let points = moved_points(&reference, &cur);
    if points.len() < MIN_POINTS {
        return Some(d);
    }
    exactly(d, &reference, &points).or_else(|| {
        let (reference, cur) = (reference.middle(), cur.middle());
        let points = moved_points(&reference, &cur);
        (points.len() >= MIN_POINTS)
            .then(|| exactly(d, &reference, &points))
            .flatten()
    })
}

fn exactly(d: i32, reference: &View, points: &[Point]) -> Option<i32> {
    let shared = |d: i32| share(reference, points, d).unwrap_or(0.0);
    // The first of the best: `d` itself unless another is better.
    let (exact, found) = (1..=SAME_PLACE)
        .flat_map(|off| [d - off, d + off])
        .filter(|near| *near != 0)
        .map(|near| (near, shared(near)))
        .fold(
            (d, shared(d)),
            |best, near| if near.1 > best.1 { near } else { best },
        );
    if 1.0 - found <= CLEAN {
        return Some(exact);
    }
    let reach = (reference.lines - reference.lines / MIN_OVERLAP) as i32;
    (-reach..=reach)
        .filter(|other| *other != 0 && (other - exact).abs() > SAME_PLACE)
        .all(|rival| shared(rival) < DOUBT * found.max(FIRST_SHARE))
        .then_some(exact)
}

/// Which line of `canvas`, any number of lines of `across` pixels, line 0 of
/// `frame` shows: for a frame that has nothing sure in common with the last
/// one placed. Both are laid out as the canvas is. The lines outside `free`
/// are under a header or a footer. `Some` only for a place that is certain;
/// it can be before the canvas starts or reach past its end.
pub(super) fn place_on(
    canvas: &[u8],
    frame: &[u8],
    across: usize,
    free: Range<usize>,
) -> Option<i64> {
    let view = |of| View::of(of, across, of.len() / (across * 4), Axis::Vertical);
    let (canvas, whole) = (view(canvas), view(frame));
    let frame = View { free, ..whole };
    on(&canvas, &frame).or_else(|| on(&canvas, &frame.middle()))
}

fn on(canvas: &View, frame: &View) -> Option<i64> {
    let points = points(frame, |_, _, _| true);
    if points.len() < MIN_POINTS {
        return None;
    }
    let most_outside = (frame.lines - frame.lines / MIN_OVERLAP) as i32;
    let last = canvas.lines as i32 - (frame.lines / MIN_OVERLAP) as i32;
    best(canvas, frame, &points, -most_outside..=last).map(|(at, _)| i64::from(at))
}

/// The points of the new frame that are not the same in the reference: what
/// is says nothing about a movement.
fn moved_points(reference: &View, cur: &View) -> Vec<Point> {
    points(cur, |line, x, luma| {
        luma.abs_diff(reference.luma(line, x)) > TOLERANCE
    })
}

/// A pixel of the new frame at an edge.
struct Point {
    line: usize,
    x: usize,
    luma: u8,
    /// Of the pixel on the line before. A letter's upright stroke is as dark a
    /// line further on; only its end tells the exact line.
    before: u8,
}

/// Those that are `wanted` (line, pixel, luma), in no order, so
/// that the first of them are as good as any.
fn points(cur: &View, wanted: impl Fn(usize, usize, u8) -> bool) -> Vec<Point> {
    let margin = cur.margin();
    let mut found = Vec::new();
    for line in cur.free.start.max(1)..cur.free.end {
        for x in (margin + line % STRIDE..cur.across - margin).step_by(STRIDE) {
            let luma = cur.luma(line, x);
            // A long rule is one thing, not hundreds, and is the same
            // anywhere on the page: only near where it starts.
            if luma.abs_diff(cur.luma(line - 1, x)) > EDGE
                && x >= WORD
                && luma.abs_diff(cur.luma(line, x - WORD)) > TOLERANCE
                && wanted(line, x, luma)
            {
                let before = cur.luma(line - 1, x);
                found.push(Point {
                    line,
                    x,
                    luma,
                    before,
                });
            }
        }
    }
    // A step that shares no factor with the length visits each once.
    let mut step = (found.len() as f64 * 0.618) as usize | 1;
    while gcd(step, found.len()) > 1 {
        step += 2;
    }
    let (mut at, count) = (0, found.len().min(POINTS));
    let order: Vec<usize> = (0..count)
        .map(|_| {
            at = (at + step) % found.len();
            at
        })
        .collect();
    order.into_iter().map(|i| Point { ..found[i] }).collect()
}

fn gcd(a: usize, b: usize) -> usize {
    if b == 0 { a } else { gcd(b, a % b) }
}

/// The one displacement at which the points are found, and their share.
fn displacement(reference: &View, cur: &View) -> Option<(i32, f32)> {
    let points = moved_points(reference, cur);
    if points.len() < MIN_POINTS {
        return None;
    }
    let reach = (reference.lines - reference.lines / MIN_OVERLAP) as i32;
    best(
        reference,
        cur,
        &points,
        (-reach..=reach).filter(|&d| d != 0),
    )
}

/// The one of `places` at which the points are found, and their share.
fn best(
    reference: &View,
    frame: &View,
    points: &[Point],
    places: impl IntoIterator<Item = i32>,
) -> Option<(i32, f32)> {
    let found: Vec<(i32, f32)> = places
        .into_iter()
        .filter_map(|d| share(reference, points, d).map(|s| (d, s)))
        .collect();
    let &(d, best) = found
        .iter()
        .max_by(|a, b| a.1.total_cmp(&b.1).then(b.0.abs().cmp(&a.0.abs())))?;
    let rival = found
        .iter()
        .filter(|(other, _)| (other - d).abs() > SAME_PLACE)
        .map(|r| r.1)
        .fold(0.0, f32::max);
    let missing = 1.0 - best;
    let is_clean = missing <= CLEAN && 1.0 - rival >= 3.0 * missing + CLEAN_LEAD;
    // Of the lines that are looked at.
    let end = (frame.free.end as i32 + d).min(reference.free.end as i32);
    let overlap = end - (frame.free.start as i32 + d).max(reference.free.start as i32);
    let is_partly = best >= PARTLY
        && rival <= PARTLY_RIVAL * best
        && overlap >= (frame.lines / PARTLY_OVERLAP) as i32;
    (is_clean || is_partly).then_some((d, best))
}

/// The share of the points that are found at `d`, of those whose line the
/// reference has; `None` when these are too few, or few of them fit.
fn share(reference: &View, points: &[Point], d: i32) -> Option<f32> {
    let (mut held, mut found) = (0usize, 0usize);
    for (i, p) in points.iter().enumerate() {
        if i == FIRST_LOOK && (found as f32) < FIRST_SHARE * held as f32 {
            return None;
        }
        let line = p.line as i64 + i64::from(d);
        if line <= reference.free.start as i64 || line >= reference.free.end as i64 {
            continue;
        }
        held += 1;
        let line = line as usize;
        let is_there = reference.luma(line, p.x).abs_diff(p.luma) <= TOLERANCE
            && reference.luma(line - 1, p.x).abs_diff(p.before) <= TOLERANCE;
        found += usize::from(is_there);
    }
    let need = (MIN_POINTS / 2).max(points.len() / MIN_OVERLAP / 2);
    (held >= need).then_some(found as f32 / held as f32)
}

/// The lines at each end that are the same in both frames, pixel by pixel:
/// lines that are only alike would make a list a header.
fn bands(reference: &View, cur: &View) -> Bands {
    let margin = cur.margin();
    let same = |line: &usize| {
        (margin..cur.across - margin)
            .all(|x| cur.luma(*line, x).abs_diff(reference.luma(*line, x)) <= TOLERANCE)
    };
    let limit = cur.lines / BAND_DIVISOR;
    Bands {
        head: (0..limit).take_while(same).count(),
        tail: (0..cur.lines).rev().take(limit).take_while(same).count(),
    }
}
