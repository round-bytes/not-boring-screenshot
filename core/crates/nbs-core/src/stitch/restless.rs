//! What stays in its place over the page and changes all the time: the
//! picture of a video call, a film that plays in a corner. `floating` knows a
//! thing by its pixels staying the same, and these do not.
//!
//! The frame is looked at in blocks. A block is covered when, push after push,
//! what it shows did not come from where the page moved, and what it showed did
//! not go there either. Every block of the canvas knows whether it was taken
//! from under such a thing, and is put right as soon as a frame shows it
//! uncovered. What never was seen uncovered, at the very end, shows the thing
//! once and whole.

use std::ops::Range;

use super::floating::differ;

/// The side of a block, in pixels.
const BLOCK: usize = 16;
/// Every this many pixels of a block are looked at, both ways.
const STRIDE: usize = 3;
/// A block is off the page when at least one in this many of its pixels is.
const SHARE: usize = 4;
/// What a push that finds a block off the page adds to its score, what one
/// that finds it on the page takes away, and the scores that count.
const OFF: u8 = 4;
const COVERED: u8 = 4;
const MOST: u8 = 12;
/// A thing has at least this many blocks...
const FEWEST: usize = 6;
/// ...and one in this many changes by itself. With fewer it is a button.
const CHANGING: usize = 8;

/// A box in blocks.
#[derive(Clone, Debug, PartialEq, Eq)]
struct Thing {
    down: Range<usize>,
    across: Range<usize>,
}

impl Thing {
    /// How far a block is under it: the ones at its rim may hold its edge or
    /// its shadow, and are better than the ones inside.
    fn over(&self, down: usize, across: usize) -> u8 {
        if !self.down.contains(&down) || !self.across.contains(&across) {
            return CLEAR;
        }
        let is_rim = down == self.down.start
            || down + 1 == self.down.end
            || across == self.across.start
            || across + 1 == self.across.end;
        if is_rim { RIM } else { INSIDE }
    }
}

const CLEAR: u8 = 0;
const RIM: u8 = 1;
const INSIDE: u8 = 2;

/// How one block looked after a movement.
#[derive(Clone, Copy, PartialEq, Eq)]
enum Look {
    /// Nothing to tell by, as on an empty page.
    Unknown,
    OnPage,
    OffPage {
        changed: bool,
    },
}

pub(super) struct Restless {
    /// Pixels in a line, lines in a frame, and both in blocks.
    cross: usize,
    lines: usize,
    across: usize,
    down: usize,
    /// How sure it is that each block of the frame is off the page, and that
    /// it changes by itself.
    off: Vec<u8>,
    changing: Vec<u8>,
    things: Vec<Thing>,
    /// The smallest movement: this close to the frame's ends nothing can be
    /// told.
    least: usize,
    /// For each block of each canvas line, the frame line it was taken from,
    /// and how far something was over it.
    sources: Vec<u32>,
    over: Vec<u8>,
}

impl Restless {
    pub fn new(cross: usize, lines: usize) -> Restless {
        let (across, down) = (cross.div_ceil(BLOCK), lines.div_ceil(BLOCK));
        Restless {
            cross,
            lines,
            across,
            down,
            off: vec![0; across * down],
            changing: vec![0; across * down],
            things: Vec::new(),
            least: usize::MAX,
            sources: (0..lines)
                .flat_map(|line| vec![line as u32; across])
                .collect(),
            over: vec![CLEAR; across * lines],
        }
    }

    pub fn is_covered(&self, line: usize, x: usize) -> bool {
        self.over(line, x / BLOCK) != CLEAR
    }

    fn over(&self, line: usize, across: usize) -> u8 {
        let over = self.things.iter().map(|t| t.over(line / BLOCK, across));
        over.max().unwrap_or(CLEAR)
    }

    pub fn has_things(&self) -> bool {
        !self.things.is_empty()
    }

    /// Takes in that the page moved by `d` lines between two frames.
    /// `free` are the lines outside the fixed bands.
    pub fn compare(&mut self, old: &[[u8; 4]], new: &[[u8; 4]], d: i64, free: Range<usize>) {
        if d == 0 {
            return;
        }
        self.least = self.least.min(d.unsigned_abs() as usize);
        for down in 0..self.down {
            for across in 0..self.across {
                let i = down * self.across + across;
                match self.look(old, new, d, &free, down, across) {
                    Look::Unknown => {}
                    Look::OnPage => {
                        self.off[i] = self.off[i].saturating_sub(1);
                        self.changing[i] = self.changing[i].saturating_sub(1);
                    }
                    Look::OffPage { changed } => {
                        self.off[i] = (self.off[i] + OFF).min(MOST);
                        if changed {
                            self.changing[i] = (self.changing[i] + OFF).min(MOST);
                        }
                    }
                }
            }
        }
        let found = self.find(&free);
        if found != self.things {
            self.things = found;
            // It was there before it was known.
            for i in 0..self.over.len() {
                let now = self.over(self.sources[i] as usize, i % self.across);
                self.over[i] = self.over[i].max(now);
            }
        }
    }

    fn look(
        &self,
        old: &[[u8; 4]],
        new: &[[u8; 4]],
        d: i64,
        free: &Range<usize>,
        down: usize,
        across: usize,
    ) -> Look {
        let (mut seen, mut off, mut changed, mut plain) = (0, 0, 0, 0);
        let rows = down * BLOCK..((down + 1) * BLOCK).min(self.lines);
        for line in rows.step_by(STRIDE) {
            let (from, to) = (line as i64 + d, line as i64 - d);
            let inside = |line: i64| line >= free.start as i64 && line < free.end as i64;
            if !free.contains(&line) || !inside(from) || !inside(to) {
                continue;
            }
            for x in (across * BLOCK..((across + 1) * BLOCK).min(self.cross)).step_by(STRIDE) {
                let at = |line: usize| line * self.cross + x;
                let (was, is) = (&old[at(line)], &new[at(line)]);
                let (came, went) = (&old[at(from as usize)], &new[at(to as usize)]);
                seen += 1;
                let moves = differ(was, is);
                if differ(is, came) && differ(was, went) {
                    off += 1;
                    changed += usize::from(moves);
                } else if !moves {
                    plain += 1;
                }
            }
        }
        if seen == 0 || plain == seen {
            Look::Unknown
        } else if off * SHARE >= seen {
            Look::OffPage {
                changed: changed * SHARE >= off,
            }
        } else {
            Look::OnPage
        }
    }

    /// The boxes round the covered blocks that touch each other, one block
    /// wider for the edges and the shadow, and out to the end of the frame
    /// where nothing can be told.
    fn find(&self, free: &Range<usize>) -> Vec<Thing> {
        let mut seen: Vec<bool> = self.off.iter().map(|&score| score < COVERED).collect();
        let mut things = Vec::new();
        for start in 0..seen.len() {
            let (mut next, mut count, mut changing) = (vec![start], 0, 0);
            let (y, x) = (start / self.across, start % self.across);
            let (mut down, mut across) = (y..y, x..x);
            while let Some(i) = next.pop() {
                if std::mem::replace(&mut seen[i], true) {
                    continue;
                }
                let (y, x) = (i / self.across, i % self.across);
                count += 1;
                changing += usize::from(self.changing[i] >= COVERED);
                down = down.start.min(y)..down.end.max(y + 1);
                across = across.start.min(x)..across.end.max(x + 1);
                // Over a gap of one block: part of a picture can be plain.
                for y in y.saturating_sub(2)..(y + 3).min(self.down) {
                    for x in x.saturating_sub(2)..(x + 3).min(self.across) {
                        next.push(y * self.across + x);
                    }
                }
            }
            if count < FEWEST || changing * CHANGING < count {
                continue;
            }
            let (top, foot) = (
                free.start.saturating_add(self.least),
                free.end.saturating_sub(self.least),
            );
            let mut thing = Thing {
                down: down.start.saturating_sub(1)..(down.end + 1).min(self.down),
                across: across.start.saturating_sub(1)..(across.end + 1).min(self.across),
            };
            if down.start * BLOCK <= top {
                thing.down.start = free.start / BLOCK;
            }
            if down.end * BLOCK >= foot {
                thing.down.end = free.end.div_ceil(BLOCK);
            }
            things.push(thing);
        }
        things
    }

    /// Puts right the blocks of the canvas that `frame` shows uncovered. Its
    /// line 0 shows content line `position`; the canvas holds `content` lines.
    pub fn clean(
        &mut self,
        frame: &[u8],
        position: i64,
        free: Range<usize>,
        canvas: &mut [u8],
        content: usize,
    ) {
        let bytes = self.cross * 4;
        let held = content.min(self.over.len() / self.across);
        for line in free {
            let Ok(at) = usize::try_from(position + line as i64) else {
                continue;
            };
            if at >= held {
                break;
            }
            for across in 0..self.across {
                let i = at * self.across + across;
                if self.over[i] == CLEAR {
                    continue;
                }
                let now = self.over(line, across);
                if now >= self.over[i] {
                    continue;
                }
                let part = across * BLOCK * 4..((across + 1) * BLOCK * 4).min(bytes);
                canvas[at * bytes..][part.clone()].copy_from_slice(&frame[line * bytes..][part]);
                self.over[i] = now;
                self.sources[i] = line as u32;
            }
        }
    }

    /// The canvas now ends with these frame lines, from canvas line `at` on.
    pub fn wrote(&mut self, lines: Range<usize>, at: usize) {
        self.sources.truncate(at * self.across);
        self.over.truncate(at * self.across);
        for line in lines {
            for across in 0..self.across {
                self.sources.push(line as u32);
                let over = self.over(line, across);
                self.over.push(over);
            }
        }
    }

    /// Where the page was never seen under a thing, at the end, the thing
    /// is there whole instead of in slices. `last` is the content line shown
    /// by line 0 of the frame that reached furthest.
    pub fn draw_once(&self, frame: &[u8], canvas: &mut [u8], last: usize) {
        let bytes = self.cross * 4;
        for thing in &self.things {
            let lines = thing.down.start * BLOCK..(thing.down.end * BLOCK).min(self.lines);
            let left_over = lines.clone().any(|line| {
                let row = (last + line) * self.across;
                let blocks = row + thing.across.start..row + thing.across.end;
                self.over
                    .get(blocks)
                    .is_some_and(|row| row.contains(&INSIDE))
            });
            if !left_over {
                continue;
            }
            let part = thing.across.start * BLOCK * 4..(thing.across.end * BLOCK * 4).min(bytes);
            for line in lines {
                let to = (last + line) * bytes;
                if to + bytes <= canvas.len() {
                    canvas[to..][part.clone()]
                        .copy_from_slice(&frame[line * bytes..][part.clone()]);
                }
            }
        }
    }
}
