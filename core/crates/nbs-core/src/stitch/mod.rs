//! Scrolling capture: stitching same-sized frames of a scrolling area into
//! one long image. `lines` describes each frame per line along an axis;
//! `estimate` finds the fixed bands of two frames and how far the content
//! between them moved; `edges` is asked when that cannot tell; `floating` keeps what hovers over the page
//! from repeating, and `restless` what hovers and plays; `Stitcher` keeps the growing image. Nothing here
//! guesses: a frame that cannot be placed with confidence changes nothing.

mod edges;
mod estimate;
mod floating;
mod lines;
mod restless;
#[cfg(test)]
mod test_page;

pub use estimate::{Bands, Motion, estimate};
pub use lines::{Axis, Lines};

use edges::{confirmed, estimate_by_edges, place_on};
use estimate::{Estimate, estimate_scored};
use floating::Floating;

/// The longest result along the axis; equals the stage's largest frame side.
pub const MAX_SCROLL_LENGTH: u32 = 16_384;

/// What a pushed frame did.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Push {
    /// The first frame: the result so far.
    First,
    /// The content did not move.
    NoMotion,
    /// New lines were added; the length grew by `added`.
    Appended { added: u32 },
    /// The content moved to lines already held.
    Revisited,
    /// Nothing to line the frame up on.
    Ambiguous,
    /// The frame does not line up with the last one placed.
    Lost,
    /// The result is at its longest; nothing more is added.
    Full,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StitchError {
    /// A side outside `1..=MAX_SCROLL_LENGTH`, or a longest length outside
    /// `max(width, height)..=MAX_SCROLL_LENGTH`.
    BadSize,
    /// A frame buffer that is not `width * height * 4` bytes.
    BadBuffer,
}

impl std::fmt::Display for StitchError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            StitchError::BadSize => "the frame size or longest length is out of range",
            StitchError::BadBuffer => "the frame buffer does not match the frame size",
        })
    }
}

impl std::error::Error for StitchError {}

/// An image: RGBA8, opaque, rows without padding.
#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Stitched {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

/// The axis and the direction of growth, fixed by the first movement.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Lock {
    axis: Axis,
    /// Growing towards the end (down, right) rather than the start.
    forward: bool,
}

/// Before the first movement the canvas holds the first frame's rows.
const UNLOCKED: Lock = Lock {
    axis: Axis::Vertical,
    forward: true,
};

/// Stitches same-sized frames into one image.
///
/// The canvas holds RGBA lines in the order of growth: rows, or columns for
/// a horizontal capture, reversed when the capture grows towards the start.
/// So a push only ever writes past the end, and `finish` puts the lines
/// back in reading order. Everything below speaks of lines "in growth
/// order": line 0 of a frame is the one furthest from the growing end.
///
/// The canvas is `content` lines of the scrolling content (with the
/// leading fixed band of the first frame at its start), followed by
/// `pending` lines: what the frame that reached furthest showed past the
/// content, which is its trailing fixed band (a footer, say) and, while
/// that band has grown since lines were last added, the content under it.
/// The next frame that reaches further writes over them from the end of
/// the content, so a footer appears once, at the end, even after scrolling
/// back. Memory: the canvas, the reference frame's lines and pixels, and the
/// same again to tell what floats.
pub struct Stitcher {
    width: u32,
    height: u32,
    max_length: usize,
    canvas: Vec<u8>,
    /// Pixels in one canvas line.
    line_px: usize,
    content: usize,
    pending: usize,
    lock: Option<Lock>,
    /// The content line shown by line 0 of the reference frame (the last
    /// frame placed); negative after scrolling back past the first frame.
    position: i64,
    /// The largest trailing fixed band of any frame placed. Lines are added
    /// only from in front of it.
    trailing: usize,
    full: bool,
    /// The reference frame described along each axis still in question.
    rows: Option<Lines>,
    columns: Option<Lines>,
    /// The reference frame as it was pushed.
    pixels: Vec<u8>,
    /// What hovers over the page; from the first movement on.
    floating: Option<Floating>,
    /// The content line shown by line 0 of the frame that reached furthest.
    furthest: usize,
}

impl Stitcher {
    /// A stitcher for BGRA frames of `width` × `height` whose result may
    /// grow to `max_length` along the axis. Sides run from 1 to
    /// `MAX_SCROLL_LENGTH`; `max_length` from the longer side to
    /// `MAX_SCROLL_LENGTH`.
    pub fn new(width: u32, height: u32, max_length: u32) -> Result<Stitcher, StitchError> {
        let sides = 1..=MAX_SCROLL_LENGTH;
        let lengths = width.max(height)..=MAX_SCROLL_LENGTH;
        if !sides.contains(&width) || !sides.contains(&height) || !lengths.contains(&max_length) {
            return Err(StitchError::BadSize);
        }
        Ok(Stitcher {
            width,
            height,
            max_length: max_length as usize,
            canvas: Vec::new(),
            line_px: width as usize,
            content: 0,
            pending: 0,
            lock: None,
            position: 0,
            trailing: 0,
            full: false,
            rows: None,
            columns: None,
            pixels: Vec::new(),
            floating: None,
            furthest: 0,
        })
    }

    /// Adds a BGRA frame. A buffer of the wrong length is an error and
    /// changes nothing.
    pub fn push(&mut self, bgra: &[u8]) -> Result<Push, StitchError> {
        if bgra.len() as u64 != u64::from(self.width) * u64::from(self.height) * 4 {
            return Err(StitchError::BadBuffer);
        }
        if self.canvas.is_empty() {
            self.canvas = vec![0; bgra.len()];
            copy_bgra(bgra, &mut self.canvas);
            self.content = self.height as usize;
            self.rows = Some(Lines::of(bgra, self.width, self.height, Axis::Vertical));
            self.columns = Some(Lines::of(bgra, self.width, self.height, Axis::Horizontal));
            self.pixels = bgra.to_vec();
            return Ok(Push::First);
        }
        if self.full {
            return Ok(Push::Full);
        }
        // Rows built alike leave the estimate in doubt even while the page
        // rests. The very same picture is no doubt, unless it is blank.
        if bgra == self.pixels && self.shows_something() {
            return Ok(Push::NoMotion);
        }
        Ok(match self.lock {
            Some(lock) => {
                let lines = Lines::of(bgra, self.width, self.height, lock.axis);
                let mut e = estimate_scored(self.reference(lock.axis), &lines, true);
                self.check(&mut e, bgra, lock.axis);
                if unsettled(&e) {
                    e = self.look_closer(bgra, lock.axis).unwrap_or(e);
                }
                match self.follow(bgra, e, lines) {
                    Push::Lost | Push::Ambiguous => self.find_again(bgra, lock, e),
                    placed => placed,
                }
            }
            None => self.push_unlocked(bgra),
        })
    }

    /// A frame that cannot be told from the last one placed, looked up in all
    /// that is held: after a scroll that was too fast, or when what covered
    /// the page has gone, going back anywhere takes the capture up again.
    fn find_again(&mut self, bgra: &[u8], lock: Lock, e: Estimate) -> Push {
        let doubt = match e.motion {
            Motion::Ambiguous => Push::Ambiguous,
            _ => Push::Lost,
        };
        let n = self.frame_lines(lock.axis);
        let leading = self.floating.as_ref().map_or(0, Floating::leading);
        let trailing = self.trailing;
        if leading + trailing >= n {
            return doubt;
        }
        let mut laid = vec![0; self.line_px * n * 4];
        self.lay_out(bgra, lock, 0..n, &mut laid);
        let held = &self.canvas[..self.content * self.line_px * 4];
        let Some(at) = place_on(held, &laid, self.line_px, leading..n - trailing) else {
            return doubt;
        };
        let by = (at - self.position) as i32;
        let (head, tail) = if lock.forward {
            (leading, trailing)
        } else {
            (trailing, leading)
        };
        let found = Estimate {
            bands: Bands { head, tail },
            motion: Motion::By(if lock.forward { by } else { -by }),
            score: 1.0,
            fallback: false,
        };
        let lines = Lines::of(bgra, self.width, self.height, lock.axis);
        self.follow(bgra, found, lines)
    }

    /// Until the first movement both axes are estimated. The one that
    /// finds a movement wins; if both do, the one found by the normal score
    /// rather than the fallback, then the higher score, and on a tie
    /// vertical. Two movements found only by the fallback lock nothing.
    /// The fallback is tried only when neither axis moved by the normal
    /// score, so it costs nothing on an ordinary first movement.
    fn push_unlocked(&mut self, bgra: &[u8]) -> Push {
        let rows = Lines::of(bgra, self.width, self.height, Axis::Vertical);
        let columns = Lines::of(bgra, self.width, self.height, Axis::Horizontal);
        let mut v = estimate_scored(self.reference(Axis::Vertical), &rows, false);
        let mut h = estimate_scored(self.reference(Axis::Horizontal), &columns, false);
        self.check(&mut v, bgra, Axis::Vertical);
        self.check(&mut h, bgra, Axis::Horizontal);
        let moved = |e: &Estimate| matches!(e.motion, Motion::By(_));
        if !moved(&v) && !moved(&h) {
            if unsettled(&v) {
                v = estimate_scored(self.reference(Axis::Vertical), &rows, true);
            }
            if unsettled(&h) {
                h = estimate_scored(self.reference(Axis::Horizontal), &columns, true);
            }
            self.check(&mut v, bgra, Axis::Vertical);
            self.check(&mut h, bgra, Axis::Horizontal);
        }
        if !moved(&v) && !moved(&h) {
            if unsettled(&v) {
                v = self.look_closer(bgra, Axis::Vertical).unwrap_or(v);
            }
            if unsettled(&h) && !moved(&v) {
                h = self.look_closer(bgra, Axis::Horizontal).unwrap_or(h);
            }
        }
        let horizontal = match (moved(&v), moved(&h)) {
            (true, true) => match (v.fallback, h.fallback) {
                (true, true) => return Push::Ambiguous,
                (false, true) => false,
                (true, false) => true,
                (false, false) => h.score > v.score,
            },
            (true, false) => false,
            (false, true) => true,
            (false, false) => {
                return match (v.motion, h.motion) {
                    (Motion::None, Motion::None) => Push::NoMotion,
                    (Motion::Ambiguous, _) | (_, Motion::Ambiguous) => Push::Ambiguous,
                    (Motion::NoMatch, _) | (_, Motion::NoMatch) => Push::Lost,
                    _ => Push::NoMotion,
                };
            }
        };
        let (axis, e, lines) = if horizontal {
            (Axis::Horizontal, h, columns)
        } else {
            (Axis::Vertical, v, rows)
        };
        let Motion::By(d) = e.motion else {
            unreachable!("the chosen axis moved")
        };
        self.lock_to(
            Lock {
                axis,
                forward: d > 0,
            },
            e.bands,
        );
        self.follow(bgra, e, lines)
    }

    /// Whether the reference has lines to go by.
    fn shows_something(&self) -> bool {
        [&self.rows, &self.columns]
            .into_iter()
            .flatten()
            .any(|lines| lines.informative_in(0..lines.len()) >= estimate::MIN_INFORMATIVE)
    }

    fn reference(&self, axis: Axis) -> &Lines {
        let lines = match axis {
            Axis::Vertical => self.rows.as_ref(),
            Axis::Horizontal => self.columns.as_ref(),
        };
        lines.expect("a reference frame along the axis")
    }

    /// Puts a movement right to the line, or leaves it in doubt if the pixels
    /// do not allow it.
    fn check(&self, e: &mut Estimate, bgra: &[u8], axis: Axis) {
        let (w, h) = (self.width as usize, self.height as usize);
        if let Motion::By(d) = e.motion {
            let exact = confirmed(d, &self.pixels, bgra, w, h, axis);
            e.motion = exact.map_or(Motion::Ambiguous, Motion::By);
        }
    }

    /// When the lines cannot tell: first by the pixels at the edges of what is
    /// drawn, then by the part of each line that changed. `Some` only for a
    /// movement.
    fn look_closer(&self, bgra: &[u8], axis: Axis) -> Option<Estimate> {
        let (w, h) = (self.width as usize, self.height as usize);
        estimate_by_edges(&self.pixels, bgra, w, h, axis)
            .or_else(|| self.where_it_changed(bgra, axis))
    }

    /// A second look when whole lines cannot tell: only at the part of each
    /// line that differs from the reference. A page's wide empty margins are
    /// the same wherever it is, and with most of a line empty, paragraphs
    /// that are built alike cannot be told apart. `Some` only for a movement.
    fn where_it_changed(&self, bgra: &[u8], axis: Axis) -> Option<Estimate> {
        let (w, h) = (self.width as usize, self.height as usize);
        let across = changed_across(&self.pixels, bgra, w, axis)?;
        let size = if axis == Axis::Vertical { w } else { h };
        // All of it is what has been looked at. A small part is a spinner or
        // a video, which says nothing about the page.
        if across.len() == size || across.len() < size / 4 {
            return None;
        }
        let part = |frame: &[u8]| {
            let (frame, width, height) = cut(frame, w, h, &across, axis);
            Lines::of(&frame, width, height, axis)
        };
        let mut e = estimate_scored(&part(&self.pixels), &part(bgra), true);
        self.check(&mut e, bgra, axis);
        matches!(e.motion, Motion::By(_)).then_some(e)
    }

    /// Fixes the axis and direction, and lays the first frame out along
    /// them, its trailing fixed band pending.
    fn lock_to(&mut self, lock: Lock, bands: Bands) {
        let (w, h) = (self.width as usize, self.height as usize);
        match (lock.axis, lock.forward) {
            (Axis::Vertical, true) => {}
            (Axis::Vertical, false) => reverse_lines(&mut self.canvas, w),
            (Axis::Horizontal, forward) => {
                let mut columns = vec![0; self.canvas.len()];
                for x in 0..w {
                    let line = if forward { x } else { w - 1 - x };
                    for y in 0..h {
                        let (from, to) = ((y * w + x) * 4, (line * h + y) * 4);
                        columns[to..to + 4].copy_from_slice(&self.canvas[from..from + 4]);
                    }
                }
                self.canvas = columns;
                self.line_px = h;
            }
        }
        match lock.axis {
            Axis::Vertical => self.columns = None,
            Axis::Horizontal => self.rows = None,
        }
        let n = self.frame_lines(lock.axis);
        let trailing = if lock.forward { bands.tail } else { bands.head };
        self.content = n - trailing;
        self.pending = trailing;
        self.trailing = trailing;
        self.position = 0;
        self.floating = Some(Floating::new(&self.canvas, self.line_px));
        self.lock = Some(lock);
    }

    fn frame_lines(&self, axis: Axis) -> usize {
        match axis {
            Axis::Vertical => self.height as usize,
            Axis::Horizontal => self.width as usize,
        }
    }

    /// Acts on an estimate along the locked axis.
    fn follow(&mut self, bgra: &[u8], e: Estimate, lines: Lines) -> Push {
        let d = match e.motion {
            Motion::None | Motion::By(0) => return Push::NoMotion,
            Motion::Ambiguous => return Push::Ambiguous,
            Motion::NoMatch => return Push::Lost,
            Motion::By(d) => d,
        };
        let lock = self.lock.expect("locked before following");
        let n = self.frame_lines(lock.axis);
        let (leading, trailing_now) = if lock.forward {
            (e.bands.head, e.bands.tail)
        } else {
            (e.bands.tail, e.bands.head)
        };
        let position = self.position + i64::from(if lock.forward { d } else { -d });
        let trailing = self.trailing.max(trailing_now);
        // Where the frame ends, in content lines.
        let end = position + n as i64;
        let before = self.content + self.pending;
        // The first line not yet held. Under the frame's leading band, the
        // lines in between were never seen moving: nothing is added rather
        // than guessed.
        let first_new = self.content as i64 - position;
        if end > before as i64 && first_new < leading as i64 {
            return Push::Lost;
        }
        let mut laid = vec![0; self.line_px * n * 4];
        self.lay_out(bgra, lock, 0..n, &mut laid);
        if let Some(floating) = &mut self.floating {
            let bands = (leading, trailing_now);
            floating.follow(
                laid,
                position,
                d.unsigned_abs(),
                bands,
                &mut self.canvas,
                self.content,
            );
        }
        if end <= before as i64 {
            self.accept(bgra, lock.axis, position, trailing, lines);
            return Push::Revisited;
        }
        // The frame reaches past the result: its lines from the end of the
        // content on are written there. Those in front of its trailing band
        // become content; the rest are pending, until a frame that reaches
        // further writes over them.
        self.furthest = position.max(0) as usize;
        let first_new = first_new as usize;
        let content_end = (end as usize - trailing).max(self.content);
        if end > self.max_length as i64 {
            // The frame's lines up to the cap, as if the result were cropped
            // there: no seam, and a footer that does not fit is cut off.
            let room = self.max_length - self.content;
            self.write(bgra, lock, first_new..first_new + room, self.content);
            self.content = content_end.min(self.max_length);
            self.pending = self.max_length - self.content;
            self.full = true;
            return Push::Full;
        }
        self.write(bgra, lock, first_new..n, self.content);
        self.content = content_end;
        self.pending = end as usize - content_end;
        self.accept(bgra, lock.axis, position, trailing, lines);
        Push::Appended {
            added: (end as usize - before) as u32,
        }
    }

    /// Makes the frame the reference.
    fn accept(&mut self, bgra: &[u8], axis: Axis, position: i64, trailing: usize, lines: Lines) {
        self.pixels.clear();
        self.pixels.extend_from_slice(bgra);
        self.position = position;
        self.trailing = trailing;
        match axis {
            Axis::Vertical => self.rows = Some(lines),
            Axis::Horizontal => self.columns = Some(lines),
        }
    }

    /// Writes the frame's lines `from` (in growth order) to the canvas from
    /// line `at`, which leaves the canvas exactly `at + from.len()` lines.
    fn write(&mut self, bgra: &[u8], lock: Lock, from: std::ops::Range<usize>, at: usize) {
        let line_bytes = self.line_px * 4;
        let end = (at + from.len()) * line_bytes;
        if end > self.canvas.capacity() {
            // Grow in chunks, never past the longest result.
            let most = self.max_length * line_bytes;
            let grown = (self.canvas.capacity() * 2).max(end).min(most);
            self.canvas.reserve_exact(grown - self.canvas.len());
        }
        self.canvas.resize(end, 0);
        let mut canvas = std::mem::take(&mut self.canvas);
        self.lay_out(bgra, lock, from.clone(), &mut canvas[at * line_bytes..]);
        self.canvas = canvas;
        if let Some(floating) = &mut self.floating {
            floating.wrote(from, at);
        }
    }

    /// The frame's lines `from` (in growth order) as RGBA canvas lines.
    fn lay_out(&self, bgra: &[u8], lock: Lock, from: std::ops::Range<usize>, out: &mut [u8]) {
        let w = self.width as usize;
        let n = self.frame_lines(lock.axis);
        for (line, to) in from.zip(out.chunks_exact_mut(self.line_px * 4)) {
            let natural = if lock.forward { line } else { n - 1 - line };
            match lock.axis {
                Axis::Vertical => copy_bgra(&bgra[natural * w * 4..(natural + 1) * w * 4], to),
                Axis::Horizontal => {
                    for (y, px) in to.as_chunks_mut::<4>().0.iter_mut().enumerate() {
                        let i = (y * w + natural) * 4;
                        *px = [bgra[i + 2], bgra[i + 1], bgra[i], 255];
                    }
                }
            }
        }
    }

    /// The axis of the capture, decided by the first movement.
    pub fn axis(&self) -> Option<Axis> {
        self.lock.map(|l| l.axis)
    }

    /// The result's length along the axis (its height before the first
    /// movement), as `finish` would return it.
    pub fn length(&self) -> u32 {
        if self.canvas.is_empty() {
            return self.height;
        }
        (self.content + self.pending) as u32
    }

    /// The result's width and height.
    fn size(&self, lines: usize) -> (usize, usize) {
        match self.lock.unwrap_or(UNLOCKED).axis {
            Axis::Vertical => (self.line_px, lines),
            Axis::Horizontal => (lines, self.line_px),
        }
    }

    /// The result so far, downscaled so its longest side is at most
    /// `max_side`; unchanged when it already fits. Each output pixel is the
    /// mean of 16 pixels of the box it covers, at 1/8, 3/8, 5/8 and 7/8 of
    /// the box along each side, so the cost depends on `max_side`, not on
    /// the length. Allocates only the downscaled image. Empty when no frame
    /// was pushed.
    pub fn preview(&self, max_side: u32) -> Stitched {
        if self.canvas.is_empty() {
            return Stitched {
                width: 0,
                height: 0,
                rgba: Vec::new(),
            };
        }
        let lock = self.lock.unwrap_or(UNLOCKED);
        let lines = self.content + self.pending;
        let (w, h) = self.size(lines);
        let (longest, most) = (w.max(h), max_side.max(1) as usize);
        let (ow, oh) = if longest <= most {
            (w, h)
        } else {
            (
                ((w * most + longest / 2) / longest).max(1),
                ((h * most + longest / 2) / longest).max(1),
            )
        };
        // Output pixels along the canvas lines and across them.
        let (along, across) = match lock.axis {
            Axis::Vertical => (oh, ow),
            Axis::Horizontal => (ow, oh),
        };
        let cross = self.line_px;
        let mut rgba = vec![0u8; ow * oh * 4];
        for a in 0..along {
            // The lines sampled for this output line, in reading order,
            // then on the canvas.
            let picked = eighths(a * lines / along, (a + 1) * lines / along)
                .map(|line| if lock.forward { line } else { lines - 1 - line });
            for o in 0..across {
                let mut sum = [0u32; 4];
                for line in picked {
                    for p in eighths(o * cross / across, (o + 1) * cross / across) {
                        let px = &self.canvas[(line * cross + p) * 4..][..4];
                        for c in 0..4 {
                            sum[c] += u32::from(px[c]);
                        }
                    }
                }
                let i = match lock.axis {
                    Axis::Vertical => a * ow + o,
                    Axis::Horizontal => o * ow + a,
                };
                for c in 0..4 {
                    rgba[i * 4 + c] = ((sum[c] + 8) / 16) as u8;
                }
            }
        }
        Stitched {
            width: ow as u32,
            height: oh as u32,
            rgba,
        }
    }

    /// The result. Empty when no frame was pushed.
    pub fn finish(self) -> Stitched {
        if self.canvas.is_empty() {
            return Stitched {
                width: 0,
                height: 0,
                rgba: Vec::new(),
            };
        }
        let lock = self.lock.unwrap_or(UNLOCKED);
        let lines = self.content + self.pending;
        let (w, h) = self.size(lines);
        let cross = self.line_px;
        let mut canvas = self.canvas;
        canvas.truncate(lines * cross * 4);
        if let Some(floating) = &self.floating {
            floating.draw_once(&mut canvas, self.furthest);
        }
        let rgba = match lock.axis {
            Axis::Vertical => {
                if !lock.forward {
                    reverse_lines(&mut canvas, cross);
                }
                canvas
            }
            Axis::Horizontal => {
                let mut out = vec![0u8; canvas.len()];
                for line in 0..lines {
                    let x = if lock.forward { line } else { lines - 1 - line };
                    for y in 0..cross {
                        let (from, to) = ((line * cross + y) * 4, (y * w + x) * 4);
                        out[to..to + 4].copy_from_slice(&canvas[from..from + 4]);
                    }
                }
                out
            }
        };
        Stitched {
            width: w as u32,
            height: h as u32,
            rgba,
        }
    }
}

fn unsettled(e: &Estimate) -> bool {
    matches!(e.motion, Motion::NoMatch | Motion::Ambiguous)
}

/// The columns (for a vertical scroll) or rows (for a horizontal one) in
/// which two frames `w` pixels wide differ, from the first to the last.
fn changed_across(a: &[u8], b: &[u8], w: usize, axis: Axis) -> Option<std::ops::Range<usize>> {
    let (mut first, mut end) = (usize::MAX, 0);
    for (y, (a, b)) in a.chunks_exact(w * 4).zip(b.chunks_exact(w * 4)).enumerate() {
        if a == b {
            continue;
        }
        let differs = |x: &usize| a[x * 4..x * 4 + 3] != b[x * 4..x * 4 + 3];
        match axis {
            Axis::Vertical => {
                if let Some(x) = (0..w).find(differs) {
                    first = first.min(x);
                    end = end.max((0..w).rfind(differs).unwrap_or(x) + 1);
                }
            }
            Axis::Horizontal => {
                if (0..w).any(|x| differs(&x)) {
                    first = first.min(y);
                    end = y + 1;
                }
            }
        }
    }
    (first < end).then_some(first..end)
}

/// The part of a `w` x `h` frame within `across`, with its new size.
fn cut(
    frame: &[u8],
    w: usize,
    h: usize,
    across: &std::ops::Range<usize>,
    axis: Axis,
) -> (Vec<u8>, u32, u32) {
    match axis {
        Axis::Vertical => {
            let part = frame
                .chunks_exact(w * 4)
                .flat_map(|row| &row[across.start * 4..across.end * 4])
                .copied()
                .collect();
            (part, across.len() as u32, h as u32)
        }
        Axis::Horizontal => {
            let part = frame[across.start * w * 4..across.end * w * 4].to_vec();
            (part, w as u32, across.len() as u32)
        }
    }
}

/// BGRA to opaque RGBA.
fn copy_bgra(from: &[u8], to: &mut [u8]) {
    for (t, f) in to
        .as_chunks_mut::<4>()
        .0
        .iter_mut()
        .zip(from.as_chunks::<4>().0)
    {
        *t = [f[2], f[1], f[0], 255];
    }
}

/// The positions 1/8, 3/8, 5/8 and 7/8 of the way through `start..end`,
/// which holds at least one.
fn eighths(start: usize, end: usize) -> [usize; 4] {
    let len = end - start;
    [1, 3, 5, 7].map(|k| start + k * len / 8)
}

/// Reverses the order of lines of `px` pixels, in place.
fn reverse_lines(buf: &mut [u8], px: usize) {
    let line = px * 4;
    let n = buf.len() / line;
    for i in 0..n / 2 {
        let (front, back) = buf.split_at_mut((n - 1 - i) * line);
        front[i * line..(i + 1) * line].swap_with_slice(&mut back[..line]);
    }
}

#[cfg(test)]
mod tests {
    use super::test_page::*;
    use super::*;

    const W: u32 = 800;
    const H: u32 = 600;

    fn stitcher(w: u32, h: u32) -> Stitcher {
        Stitcher::new(w, h, MAX_SCROLL_LENGTH).unwrap()
    }

    /// Positions from `start`, `steps` apart, while a frame of `size` still
    /// fits before `end`.
    fn positions(start: u32, steps: &[u32], size: u32, end: u32) -> Vec<u32> {
        let mut at = vec![start];
        for step in steps {
            let next = at.last().unwrap() + step;
            if next + size > end {
                break;
            }
            at.push(next);
        }
        at
    }

    /// Steps between 37 and 211 lines.
    fn steps(seed: u64) -> Vec<u32> {
        let mut rng = Rng::new(seed);
        (0..40).map(|_| rng.range(37, 212)).collect()
    }

    /// Frames of `W` × `H` at each `y`.
    fn push_rows(s: &mut Stitcher, page: &Page, ys: &[u32]) -> Vec<Push> {
        ys.iter()
            .map(|&y| s.push(&crop(page, 0, y, W, H)).unwrap())
            .collect()
    }

    /// `First`, then `Appended` by each step.
    fn appended(ys: &[u32]) -> Vec<Push> {
        let mut out = vec![Push::First];
        out.extend(ys.windows(2).map(|w| Push::Appended {
            added: w[0].abs_diff(w[1]),
        }));
        out
    }

    /// `frame` with a 60-line header and a 40-line footer drawn over it.
    fn with_bars(mut frame: Vec<u8>) -> Vec<u8> {
        paste_rows(&mut frame, W, 0, &bar(W, 60, 21));
        paste_rows(&mut frame, W, H - 40, &bar(W, 40, 22));
        frame
    }

    /// Rows `y0..y1` of a `w`-wide RGBA image.
    fn rows(rgba: &[u8], w: u32, y0: u32, y1: u32) -> &[u8] {
        &rgba[(y0 * w * 4) as usize..(y1 * w * 4) as usize]
    }

    /// A web page as most are: a header that stays, and one narrow column of
    /// paragraphs, all built alike, between wide white margins.
    fn web_page(w: u32, h: u32, column: u32, pitch: u32) -> Page {
        let mut page = Page::filled(w, h, [255, 255, 255]);
        let left = (w - column) / 2;
        let mut rng = Rng::new(7);
        for paragraph in 0..h / pitch {
            let top = paragraph * pitch + 70;
            for (line, height, width) in
                [(0, 16, column / 3), (34, 10, column), (50, 10, column / 3)]
            {
                let mut x = 0;
                while x < width {
                    let word = rng.range(20, 60);
                    page.fill(
                        left + x,
                        top + line,
                        left + (x + word).min(width),
                        top + line + height,
                        [20, 20, 20],
                    );
                    x += word + 8;
                }
            }
        }
        page
    }

    #[test]
    fn a_narrow_column_between_wide_margins_is_stitched() {
        let (w, h) = (1100, 760);
        let page = web_page(w, 2000, 400, 92);
        for step in [6, 40, 90] {
            let ys = [0, 1, 2, 3, 4, 5].map(|i| i * step);
            let mut s = stitcher(w, h);
            let out: Vec<Push> = ys
                .iter()
                .map(|&y| {
                    let mut frame = crop(&page, 0, y, w, h);
                    paste_rows(&mut frame, w, 0, &bar(w, 56, 21));
                    s.push(&frame).unwrap()
                })
                .collect();
            assert_eq!(out, appended(&ys), "steps of {step}");
        }
    }

    /// A page of all sorts, `column` wide, between white margins.
    fn varied_page(w: u32, h: u32, column: u32) -> Page {
        let (inner, mut outer) = (page(column, h, 5), Page::filled(w, h, [255; 3]));
        let left = (w - column) / 2;
        for y in 0..h {
            for x in 0..column {
                let i = ((y * column + x) * 4) as usize;
                let inner = &inner.bgra[i..i + 3];
                outer.set(left + x, y, [inner[2], inner[1], inner[0]]);
            }
        }
        outer
    }

    /// A round button of `color` with a white sign on it, its box at `x`, `y`.
    fn round_button(frame: &mut [u8], w: u32, x: u32, y: u32, color: [u8; 3]) {
        for (dy, dx) in (0..56i32).flat_map(|dy| (0..56i32).map(move |dx| (dy, dx))) {
            if (dy - 28).pow(2) + (dx - 28).pow(2) <= 27 * 27 {
                let sign = (22..34).contains(&dy) && (22..34).contains(&dx);
                let at = (((y as i32 + dy) as u32 * w + (x as i32 + dx) as u32) * 4) as usize;
                frame[at..at + 3].copy_from_slice(&if sign { [255; 3] } else { color });
            }
        }
    }

    const BLUE: [u8; 3] = [246, 130, 59];

    /// Scrolls a web page with a dark part, a button in the margin at `corner`
    /// and one over the text at `middle`, and checks each is there once.
    fn check_floating(ys: &[u32], from: usize, turned: bool) {
        let (w, h) = (1100, 760);
        let last = *ys.iter().max().unwrap();
        let mut page = varied_page(w, last + h, 600);
        page.fill(0, 900, w, 1000, [30, 60, 40]);
        let mut s = if turned {
            stitcher(h, w)
        } else {
            stitcher(w, h)
        };
        for (i, &y) in ys.iter().enumerate() {
            let mut frame = crop(&page, 0, y, w, h);
            if i >= from {
                round_button(&mut frame, w, 1000, 640, BLUE);
                round_button(&mut frame, w, 500, 600, BLUE);
            }
            let frame = if turned {
                transpose(&frame, w, h)
            } else {
                frame
            };
            let push = s.push(&frame).unwrap();
            assert!(
                !matches!(push, Push::Lost | Push::Ambiguous),
                "frame {i}: {push:?}"
            );
        }
        let mut want = crop(&page, 0, 0, w, last + h);
        round_button(&mut want, w, 1000, last + 640, BLUE);
        round_button(&mut want, w, 500, last + 600, BLUE);
        let want = if turned {
            transpose(&want, w, last + h)
        } else {
            want
        };
        let (got, want) = (s.finish(), to_rgba(&want));
        assert_eq!(got.rgba.len(), want.len());
        let wrong = got
            .rgba
            .chunks(4)
            .zip(want.chunks(4))
            .filter(|(a, b)| a != b)
            .count();
        assert_eq!(wrong, 0, "pixels differ");
    }

    fn every(step: u32, count: u32) -> Vec<u32> {
        (0..count).map(|i| i * step).collect()
    }

    /// A list as many are: every row as high as the next, an icon, a name, a
    /// line of text and a date, on a page with a plain strip above.
    fn list_page(w: u32, rows: u32, pitch: u32) -> Page {
        let mut page = Page::filled(w, 180 + rows * pitch, [255, 255, 255]);
        page.fill(40, 90, w - 40, 180, [250, 248, 246]);
        let mut rng = Rng::new(31);
        let mut word = |page: &mut Page, x: u32, y: u32, width: u32| {
            // Letters: upright strokes, some with a bar.
            let mut at = x;
            while at < x + width {
                let tall = rng.range(7, 15);
                page.fill(at, y + 14 - tall, at + 2, y + 14, [40, 35, 31]);
                if rng.range(0, 2) == 0 {
                    let bar = y + 14 - rng.range(1, tall);
                    page.fill(at, bar, at + 6, bar + 2, [40, 35, 31]);
                }
                at += rng.range(6, 11);
            }
        };
        word(&mut page, 120, 126, 300);
        for row in 0..rows {
            let y = 180 + row * pitch;
            page.fill(40, y, w - 40, y + 1, [224, 217, 209]);
            page.fill(60, y + 14, 74, y + 26, [161, 152, 145]);
            word(&mut page, 90, y + 12, 120);
            word(&mut page, 330, y + 12, 280);
            word(&mut page, w - 160, y + 12, 90);
        }
        page
    }

    #[test]
    fn a_list_of_rows_built_alike_is_stitched() {
        let (w, h) = (1100, 700);
        let page = list_page(w, 45, 40);
        for step in [3, 27, 40, 80, 233] {
            let mut s = stitcher(w, h);
            let ys: Vec<u32> = (0..60)
                .map(|i| i * step)
                .take_while(|y| y + h <= 1980)
                .collect();
            for &y in &ys {
                let frame = crop(&page, 0, y, w, h);
                let push = s.push(&frame).unwrap();
                assert!(
                    !matches!(push, Push::Lost | Push::Ambiguous),
                    "step {step} at {y}: {push:?}"
                );
                // It rests.
                assert_eq!(s.push(&frame), Ok(Push::NoMotion));
            }
            let want = to_rgba(&crop(&page, 0, 0, w, ys.last().unwrap() + h));
            assert!(s.finish().rgba == want, "step {step}");
        }
    }

    /// A flick that went pages too far: whatever is seen there is not placed,
    /// and going back anywhere, not only to where it was, takes it up again.
    #[test]
    fn after_a_flick_too_far_any_place_seen_before_goes_on() {
        let (w, h) = (1100, 700);
        let page = list_page(w, 90, 40);
        let shown = |y: u32| crop(&page, 0, y, w, h);
        for back in [30, 260, 870] {
            let mut s = stitcher(w, h);
            for y in (0..=900).step_by(150) {
                s.push(&shown(y)).unwrap();
            }
            for y in (1700..3000).step_by(130) {
                let push = s.push(&shown(y)).unwrap();
                assert!(
                    matches!(push, Push::Lost | Push::Ambiguous),
                    "at {y}: {push:?}"
                );
            }
            assert_eq!(s.push(&shown(back)), Ok(Push::Revisited), "back at {back}");
            for y in (back..3000).step_by(210) {
                s.push(&shown(y)).unwrap();
            }
            let want = to_rgba(&shown(0));
            let whole = s.finish();
            assert!(whole.height > 3400, "{}", whole.height);
            assert!(whole.rgba == to_rgba(&crop(&page, 0, 0, w, whole.height)));
            assert!(whole.rgba.starts_with(&want));
        }
    }

    /// A header that is only there further down goes on the way back up, and
    /// all of the first page is on the screen again at the end.
    #[test]
    fn going_back_to_the_top_changes_nothing() {
        let (w, h) = (1100, 700);
        let page = list_page(w, 60, 40);
        let shown = |y: u32| {
            let mut frame = crop(&page, 0, y, w, h);
            if y > 500 {
                paste_rows(&mut frame, w, 0, &bar(w, 60, 21));
            }
            frame
        };
        for step in [40, 74, 160] {
            let mut s = stitcher(w, h);
            let down: Vec<u32> = (0..=1840).step_by(step).collect();
            for y in down.iter().chain(down.iter().rev()) {
                let push = s.push(&shown(*y)).unwrap();
                assert_eq!(s.position, i64::from(*y), "step {step}: {push:?}");
                assert!(
                    !matches!(push, Push::Lost | Push::Ambiguous),
                    "step {step} at {y}: {push:?}"
                );
            }
            let want = to_rgba(&crop(&page, 0, 0, w, down.last().unwrap() + h));
            assert!(s.finish().rgba == want, "step {step}");
        }
    }

    /// A plain strip looks the same while it passes by, and is no button.
    #[test]
    fn a_plain_strip_leaves_no_copy_after_scrolling_back() {
        let (w, h) = (1100, 760);
        let mut page = varied_page(w, 1400, 600);
        page.fill(40, 420, w - 40, 516, [250, 240, 228]);
        for back in [4, 12, 21] {
            let mut s = stitcher(w, h);
            let ys = every(20, 13)
                .into_iter()
                .chain((1..=10).map(|i| 240 - i * back));
            for y in ys {
                s.push(&crop(&page, 0, y, w, h)).unwrap();
            }
            let want = to_rgba(&crop(&page, 0, 0, w, 240 + h));
            assert!(s.finish().rgba == want, "back by {back}");
        }
    }

    #[test]
    fn a_floating_button_is_there_once() {
        for step in [23, 90, 210] {
            check_floating(&every(step, 1300 / step), 0, false);
        }
    }

    #[test]
    fn a_floating_button_is_there_once_sideways() {
        check_floating(&every(90, 14), 0, true);
    }

    #[test]
    fn a_floating_button_that_comes_later_is_there_once() {
        check_floating(&every(70, 18), 5, false);
    }

    #[test]
    fn a_floating_button_is_there_once_after_scrolling_back() {
        let mut ys = every(90, 10);
        ys.extend([720, 600, 480, 700, 850, 1000, 1100]);
        check_floating(&ys, 0, false);
    }

    /// The picture of a video call: another one in every frame.
    fn call(frame: &mut [u8], w: u32, x: u32, y: u32, n: usize) {
        let mut rng = Rng::new(n as u64 + 900);
        for (down, across) in (0..32).flat_map(|down| (0..20).map(move |across| (down, across))) {
            let shade = rng.byte();
            for (dy, dx) in (0..10).flat_map(|dy| (0..10).map(move |dx| (dy, dx))) {
                let at = (((y + down * 10 + dy) * w + x + across * 10 + dx) * 4) as usize;
                frame[at..at + 3].fill(shade);
            }
        }
    }

    /// The pixels that are not the page's, and the box round them.
    fn off_the_page(got: &Stitched, page: &Page) -> (usize, [u32; 4]) {
        let want = to_rgba(&crop(page, 0, 0, got.width, got.height));
        let (mut count, mut round) = (0, [u32::MAX, u32::MAX, 0, 0]);
        for (i, (a, b)) in got.rgba.chunks(4).zip(want.chunks(4)).enumerate() {
            if a != b {
                let (x, y) = (i as u32 % got.width, i as u32 / got.width);
                count += 1;
                round = [
                    round[0].min(x),
                    round[1].min(y),
                    round[2].max(x + 1),
                    round[3].max(y + 1),
                ];
            }
        }
        (count, round)
    }

    #[test]
    fn a_video_call_over_the_page_is_not_repeated() {
        let (w, h) = (1100, 760);
        let there_and_back = [
            every(40, 20),
            (1..12).map(|i| 760 - i * 40).collect(),
            (0..30).map(|i| 320 + i * 45).collect(),
        ]
        .concat();
        for ys in [every(30, 40), every(90, 14), there_and_back] {
            let last = *ys.last().unwrap();
            let page = varied_page(w, last + h, 1000);
            let mut s = stitcher(w, h);
            for (n, &y) in ys.iter().enumerate() {
                let mut frame = crop(&page, 0, y, w, h);
                call(&mut frame, w, 860, 300, n);
                let push = s.push(&frame).unwrap();
                assert!(
                    !matches!(push, Push::Lost | Push::Ambiguous),
                    "{n}: {push:?}"
                );
            }
            let got = s.finish();
            assert_eq!(got.height, last + h);
            let (count, round) = off_the_page(&got, &page);
            // Once at the most, where it was in the last frame.
            assert!(count <= 200 * 320, "{count} pixels in {round:?}");
            assert!(count == 0 || round[1] >= last + 300 - 16, "{round:?}");
        }
    }

    /// Dragged to another corner halfway.
    #[test]
    fn a_video_call_that_is_moved_is_not_repeated() {
        let (w, h) = (1100, 760);
        let page = varied_page(w, 2400, 1000);
        let mut s = stitcher(w, h);
        for (n, y) in every(40, 42).into_iter().enumerate() {
            let mut frame = crop(&page, 0, y, w, h);
            let at = if n < 20 { (860, 120) } else { (100, 380) };
            call(&mut frame, w, at.0, at.1, n);
            s.push(&frame).unwrap();
        }
        let (count, round) = off_the_page(&s.finish(), &page);
        assert!(count <= 200 * 320, "{count} pixels in {round:?}");
        assert!(count == 0 || round[1] >= 1640 + 380 - 16, "{round:?}");
    }

    /// A film that is part of the page and plays while it passes by.
    #[test]
    fn a_film_in_the_page_harms_nothing_beside_it() {
        let (w, h) = (1100, 760);
        let page = varied_page(w, 2400, 1000);
        let mut s = stitcher(w, h);
        for (n, y) in every(40, 42).into_iter().enumerate() {
            let mut whole = Page {
                w,
                h: 2400,
                bgra: page.bgra.clone(),
            };
            call(&mut whole.bgra, w, 400, 900, n);
            s.push(&crop(&whole, 0, y, w, h)).unwrap();
        }
        let (_, round) = off_the_page(&s.finish(), &page);
        assert_eq!(round, [400, 900, 600, 1220]);
    }

    /// In the first half of the frame it belongs to the start.
    #[test]
    fn a_floating_button_near_the_start_stays_there() {
        let (w, h) = (1100, 760);
        let page = varied_page(w, 1660, 600);
        let mut s = stitcher(w, h);
        for y in every(90, 11) {
            let mut frame = crop(&page, 0, y, w, h);
            round_button(&mut frame, w, 1000, 150, BLUE);
            s.push(&frame).unwrap();
        }
        let mut want = crop(&page, 0, 0, w, 1660);
        round_button(&mut want, w, 1000, 150, BLUE);
        assert!(s.finish().rgba == to_rgba(&want));
    }

    #[test]
    fn stitches_a_page_exactly() {
        let p = page(W, 3000, 1);
        let ys = positions(0, &steps(1), H, 3000);
        let mut s = stitcher(W, H);
        assert_eq!(push_rows(&mut s, &p, &ys), appended(&ys));
        let last = *ys.last().unwrap();
        assert!(last > 2000, "the steps cover most of the page");
        assert_eq!(s.axis(), Some(Axis::Vertical));
        assert_eq!(s.length(), last + H);
        let out = s.finish();
        assert_eq!((out.width, out.height), (W, last + H));
        assert!(out.rgba == expected(&p, 0, 0, W, last + H));
    }

    #[test]
    fn first_frame_alone_is_the_result() {
        let p = page(W, 3000, 2);
        let mut s = stitcher(W, H);
        assert_eq!(s.push(&crop(&p, 0, 300, W, H)), Ok(Push::First));
        assert_eq!(s.axis(), None);
        assert_eq!(s.length(), H);
        let out = s.finish();
        assert_eq!((out.width, out.height), (W, H));
        assert!(out.rgba == expected(&p, 0, 300, W, H));
    }

    #[test]
    fn zero_motion_adds_nothing() {
        let p = page(W, 3000, 3);
        let mut s = stitcher(W, H);
        let outcomes = push_rows(&mut s, &p, &[500; 5]);
        assert_eq!(
            outcomes,
            [
                Push::First,
                Push::NoMotion,
                Push::NoMotion,
                Push::NoMotion,
                Push::NoMotion
            ]
        );
        assert_eq!(s.length(), H);
        assert_eq!(s.axis(), None);
    }

    #[test]
    fn header_and_footer_appear_once() {
        let p = page(W, 3000, 4);
        let ys = positions(0, &steps(4), H, 3000);
        let mut s = stitcher(W, H);
        let outcomes: Vec<Push> = ys
            .iter()
            .map(|&y| s.push(&with_bars(crop(&p, 0, y, W, H))).unwrap())
            .collect();
        assert_eq!(outcomes, appended(&ys));
        let last = *ys.last().unwrap();
        let span = last + 500;
        let out = s.finish();
        assert_eq!(out.height, 60 + span + 40);
        let bars = to_rgba(&with_bars(crop(&p, 0, 0, W, H)));
        assert!(rows(&out.rgba, W, 0, 60) == rows(&bars, W, 0, 60), "header");
        assert!(
            rows(&out.rgba, W, 60, 60 + span) == expected(&p, 0, 60, W, span),
            "page"
        );
        assert!(
            rows(&out.rgba, W, 60 + span, out.height) == rows(&bars, W, H - 40, H),
            "footer"
        );
    }

    #[test]
    fn the_footer_stays_last_after_scrolling_back() {
        let p = page(W, 3000, 4);
        let mut s = stitcher(W, H);
        let outcomes: Vec<Push> = [0, 200, 400, 250]
            .iter()
            .map(|&y| s.push(&with_bars(crop(&p, 0, y, W, H))).unwrap())
            .collect();
        let a = |added| Push::Appended { added };
        assert_eq!(outcomes, [Push::First, a(200), a(200), Push::Revisited]);
        assert_eq!(s.length(), 1000);
        let out = s.finish();
        let bars = to_rgba(&with_bars(crop(&p, 0, 0, W, H)));
        assert_eq!(out.height, 1000);
        assert!(rows(&out.rgba, W, 0, 60) == rows(&bars, W, 0, 60), "header");
        assert!(
            rows(&out.rgba, W, 60, 960) == expected(&p, 0, 60, W, 900),
            "page"
        );
        assert!(
            rows(&out.rgba, W, 960, 1000) == rows(&bars, W, H - 40, H),
            "footer"
        );
    }

    #[test]
    fn scrollbar_columns_do_not_corrupt_the_rest() {
        let p = page(W, 3000, 5);
        let ys = positions(0, &steps(5), H, 3000);
        let mut s = stitcher(W, H);
        for &y in &ys {
            let mut f = crop(&p, 0, y, W, H);
            let thumb = y * (H - 12) / (3000 - H);
            fill_rect(&mut f, W, W - 16, thumb, W, thumb + 12, [90, 90, 90]);
            s.push(&f).unwrap();
        }
        let last = *ys.last().unwrap();
        let out = s.finish();
        assert_eq!(out.height, last + H);
        let want = expected(&p, 0, 0, W, last + H);
        for y in 0..out.height {
            let row = (y * W * 4) as usize..((y * W + W - 16) * 4) as usize;
            assert!(out.rgba[row.clone()] == want[row], "row {y}");
        }
    }

    #[test]
    fn flat_region_is_skipped_then_resumes() {
        let mut p = page(W, 3000, 6);
        p.fill(0, 1000, W, 1900, BACKGROUND);
        let mut s = stitcher(W, H);
        let outcomes = push_rows(&mut s, &p, &[0, 200, 400, 600, 750]);
        assert_eq!(outcomes, appended(&[0, 200, 400, 600, 750]));
        // Inside the 900-line gap: nothing to line up on.
        assert_eq!(
            push_rows(&mut s, &p, &[1050, 1200]),
            [Push::Ambiguous, Push::Ambiguous]
        );
        assert_eq!(s.length(), 1350);
        // Back over the last frame placed.
        assert_eq!(
            push_rows(&mut s, &p, &[850]),
            [Push::Appended { added: 100 }]
        );
        let out = s.finish();
        assert!(out.rgba == expected(&p, 0, 0, W, 1450));
    }

    #[test]
    fn a_jump_is_lost_then_recovers() {
        let p = page(W, 3000, 7);
        let mut s = stitcher(W, H);
        assert_eq!(push_rows(&mut s, &p, &[0, 150]), appended(&[0, 150]));
        assert_eq!(push_rows(&mut s, &p, &[740]), [Push::Lost]);
        assert_eq!(s.length(), 750);
        assert_eq!(
            push_rows(&mut s, &p, &[400]),
            [Push::Appended { added: 250 }]
        );
        assert!(s.finish().rgba == expected(&p, 0, 0, W, 1000));
    }

    #[test]
    fn scrolling_back_adds_nothing() {
        let p = page(W, 3000, 8);
        let mut s = stitcher(W, H);
        let outcomes = push_rows(&mut s, &p, &[0, 300, 100, 500]);
        let a = |added| Push::Appended { added };
        assert_eq!(outcomes, [Push::First, a(300), Push::Revisited, a(200)]);
        let out = s.finish();
        assert_eq!(out.height, 1100);
        assert!(out.rgba == expected(&p, 0, 0, W, 1100));
    }

    #[test]
    fn bounce_at_the_end_adds_nothing() {
        let p = page(W, 3000, 9);
        let mut s = stitcher(W, H);
        let outcomes = push_rows(&mut s, &p, &[2280, 2400, 2392, 2400]);
        assert_eq!(
            outcomes,
            [
                Push::First,
                Push::Appended { added: 120 },
                Push::Revisited,
                Push::Revisited
            ]
        );
        let out = s.finish();
        assert_eq!(out.height, 720);
        assert!(out.rgba == expected(&p, 0, 2280, W, 720));
    }

    #[test]
    fn upward_capture_grows_at_the_start() {
        let p = page(W, 3000, 10);
        let mut s = stitcher(W, H);
        let ys = [2400, 2250, 2080, 1950, 1800];
        assert_eq!(push_rows(&mut s, &p, &ys), appended(&ys));
        assert_eq!(s.axis(), Some(Axis::Vertical));
        assert_eq!(s.length(), 1200);
        let out = s.finish();
        assert!(out.rgba == expected(&p, 0, 1800, W, 1200));
    }

    /// Frames of 600 × 800 at each `x` of a page 800 lines tall.
    fn push_columns(s: &mut Stitcher, page: &Page, xs: &[u32]) -> Vec<Push> {
        xs.iter()
            .map(|&x| s.push(&crop(page, x, 0, 600, 800)).unwrap())
            .collect()
    }

    #[test]
    fn horizontal_capture() {
        let p = page(3000, 800, 11);
        let xs = positions(0, &steps(11), 600, 3000);
        let mut s = stitcher(600, 800);
        assert_eq!(push_columns(&mut s, &p, &xs), appended(&xs));
        assert_eq!(s.axis(), Some(Axis::Horizontal));
        let last = *xs.last().unwrap();
        assert_eq!(s.length(), last + 600);
        let out = s.finish();
        assert_eq!((out.width, out.height), (last + 600, 800));
        assert!(out.rgba == expected(&p, 0, 0, last + 600, 800));
    }

    #[test]
    fn leftward_capture_grows_at_the_start() {
        let p = page(3000, 800, 12);
        let xs = [2400, 2280, 2100, 1990];
        let mut s = stitcher(600, 800);
        assert_eq!(push_columns(&mut s, &p, &xs), appended(&xs));
        let out = s.finish();
        assert_eq!((out.width, out.height), (1010, 800));
        assert!(out.rgba == expected(&p, 1990, 0, 1010, 800));
    }

    #[test]
    fn the_other_axis_after_the_lock_is_lost() {
        let p = page(1000, 3000, 13);
        let mut s = stitcher(W, H);
        assert_eq!(s.push(&crop(&p, 0, 0, W, H)), Ok(Push::First));
        assert_eq!(
            s.push(&crop(&p, 0, 150, W, H)),
            Ok(Push::Appended { added: 150 })
        );
        assert_eq!(s.push(&crop(&p, 60, 150, W, H)), Ok(Push::Lost));
        assert_eq!(s.length(), 750);
        assert!(s.finish().rgba == expected(&p, 0, 0, W, 750));
    }

    #[test]
    fn a_playing_video_region_is_tolerated() {
        // A 200 × 120 block that changes every frame, scrolling with the
        // page. A line tolerates it while it covers at most 4 of the 32
        // cells, so the frames are 2400 wide (cells of 73 pixels). In
        // narrower frames the same block makes the frames that overlap it
        // Ambiguous or Lost instead: skipped, never guessed.
        let w = 2400;
        let p = page(w, 3000, 14);
        let (vx, vy) = (1100, 1200);
        let ys = positions(0, &steps(14), H, 3000);
        let mut rng = Rng::new(15);
        let mut s = stitcher(w, H);
        let mut outcomes = Vec::new();
        for &y in &ys {
            let mut f = crop(&p, 0, y, w, H);
            for fy in vy.max(y)..(vy + 120).min(y + H) {
                for x in vx..vx + 200 {
                    let i = (((fy - y) * w + x) * 4) as usize;
                    f[i..i + 3].copy_from_slice(&[rng.byte(), rng.byte(), rng.byte()]);
                }
            }
            outcomes.push(s.push(&f).unwrap());
        }
        assert_eq!(outcomes, appended(&ys));
        let last = *ys.last().unwrap();
        assert_eq!(s.length(), last + H);
        let out = s.finish();
        let want = expected(&p, 0, 0, w, last + H);
        for (i, (a, b)) in out
            .rgba
            .chunks_exact(4)
            .zip(want.chunks_exact(4))
            .enumerate()
        {
            let (x, y) = (i as u32 % w, i as u32 / w);
            let in_video = (vx..vx + 200).contains(&x) && (vy..vy + 120).contains(&y);
            assert!(in_video || a == b, "pixel ({x}, {y})");
        }
    }

    /// Pushes frames of `W` × `H` at each `y` with the page area `area`
    /// playing (new pixels every frame); returns the outcomes.
    fn push_playing(
        s: &mut Stitcher,
        page: &Page,
        ys: &[u32],
        area: (u32, u32, u32, u32),
        seed: u64,
    ) -> Vec<Push> {
        let mut rng = Rng::new(seed);
        ys.iter()
            .map(|&y| {
                let mut f = crop(page, 0, y, W, H);
                noise(&mut f, W, on_frame(area, y, H), &mut rng);
                s.push(&f).unwrap()
            })
            .collect()
    }

    /// `out` equals the page from line 0 wherever `keep(x, y)` holds.
    fn exact_where(out: &Stitched, page: &Page, keep: impl Fn(u32, u32) -> bool) {
        let want = expected(page, 0, 0, out.width, out.height);
        for (i, (a, b)) in out
            .rgba
            .chunks_exact(4)
            .zip(want.chunks_exact(4))
            .enumerate()
        {
            let (x, y) = (i as u32 % out.width, i as u32 / out.width);
            assert!(!keep(x, y) || a == b, "pixel ({x}, {y})");
        }
    }

    #[test]
    fn a_video_block_at_normal_width_is_tolerated() {
        // 200 px is about 9 of the 32 cells of an 800-wide line: too many
        // for a line to match, so the column band is set aside instead.
        let p = page(W, 3000, 30);
        let area = (300, 1200, 500, 1320);
        let ys = positions(0, &steps(30), H, 3000);
        let mut s = stitcher(W, H);
        assert_eq!(push_playing(&mut s, &p, &ys, area, 31), appended(&ys));
        let last = *ys.last().unwrap();
        assert_eq!(s.length(), last + H);
        exact_where(&s.finish(), &p, |_, y| !(area.1..area.3).contains(&y));
    }

    #[test]
    fn an_animated_sidebar_is_tolerated() {
        // Fixed on screen, full height: every line of every frame differs
        // in those columns.
        let p = page(W, 3000, 34);
        let ys = positions(0, &steps(34), H, 3000);
        let mut rng = Rng::new(35);
        let mut s = stitcher(W, H);
        let outcomes: Vec<Push> = ys
            .iter()
            .map(|&y| {
                let mut f = crop(&p, 0, y, W, H);
                noise(&mut f, W, (560, 0, 740, H), &mut rng);
                s.push(&f).unwrap()
            })
            .collect();
        assert_eq!(outcomes, appended(&ys));
        let last = *ys.last().unwrap();
        assert_eq!(s.length(), last + H);
        exact_where(&s.finish(), &p, |x, _| !(560..740).contains(&x));
    }

    #[test]
    fn a_frame_that_is_all_video_is_never_placed() {
        let p = page(W, 3000, 36);
        let mut s = stitcher(W, H);
        assert_eq!(push_rows(&mut s, &p, &[0, 150]), appended(&[0, 150]));
        let mut rng = Rng::new(37);
        for _ in 0..3 {
            let mut f = crop(&p, 0, 300, W, H);
            noise(&mut f, W, (0, 0, W, H), &mut rng);
            let outcome = s.push(&f).unwrap();
            assert!(
                matches!(outcome, Push::Lost | Push::Ambiguous),
                "{outcome:?}"
            );
            assert_eq!(s.length(), 750);
        }
        assert_eq!(
            push_rows(&mut s, &p, &[300]),
            [Push::Appended { added: 150 }]
        );
        assert!(s.finish().rgba == expected(&p, 0, 0, W, 900));
    }

    #[test]
    fn capture_resumes_past_a_video() {
        // Without tolerance this capture stopped for good once a frame
        // with the video at its bottom edge was placed: every later frame
        // overlapped those changing lines.
        let p = page(W, 3000, 14);
        let area = (300, 1200, 500, 1320);
        let ys: Vec<u32> = (0..=2400).step_by(40).collect();
        let mut s = stitcher(W, H);
        assert_eq!(push_playing(&mut s, &p, &ys, area, 15), appended(&ys));
        assert_eq!(s.length(), 3000);
        exact_where(&s.finish(), &p, |x, y| {
            !((area.0..area.2).contains(&x) && (area.1..area.3).contains(&y))
        });
    }

    #[test]
    fn stops_at_the_cap() {
        let p = page(W, 3000, 16);
        let mut s = Stitcher::new(W, H, 2000).unwrap();
        let ys = [0, 150, 300, 450, 600, 750, 900, 1050, 1200, 1350];
        assert_eq!(push_rows(&mut s, &p, &ys), appended(&ys));
        assert_eq!(s.length(), 1950);
        assert_eq!(push_rows(&mut s, &p, &[1500]), [Push::Full]);
        assert_eq!(s.length(), 2000);
        assert_eq!(push_rows(&mut s, &p, &[1650, 1500, 1400]), [Push::Full; 3]);
        assert_eq!(s.length(), 2000);
        let out = s.finish();
        assert_eq!(out.height, 2000);
        assert!(out.rgba == expected(&p, 0, 0, W, 2000));
    }

    #[test]
    fn wrong_buffer_is_an_error_and_changes_nothing() {
        let p = page(W, 3000, 17);
        let mut s = stitcher(W, H);
        let f = crop(&p, 0, 0, W, H);
        assert_eq!(s.push(&f[..f.len() - 4]), Err(StitchError::BadBuffer));
        assert_eq!(s.push(&f), Ok(Push::First));
        let g = crop(&p, 0, 200, W, H);
        assert_eq!(
            s.push(&[g.as_slice(), &[0; 4]].concat()),
            Err(StitchError::BadBuffer)
        );
        assert_eq!(s.length(), H);
        assert_eq!(s.push(&g), Ok(Push::Appended { added: 200 }));
        assert!(s.finish().rgba == expected(&p, 0, 0, W, 800));
    }

    #[test]
    fn sizes_out_of_range_are_refused() {
        assert_eq!(
            Stitcher::new(0, 600, 2000).err(),
            Some(StitchError::BadSize)
        );
        assert_eq!(
            Stitcher::new(800, 0, 2000).err(),
            Some(StitchError::BadSize)
        );
        assert_eq!(
            Stitcher::new(16_385, 600, MAX_SCROLL_LENGTH).err(),
            Some(StitchError::BadSize)
        );
        assert_eq!(
            Stitcher::new(800, 600, MAX_SCROLL_LENGTH + 1).err(),
            Some(StitchError::BadSize)
        );
        assert_eq!(
            Stitcher::new(800, 600, 799).err(),
            Some(StitchError::BadSize)
        );
        assert!(Stitcher::new(MAX_SCROLL_LENGTH, 1, MAX_SCROLL_LENGTH).is_ok());
    }

    #[test]
    fn tiny_frames_do_not_panic() {
        for (w, h) in [(1, 1), (1, 7), (7, 1), (3, 40), (40, 3)] {
            let mut s = Stitcher::new(w, h, MAX_SCROLL_LENGTH).unwrap();
            let mut rng = Rng::new(u64::from(w * 100 + h));
            for _ in 0..4 {
                let f: Vec<u8> = (0..w * h * 4).map(|_| rng.byte()).collect();
                s.push(&f).unwrap();
            }
            let preview = s.preview(2);
            assert!(preview.width.max(preview.height) <= 2);
            let length = s.length();
            let out = s.finish();
            assert_eq!(out.rgba.len() as u32, out.width * out.height * 4);
            assert_eq!(out.width.max(out.height), length.max(w).max(h));
        }
    }

    #[test]
    fn finish_without_frames_is_empty() {
        let s = stitcher(W, H);
        assert_eq!(s.length(), H);
        assert_eq!(
            s.preview(100),
            Stitched {
                width: 0,
                height: 0,
                rgba: vec![]
            }
        );
        assert_eq!(
            s.finish(),
            Stitched {
                width: 0,
                height: 0,
                rgba: vec![]
            }
        );
    }

    /// The downscale `preview` promises, done the plain way on a finished
    /// image: each output pixel is the rounded mean of the 16 pixels at 1/8,
    /// 3/8, 5/8 and 7/8 of its box along each side.
    fn downscaled(img: &Stitched, max_side: u32) -> Stitched {
        let (w, h) = (img.width as usize, img.height as usize);
        let longest = w.max(h);
        let m = max_side as usize;
        let (ow, oh) = if longest <= m {
            (w, h)
        } else {
            (
                ((w * m + longest / 2) / longest).max(1),
                ((h * m + longest / 2) / longest).max(1),
            )
        };
        let mut rgba = Vec::with_capacity(ow * oh * 4);
        for oy in 0..oh {
            for ox in 0..ow {
                let (y0, y1, x0, x1) = (
                    oy * h / oh,
                    (oy + 1) * h / oh,
                    ox * w / ow,
                    (ox + 1) * w / ow,
                );
                let ys = [
                    y0 + (y1 - y0) / 8,
                    y0 + 3 * (y1 - y0) / 8,
                    y0 + 5 * (y1 - y0) / 8,
                    y0 + 7 * (y1 - y0) / 8,
                ];
                let xs = [
                    x0 + (x1 - x0) / 8,
                    x0 + 3 * (x1 - x0) / 8,
                    x0 + 5 * (x1 - x0) / 8,
                    x0 + 7 * (x1 - x0) / 8,
                ];
                for c in 0..4 {
                    let mut sum = 0u32;
                    for y in ys {
                        for x in xs {
                            sum += u32::from(img.rgba[(y * w + x) * 4 + c]);
                        }
                    }
                    rgba.push(((sum + 8) / 16) as u8);
                }
            }
        }
        Stitched {
            width: ow as u32,
            height: oh as u32,
            rgba,
        }
    }

    /// `length` and `preview` agree with what `finish` returns.
    fn check_preview(s: Stitcher, max_side: u32) {
        let preview = s.preview(max_side);
        let length = s.length();
        let axis = s.axis();
        let out = s.finish();
        assert_eq!(
            length,
            if axis == Some(Axis::Horizontal) {
                out.width
            } else {
                out.height
            }
        );
        let want = downscaled(&out, max_side);
        assert!(preview.width.max(preview.height) <= max_side);
        let aspect = f64::from(out.width) / f64::from(out.height);
        let fitted_width = f64::from(preview.height) * aspect;
        assert!(
            (f64::from(preview.width) - fitted_width).abs() <= 1.0,
            "aspect"
        );
        assert_eq!((preview.width, preview.height), (want.width, want.height));
        assert!(
            preview.rgba == want.rgba,
            "the preview is the finished image, downscaled"
        );
    }

    #[test]
    fn preview_fits_and_matches_orientation() {
        let p = page(W, 3000, 18);
        // Before the first movement.
        let mut s = stitcher(W, H);
        push_rows(&mut s, &p, &[100]);
        check_preview(s, 200);
        // Downward, with a fixed footer pending at the end.
        let mut s = stitcher(W, H);
        for y in [0, 300, 600, 900] {
            s.push(&with_bars(crop(&p, 0, y, W, H))).unwrap();
        }
        assert_eq!(s.length(), 1500);
        check_preview(s, 200);
        // Upward.
        let mut s = stitcher(W, H);
        push_rows(&mut s, &p, &[2000, 1800, 1500]);
        check_preview(s, 200);
        // At the cap.
        let mut s = Stitcher::new(W, H, 1000).unwrap();
        push_rows(&mut s, &p, &[0, 300, 600]);
        check_preview(s, 200);
        // Sideways, both ways.
        let q = page(3000, 800, 19);
        let mut s = stitcher(600, 800);
        push_columns(&mut s, &q, &[0, 200, 450]);
        check_preview(s, 200);
        let mut s = stitcher(600, 800);
        push_columns(&mut s, &q, &[2000, 1800, 1650]);
        check_preview(s, 200);
        // Small enough already: unchanged.
        let mut s = stitcher(W, H);
        push_rows(&mut s, &p, &[0, 200]);
        check_preview(s, 4000);
    }

    #[test]
    #[ignore = "timing; run in release: cargo test --release -p nbs-core -- --ignored stitch_speed --nocapture"]
    fn stitch_speed() {
        let (w, h) = (2880, 1800);
        let ys = positions(0, &steps(20).repeat(2), h, 1800 + 30 * 140);
        let p = page(w, 1800 + 30 * 140, 20);
        let mut s = Stitcher::new(w, h, MAX_SCROLL_LENGTH).unwrap();
        let mut times = Vec::new();
        for &y in &ys {
            let f = crop(&p, 0, y, w, h);
            let start = std::time::Instant::now();
            let outcome = s.push(&f).unwrap();
            times.push(start.elapsed());
            assert!(
                matches!(outcome, Push::First | Push::Appended { .. }),
                "{outcome:?} at {y}"
            );
        }
        let total: std::time::Duration = times.iter().sum();
        let mean = total / times.len() as u32;
        let slowest = times.iter().max().unwrap();
        println!(
            "stitch_speed: {} pushes of {w}×{h} (first and locking push included): mean {:.2} ms, slowest {:.2} ms",
            times.len(),
            mean.as_secs_f64() * 1000.0,
            slowest.as_secs_f64() * 1000.0
        );
        let start = std::time::Instant::now();
        let preview = s.preview(640);
        println!(
            "stitch_speed: preview(640) of {w}×{} in {:.2} ms ({}×{})",
            s.length(),
            start.elapsed().as_secs_f64() * 1000.0,
            preview.width,
            preview.height
        );
        if !cfg!(debug_assertions) {
            assert!(mean.as_secs_f64() <= 0.012, "mean push over 12 ms");
        }
    }

    /// Scrolls down a table of rows of 44 or 64 lines, asserting that what
    /// was stitched is exact; whether it holds everything shown.
    fn stitches_table(seed: u64) -> bool {
        let p = table_page(W, 3000, [44, 64][(seed % 2) as usize], seed, None);
        let ys = positions(0, &steps(seed + 5000), H, 3000);
        let mut s = stitcher(W, H);
        push_rows(&mut s, &p, &ys);
        let out = s.finish();
        assert!(
            out.rgba == expected(&p, 0, 0, W, out.height),
            "table {seed}"
        );
        out.height == ys.last().unwrap() + H
    }

    #[test]
    fn scrolls_down_a_table_with_shared_structure() {
        // Each stopped early while the shared structure alone counted as a
        // repeat: a frame refused as the reference is refused with every
        // later one, until the page has moved out of its reach.
        for seed in [1, 23, 24, 103] {
            assert!(stitches_table(seed), "table {seed} ended early");
        }
    }

    #[test]
    #[ignore = "known limit: rows seen in one frame only differ where a video could be"]
    fn known_limit_table_ends_early() {
        // The rows of the first frame that no later frame shows look alike
        // outside their text, which a video could be hiding; so every later
        // frame is refused, and only the first is kept. Fails when run.
        assert!(stitches_table(42), "table 42 ended early");
    }

    #[test]
    #[ignore = "timing; run in release: cargo test --release -p nbs-core -- --ignored table_speed --nocapture"]
    fn table_speed() {
        // Rows that share their structure: the costliest ordinary page, as
        // its frames seem to repeat and every check for rivals runs.
        let (w, h, length) = (2880, 1800, 1800 + 30 * 140);
        let p = table_page(w, length, 44, 121, None);
        let mut s = Stitcher::new(w, h, MAX_SCROLL_LENGTH).unwrap();
        let mut times = Vec::new();
        let mut appended = 0;
        for y in positions(0, &steps(53), h, length) {
            let f = crop(&p, 0, y, w, h);
            let start = std::time::Instant::now();
            let outcome = s.push(&f).unwrap();
            times.push(start.elapsed());
            appended += usize::from(matches!(outcome, Push::Appended { .. }));
        }
        let mean = times.iter().sum::<std::time::Duration>() / times.len() as u32;
        println!(
            "table_speed: {} pushes of {w}×{h}, {appended} appended: mean {:.2} ms, slowest {:.2} ms",
            times.len(),
            mean.as_secs_f64() * 1000.0,
            times.iter().max().unwrap().as_secs_f64() * 1000.0
        );
        if !cfg!(debug_assertions) {
            assert!(mean.as_secs_f64() <= 0.033, "mean push over 33 ms");
        }
    }

    #[test]
    #[ignore = "timing; run in release: cargo test --release -p nbs-core -- --ignored preview_speed --nocapture"]
    fn preview_speed() {
        // A capture at the longest length, 2880 wide. The canvas is filled
        // directly: stitching 16,384 lines of frames would only take longer.
        let (w, length) = (2880u32, MAX_SCROLL_LENGTH);
        let mut s = Stitcher::new(w, 1800, length).unwrap();
        let mut rng = Rng::new(51);
        s.canvas = (0..w as usize * length as usize)
            .flat_map(|_| {
                let v = rng.next();
                [v as u8, (v >> 8) as u8, (v >> 16) as u8, 255]
            })
            .collect();
        s.content = length as usize;
        s.lock = Some(Lock {
            axis: Axis::Vertical,
            forward: true,
        });
        assert_eq!(s.length(), length);
        let mut times = Vec::new();
        for _ in 0..20 {
            let start = std::time::Instant::now();
            let preview = s.preview(640);
            times.push(start.elapsed());
            assert_eq!((preview.width, preview.height), (113, 640));
        }
        let mean = times.iter().sum::<std::time::Duration>() / times.len() as u32;
        let slowest = times.iter().max().unwrap();
        println!(
            "preview_speed: preview(640) of {w}×{length}: mean {:.3} ms, slowest {:.3} ms",
            mean.as_secs_f64() * 1000.0,
            slowest.as_secs_f64() * 1000.0
        );
        if !cfg!(debug_assertions) {
            assert!(mean.as_secs_f64() <= 0.003, "mean preview over 3 ms");
        }
    }
}
