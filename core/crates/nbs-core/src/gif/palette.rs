//! Chooses the colours of a frame, and the closest of them for a pixel.
//!
//! Few colours are taken as they are. More are put in boxes of similar ones,
//! by cutting the box whose colours differ most until there are as many as
//! wanted (Wu, "Efficient statistical computations for optimal color
//! quantization"): the mean of each box is a colour of the frame.

use std::ops::{Add, AddAssign, Sub};

pub type Rgb = [u8; 3];

const SHIFT: u32 = 3;
/// Cells along a channel, and a zero one in front for the sums.
const SIDE: usize = (256 >> SHIFT) + 1;
/// Colours that share their leading bits also share their answer.
const NEAR_BITS: usize = 6;
const UNKNOWN: u16 = u16::MAX;

#[derive(Default)]
pub struct Palette {
    pub colors: Vec<Rgb>,
    /// Every pixel has a colour of its own here.
    pub is_exact: bool,
    known: Known,
    cells: Vec<Sum>,
    nearest: Vec<u16>,
    /// The colours by channel, which is quicker to search.
    channels: [Vec<i32>; 3],
}

impl Palette {
    /// At most `limit` colours (1 to 256) for `pixels`.
    pub fn choose(&mut self, pixels: impl Iterator<Item = Rgb> + Clone, limit: usize) {
        self.is_exact = self.known.take(pixels.clone(), limit);
        if self.is_exact {
            self.colors.clone_from(&self.known.colors);
        } else {
            self.sum(pixels);
            self.cut(limit);
            self.nearest.clear();
            self.nearest.resize(1 << (3 * NEAR_BITS), UNKNOWN);
            for (i, channel) in self.channels.iter_mut().enumerate() {
                channel.clear();
                channel.extend(self.colors.iter().map(|c| c[i] as i32));
            }
        }
    }

    /// The place of the colour closest to `color`.
    pub fn index(&mut self, color: Rgb) -> u8 {
        if self.is_exact {
            return self.known.index(color).unwrap_or(0);
        }
        let drop = 8 - NEAR_BITS;
        let key = color
            .iter()
            .fold(0, |key, c| key << NEAR_BITS | (c >> drop) as usize);
        if self.nearest[key] == UNKNOWN {
            self.nearest[key] =
                self.search(color.map(|c| (c >> drop << drop) as i32 + (1 << (drop - 1))));
        }
        self.nearest[key] as u8
    }

    /// Each distance has its place in the last byte: the least one says
    /// where it is.
    fn search(&self, [r, g, b]: [i32; 3]) -> u16 {
        let square = |a: i32, b: i32| a.wrapping_sub(b).wrapping_mul(a.wrapping_sub(b));
        let [reds, greens, blues] = &self.channels;
        let distances =
            reds.iter()
                .zip(greens)
                .zip(blues)
                .zip(0i32..)
                .map(|(((cr, cg), cb), i)| {
                    square(*cr, r)
                        .wrapping_add(square(*cg, g))
                        .wrapping_add(square(*cb, b))
                        << 8
                        | i
                });
        (distances.fold(i32::MAX, i32::min) & 0xFF) as u16
    }

    /// `cells[r, g, b]` becomes the sum of all colours up to that cell.
    fn sum(&mut self, pixels: impl Iterator<Item = Rgb>) {
        self.cells.clear();
        self.cells.resize(SIDE * SIDE * SIDE, Sum::default());
        for color in pixels {
            let [r, g, b] = color.map(|c| (c >> SHIFT) as usize + 1);
            self.cells[cell(r, g, b)] += Sum::of(color);
        }
        for r in 1..SIDE {
            let mut area = [Sum::default(); SIDE];
            for g in 1..SIDE {
                let mut line = Sum::default();
                for b in 1..SIDE {
                    line += self.cells[cell(r, g, b)];
                    area[b] += line;
                    self.cells[cell(r, g, b)] = self.cells[cell(r - 1, g, b)] + area[b];
                }
            }
        }
    }

    fn cut(&mut self, limit: usize) {
        let whole = Cube {
            low: [0; 3],
            high: [SIDE - 1; 3],
        };
        let mut cubes = vec![(whole.sum(&self.cells).spread(), whole)];
        while cubes.len() < limit {
            let widest = (0..cubes.len())
                .max_by(|a, b| cubes[*a].0.total_cmp(&cubes[*b].0))
                .unwrap_or(0);
            let (spread, cube) = cubes[widest];
            if spread <= 0.0 {
                break;
            }
            match cube.halves(&self.cells) {
                Some(halves) => {
                    let [one, other] = halves.map(|c| (c.sum(&self.cells).spread(), c));
                    cubes[widest] = one;
                    cubes.push(other);
                }
                // One cell, which cannot be cut.
                None => cubes[widest].0 = 0.0,
            }
        }
        self.colors.clear();
        self.colors
            .extend(cubes.iter().map(|(_, cube)| cube.sum(&self.cells).mean()));
    }
}

fn cell(r: usize, g: usize, b: usize) -> usize {
    (r * SIDE + g) * SIDE + b
}

/// Some colours together: how many, their sum, and that of their squares.
#[derive(Clone, Copy, Default)]
struct Sum {
    count: f64,
    rgb: [f64; 3],
    squares: f64,
}

impl Sum {
    fn of(color: Rgb) -> Sum {
        let rgb = color.map(f64::from);
        Sum {
            count: 1.0,
            rgb,
            squares: rgb.iter().map(|c| c * c).sum(),
        }
    }

    /// The square of the sum over the count: the more, the closer the
    /// colours are to their mean.
    fn weight(&self) -> f64 {
        if self.count > 0.0 {
            self.rgb.iter().map(|c| c * c).sum::<f64>() / self.count
        } else {
            0.0
        }
    }

    /// The squared distances of all colours from their mean.
    fn spread(&self) -> f64 {
        self.squares - self.weight()
    }

    fn mean(&self) -> Rgb {
        self.rgb.map(|c| {
            if self.count > 0.0 {
                (c / self.count).round() as u8
            } else {
                0
            }
        })
    }
}

impl Add for Sum {
    type Output = Sum;
    fn add(self, o: Sum) -> Sum {
        Sum {
            count: self.count + o.count,
            rgb: std::array::from_fn(|i| self.rgb[i] + o.rgb[i]),
            squares: self.squares + o.squares,
        }
    }
}

impl Sub for Sum {
    type Output = Sum;
    fn sub(self, o: Sum) -> Sum {
        Sum {
            count: self.count - o.count,
            rgb: std::array::from_fn(|i| self.rgb[i] - o.rgb[i]),
            squares: self.squares - o.squares,
        }
    }
}

impl AddAssign for Sum {
    fn add_assign(&mut self, o: Sum) {
        *self = *self + o;
    }
}

/// The cells after `low` up to `high`, in each channel.
#[derive(Clone, Copy)]
struct Cube {
    low: [usize; 3],
    high: [usize; 3],
}

impl Cube {
    fn sum(&self, cells: &[Sum]) -> Sum {
        let ([r0, g0, b0], [r1, g1, b1]) = (self.low, self.high);
        let at = |r, g, b| cells[cell(r, g, b)];
        (at(r1, g1, b1) - at(r1, g1, b0) - at(r1, g0, b1) + at(r1, g0, b0))
            - (at(r0, g1, b1) - at(r0, g1, b0) - at(r0, g0, b1) + at(r0, g0, b0))
    }

    /// Cut where both halves are closest to their means; None for colours
    /// that are all in one cell.
    fn halves(&self, cells: &[Sum]) -> Option<[Cube; 2]> {
        let whole = self.sum(cells);
        let mut best: Option<(f64, [Cube; 2])> = None;
        for channel in 0..3 {
            for at in self.low[channel] + 1..self.high[channel] {
                let mut halves = [*self; 2];
                halves[0].high[channel] = at;
                halves[1].low[channel] = at;
                let one = halves[0].sum(cells);
                let other = whole - one;
                if one.count <= 0.0 || other.count <= 0.0 {
                    continue;
                }
                let weight = one.weight() + other.weight();
                if best.is_none_or(|(b, _)| weight > b) {
                    best = Some((weight, halves));
                }
            }
        }
        best.map(|(_, halves)| halves)
    }
}

const SLOTS: usize = 1024;

/// Up to 256 colours and their places.
struct Known {
    colors: Vec<Rgb>,
    slots: [(u32, u8); SLOTS],
}

impl Default for Known {
    fn default() -> Self {
        Known {
            colors: Vec::new(),
            slots: [(0, 0); SLOTS],
        }
    }
}

impl Known {
    /// Takes the colours of `pixels`; false when there are more than `limit`.
    fn take(&mut self, pixels: impl Iterator<Item = Rgb>, limit: usize) -> bool {
        self.colors.clear();
        self.slots.fill((0, 0));
        let mut last = None;
        for color in pixels {
            if last == Some(color) {
                continue;
            }
            last = Some(color);
            let slot = self.slot(color);
            if self.slots[slot].0 != 0 {
                continue;
            }
            if self.colors.len() == limit {
                return false;
            }
            self.slots[slot] = (Self::key(color), self.colors.len() as u8);
            self.colors.push(color);
        }
        true
    }

    fn index(&self, color: Rgb) -> Option<u8> {
        let (key, place) = self.slots[self.slot(color)];
        (key != 0).then_some(place)
    }

    /// Never 0, which is an empty slot.
    fn key([r, g, b]: Rgb) -> u32 {
        u32::from_be_bytes([1, r, g, b])
    }

    /// Where `color` is, or would be.
    fn slot(&self, color: Rgb) -> usize {
        let key = Self::key(color);
        let mut slot = (key.wrapping_mul(0x9E37_79B1) >> 22) as usize;
        while self.slots[slot].0 != 0 && self.slots[slot].0 != key {
            slot = (slot + 1) % SLOTS;
        }
        slot
    }
}
