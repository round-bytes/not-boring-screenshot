//! Per-line descriptions of a frame, and the comparison of two lines that
//! stitching is built on.
//!
//! A line is a row (vertical axis) or a column (horizontal axis). It is
//! reduced to `CELLS` equal cells of mean luma, after skipping `EDGE_SKIP`
//! pixels at both ends of lines long enough to have a scroll bar or a window
//! edge there. Two lines match when nearly all their cells agree, which
//! tolerates a scroll bar thumb, a caret and one level of noise.

use std::ops::Range;
use std::sync::{Mutex, PoisonError};

/// Cells per line.
pub(crate) const CELLS: usize = 32;
/// Pixels skipped at both ends of a line longer than `SKIP_ABOVE`.
const EDGE_SKIP: usize = 32;
const SKIP_ABOVE: usize = 256;
/// Two cells agree when their means differ by this much or less...
const CELL_TOLERANCE: u8 = 4;
/// ...and two lines match when this many of their cells agree.
const MIN_AGREEING_CELLS: usize = 28;
/// So two matching lines disagree in at most this many cells, and a line
/// that differs from the one before it in more is informative.
pub(crate) const MAX_DISAGREEING: u32 = (CELLS - MIN_AGREEING_CELLS) as u32;

#[derive(Clone, Copy, Debug, PartialEq, Eq, Hash)]
pub enum Axis {
    Vertical,
    Horizontal,
}

/// One description per line along the axis, in order.
#[derive(Clone, Debug, Default)]
pub struct Lines {
    cells: Vec<[u8; CELLS]>,
    /// Four values per line, each the mean of eight cells.
    coarse: Vec<[u8; 4]>,
    /// The cells in which a line disagrees with the line before it, one
    /// bit per cell; none for the first line.
    changes: Vec<u32>,
    /// Whether a line differs from the line before it. The first line has
    /// nothing before it and is not informative.
    informative: Vec<bool>,
    /// `informative_before[i]`: informative lines among `0..i`.
    informative_before: Vec<u32>,
    /// Whether the frame repeats within itself, by each way of comparing
    /// lines asked about (`repeating`).
    repeating: Answers,
}

/// Answers kept by key.
#[derive(Debug, Default)]
struct Answers(Mutex<Vec<(u64, bool)>>);

impl Clone for Answers {
    fn clone(&self) -> Answers {
        Answers(Mutex::new(
            self.0
                .lock()
                .unwrap_or_else(PoisonError::into_inner)
                .clone(),
        ))
    }
}

impl Lines {
    /// Describes a BGRA frame of `width` × `height` pixels, rows without
    /// padding. A buffer of any other length gives no lines.
    pub fn of(bgra: &[u8], width: u32, height: u32, axis: Axis) -> Lines {
        let (w, h) = (width as usize, height as usize);
        if w == 0 || h == 0 || bgra.len() as u64 != w as u64 * h as u64 * 4 {
            return Lines::default();
        }
        let cells = match axis {
            Axis::Vertical => row_cells(bgra, w, h),
            Axis::Horizontal => column_cells(bgra, w, h),
        };
        Lines::from_cells(cells)
    }

    fn from_cells(cells: Vec<[u8; CELLS]>) -> Lines {
        let coarse = cells
            .iter()
            .map(|c| {
                std::array::from_fn(|q| {
                    (c[q * 8..q * 8 + 8]
                        .iter()
                        .map(|&v| u32::from(v))
                        .sum::<u32>()
                        / 8) as u8
                })
            })
            .collect();
        let changes: Vec<u32> = (0..cells.len())
            .map(|i| {
                if i == 0 {
                    0
                } else {
                    disagreeing(&cells[i], &cells[i - 1])
                }
            })
            .collect();
        let informative: Vec<bool> = changes
            .iter()
            .map(|c| c.count_ones() > MAX_DISAGREEING)
            .collect();
        let mut informative_before = Vec::with_capacity(cells.len() + 1);
        let mut count = 0u32;
        informative_before.push(0);
        for &inf in &informative {
            count += u32::from(inf);
            informative_before.push(count);
        }
        Lines {
            cells,
            coarse,
            changes,
            informative,
            informative_before,
            repeating: Answers::default(),
        }
    }

    pub fn len(&self) -> usize {
        self.cells.len()
    }

    pub fn is_empty(&self) -> bool {
        self.cells.is_empty()
    }

    pub(crate) fn cells(&self, i: usize) -> &[u8; CELLS] {
        &self.cells[i]
    }

    pub(crate) fn coarse_all(&self) -> &[[u8; 4]] {
        &self.coarse
    }

    pub(crate) fn is_informative(&self, i: usize) -> bool {
        self.informative[i]
    }

    /// The cells in which line `i` disagrees with the line before it.
    pub(crate) fn changes(&self, i: usize) -> u32 {
        self.changes[i]
    }

    /// Informative lines in `range`.
    pub(crate) fn informative_in(&self, range: Range<usize>) -> usize {
        (self.informative_before[range.end] - self.informative_before[range.start]) as usize
    }

    /// Whether the frame repeats within itself when its lines are compared
    /// in the way `key` names, found by `find` the first time and kept: a
    /// frame is estimated against twice, as the new frame and then as the
    /// reference.
    pub(crate) fn repeating(&self, key: u64, find: impl FnOnce() -> bool) -> bool {
        let mut answers = self
            .repeating
            .0
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        if let Some(&(_, answer)) = answers.iter().find(|(k, _)| *k == key) {
            return answer;
        }
        let answer = find();
        answers.push((key, answer));
        answer
    }
}

/// Whether two line descriptions match.
pub(crate) fn lines_match(a: &[u8; CELLS], b: &[u8; CELLS]) -> bool {
    a.iter()
        .zip(b)
        .filter(|(x, y)| x.abs_diff(**y) <= CELL_TOLERANCE)
        .count()
        >= MIN_AGREEING_CELLS
}

/// The cells in which two line descriptions disagree, one bit per cell.
pub(crate) fn disagreeing(a: &[u8; CELLS], b: &[u8; CELLS]) -> u32 {
    let mut bits = 0u32;
    for k in 0..CELLS {
        bits |= u32::from(a[k].abs_diff(b[k]) > CELL_TOLERANCE) << k;
    }
    bits
}

/// How many of the cells with a 1 in `kept` disagree in two line
/// descriptions: the cells of `disagreeing` in `kept`, counted, in a form
/// the compiler can vectorize.
pub(crate) fn disagreeing_in(a: &[u8; CELLS], b: &[u8; CELLS], kept: &[u8; CELLS]) -> u32 {
    let off: [u8; CELLS] = std::array::from_fn(|k| {
        u8::from(a[k].max(b[k]) - a[k].min(b[k]) > CELL_TOLERANCE) & kept[k]
    });
    off.iter().sum::<u8>().into()
}

/// The pixel range of each cell along a line of `len` pixels. Lines shorter
/// than `CELLS` pixels repeat pixels rather than leave a cell empty.
fn cell_bounds(len: usize) -> [Range<usize>; CELLS] {
    let (start, end) = if len > SKIP_ABOVE {
        (EDGE_SKIP, len - EDGE_SKIP)
    } else {
        (0, len)
    };
    let span = end - start;
    std::array::from_fn(|k| {
        let lo = start + k * span / CELLS;
        let hi = (start + (k + 1) * span / CELLS).max(lo + 1);
        lo..hi
    })
}

/// Mean luma, `(54·R + 183·G + 19·B) >> 8`, of `n` pixels whose channel
/// sums are `sum` (B, G, R, A).
fn mean_luma(sum: [u32; 4], n: usize) -> u8 {
    let weighted = 19 * u64::from(sum[0]) + 183 * u64::from(sum[1]) + 54 * u64::from(sum[2]);
    (weighted / (256 * n as u64)) as u8
}

fn row_cells(bgra: &[u8], w: usize, h: usize) -> Vec<[u8; CELLS]> {
    let bounds = cell_bounds(w);
    bgra.chunks_exact(w * 4)
        .take(h)
        .map(|row| {
            let pixels = row.as_chunks::<4>().0;
            std::array::from_fn(|k| {
                let range = bounds[k].clone();
                let n = range.len();
                let mut sum = [0u32; 4];
                for px in &pixels[range] {
                    for c in 0..4 {
                        sum[c] += u32::from(px[c]);
                    }
                }
                mean_luma(sum, n)
            })
        })
        .collect()
}

/// Columns: each cell's rows are summed into one accumulator per column, a
/// row at a time, so the frame is read in memory order.
fn column_cells(bgra: &[u8], w: usize, h: usize) -> Vec<[u8; CELLS]> {
    let bounds = cell_bounds(h);
    let mut cells = vec![[0u8; CELLS]; w];
    let mut sums = vec![[0u32; 4]; w];
    for (k, range) in bounds.iter().enumerate() {
        sums.fill([0; 4]);
        for y in range.clone() {
            let row = bgra[y * w * 4..(y + 1) * w * 4].as_chunks::<4>().0;
            for (sum, px) in sums.iter_mut().zip(row) {
                for c in 0..4 {
                    sum[c] += u32::from(px[c]);
                }
            }
        }
        for (cell, sum) in cells.iter_mut().zip(&sums) {
            cell[k] = mean_luma(*sum, range.len());
        }
    }
    cells
}

#[cfg(test)]
mod tests {
    use super::*;

    fn solid(w: u32, h: u32, bgr: [u8; 3]) -> Vec<u8> {
        (0..w * h)
            .flat_map(|_| [bgr[0], bgr[1], bgr[2], 255])
            .collect()
    }

    #[test]
    fn a_line_per_row_or_column() {
        let frame = solid(300, 20, [10, 20, 30]);
        assert_eq!(Lines::of(&frame, 300, 20, Axis::Vertical).len(), 20);
        assert_eq!(Lines::of(&frame, 300, 20, Axis::Horizontal).len(), 300);
    }

    #[test]
    fn a_wrong_buffer_gives_no_lines() {
        assert!(Lines::of(&[0; 15], 2, 2, Axis::Vertical).is_empty());
        assert!(Lines::of(&[], 0, 0, Axis::Horizontal).is_empty());
    }

    #[test]
    fn cells_hold_mean_luma() {
        // Pure green: (183 · 200) >> 8 = 142.
        let lines = Lines::of(&solid(40, 3, [0, 200, 0]), 40, 3, Axis::Vertical);
        assert!(lines.cells(1).iter().all(|&v| v == 142));
        assert_eq!(lines.coarse_all()[1], [142; 4]);
        assert!(
            !lines.is_informative(1),
            "a flat line matches the one before it"
        );
    }

    #[test]
    fn edges_are_skipped_only_on_long_lines() {
        // A dark stripe in the first 32 columns.
        for (w, seen) in [(400u32, false), (200, true)] {
            let mut frame = solid(w, 2, [255, 255, 255]);
            for y in 0..2 {
                for x in 0..32 {
                    let i = ((y * w + x) * 4) as usize;
                    frame[i..i + 3].copy_from_slice(&[0, 0, 0]);
                }
            }
            let lines = Lines::of(&frame, w, 2, Axis::Vertical);
            assert_eq!(lines.cells(0)[0] < 255, seen, "width {w}");
        }
    }

    #[test]
    fn tiny_frames_have_lines() {
        let lines = Lines::of(&solid(1, 1, [9, 9, 9]), 1, 1, Axis::Vertical);
        assert_eq!(lines.len(), 1);
        assert_eq!(lines.informative_in(0..1), 0);
    }

    #[test]
    fn lines_match_with_four_cells_off() {
        let a = [100u8; CELLS];
        let mut b = a;
        b[..4].fill(200);
        b[4..].iter_mut().for_each(|v| *v += 4);
        assert!(lines_match(&a, &b));
        b[4] = 200;
        assert!(!lines_match(&a, &b));
    }

    #[test]
    fn disagreeing_names_the_cells_off_by_more_than_four() {
        let a = [100u8; CELLS];
        let mut b = a;
        b[0] = 105;
        b[5] = 95;
        b[7] = 104;
        b[31] = 0;
        assert_eq!(disagreeing(&a, &b), 1 | 1 << 5 | 1 << 31);
        // A line is informative when it disagrees with the one before it in
        // more cells than a match allows.
        let lines = Lines::from_cells(vec![a, a, b]);
        assert_eq!(lines.changes(0), 0);
        assert_eq!(lines.changes(1), 0);
        assert_eq!(lines.changes(2).count_ones(), 3);
        assert!(!lines.is_informative(2));
        let mut c = b;
        c[10..12].fill(0);
        let lines = Lines::from_cells(vec![a, c]);
        assert_eq!(lines.changes(1).count_ones(), 5);
        assert!(lines.is_informative(1));
    }
}
