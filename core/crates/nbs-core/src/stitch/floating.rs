//! What floats over the scrolling content: a round chat button, a tab at the
//! side. It stays where it is on the screen while the page moves under it, so
//! every strip added to the result brings another copy or a slice of one.
//!
//! `Floating` finds those pixels, puts the page back under them from another
//! frame that shows it, and at the end draws each one once: near the start if
//! it is in the first half of the frame, else near the end.
//!
//! Frames come laid out as the canvas is: RGBA lines in the order of growth.

use std::ops::Range;

use super::restless::Restless;

/// How far the page moves under a pixel that stays the same before that pixel
/// is taken to float.
const STILL: u32 = 48;
/// Floating pixels within this many pixels of each other are one thing.
const BLOCK: usize = 16;
/// Pixels this close are the same but for noise.
const SHADE: u8 = 12;

/// A pixel floats once it held on this often. A header that comes or goes
/// makes the page beside it look so for one frame.
const HELD_ON: u8 = 2;
/// How many threads compare two frames.
const PARTS: usize = 4;

pub(super) struct Floating {
    /// Pixels in a line, and lines in a frame.
    cross: usize,
    lines: usize,
    /// The last frame placed.
    frame: Vec<u8>,
    /// For each pixel, how far the page moved since it last changed.
    still: Vec<u32>,
    /// How many times each pixel stayed although the page moved something else
    /// there, since it last changed.
    held_on: Vec<u8>,
    /// The content line the last frame's line 0 shows.
    position: i64,
    moved: u32,
    /// `moved` when lines were last added.
    moved_when_added: u32,
    /// The frame line each canvas line was taken from.
    sources: Vec<u32>,
    /// The largest fixed band at a frame's start, which the stitcher itself
    /// keeps to one.
    leading: usize,
    /// What floats and changes as well.
    restless: Restless,
}

impl Floating {
    /// Starts from the first frame, which is the canvas so far.
    pub fn new(first: &[u8], cross: usize) -> Floating {
        let lines = first.len() / (cross * 4);
        Floating {
            cross,
            lines,
            frame: first.to_vec(),
            still: vec![0; cross * lines],
            held_on: vec![0; cross * lines],
            position: 0,
            moved: 0,
            moved_when_added: 0,
            sources: (0..lines as u32).collect(),
            leading: 0,
            restless: Restless::new(cross, lines),
        }
    }

    /// Takes in a frame whose line 0 shows content line `position`, `by` lines
    /// from the last, and puts back what floated over the first `content`
    /// lines of the canvas where this frame shows them uncovered.
    pub fn follow(
        &mut self,
        frame: Vec<u8>,
        position: i64,
        by: u32,
        bands: (usize, usize),
        canvas: &mut [u8],
        content: usize,
    ) {
        self.moved += by;
        self.leading = self.leading.max(bands.0);
        self.compare(&frame, position, by);
        let free = bands.0..self.lines.saturating_sub(bands.1);
        self.restless.compare(
            self.frame.as_chunks::<4>().0,
            frame.as_chunks::<4>().0,
            position - self.position,
            free.clone(),
        );
        self.restless.clean(&frame, position, free, canvas, content);
        self.position = position;
        self.frame = frame;

        let floats = self.floats();
        let bytes = self.cross * 4;
        // The page does not show in the fixed bands.
        for line in bands.0..self.lines.saturating_sub(bands.1) {
            let Ok(at) = usize::try_from(position + line as i64) else {
                continue;
            };
            if at >= content.min(self.sources.len()) {
                break;
            }
            let from = self.sources[at] as usize;
            let held = &mut canvas[at * bytes..(at + 1) * bytes];
            let shown = &self.frame[line * bytes..(line + 1) * bytes];
            if from == line || held == shown {
                continue;
            }
            let over = &floats[from * self.cross..(from + 1) * self.cross];
            let covered = &floats[line * self.cross..(line + 1) * self.cross];
            // A block of one colour passing by also stays the same for a while,
            // but not for as long as what floats.
            let (over_still, covered_still) = (
                &self.still[from * self.cross..],
                &self.still[line * self.cross..],
            );
            for x in 0..self.cross {
                if over[x]
                    && (!covered[x] || over_still[x] > covered_still[x])
                    && !self.restless.is_covered(line, x)
                {
                    held[x * 4..x * 4 + 4].copy_from_slice(&shown[x * 4..x * 4 + 4]);
                }
            }
        }
    }

    /// Notes which pixels stayed, a part of the frame on each of some threads:
    /// this looks at every pixel of every frame.
    fn compare(&mut self, frame: &[u8], position: i64, by: u32) {
        let old = self.frame.as_chunks::<4>().0;
        let new = frame.as_chunks::<4>().0;
        let moved_by = (position - self.position) * self.cross as i64;
        let header = self.leading * self.cross;
        let part = self.cross * self.lines.div_ceil(PARTS).max(1);
        std::thread::scope(|scope| {
            let parts = self
                .still
                .chunks_mut(part)
                .zip(self.held_on.chunks_mut(part));
            for (n, (still, held_on)) in parts.enumerate() {
                let compare = move || {
                    let first = n * part;
                    for (at, (still, held_on)) in still.iter_mut().zip(held_on).enumerate() {
                        let i = first + at;
                        let pixel = &new[i];
                        if old[i] != *pixel {
                            (*still, *held_on) = (0, 0);
                            continue;
                        }
                        *still += by;
                        if *held_on >= HELD_ON {
                            continue;
                        }
                        // What the page alone would show here now, and where it
                        // would have taken what was here.
                        let here = page_pixel(old, header, i as i64 + moved_by);
                        let there = page_pixel(new, header, i as i64 - moved_by);
                        let held = [here, there]
                            .into_iter()
                            .flatten()
                            .any(|page| differ(page, pixel));
                        *held_on += u8::from(held);
                    }
                };
                scope.spawn(compare);
            }
        });
    }

    /// The largest fixed band at a frame's start so far.
    pub fn leading(&self) -> usize {
        self.leading
    }

    /// The canvas now ends with these frame lines, from canvas line `at` on.
    pub fn wrote(&mut self, lines: Range<usize>, at: usize) {
        self.moved_when_added = self.moved;
        self.restless.wrote(lines.clone(), at);
        self.sources.truncate(at);
        self.sources.extend(lines.map(|line| line as u32));
    }

    /// Draws each floating thing once. `last` is the content line shown by
    /// line 0 of the frame that reached furthest.
    pub fn draw_once(&self, canvas: &mut [u8], last: usize) {
        let floats = self.floats();
        let bytes = self.cross * 4;
        let since_added = self.moved - self.moved_when_added;
        self.restless.draw_once(&self.frame, canvas, last);
        for thing in self.things(&floats) {
            // What came only after scrolling back is not part of the end.
            let was_there = |i: &&usize| self.still[**i] >= since_added;
            if 2 * thing.pixels.iter().filter(was_there).count() < thing.pixels.len() {
                continue;
            }
            let from_the_start = thing.pixels.iter().all(|&i| self.still[i] == self.moved);
            let middle = (thing.lines.start + thing.lines.end) / 2;
            let at = if from_the_start && middle <= self.lines / 2 {
                0
            } else {
                last
            };
            // A header that came later was left out all along.
            let skipped = if at == 0 {
                0
            } else {
                self.leading * self.cross
            };
            for i in thing.pixels.into_iter().filter(|&i| i >= skipped) {
                let to = at * bytes + i * 4;
                if to + 4 <= canvas.len() {
                    canvas[to..to + 4].copy_from_slice(&self.frame[i * 4..i * 4 + 4]);
                }
            }
        }
    }

    /// Which of the last frame's pixels float: they stayed the same while the
    /// page moved, and are not the page's background, which looks the same
    /// wherever the page is.
    fn floats(&self) -> Vec<bool> {
        let mut floats = vec![false; self.still.len()];
        let enough = self.moved.min(STILL);
        // On most pages nothing does.
        if enough == 0 || !self.held_on.contains(&HELD_ON) {
            return floats;
        }
        let pixels = self.frame.as_chunks::<4>().0;
        let backgrounds: Vec<[u8; 4]> = (0..self.cross)
            .map(|x| self.background(pixels, x))
            .collect();
        for line in 0..self.lines {
            let row = line * self.cross..(line + 1) * self.cross;
            let still = &self.still[row.clone()];
            for (x, float) in floats[row.clone()].iter_mut().enumerate() {
                *float = still[x] >= enough && pixels[row.start + x] != backgrounds[x];
            }
        }
        self.keep_what_held_on(&mut floats);
        for thing in self.things(&floats) {
            self.fill_holes(&mut floats, &thing, enough);
        }
        // A still part of what changes is not a thing of its own.
        if self.restless.has_things() {
            for (i, float) in floats.iter_mut().enumerate().filter(|(_, float)| **float) {
                *float = !self.restless.is_covered(i / self.cross, i % self.cross);
            }
        }
        floats
    }

    /// A row of one colour looks the same for as long as it takes to pass by.
    /// Only what is joined to pixels the page could not have left there
    /// floats.
    fn keep_what_held_on(&self, floats: &mut [bool]) {
        let mut next: Vec<usize> = (0..floats.len())
            .filter(|&i| floats[i] && self.held_on[i] >= HELD_ON)
            .collect();
        let mut kept = vec![false; floats.len()];
        next.iter().for_each(|&i| kept[i] = true);
        while let Some(i) = next.pop() {
            let (y, x) = (i / self.cross, i % self.cross);
            for y in y.saturating_sub(1)..(y + 2).min(self.lines) {
                for x in x.saturating_sub(1)..(x + 2).min(self.cross) {
                    let near = y * self.cross + x;
                    if floats[near] && !kept[near] {
                        kept[near] = true;
                        next.push(near);
                    }
                }
            }
        }
        floats.copy_from_slice(&kept);
    }

    /// The colour most common across the scroll at `x`, from a sample.
    fn background(&self, pixels: &[[u8; 4]], x: usize) -> [u8; 4] {
        let step = (self.lines / 32).max(1);
        let mut sample: Vec<[u8; 4]> = (0..self.lines)
            .step_by(step)
            .map(|line| pixels[line * self.cross + x])
            .collect();
        sample.sort_unstable();
        let most = sample.chunk_by(|a, b| a == b).max_by_key(|same| same.len());
        most.map_or([0; 4], |same| same[0])
    }

    /// A white sign on a button is the colour of a white page. What a thing
    /// encloses is part of it.
    fn fill_holes(&self, floats: &mut [bool], thing: &Thing, enough: u32) {
        let (lines, across) = (thing.lines.clone(), thing.across.clone());
        let (h, w) = (lines.len(), across.len());
        let index = |i: usize| (lines.start + i / w) * self.cross + across.start + i % w;
        let mut outside = vec![false; w * h];
        let mut next: Vec<usize> = (0..w * h)
            .filter(|i| i / w == 0 || i / w == h - 1 || i % w == 0 || i % w == w - 1)
            .collect();
        while let Some(i) = next.pop() {
            if outside[i] || floats[index(i)] {
                continue;
            }
            outside[i] = true;
            let (y, x) = (i / w, i % w);
            next.extend((y > 0).then(|| i - w));
            next.extend((y + 1 < h).then_some(i + w));
            next.extend((x > 0).then(|| i - 1));
            next.extend((x + 1 < w).then_some(i + 1));
        }
        for i in (0..w * h).filter(|&i| !outside[i]) {
            floats[index(i)] = self.still[index(i)] >= enough;
        }
    }

    /// The floating pixels, grouped into things.
    fn things(&self, floats: &[bool]) -> Vec<Thing> {
        let (across, down) = (self.cross.div_ceil(BLOCK), self.lines.div_ceil(BLOCK));
        let mut blocks: Vec<Vec<usize>> = vec![Vec::new(); across * down];
        for (line, row) in floats.chunks_exact(self.cross).enumerate() {
            for (x, _) in row.iter().enumerate().filter(|(_, float)| **float) {
                blocks[line / BLOCK * across + x / BLOCK].push(line * self.cross + x);
            }
        }
        let mut things = Vec::new();
        for start in 0..blocks.len() {
            let mut next = vec![start];
            let mut pixels = Vec::new();
            while let Some(block) = next.pop() {
                if blocks[block].is_empty() {
                    continue;
                }
                pixels.append(&mut blocks[block]);
                let (y, x) = (block / across, block % across);
                for y in y.saturating_sub(1)..(y + 2).min(down) {
                    for x in x.saturating_sub(1)..(x + 2).min(across) {
                        next.push(y * across + x);
                    }
                }
            }
            if !pixels.is_empty() {
                things.push(Thing::of(pixels, self.cross));
            }
        }
        things
    }
}

/// None outside the frame and under the header.
fn page_pixel(frame: &[[u8; 4]], header: usize, i: i64) -> Option<&[u8; 4]> {
    let i = usize::try_from(i).ok().filter(|i| *i >= header)?;
    frame.get(i)
}

/// Whether two pixels are more than a shade apart.
pub(super) fn differ(a: &[u8; 4], b: &[u8; 4]) -> bool {
    (0..3).any(|c| a[c].abs_diff(b[c]) > SHADE)
}

/// Floating pixels that belong together, and the box around them.
struct Thing {
    pixels: Vec<usize>,
    lines: Range<usize>,
    across: Range<usize>,
}

impl Thing {
    fn of(pixels: Vec<usize>, cross: usize) -> Thing {
        let ends = |of: fn(usize, usize) -> usize| {
            let all = pixels.iter().map(|&i| of(i, cross));
            all.clone().min().unwrap_or(0)..all.max().map_or(0, |most| most + 1)
        };
        let (lines, across) = (ends(|i, cross| i / cross), ends(|i, cross| i % cross));
        Thing {
            pixels,
            lines,
            across,
        }
    }
}
