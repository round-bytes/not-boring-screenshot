//! Writes a GIF from a movie's frames, one at a time.
//!
//! What `push` and `finish` return is the file, piece by piece: nothing is
//! kept but the frame that is on and the one that comes next, so a long
//! recording takes no more memory than a short one.

mod palette;
#[cfg(test)]
mod tests;

use ::gif::{Encoder, Frame, Repeat};

use palette::{Palette, Rgb};

/// Viewers slow down a frame that is shorter, in hundredths of a second.
const SHORTEST: u32 = 2;
/// One that is longer is written as several.
const LONGEST: u32 = 65_000;
/// How far a channel may be off before a pixel counts as changed: a movie's
/// still parts are never quite still.
const TOLERANCE: u8 = 3;
/// How early a picture may come, in frames.
const EARLY: f64 = 0.2;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum GifError {
    BadSize,
    BadBuffer,
    /// There was no frame.
    Empty,
}

impl std::fmt::Display for GifError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            GifError::BadSize => "the size is out of range",
            GifError::BadBuffer => "the frame buffer does not match the frame size",
            GifError::Empty => "there was no frame",
        })
    }
}

impl std::error::Error for GifError {}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct GifOptions {
    /// The most frames a second.
    pub fps: u32,
    /// The most colours a frame has, 2 to 256.
    pub colors: u32,
    /// Mixes the colours a frame has for those it lacks.
    pub dithers: bool,
    /// Writes only what changed since the frame before.
    pub optimizes: bool,
}

/// A frame whose end is not known yet.
struct Pending {
    bgra: Vec<u8>,
    /// In hundredths of a second.
    start: u32,
    /// Which of the frames there may be a second.
    turn: i64,
}

pub struct GifWriter {
    width: usize,
    height: usize,
    options: GifOptions,
    file: Encoder<Vec<u8>>,
    pending: Option<Pending>,
    /// What is on the screen before the pending frame, in BGRA; empty at
    /// first, and unless only changes are written.
    shown: Vec<u8>,
    palette: Palette,
}

impl GifWriter {
    /// Sides are 1 to 65,535 pixels.
    pub fn new(width: u32, height: u32, options: GifOptions) -> Result<Self, GifError> {
        let side = |s: u32| {
            u16::try_from(s)
                .ok()
                .filter(|s| *s > 0)
                .ok_or(GifError::BadSize)
        };
        let (w, h) = (side(width)?, side(height)?);
        let mut file = Encoder::new(Vec::new(), w, h, &[]).map_err(|_| GifError::BadSize)?;
        file.set_repeat(Repeat::Infinite)
            .map_err(|_| GifError::BadSize)?;
        let options = GifOptions {
            fps: options.fps.clamp(1, 100 / SHORTEST),
            colors: options.colors.clamp(2, 256),
            ..options
        };
        Ok(GifWriter {
            width: w.into(),
            height: h.into(),
            options,
            file,
            pending: None,
            shown: Vec::new(),
            palette: Palette::default(),
        })
    }

    /// Adds the frame that is on from `time`, in seconds: BGRA, rows without
    /// padding. Returns the piece of the file that is ready.
    pub fn push(&mut self, bgra: &[u8], time: f64) -> Result<Vec<u8>, GifError> {
        if bgra.len() != self.width * self.height * 4 {
            return Err(GifError::BadBuffer);
        }
        let (now, turn) = (
            hundredths(time),
            (time * self.options.fps as f64 + EARLY).floor() as i64,
        );
        let Some(pending) = &mut self.pending else {
            self.pending = Some(Pending {
                bgra: bgra.to_vec(),
                start: 0,
                turn,
            });
            return Ok(self.ready());
        };
        if self.options.optimizes && is_same(&pending.bgra, bgra) {
            return Ok(Vec::new());
        }
        // Too soon after the last one: it takes that one's place, because
        // nothing may come after it.
        if turn > pending.turn && now >= pending.start + SHORTEST {
            let old = std::mem::replace(
                pending,
                Pending {
                    bgra: Vec::new(),
                    start: now,
                    turn,
                },
            );
            self.write(&old.bgra, now - old.start);
            self.pending = Some(Pending {
                bgra: old.bgra,
                start: now,
                turn,
            });
        }
        if let Some(pending) = &mut self.pending {
            pending.bgra.copy_from_slice(bgra);
        }
        Ok(self.ready())
    }

    /// Ends the last frame at `end`, in seconds, and returns the rest of the
    /// file.
    pub fn finish(mut self, end: f64) -> Result<Vec<u8>, GifError> {
        let last = self.pending.take().ok_or(GifError::Empty)?;
        self.write(
            &last.bgra,
            hundredths(end).saturating_sub(last.start).max(SHORTEST),
        );
        self.file.into_inner().map_err(|_| GifError::BadSize)
    }

    fn ready(&mut self) -> Vec<u8> {
        std::mem::take(self.file.get_mut())
    }

    fn write(&mut self, bgra: &[u8], delay: u32) {
        let mut rest = delay;
        let mut take = || {
            let part = if rest > u16::MAX as u32 {
                LONGEST
            } else {
                rest
            };
            rest -= part;
            part as u16
        };
        let mut frame = self.frame(bgra);
        frame.delay = take();
        // Into memory, which takes everything.
        let _ = self.file.write_frame(&frame);
        loop {
            let delay = take();
            if delay == 0 {
                break;
            }
            let _ = self.file.write_frame(&Frame { delay, ..nothing() });
        }
    }

    /// The part of `bgra` that is to be drawn over what is shown.
    fn frame(&mut self, bgra: &[u8]) -> Frame<'static> {
        let (width, optimizes) = (self.width, self.options.optimizes);
        let is_first = self.shown.is_empty();
        let Some([left, top, right, bottom]) = (if is_first || !optimizes {
            Some([0, 0, width, self.height])
        } else {
            self.changed(bgra)
        }) else {
            return nothing();
        };
        let shown = &self.shown;
        // `None` stays as it is.
        let pixel = |x: usize, y: usize| -> Option<Rgb> {
            let at = (y * width + x) * 4;
            let new = &bgra[at..at + 4];
            (is_first || !optimizes || differs(&shown[at..at + 4], new))
                .then(|| [new[2], new[1], new[0]])
        };
        let has_gaps = !is_first
            && optimizes
            && (top..bottom).any(|y| (left..right).any(|x| pixel(x, y).is_none()));
        let limit = self.options.colors as usize - usize::from(has_gaps);
        self.palette.choose(
            (top..bottom).flat_map(|y| (left..right).filter_map(move |x| pixel(x, y))),
            limit,
        );
        let gap = self.palette.colors.len() as u8;
        let buffer = if self.options.dithers && !self.palette.is_exact {
            dithered(&mut self.palette, [left, top, right, bottom], gap, pixel)
        } else {
            (top..bottom)
                .flat_map(|y| (left..right).map(move |x| (x, y)))
                .map(|(x, y)| pixel(x, y).map_or(gap, |c| self.palette.index(c)))
                .collect()
        };
        if is_first && optimizes {
            self.shown = bgra.to_vec();
        } else if optimizes {
            for (old, new) in self.shown.chunks_exact_mut(4).zip(bgra.chunks_exact(4)) {
                if differs(old, new) {
                    old.copy_from_slice(new);
                }
            }
        }
        let mut colors = self.palette.colors.concat();
        if has_gaps {
            colors.extend([0; 3]);
        }
        Frame {
            left: left as u16,
            top: top as u16,
            width: (right - left) as u16,
            height: (bottom - top) as u16,
            transparent: has_gaps.then_some(gap),
            palette: Some(colors),
            buffer: buffer.into(),
            ..Frame::default()
        }
    }

    /// Left, top, right and bottom of what differs from what is shown.
    fn changed(&self, bgra: &[u8]) -> Option<[usize; 4]> {
        let row = self.width * 4;
        let mut bounds: Option<[usize; 4]> = None;
        for (y, (old, new)) in self
            .shown
            .chunks_exact(row)
            .zip(bgra.chunks_exact(row))
            .enumerate()
        {
            if old == new {
                continue;
            }
            let is_changed = |x: &usize| differs(&old[x * 4..x * 4 + 4], &new[x * 4..x * 4 + 4]);
            let Some(first) = (0..self.width).find(is_changed) else {
                continue;
            };
            let last = (first..self.width).rev().find(is_changed).unwrap_or(first) + 1;
            let [left, top, right, _] = bounds.unwrap_or([first, y, last, y]);
            bounds = Some([left.min(first), top, right.max(last), y + 1]);
        }
        bounds
    }
}

fn hundredths(time: f64) -> u32 {
    (time * 100.0).round() as u32
}

fn differs(a: &[u8], b: &[u8]) -> bool {
    a != b && a.iter().zip(b).any(|(a, b)| a.abs_diff(*b) > TOLERANCE)
}

fn is_same(a: &[u8], b: &[u8]) -> bool {
    a == b
        || !a
            .chunks_exact(4)
            .zip(b.chunks_exact(4))
            .any(|(a, b)| differs(a, b))
}

/// A frame that changes nothing.
fn nothing() -> Frame<'static> {
    Frame {
        width: 1,
        height: 1,
        transparent: Some(0),
        palette: Some(vec![0; 6]),
        buffer: vec![0].into(),
        ..Frame::default()
    }
}

/// Spreads what each pixel is off by over the ones after it (Floyd and
/// Steinberg), from left to right and back.
fn dithered(
    palette: &mut Palette,
    [left, top, right, bottom]: [usize; 4],
    gap: u8,
    pixel: impl Fn(usize, usize) -> Option<Rgb>,
) -> Vec<u8> {
    let width = right - left;
    let mut buffer = vec![gap; width * (bottom - top)];
    // In sixteenths, with one more pixel at each side.
    let (mut here, mut below) = (vec![[0i32; 3]; width + 2], vec![[0i32; 3]; width + 2]);
    for y in top..bottom {
        let is_back = (y - top) % 2 == 1;
        for step in 0..width {
            let x = if is_back { width - 1 - step } else { step };
            // What is off beside a part that stays does not matter there.
            let Some(color) = pixel(left + x, y) else {
                continue;
            };
            let wanted: [i32; 3] =
                std::array::from_fn(|i| (color[i] as i32 + here[x + 1][i] / 16).clamp(0, 255));
            let index = palette.index(wanted.map(|c| c as u8));
            buffer[(y - top) * width + x] = index;
            let got = palette.colors[index as usize];
            let (ahead, behind) = if is_back { (x, x + 2) } else { (x + 2, x) };
            for i in 0..3 {
                let off = wanted[i] - got[i] as i32;
                here[ahead][i] += off * 7;
                below[behind][i] += off * 3;
                below[x + 1][i] += off * 5;
                below[ahead][i] += off;
            }
        }
        std::mem::swap(&mut here, &mut below);
        below.fill([0; 3]);
    }
    buffer
}
