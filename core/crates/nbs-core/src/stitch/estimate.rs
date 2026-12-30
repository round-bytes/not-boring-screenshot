//! Fixed bands and the displacement between two frames.
//!
//! Lines that match at the same index from either end are fixed bands. In
//! the moving band between them every displacement that leaves enough
//! overlap is ranked by a cheap coarse comparison; the best few are scored
//! by the share of informative lines that match. A displacement is reported
//! only when it is clearly the best and nothing else is seen to fit as
//! well; anything less is `Ambiguous` or `NoMatch`, never a guess.
//!
//! Details beyond those rules:
//! - A line pair counts towards a score, and towards a displacement's
//!   informative lines, when either line is informative, so detail in one
//!   frame that the other lacks counts against the match.
//! - Either frame having too few informative lines in the moving band is
//!   `Ambiguous`: a blank frame says nothing about where it belongs.
//! - Frames that match at the same index are `None` only when the search
//!   confirms 0 as the one displacement; a blank or evenly repeating frame
//!   is the same whether or not it moved, so it is `Ambiguous`. A clear
//!   best displacement of 0 is `None` too, never `By(0)`.
//!
//! When no candidate reaches the normal score, a fallback looks past a
//! column band that keeps changing: a playing video, an animated advert or
//! sidebar, up to about a third of the width and at any height. The window
//! of at most 12 consecutive cells that holds the most disagreements over
//! the overlap is set aside, and a line matches when at most 2 of its
//! other cells disagree. What is left must still hold enough informative
//! lines (counted in the cells kept) and score 0.95 or more.
//!
//! Content that repeats down the page (cards, list rows, table rows) fits
//! every repeat as well as the true displacement, and a region that keeps
//! changing can hide every repeat but a wrong one. So whichever pass chose
//! a displacement, it must also be unique (`unique`):
//! - The candidates are the best few displacements of the coarse ranking
//!   and its best few distinct places, each with its neighbours, since the
//!   best few displacements can all be neighbours of one place.
//! - A displacement with too few informative lines to be chosen still
//!   counts as a rival, down to `MIN_INFORMATIVE`.
//! - No candidate may fit as well once up to 24 cells, or up to 2 runs of
//!   non-matching lines of any length, are set aside where it disagrees.
//! - No other displacement in reach may fit as well by the rule that
//!   decided: a repeating page ties the coarse ranking, which can then
//!   leave every repeat out of the candidates.
//! - When either frame repeats within itself by the rule that decided
//!   (`twins`), no other displacement in reach may fit as well with cells
//!   or runs set aside either; the whole frame, fixed bands included, may
//!   not fit at another displacement by that rule, since lines that match
//!   at the same index can be content that moved by a repeat; and the
//!   lines that decided must not fit lines of their own frame as well, in
//!   either frame: then they would fit another displacement as well, had
//!   the other frame shown those lines, which it cannot when the true
//!   displacement leaves no overlap.
//!
//! Rows of a table share rules, padding and columns, so with their text set
//! aside any two look the same. Setting aside stands for a region that
//! keeps changing, so it is not free: a line that visibly differs in the
//! cells kept counts against the rival, and two lines of a frame that are
//! both the same in the other frame are compared in full. A frame can still
//! show rows, unseen in the other frame, that differ only where a video
//! could be, and then nothing is placed: some captures of such a table end
//! early.
//!
//! Each of these needs `MIN_INFORMATIVE` informative lines to see a rival.
//! A repeating page with a region that keeps changing and covers all but
//! fewer than that of every other repeat's overlap is still placed at the
//! one repeat it leaves uncovered. So is a page whose repeats are exact only
//! every second time, every second row a line lower, when the true overlap
//! and the exact repeats within the frames hold fewer than that, and so is
//! a page that is the same again only further on than the frame is long,
//! after a step that leaves too little overlap to be found. The tests
//! `known_limit_*` hold a case of each.
//!
//! A changing band as wide as the frame is not looked past. Setting aside
//! runs of rows instead of cells placed a wrong repeat of a repeating page
//! in random checks, however its rivals were sought: with the band hiding
//! the true overlap, the frames fit the wrong repeat and nothing else.

use std::cmp::Reverse;
use std::ops::Range;

use super::lines::{CELLS, Lines, MAX_DISAGREEING, disagreeing, disagreeing_in, lines_match};

/// Each fixed band is at most a third of the frame, so the moving band is
/// never under a third.
const BAND_DIVISOR: usize = 3;
/// When this many percent of all lines match at the same index, the
/// content did not move (once the search agrees).
const STILL_PERCENT: usize = 98;
/// A displacement must leave `max(MIN_OVERLAP, band / OVERLAP_DIVISOR)`
/// lines of overlap...
const MIN_OVERLAP: usize = 24;
const OVERLAP_DIVISOR: usize = 8;
/// ...holding `max(MIN_INFORMATIVE, band / INFORMATIVE_DIVISOR)`
/// informative lines.
pub(super) const MIN_INFORMATIVE: usize = 8;
const INFORMATIVE_DIVISOR: usize = 20;
/// Displacements passed from the coarse pass to the fine pass.
const FINE_CANDIDATES: usize = 8;
/// The best fine score must reach this...
const MIN_SCORE: f32 = 0.90;
/// ...and no displacement more than `RIVAL_DISTANCE` lines away may come
/// within `RIVAL_MARGIN` of it.
const RIVAL_MARGIN: f32 = 0.02;
const RIVAL_DISTANCE: i32 = 2;
/// The fallback's score, stricter than `MIN_SCORE`.
const FALLBACK_MIN_SCORE: f32 = 0.95;
/// The fallback sets aside at most this many consecutive cells...
const MAX_IGNORED_CELLS: usize = 12;
/// ...and then a line matches when at most this many other cells disagree.
const FALLBACK_DISAGREEING: u32 = 2;
/// For finding rivals only, all but this many cells may be set aside...
const RIVAL_KEPT_CELLS: usize = 8;
/// ...or this many runs of non-matching lines, of any length.
const MAX_ASIDE_RUNS: usize = 2;

/// Lines at each end that stay put while the content between them moves:
/// a header, a footer, a toolbar.
#[derive(Clone, Copy, Debug, Default, PartialEq, Eq)]
pub struct Bands {
    pub head: usize,
    pub tail: usize,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Motion {
    /// The content did not move.
    None,
    /// The content of `cur` line `i` equals `reference` line `i + d`.
    By(i32),
    /// Nothing to decide on: too few informative lines, or more than one
    /// displacement fits equally well.
    Ambiguous,
    /// No displacement fits.
    NoMatch,
}

/// How the content moved from `reference` to `cur`, two frames of the same
/// size described along the same axis.
pub fn estimate(reference: &Lines, cur: &Lines) -> (Bands, Motion) {
    let e = estimate_scored(reference, cur, true);
    (e.bands, e.motion)
}

/// An estimate with the best fine score behind it (0 when there was
/// none), so the estimates of two axes can be compared. `with_fallback`
/// false skips the fallback, which then never decides.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Estimate {
    pub bands: Bands,
    pub motion: Motion,
    pub score: f32,
    /// Decided by a fallback rather than the normal score.
    pub fallback: bool,
}

pub(crate) fn estimate_scored(reference: &Lines, cur: &Lines, with_fallback: bool) -> Estimate {
    let n = reference.len();
    if n == 0 || cur.len() != n {
        return Estimate {
            bands: Bands::default(),
            motion: Motion::Ambiguous,
            score: 0.0,
            fallback: false,
        };
    }
    let same: Vec<bool> = (0..n)
        .map(|i| lines_match(reference.cells(i), cur.cells(i)))
        .collect();
    let limit = n / BAND_DIVISOR;
    let head = same.iter().take_while(|&&s| s).count().min(limit);
    let tail = same.iter().rev().take_while(|&&s| s).count().min(limit);
    let bands = Bands { head, tail };
    let band = head..n - tail;
    let need = MIN_INFORMATIVE.max(band.len() / INFORMATIVE_DIVISOR);
    if reference.informative_in(band.clone()) < need || cur.informative_in(band.clone()) < need {
        return Estimate {
            bands,
            motion: Motion::Ambiguous,
            score: 0.0,
            fallback: false,
        };
    }
    let (found, score, fallback) = search(reference, cur, band, need, with_fallback);
    let still = same.iter().filter(|&&s| s).count() * 100 >= STILL_PERCENT * n;
    let motion = match found {
        Motion::By(0) => Motion::None,
        _ if still => Motion::Ambiguous,
        m => m,
    };
    Estimate {
        bands,
        motion,
        score,
        fallback,
    }
}

/// The `cur` lines whose counterparts at `i + d` are also in `band`.
fn overlap(band: &Range<usize>, d: i32) -> Range<usize> {
    let lo = band.start as i64 + i64::from(-d).max(0);
    let hi = band.end as i64 - i64::from(d).max(0);
    lo as usize..(hi.max(lo)) as usize
}

fn shifted(range: &Range<usize>, d: i32) -> Range<usize> {
    let lo = (range.start as i64 + i64::from(d)) as usize;
    lo..lo + range.len()
}

struct Scored {
    d: i32,
    score: f32,
    /// Mean summed cell difference over the counted lines; breaks ties
    /// between neighbouring displacements in favour of the exact one.
    difference: f32,
    /// Enough informative lines to be chosen; one without can still be a
    /// rival.
    eligible: bool,
}

/// What scoring the candidates decided.
enum Verdict {
    /// This displacement, clearly, with its score.
    Clear(i32, f32),
    /// The best scored enough, but so did a rival.
    Rival(f32),
    /// None scored enough; the best score.
    Short(f32),
    /// None had enough informative lines.
    NoEvidence,
}

fn verdict(scored: &[Scored], min_score: f32) -> Verdict {
    let Some(best) = scored.iter().filter(|s| s.eligible).max_by(|a, b| {
        a.score
            .total_cmp(&b.score)
            .then(b.difference.total_cmp(&a.difference))
    }) else {
        return Verdict::NoEvidence;
    };
    if best.score < min_score {
        return Verdict::Short(best.score);
    }
    let rival = scored
        .iter()
        .any(|s| (s.d - best.d).abs() > RIVAL_DISTANCE && s.score >= best.score - RIVAL_MARGIN);
    if rival {
        Verdict::Rival(best.score)
    } else {
        Verdict::Clear(best.d, best.score)
    }
}

/// The displacement within `band`, as `By`, `Ambiguous` or `NoMatch`, with
/// the best score and whether the fallback decided it.
fn search(
    reference: &Lines,
    cur: &Lines,
    band: Range<usize>,
    need: usize,
    with_fallback: bool,
) -> (Motion, f32, bool) {
    let len = band.len();
    let min_overlap = MIN_OVERLAP.max(len / OVERLAP_DIVISOR);
    if len < min_overlap {
        return (Motion::Ambiguous, 0.0, false);
    }
    let reach = (len - min_overlap) as i32;
    let ranked = ranked(reference, cur, &band, reach, need);
    let candidates = candidates(&ranked, reach);

    // Fine pass.
    let scored: Vec<Scored> = candidates
        .iter()
        .filter_map(|&d| fine(reference, cur, &band, d, need))
        .collect();
    match verdict(&scored, MIN_SCORE) {
        Verdict::Clear(d, score) => {
            let motion = if unique(
                reference,
                cur,
                &band,
                d,
                score,
                NORMAL,
                &candidates,
                reach,
                need,
            ) {
                Motion::By(d)
            } else {
                Motion::Ambiguous
            };
            (motion, score, false)
        }
        Verdict::Rival(score) => (Motion::Ambiguous, score, false),
        Verdict::NoEvidence => (Motion::Ambiguous, 0.0, false),
        Verdict::Short(score) => match with_fallback
            .then(|| fallback(reference, cur, &band, &candidates, reach, need))
            .flatten()
        {
            Some((motion, score)) => (motion, score, true),
            None => (Motion::NoMatch, score, false),
        },
    }
}

/// Coarse pass: the displacements within `reach`, best first, each with
/// whether its overlap holds `need` informative lines. Every second line of
/// `cur` is compared with the reference, and displacements are ranked by the
/// mean difference per line compared, so small overlaps are not favoured.
/// An overlap whose lines in both frames together hold fewer than
/// `MIN_INFORMATIVE` informative lines is not ranked at all.
fn ranked(
    reference: &Lines,
    cur: &Lines,
    band: &Range<usize>,
    reach: i32,
    need: usize,
) -> Vec<(i32, bool)> {
    let mut ranked: Vec<(u64, u32, i32, bool)> = Vec::with_capacity(2 * reach as usize + 1);
    for d in -reach..=reach {
        let lines = overlap(band, d);
        let theirs = shifted(&lines, d);
        let informative =
            cur.informative_in(lines.clone()) + reference.informative_in(theirs.clone());
        if informative < MIN_INFORMATIVE {
            continue;
        }
        let ours = &cur.coarse_all()[lines];
        let theirs = &reference.coarse_all()[theirs];
        let (mut sum, mut count) = (0u64, 0u64);
        for (a, b) in ours.iter().zip(theirs).step_by(2) {
            sum += a
                .iter()
                .zip(b)
                .map(|(x, y)| u64::from(x.abs_diff(*y)))
                .sum::<u64>();
            count += 1;
        }
        ranked.push((
            (sum << 10) / count.max(1),
            d.unsigned_abs(),
            d,
            informative >= need,
        ));
    }
    ranked.sort_unstable();
    ranked
        .into_iter()
        .map(|(_, _, d, enough)| (d, enough))
        .collect()
}

/// The displacements scored: the best `FINE_CANDIDATES` with enough
/// informative lines, and the best `FINE_CANDIDATES` distinct places of the
/// whole ranking with their neighbours, so that a rival is not crowded out
/// by the neighbours of one place.
fn candidates(ranked: &[(i32, bool)], reach: i32) -> Vec<i32> {
    let mut candidates: Vec<i32> = ranked
        .iter()
        .filter(|r| r.1)
        .take(FINE_CANDIDATES)
        .map(|r| r.0)
        .collect();
    candidates.extend(around_places(ranked.iter().map(|r| r.0), reach));
    candidates.sort_unstable();
    candidates.dedup();
    candidates
}

/// The share of informative line pairs that match at `d`; `None` under
/// `MIN_INFORMATIVE` of them, and not eligible to be chosen under `need`.
fn fine(
    reference: &Lines,
    cur: &Lines,
    band: &Range<usize>,
    d: i32,
    need: usize,
) -> Option<Scored> {
    let lines = overlap(band, d);
    let (mut counted, mut matched, mut difference) = (0usize, 0usize, 0u64);
    for i in lines {
        let j = (i as i64 + i64::from(d)) as usize;
        if !(cur.is_informative(i) || reference.is_informative(j)) {
            continue;
        }
        let (a, b) = (cur.cells(i), reference.cells(j));
        counted += 1;
        matched += usize::from(lines_match(a, b));
        difference += (0..CELLS)
            .map(|k| u64::from(a[k].abs_diff(b[k])))
            .sum::<u64>();
    }
    scored(d, counted, matched, difference, need)
}

/// The score at `d`; `None` under `MIN_INFORMATIVE` counted lines.
fn scored(d: i32, counted: usize, matched: usize, difference: u64, need: usize) -> Option<Scored> {
    (counted >= MIN_INFORMATIVE).then(|| Scored {
        d,
        score: matched as f32 / counted as f32,
        difference: difference as f32 / counted as f32,
        eligible: counted >= need,
    })
}

/// Summed difference of the cells in `kept`.
fn cell_difference(a: &[u8; CELLS], b: &[u8; CELLS], kept: u32) -> u64 {
    (0..CELLS)
        .filter(|&k| kept >> k & 1 == 1)
        .map(|k| u64::from(a[k].abs_diff(b[k])))
        .sum()
}

/// The line of the other frame that line `i` lies on at `d`.
fn at(i: usize, d: i32) -> usize {
    (i as i64 + i64::from(d)) as usize
}

/// The disagreeing cells of each overlap line at `d`.
fn masks(reference: &Lines, cur: &Lines, band: &Range<usize>, d: i32) -> Vec<u32> {
    overlap(band, d)
        .map(|i| disagreeing(cur.cells(i), reference.cells(at(i, d))))
        .collect()
}

/// The fallback: a displacement, `Ambiguous`, or `None` when it decides
/// nothing; with the best score.
fn fallback(
    reference: &Lines,
    cur: &Lines,
    band: &Range<usize>,
    candidates: &[i32],
    reach: i32,
    need: usize,
) -> Option<(Motion, f32)> {
    let mut scored: Vec<Scored> = Vec::with_capacity(candidates.len());
    let mut kept: Vec<u32> = Vec::with_capacity(candidates.len());
    for &d in candidates {
        let masks = masks(reference, cur, band, d);
        let cells = kept_cells(&masks, MAX_IGNORED_CELLS);
        let rule = Rule {
            kept: cells,
            tolerance: FALLBACK_DISAGREEING,
        };
        if let Some(s) = score_by(reference, cur, band, d, &masks, rule, None, need) {
            scored.push(s);
            kept.push(cells);
        }
    }
    match verdict(&scored, FALLBACK_MIN_SCORE) {
        Verdict::Clear(d, score) => {
            let rule = Rule {
                kept: kept[scored.iter().position(|s| s.d == d)?],
                tolerance: FALLBACK_DISAGREEING,
            };
            let unique = unique(
                reference, cur, band, d, score, rule, candidates, reach, need,
            );
            Some((
                if unique {
                    Motion::By(d)
                } else {
                    Motion::Ambiguous
                },
                score,
            ))
        }
        Verdict::Rival(score) => Some((Motion::Ambiguous, score)),
        Verdict::Short(_) | Verdict::NoEvidence => None,
    }
}

/// How two lines are compared: in the cells of `kept`, matching when at
/// most `tolerance` of them disagree, and informative when more than
/// `MAX_DISAGREEING` of them differ from the line before.
#[derive(Clone, Copy, PartialEq, Eq)]
struct Rule {
    kept: u32,
    tolerance: u32,
}

const ALL_CELLS: u32 = u32::MAX;
/// The rule of the normal score.
const NORMAL: Rule = Rule {
    kept: ALL_CELLS,
    tolerance: MAX_DISAGREEING,
};

impl Rule {
    fn changed(self, lines: &Lines, i: usize) -> bool {
        self.changed_by(lines.changes(i))
    }

    /// Whether a line that differs from the line before it in the cells of
    /// `changes` is informative.
    fn changed_by(self, changes: u32) -> bool {
        (changes & self.kept).count_ones() > MAX_DISAGREEING
    }

    /// Whether two lines that disagree in the cells of `mask` match.
    fn matches(self, mask: u32) -> bool {
        (mask & self.kept).count_ones() <= self.tolerance
    }
}

/// Whether `d`, which scored `score` with no rival among the candidates,
/// is the only displacement that fits: nothing comes within `RIVAL_MARGIN`
/// of `score` in any of the ways the module notes list. The scans of every
/// displacement and shift stop as soon as one cannot fit, and those that
/// set cells or runs aside or take in the whole frame run only when a frame
/// repeats within itself, so pages that do not repeat pay little more than
/// the check for that.
#[allow(clippy::too_many_arguments)]
fn unique(
    reference: &Lines,
    cur: &Lines,
    band: &Range<usize>,
    d: i32,
    score: f32,
    rule: Rule,
    candidates: &[i32],
    reach: i32,
    need: usize,
) -> bool {
    let target = score - RIVAL_MARGIN;
    let hidden_rival = candidates
        .iter()
        .filter(|&&c| (c - d).abs() > RIVAL_DISTANCE)
        .any(|&c| {
            let masks = masks(reference, cur, band, c);
            let columns = Rule {
                kept: kept_cells(&masks, CELLS - RIVAL_KEPT_CELLS),
                tolerance: FALLBACK_DISAGREEING,
            };
            let aside = runs_aside(&masks);
            [
                score_by(reference, cur, band, c, &masks, columns, None, need),
                score_by(reference, cur, band, c, &masks, NORMAL, Some(&aside), need),
            ]
            .into_iter()
            .flatten()
            .any(|s| s.score >= target)
        });
    if hidden_rival {
        return false;
    }
    if (-reach..=reach)
        .any(|c| (c - d).abs() > RIVAL_DISTANCE && fits_by(reference, cur, band, c, rule, target))
    {
        return false;
    }
    // Everything below finds only content that repeats, and costs more:
    // pages whose frames do not repeat within themselves skip it.
    if !(repeating(cur, rule) || repeating(reference, rule)) {
        return true;
    }
    // Lines that match at the same index can be content that moved by a
    // repeat, not fixed bands; then the true displacement may lie beyond the
    // moving band's reach. The whole frame must not fit elsewhere either.
    if band.len() < cur.len() {
        let whole = 0..cur.len();
        let reach = (whole.len() - MIN_OVERLAP.max(whole.len() / OVERLAP_DIVISOR)) as i32;
        if (-reach..=reach).any(|c| {
            (c - d).abs() > RIVAL_DISTANCE && fits_by(reference, cur, &whole, c, rule, target)
        }) {
            return false;
        }
    }
    let windows = [Windows::of(reference), Windows::of(cur)];
    let rival_anywhere = (-reach..=reach)
        .filter(|&c| (c - d).abs() > RIVAL_DISTANCE)
        .any(|c| {
            let ours = overlap(band, c);
            let theirs = shifted(&ours, c);
            let upper = Upper {
                rule: cur.informative_in(ours.clone()) + reference.informative_in(theirs.clone()),
                windows: std::array::from_fn(|w| {
                    windows[1].within(ours.clone(), w) + windows[0].within(theirs.clone(), w)
                }),
            };
            let pairs = ours.map(|i| Pair::of(cur, i, reference, at(i, c), true));
            fits_as_well(pairs, rule, target, &upper)
        });
    if rival_anywhere {
        return false;
    }
    let mut ours = vec![Seen::default(); cur.len()];
    let mut theirs = vec![Seen::default(); reference.len()];
    for i in overlap(band, d) {
        let j = at(i, d);
        let seen = Seen {
            evidence: rule.changed(cur, i) || rule.changed(reference, j),
            unchanged: rule.matches(disagreeing(cur.cells(i), reference.cells(j))),
        };
        ours[i] = seen;
        theirs[j] = seen;
    }
    !(repeats(cur, &windows[1], &ours, rule, target)
        || repeats(reference, &windows[0], &theirs, rule, target))
}

/// Whether the frames fit at `c` at least `target` by `rule`, with
/// `MIN_INFORMATIVE` lines counted; stops as soon as they cannot.
fn fits_by(
    reference: &Lines,
    cur: &Lines,
    band: &Range<usize>,
    c: i32,
    rule: Rule,
    target: f32,
) -> bool {
    let ours = overlap(band, c);
    // The rule counts no more lines than the informative ones.
    let upper = cur.informative_in(ours.clone()) + reference.informative_in(shifted(&ours, c));
    if upper < MIN_INFORMATIVE {
        return false;
    }
    let allowed = (1.0 - target) * upper as f32 + 1.0;
    let (mut counted, mut missed) = (0usize, 0usize);
    for i in ours {
        let j = at(i, c);
        if !(rule.changed(cur, i) || rule.changed(reference, j)) {
            continue;
        }
        counted += 1;
        if !rule.matches(disagreeing(cur.cells(i), reference.cells(j))) {
            missed += 1;
            if missed as f32 > allowed {
                return false;
            }
        }
    }
    counted >= MIN_INFORMATIVE && (counted - missed) as f32 / counted as f32 >= target
}

/// Whether the frame repeats within itself by `rule`, as `unique` asks
/// before its costlier checks; kept with the lines.
fn repeating(lines: &Lines, rule: Rule) -> bool {
    lines.repeating(
        u64::from(rule.kept) << 32 | u64::from(rule.tolerance),
        || twins(lines, rule),
    )
}

/// Whether, for some `p` more than `RIVAL_DISTANCE`, `MIN_INFORMATIVE` lines
/// `i` of the frame, with line `i` or `i + p` counted by `rule`, match line
/// `i + p` by `rule` and have the line before match the line before that.
///
/// This is at least as permissive as the matcher. It compares lines by the
/// rule that decided, in the same cells with the same tolerance, and counts
/// a line where a score by that rule would; and it compares every pair of
/// lines at every shift, none skipped: a pair that does not match rules out
/// only the two lines it is the line or the line before of. So two lines
/// that the rule would match to each other, and the lines before them too,
/// are seen as a repeat.
///
/// Asking that the lines before match as well is stricter than the matcher,
/// which takes one line at a time: the blank line after each line of text
/// counts and matches every other, all down a page of evenly spaced text,
/// which does not repeat; the lines of text before them do not match.
fn twins(lines: &Lines, rule: Rule) -> bool {
    let n = lines.len();
    let kept: [u8; CELLS] = std::array::from_fn(|k| (rule.kept >> k & 1) as u8);
    // `rule.matches`, of the same cells.
    let alike = |i: usize, j: usize| {
        disagreeing_in(lines.cells(i), lines.cells(j), &kept) <= rule.tolerance
    };
    let counts = |i: usize, p: usize| rule.changed(lines, i) || rule.changed(lines, i + p);
    for p in RIVAL_DISTANCE as usize + 1..n {
        let mut found = 0;
        // Line i counts with lines i - 1 and i alike to theirs, for i in
        // 1..n - p. Each even x is one of the two for i = x and i = x + 1.
        for x in (0..n - p).step_by(2) {
            if !alike(x, x + p) {
                continue;
            }
            let at_x = x >= 1 && counts(x, p) && alike(x - 1, x - 1 + p);
            let at_next = x + 1 < n - p && counts(x + 1, p) && alike(x + 1, x + 1 + p);
            found += usize::from(at_x) + usize::from(at_next);
            if found >= MIN_INFORMATIVE {
                return true;
            }
        }
    }
    false
}

/// What the chosen displacement showed of a line.
#[derive(Clone, Copy, Default)]
struct Seen {
    /// It counted towards the score.
    evidence: bool,
    /// It is the same in both frames, so nothing that keeps changing covers
    /// it.
    unchanged: bool,
}

/// Whether the evidence lines of a frame repeat within it: whether, for
/// some `p` more than `RIVAL_DISTANCE`, the pairs of lines `p` apart with an
/// evidence line on either side fit at least `target` in one of the ways
/// rivals are sought. As between frames, a pair counts when either line is
/// informative, so a line that only resembles the lines after it, as the
/// inside of a glyph does, is no repeat. The partner lines may lie
/// anywhere in the frame, fixed bands included, and `p` need not be in
/// reach: a band that matched at the same index may itself be a repeat, and
/// a repeat the other frame cannot show is the one this looks for. Two lines
/// that are both unchanged between the frames are compared as they are, with
/// nothing set aside: no changing region hides how they differ.
fn repeats(lines: &Lines, windows: &Windows, seen: &[Seen], rule: Rule, target: f32) -> bool {
    let n = lines.len();
    let (Some(first), Some(last)) = (
        seen.iter().position(|s| s.evidence),
        seen.iter().rposition(|s| s.evidence),
    ) else {
        return false;
    };
    let mut evidence_before = Vec::with_capacity(n + 1);
    evidence_before.push(0usize);
    for s in seen {
        evidence_before.push(evidence_before.last().unwrap() + usize::from(s.evidence));
    }
    let count = |r: &Range<usize>| evidence_before[r.end] - evidence_before[r.start];
    let most = n as i32 - 1;
    (-most..=most)
        .filter(|p| p.abs() > RIVAL_DISTANCE)
        .any(|p| {
            // Lines i with i and i + p in the frame and one of them evidence.
            let lo = (first as i64)
                .min(first as i64 - i64::from(p))
                .max(0)
                .max(-i64::from(p));
            let hi = (last as i64 + 1)
                .max(last as i64 + 1 - i64::from(p))
                .min(n as i64)
                .min(n as i64 - i64::from(p));
            if hi <= lo {
                return false;
            }
            let firsts = lo as usize..hi as usize;
            let seconds = shifted(&firsts, p);
            let compared = count(&firsts) + count(&seconds);
            let upper = Upper {
                rule: compared.min(
                    lines.informative_in(firsts.clone()) + lines.informative_in(seconds.clone()),
                ),
                windows: std::array::from_fn(|w| {
                    compared
                        .min(windows.within(firsts.clone(), w) + windows.within(seconds.clone(), w))
                }),
            };
            let pairs = firsts.map(|i| {
                let j = at(i, p);
                Pair {
                    unchanged: seen[i].unchanged && seen[j].unchanged,
                    ..Pair::of(lines, i, lines, j, seen[i].evidence || seen[j].evidence)
                }
            });
            fits_as_well(pairs, rule, target, &upper)
        })
}

/// The column windows set aside in seeking rivals: each of the
/// `CELLS - RIVAL_KEPT_CELLS` consecutive cells starting at cell `w`, for
/// every `w` that fits.
const WINDOWS: usize = RIVAL_KEPT_CELLS + 1;

/// The cells kept when window `w` is set aside.
fn window_kept(w: usize) -> u32 {
    !((((1u64 << (CELLS - RIVAL_KEPT_CELLS)) - 1) << w) as u32)
}

/// Per frame, how many lines before each line are informative in the cells
/// kept by each window.
struct Windows(Vec<[u32; WINDOWS]>);

impl Windows {
    fn of(lines: &Lines) -> Windows {
        let mut before = Vec::with_capacity(lines.len() + 1);
        let mut count = [0u32; WINDOWS];
        before.push(count);
        for i in 0..lines.len() {
            for (w, c) in count.iter_mut().enumerate() {
                *c += u32::from(columns_rule(w).changed(lines, i));
            }
            before.push(count);
        }
        Windows(before)
    }

    fn within(&self, range: Range<usize>, w: usize) -> usize {
        (self.0[range.end][w] - self.0[range.start][w]) as usize
    }
}

fn columns_rule(w: usize) -> Rule {
    Rule {
        kept: window_kept(w),
        tolerance: FALLBACK_DISAGREEING,
    }
}

/// Two lines compared in seeking rivals.
#[derive(Clone, Copy)]
struct Pair {
    /// The cells in which they disagree.
    disagree: u32,
    /// The cells in which each differs from the line before it.
    changes: [u32; 2],
    /// Whether the pair is compared at all; one that is not still joins or
    /// separates runs of non-matching pairs.
    compared: bool,
    /// Whether both lines are known not to lie under a changing region.
    unchanged: bool,
}

impl Pair {
    fn of(a: &Lines, i: usize, b: &Lines, j: usize, compared: bool) -> Pair {
        Pair {
            disagree: disagreeing(a.cells(i), b.cells(j)),
            changes: [a.changes(i), b.changes(j)],
            compared,
            unchanged: false,
        }
    }

    fn counts(self, rule: Rule) -> bool {
        self.compared && (rule.changed_by(self.changes[0]) || rule.changed_by(self.changes[1]))
    }
}

/// At most how many pairs can count: by the rule that decided (and by the
/// normal rule, which counts no more), and with each window set aside.
struct Upper {
    rule: usize,
    windows: [usize; WINDOWS],
}

/// Whether `pairs`, in order, fit at least `target` in one of the ways
/// rivals are sought, each with at least `MIN_INFORMATIVE` pairs counted:
/// - by `rule`;
/// - with any window of cells set aside (`WINDOWS`), at most
///   `FALLBACK_DISAGREEING` other cells disagreeing. A pair that counts by
///   the normal rule and disagrees in more of the cells kept is a miss, even
///   when too few of those cells change for it to count there;
/// - by the normal rule, with the `MAX_ASIDE_RUNS` runs of consecutive
///   non-matching pairs that hold the most counted pairs set aside.
///
/// Setting aside stands for a region that keeps changing, so an `unchanged`
/// pair that does not match by `rule` is a miss in every way.
///
/// The scan stops as soon as no way can still fit, given that at most
/// `upper` pairs can count in each.
fn fits_as_well(
    pairs: impl IntoIterator<Item = Pair>,
    rule: Rule,
    target: f32,
    upper: &Upper,
) -> bool {
    // More misses than this and a way cannot reach `target`; one over, so
    // that rounding never stops a scan that could still fit.
    let allowed = |upper: usize| (1.0 - target) * upper as f32 + 1.0;
    // The same when only the pairs that match are bounded by `upper`.
    let allowed_beside = |upper: usize| (1.0 - target) / target * upper as f32 + 1.0;
    let fit = |counted: usize, missed: usize| {
        counted >= MIN_INFORMATIVE && (counted - missed) as f32 / counted as f32 >= target
    };
    let mut by_rule = [0usize; 2];
    let mut by_window = [[0usize; 2]; WINDOWS];
    // Counted pairs, those that miss whatever is set aside, those in runs,
    // the current run's and the two largest runs'.
    let (mut counted, mut held, mut in_runs, mut run, mut largest) =
        (0usize, 0usize, 0usize, 0usize, [0usize; MAX_ASIDE_RUNS]);
    let mut live_rule = upper.rule >= MIN_INFORMATIVE;
    let mut live_windows: [bool; WINDOWS] =
        std::array::from_fn(|w| upper.windows[w] >= MIN_INFORMATIVE);
    let mut live_rows = live_rule;
    let end_run = |run: &mut usize, largest: &mut [usize; MAX_ASIDE_RUNS]| {
        if let Some(k) = largest.iter().position(|&l| *run > l) {
            largest[k..].rotate_right(1);
            largest[k] = *run;
        }
        *run = 0;
    };
    for pair in pairs {
        let normal = pair.counts(NORMAL);
        let differs = pair.unchanged && pair.counts(rule) && !rule.matches(pair.disagree);
        if live_rule && pair.counts(rule) {
            by_rule[0] += 1;
            by_rule[1] += usize::from(!rule.matches(pair.disagree));
            live_rule = by_rule[1] as f32 <= allowed(upper.rule);
        }
        for (w, live) in live_windows.iter_mut().enumerate() {
            let columns = columns_rule(w);
            if !*live {
                continue;
            }
            let miss = differs || normal && !columns.matches(pair.disagree);
            if miss || pair.counts(columns) {
                by_window[w][0] += 1;
                by_window[w][1] += usize::from(miss);
                *live = by_window[w][1] as f32 <= allowed_beside(upper.windows[w]);
            }
        }
        if live_rows {
            counted += usize::from(normal);
            if NORMAL.matches(pair.disagree) {
                end_run(&mut run, &mut largest);
            } else if differs {
                held += 1;
            } else if normal {
                in_runs += 1;
                run += 1;
            }
            // Misses left once the largest runs, the current one included,
            // are set aside: they only grow.
            let mut top = largest;
            end_run(&mut run.clone(), &mut top);
            live_rows = (held + in_runs - top.iter().sum::<usize>()) as f32 <= allowed(upper.rule);
        }
        if !(live_rule || live_rows || live_windows.iter().any(|&l| l)) {
            return false;
        }
    }
    end_run(&mut run, &mut largest);
    let aside: usize = largest.iter().sum();
    (live_rule && fit(by_rule[0], by_rule[1]))
        || (0..WINDOWS).any(|w| live_windows[w] && fit(by_window[w][0], by_window[w][1]))
        || (live_rows && fit(counted - aside, held + in_runs - aside))
}

/// The best `FINE_CANDIDATES` places of a ranking, each more than
/// `RIVAL_DISTANCE` from a better one, with the displacements within
/// `RIVAL_DISTANCE` of each (up to `reach`), in order.
fn around_places(ranked: impl IntoIterator<Item = i32>, reach: i32) -> Vec<i32> {
    let mut places: Vec<i32> = Vec::with_capacity(FINE_CANDIDATES);
    for d in ranked {
        if places.iter().all(|p| (p - d).abs() > RIVAL_DISTANCE) {
            places.push(d);
            if places.len() == FINE_CANDIDATES {
                break;
            }
        }
    }
    let mut around: Vec<i32> = places
        .iter()
        .flat_map(|&p| p - RIVAL_DISTANCE..=p + RIVAL_DISTANCE)
        .filter(|d| d.abs() <= reach)
        .collect();
    around.sort_unstable();
    around.dedup();
    around
}

/// The cells kept when the window of at most `width` consecutive cells
/// with the most disagreements in `masks` is set aside, less the cells at
/// its ends with none.
fn kept_cells(masks: &[u32], width: usize) -> u32 {
    let mut per_cell = [0u32; CELLS];
    for m in masks {
        for (k, n) in per_cell.iter_mut().enumerate() {
            *n += m >> k & 1;
        }
    }
    let start = (0..=CELLS - width)
        .max_by_key(|&s| (per_cell[s..s + width].iter().sum::<u32>(), Reverse(s)))
        .unwrap_or(0);
    let (mut lo, mut hi) = (start, start + width);
    while lo < hi && per_cell[lo] == 0 {
        lo += 1;
    }
    while hi > lo && per_cell[hi - 1] == 0 {
        hi -= 1;
    }
    !(((1u64 << hi) - (1u64 << lo)) as u32)
}

/// Per overlap line, whether it lies in one of the `MAX_ASIDE_RUNS` longest
/// runs of consecutive non-matching lines.
fn runs_aside(masks: &[u32]) -> Vec<bool> {
    let matching: Vec<bool> = masks
        .iter()
        .map(|m| m.count_ones() <= MAX_DISAGREEING)
        .collect();
    let mut runs: Vec<Range<usize>> = Vec::new();
    let mut k = 0;
    while k < matching.len() {
        if matching[k] {
            k += 1;
            continue;
        }
        let start = k;
        while k < matching.len() && !matching[k] {
            k += 1;
        }
        runs.push(start..k);
    }
    runs.sort_by_key(|r| Reverse(r.len()));
    let mut aside = vec![false; matching.len()];
    for run in runs.into_iter().take(MAX_ASIDE_RUNS) {
        aside[run].fill(true);
    }
    aside
}

/// The score at `d` by `rule`, given the disagreeing cells of each overlap
/// line, leaving out the lines `aside`; `None` under `MIN_INFORMATIVE`
/// counted lines.
#[allow(clippy::too_many_arguments)]
fn score_by(
    reference: &Lines,
    cur: &Lines,
    band: &Range<usize>,
    d: i32,
    masks: &[u32],
    rule: Rule,
    aside: Option<&[bool]>,
    need: usize,
) -> Option<Scored> {
    let (mut counted, mut matched, mut difference) = (0usize, 0usize, 0u64);
    for (k, (i, &m)) in overlap(band, d).zip(masks).enumerate() {
        let j = at(i, d);
        if aside.is_some_and(|a| a[k]) || !(rule.changed(cur, i) || rule.changed(reference, j)) {
            continue;
        }
        counted += 1;
        matched += usize::from(rule.matches(m));
        difference += cell_difference(cur.cells(i), reference.cells(j), rule.kept);
    }
    scored(d, counted, matched, difference, need)
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::stitch::lines::Axis;
    use crate::stitch::test_page::*;

    const W: u32 = 800;
    const H: u32 = 600;
    const N_SEEDS: u64 = 300;

    fn rows(frame: &[u8], w: u32, h: u32) -> Lines {
        Lines::of(frame, w, h, Axis::Vertical)
    }

    fn between(a: &[u8], b: &[u8]) -> (Bands, Motion) {
        estimate(&rows(a, W, H), &rows(b, W, H))
    }

    /// Frames of the page at `y0` and `y1`.
    fn scrolled(page: &Page, y0: u32, y1: u32) -> (Vec<u8>, Vec<u8>) {
        (crop(page, 0, y0, W, H), crop(page, 0, y1, W, H))
    }

    /// Where a 12-line scroll bar thumb sits for a frame at `y` of a
    /// 3000-line page.
    fn thumb_y(y: u32) -> u32 {
        y * (H - 12) / (3000 - H)
    }

    #[test]
    fn identical_frames_are_no_motion() {
        let p = page(W, 3000, 1);
        let f = crop(&p, 0, 500, W, H);
        assert_eq!(between(&f, &f).1, Motion::None);
    }

    #[test]
    fn finds_downward_scroll() {
        let p = page(W, 3000, 1);
        let (a, b) = scrolled(&p, 0, 137);
        assert_eq!(
            between(&a, &b),
            (Bands { head: 0, tail: 0 }, Motion::By(137))
        );
    }

    #[test]
    fn finds_upward_scroll() {
        let p = page(W, 3000, 1);
        let (a, b) = scrolled(&p, 400, 250);
        assert_eq!(between(&a, &b).1, Motion::By(-150));
    }

    #[test]
    fn finds_horizontal_scroll() {
        let p = page(1600, H, 2);
        let (a, b) = (crop(&p, 0, 0, W, H), crop(&p, 93, 0, W, H));
        let columns = |f: &[u8]| Lines::of(f, W, H, Axis::Horizontal);
        assert_eq!(estimate(&columns(&a), &columns(&b)).1, Motion::By(93));
    }

    #[test]
    fn fixed_header_and_footer_are_found() {
        let p = page(W, 3000, 3);
        let (mut a, mut b) = scrolled(&p, 0, 137);
        for f in [&mut a, &mut b] {
            paste_rows(f, W, 0, &bar(W, 60, 10));
            paste_rows(f, W, H - 40, &bar(W, 40, 11));
        }
        assert_eq!(
            between(&a, &b),
            (Bands { head: 60, tail: 40 }, Motion::By(137))
        );
    }

    #[test]
    fn fixed_bands_never_exceed_a_third() {
        let p = page(W, 3000, 4);
        let (a, mut b) = scrolled(&p, 0, 200);
        let half = (W * H / 2 * 4) as usize;
        paste_rows(&mut b, W, 0, &a[..half]);
        assert_eq!(between(&a, &b).0.head, H as usize / 3);
    }

    #[test]
    fn moving_scrollbar_is_ignored() {
        let p = page(W, 3000, 1);
        let (mut a, mut b) = scrolled(&p, 0, 137);
        fill_rect(
            &mut a,
            W,
            W - 16,
            thumb_y(0),
            W,
            thumb_y(0) + 12,
            [90, 90, 90],
        );
        fill_rect(
            &mut b,
            W,
            W - 16,
            thumb_y(137),
            W,
            thumb_y(137) + 12,
            [90, 90, 90],
        );
        assert_eq!(between(&a, &b).1, Motion::By(137));
    }

    #[test]
    fn a_scrollbar_inside_the_frame_is_tolerated() {
        let p = page(W, 3000, 1);
        let (mut a, mut b) = scrolled(&p, 0, 137);
        let x = W / 2;
        fill_rect(
            &mut a,
            W,
            x,
            thumb_y(0),
            x + 16,
            thumb_y(0) + 12,
            [90, 90, 90],
        );
        fill_rect(
            &mut b,
            W,
            x,
            thumb_y(137),
            x + 16,
            thumb_y(137) + 12,
            [90, 90, 90],
        );
        assert_eq!(between(&a, &b).1, Motion::By(137));
    }

    #[test]
    fn flat_frames_are_ambiguous() {
        // Scrolled or not, a blank area looks the same: nothing to decide on.
        let mut a = Page::filled(W, H, [200, 210, 220]).bgra;
        paste_rows(&mut a, W, 0, &bar(W, 60, 12));
        let b = a.clone();
        assert_eq!(between(&a, &b).1, Motion::Ambiguous);
        // For the right reason: below the header's edge there is nothing
        // informative at all.
        assert_eq!(rows(&a, W, H).informative_in(61..H as usize), 0);
    }

    #[test]
    fn evenly_repeating_stripes_are_ambiguous() {
        // A 40-line tile of distinct lines, repeated. Moved by one period
        // the frame is unchanged, and 0, ±40, ±80… all fit equally well.
        let mut rng = Rng::new(5);
        let tile: Vec<[u8; 3]> = (0..40 * W / 8)
            .map(|_| [rng.byte(), rng.byte(), rng.byte()])
            .collect();
        let mut p = Page::filled(W, 1200, BACKGROUND);
        for y in 0..1200 {
            for x in 0..W {
                p.set(x, y, tile[((y % 40) * (W / 8) + x / 8) as usize]);
            }
        }
        let (a, b) = scrolled(&p, 0, 40);
        assert_eq!(between(&a, &b).1, Motion::Ambiguous);
        // For the right reason: plenty of informative lines, and rivals
        // that match as well as the best.
        let (ra, rb) = (rows(&a, W, H), rows(&b, W, H));
        let band = H as usize / 3..H as usize * 2 / 3;
        assert!(ra.informative_in(band.clone()) > 150);
        let (motion, score, fallback) = search(&ra, &rb, band, 10, true);
        assert_eq!(motion, Motion::Ambiguous);
        assert!(score >= MIN_SCORE);
        assert!(!fallback);
    }

    #[test]
    fn no_overlap_is_no_match() {
        let p = page(W, 3000, 1);
        let (a, b) = scrolled(&p, 0, 590);
        assert_eq!(between(&a, &b).1, Motion::NoMatch);
    }

    #[test]
    fn one_level_noise_is_tolerated() {
        let p = page(W, 3000, 1);
        let (a, mut b) = scrolled(&p, 0, 137);
        let mut rng = Rng::new(7);
        for (i, v) in b.iter_mut().enumerate() {
            if i % 4 != 3 {
                *v = match rng.range(0, 3) {
                    0 => v.saturating_sub(1),
                    1 => v.saturating_add(1),
                    _ => *v,
                };
            }
        }
        assert_eq!(between(&a, &b).1, Motion::By(137));
    }

    #[test]
    fn blinking_caret_is_tolerated() {
        let p = page(W, 3000, 1);
        let (a, mut b) = scrolled(&p, 0, 137);
        fill_rect(&mut b, W, 300, 250, 302, 270, [0, 0, 0]);
        assert_eq!(between(&a, &b).1, Motion::By(137));
    }

    #[test]
    fn seeded_walks_with_a_video_never_misplace() {
        // 200 frame pairs, each with a region of new pixels in both frames:
        // a block or a full-width band moving with the page, or a column or
        // a full-width band fixed on screen. Whatever is placed is placed
        // at the true displacement.
        let mut rng = Rng::new(31);
        let mut placed = 0;
        for k in 0..200u64 {
            let p = page(W, 3000, 300 + k);
            let y0 = rng.range(0, 2401);
            let step = rng.range(1, 400) as i32;
            let d = if (0..=2400).contains(&(y0 as i32 + step)) && rng.range(0, 2) == 0 {
                step
            } else {
                -step
            };
            let d = if (0..=2400).contains(&(y0 as i32 + d)) {
                d
            } else {
                -d
            };
            let y1 = (y0 as i32 + d) as u32;
            let (mut a, mut b) = scrolled(&p, y0, y1);
            let top = y0.min(y1).saturating_sub(100);
            let kind = k % 4;
            for (f, y) in [(&mut a, y0), (&mut b, y1)] {
                // The same region for both frames: draw it from a copy of
                // the generator state, then advance it once.
                let mut shape = Rng::new(1000 + k);
                let area = match kind {
                    0 => {
                        let (w, h) = (shape.range(100, 231), shape.range(60, 221));
                        let (x, py) = (shape.range(32, W - 32 - w), top + shape.range(0, 900));
                        on_frame((x, py, x + w, py + h), y, H)
                    }
                    1 => {
                        let (h, py) = (shape.range(80, 221), top + shape.range(0, 900));
                        on_frame((0, py, W, py + h), y, H)
                    }
                    2 => {
                        let w = shape.range(100, 231);
                        let x = shape.range(32, W - 32 - w);
                        (x, 0, x + w, H)
                    }
                    _ => {
                        let h = shape.range(40, 151);
                        let sy = shape.range(0, H - h);
                        (0, sy, W, sy + h)
                    }
                };
                noise(f, W, area, &mut rng);
            }
            match between(&a, &b).1 {
                Motion::By(found) => {
                    assert_eq!(found, d, "pair {k} (kind {kind}): y0 {y0} y1 {y1}");
                    placed += 1;
                }
                Motion::None => panic!("pair {k} (kind {kind}): moved by {d}, reported still"),
                Motion::Ambiguous | Motion::NoMatch => {}
            }
        }
        // Not vacuous: the column regions are placed. A band as wide as the
        // frame is not looked past, so those pairs mostly are not.
        assert!(placed >= 110, "only {placed} of 200 placed");
    }

    /// A page of one 160-line card repeated every `period` lines.
    fn repeating_page(period: u32, seed: u64) -> Page {
        let card = page(W, 160, seed);
        let mut p = Page::filled(W, 3000, BACKGROUND);
        let line = W as usize * 4;
        for y in 0..3000 {
            let c = (y % period) as usize;
            if c < 160 {
                p.bgra[y as usize * line..][..line].copy_from_slice(&card.bgra[c * line..][..line]);
            }
        }
        p
    }

    /// Two frames of a repeating page with a video moving with it, and
    /// their true displacement.
    fn repeating_case(seed: u64) -> (Vec<u8>, Vec<u8>, i32) {
        let mut rng = Rng::new(seed);
        let p = repeating_page(rng.range(160, 200), seed);
        let y0 = rng.range(0, 2401);
        let step = rng.range(1, H) as i32;
        let d = if (0..=2400).contains(&(y0 as i32 + step)) {
            step
        } else {
            -step
        };
        let d = if (0..=2400).contains(&(y0 as i32 + d)) {
            d
        } else {
            -d
        };
        let y1 = (y0 as i32 + d) as u32;
        let (mut a, mut b) = scrolled(&p, y0, y1);
        let (w, h) = if rng.range(0, 2) == 0 {
            (rng.range(80, 400), rng.range(60, 300))
        } else {
            (W, rng.range(60, 300))
        };
        let x = rng.range(0, W - w + 1);
        let py = y0.min(y1) + rng.range(0, H);
        for (f, y) in [(&mut a, y0), (&mut b, y1)] {
            noise(f, W, on_frame((x, py, x + w, py + h), y, H), &mut rng);
        }
        (a, b, d)
    }

    #[test]
    fn the_fallback_never_misplaces_a_repeating_page() {
        // One card over and over with a video moving over it, and steps up
        // to the frame height. The video can hide every repeat but a wrong
        // one, so that the frames fit the wrong one: the page must be seen
        // to repeat and nothing decided, by the fallback or the normal pass.
        // Without the fallback's rival search the first of these seeds fails
        // at 316; without the check that the deciding lines do not repeat,
        // at 8231.
        for seed in (0..600).chain([3262, 8231, 9934, 15165]) {
            let (a, b, d) = repeating_case(seed);
            let e = estimate_scored(&rows(&a, W, H), &rows(&b, W, H), true);
            match e.motion {
                Motion::By(found) => assert_eq!(found, d, "seed {seed}"),
                Motion::None => panic!("seed {seed}: moved {d}, reported still"),
                Motion::Ambiguous | Motion::NoMatch => {}
            }
        }
    }

    /// Estimates `items_case` for each seed, asserting that every
    /// movement found is the true one; returns how many were found.
    fn placed_right(
        seeds: impl IntoIterator<Item = u64>,
        repeat: bool,
        playing: bool,
        perturb: Perturb,
    ) -> usize {
        let mut placed = 0;
        for seed in seeds {
            placed += usize::from(case_placed_right(
                &items_case(seed, repeat, playing, perturb),
                &format!("seed {seed} ({perturb:?})"),
            ));
        }
        placed
    }

    /// Whether the case is placed, asserting that it is so where it moved to.
    fn case_placed_right(c: &ItemsCase, name: &str) -> bool {
        let e = estimate_scored(
            &Lines::of(&c.a, c.w, c.h, c.axis),
            &Lines::of(&c.b, c.w, c.h, c.axis),
            true,
        );
        match e.motion {
            Motion::By(found) => assert_eq!(found, c.d, "{name}: placed {found}, moved {}", c.d),
            Motion::None => panic!("{name}: moved {}, reported still", c.d),
            Motion::Ambiguous | Motion::NoMatch => return false,
        }
        true
    }

    #[test]
    fn a_repeating_page_is_never_misplaced() {
        // Cards, list rows or table rows, every one the same, and steps up
        // to the frame's length, some leaving no overlap: every repeat fits
        // as well as the true displacement, so none can be told apart
        // unless it alone is in reach and the frames do not repeat within.
        // Of the seeds added, the first three tie the coarse ranking so that
        // no repeat is a candidate; in the last two the page moved by whole
        // repeats, so the frames are the same.
        placed_right(
            (0..N_SEEDS).chain([8223, 13958, 53605, 4938, 21861]),
            true,
            false,
            Perturb::None,
        );
        // Not by refusing everything: the same pages with each item its own
        // are placed: 257 of these 300 when written, 260 before the rival
        // search covered every displacement.
        assert!(placed_right(0..N_SEEDS, false, false, Perturb::None) >= 240);
    }

    #[test]
    fn a_repeating_page_with_a_video_is_never_misplaced() {
        // As above, with a block or a band as wide as the page playing:
        // the video can hide every repeat but a wrong one. The seeds added
        // were misplaced or reported still, in turn, when rivals were sought
        // only among the candidates (the first two), when the repeats of the
        // deciding lines were sought without setting the video aside (the
        // next six), only within the moving band, and only within reach.
        let seeds = [
            1648, 30312, 4018, 4025, 11411, 16919, 25779, 29499, 25139, 43403,
        ];
        placed_right((0..N_SEEDS).chain(seeds), true, true, Perturb::None);
        // 140 of these 300 when written, 141 before.
        assert!(placed_right(0..N_SEEDS, false, true, Perturb::None) >= 125);
    }

    /// Seeds per way of disturbing a page.
    const PERTURBED_SEEDS: u64 = 100;

    #[test]
    fn an_almost_repeating_page_is_never_misplaced() {
        // As `a_repeating_page_is_never_misplaced`, with the repeats not the
        // same bit for bit: dithered or tinted, in each frame differently,
        // or every second item a line lower. The seeds added were misplaced
        // or reported still when the frames were taken to repeat only if
        // their lines did exactly (dithered and tinted) and when the whole
        // frame, fixed bands included, was not searched (a line lower).
        for (perturb, seeds) in [
            (
                Perturb::LowBits,
                &[9212, 21861, 29267, 30406, 48589, 49021][..],
            ),
            (
                Perturb::Offset,
                &[4938, 9212, 28300, 30406, 35630, 36228, 46339],
            ),
            (Perturb::Noise, &[4938, 7629, 11161, 27759, 32456, 33588]),
        ] {
            placed_right(
                (0..PERTURBED_SEEDS).chain(seeds.iter().copied()),
                true,
                false,
                perturb,
            );
            // 86 to 88 of these 100 placed when written.
            assert!(
                placed_right(0..PERTURBED_SEEDS, false, false, perturb) >= 80,
                "{perturb:?}"
            );
        }
    }

    #[test]
    fn an_almost_repeating_page_with_a_video_is_never_misplaced() {
        // As above, with a video playing. The seeds added were misplaced
        // when the frames were taken to repeat only if their lines did
        // exactly. None was found for a line lower: with a video, those
        // pages were misplaced only where every disturbance is (4462, the
        // limit the module notes give).
        for (perturb, seeds) in [
            (Perturb::LowBits, &[1794, 2456, 3917, 3975, 6257, 6670][..]),
            (Perturb::Offset, &[]),
            (Perturb::Noise, &[245, 535, 637, 851, 1722, 2629]),
        ] {
            placed_right(
                (0..PERTURBED_SEEDS).chain(seeds.iter().copied()),
                true,
                true,
                perturb,
            );
            // 51 or 52 of these 100 placed when written.
            assert!(
                placed_right(0..PERTURBED_SEEDS, false, true, perturb) >= 45,
                "{perturb:?}"
            );
        }
    }

    #[test]
    fn a_table_with_shared_structure_is_placed() {
        // Rows with their own content that share a rule, padding, an icon
        // column and column lines. The shared part alone was taken for a
        // repeat, the rest being set aside as if a video hid it: then 212
        // of these 300, and 108 with a video, were placed; 221 and 114 when
        // written.
        let placed = |playing| {
            (0..N_SEEDS)
                .filter(|&s| {
                    case_placed_right(&table_case(s, false, playing), &format!("table {s}"))
                })
                .count()
        };
        let (still, playing) = (placed(false), placed(true));
        assert!(
            still >= 216 && playing >= 111,
            "placed {still} and, with a video, {playing}"
        );
    }

    // The three below state what should hold and do not: limits, given in
    // the module notes. Each fails when run.

    #[test]
    #[ignore = "known limit: a video hides all but a few lines of the repeats"]
    fn known_limit_seed_4462() {
        // Cards 206 lines apart; a band as wide as the page plays over all
        // of the true overlap but a few lines. The frames fit three cards
        // off, at 438 for -180, and nowhere else; each frame shows its own
        // repeat in 5 lines only, under `MIN_INFORMATIVE`.
        case_placed_right(&items_case(4462, true, true, Perturb::None), "seed 4462");
    }

    #[test]
    #[ignore = "known limit: every second card is a line lower"]
    fn known_limit_seed_37598() {
        // Cards 236 lines apart, every second one a line lower, so that only
        // every second repeat is exact. The frames fit two cards off, at 12
        // for -460. The true overlap and the exact repeats within the frames
        // hold too few lines to tell.
        case_placed_right(
            &items_case(37598, true, false, Perturb::Offset),
            "seed 37598",
        );
    }

    #[test]
    #[ignore = "known limit: the page repeats further apart than the frame is long"]
    fn known_limit_table_that_repeats_out_of_view() {
        // A table whose rows are the same again after 640 lines, in frames
        // of 600: neither frame shows a repeat. It is placed at 106 for
        // -534, which leaves less overlap than a displacement must.
        case_placed_right(&table_case(1, true, false), "table 1");
    }

    #[test]
    fn odd_offsets_at_two_x() {
        let (w, h) = (1600, 1200);
        let p = page(w, 3000, 6);
        let (a, b) = (crop(&p, 0, 0, w, h), crop(&p, 0, 251, w, h));
        assert_eq!(
            estimate(&rows(&a, w, h), &rows(&b, w, h)).1,
            Motion::By(251)
        );
    }
}
