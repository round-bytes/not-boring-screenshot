//! Synthetic pages for the stitching tests. A page is deterministic for its
//! seed and holds what a scrolling capture meets: paragraphs of text-like
//! lines of varying length, solid blocks, texture and flat gaps under 80
//! lines. Frames are cut from it with `crop`; the stitched result is checked
//! against `expected`.

pub(crate) struct Page {
    pub w: u32,
    pub h: u32,
    /// BGRA, opaque, rows without padding.
    pub bgra: Vec<u8>,
}

/// SplitMix64: small, fast and the same on every machine.
pub(crate) struct Rng(u64);

impl Rng {
    pub fn new(seed: u64) -> Rng {
        Rng(seed ^ 0x5DEE_CE66_D1CE_4E5B)
    }

    pub fn next(&mut self) -> u64 {
        self.0 = self.0.wrapping_add(0x9E37_79B9_7F4A_7C15);
        mix(self.0)
    }

    /// A value in `lo..hi`.
    pub fn range(&mut self, lo: u32, hi: u32) -> u32 {
        lo + (self.next() % u64::from(hi - lo)) as u32
    }

    pub fn byte(&mut self) -> u8 {
        self.next() as u8
    }
}

fn mix(mut z: u64) -> u64 {
    z = (z ^ (z >> 30)).wrapping_mul(0xBF58_476D_1CE4_E5B9);
    z = (z ^ (z >> 27)).wrapping_mul(0x94D0_49BB_1331_11EB);
    z ^ (z >> 31)
}

pub(crate) const BACKGROUND: [u8; 3] = [246, 246, 244];

impl Page {
    pub fn filled(w: u32, h: u32, rgb: [u8; 3]) -> Page {
        let mut bgra = Vec::with_capacity(w as usize * h as usize * 4);
        for _ in 0..w as usize * h as usize {
            bgra.extend_from_slice(&[rgb[2], rgb[1], rgb[0], 255]);
        }
        Page { w, h, bgra }
    }

    pub fn set(&mut self, x: u32, y: u32, rgb: [u8; 3]) {
        let i = (y as usize * self.w as usize + x as usize) * 4;
        self.bgra[i..i + 4].copy_from_slice(&[rgb[2], rgb[1], rgb[0], 255]);
    }

    /// Fills `x0..x1` × `y0..y1`, clipped to the page.
    pub fn fill(&mut self, x0: u32, y0: u32, x1: u32, y1: u32, rgb: [u8; 3]) {
        for y in y0..y1.min(self.h) {
            for x in x0..x1.min(self.w) {
                self.set(x, y, rgb);
            }
        }
    }
}

/// A page of `w` × `h` pixels.
pub(crate) fn page(w: u32, h: u32, seed: u64) -> Page {
    let mut p = Page::filled(w, h, BACKGROUND);
    let mut rng = Rng::new(seed);
    let mut y = 0;
    let mut after_gap = false;
    while y < h {
        let kind = rng.range(0, 10);
        after_gap = match kind {
            6 | 7 => {
                y = block(&mut p, &mut rng, y);
                false
            }
            8 => {
                y = texture(&mut p, &mut rng, y);
                false
            }
            9 if !after_gap => {
                // At most 55 flat lines here plus 12 of spacing on each side.
                y += rng.range(10, 56);
                true
            }
            _ => {
                y = text(&mut p, &mut rng, y);
                false
            }
        };
        y += rng.range(4, 13);
    }
    p
}

/// A paragraph of 2 to 8 text-like lines; returns the line below it.
fn text(p: &mut Page, rng: &mut Rng, y0: u32) -> u32 {
    let ink = [
        rng.range(20, 90) as u8,
        rng.range(20, 90) as u8,
        rng.range(20, 110) as u8,
    ];
    let mut y = y0;
    for _ in 0..rng.range(2, 9) {
        let glyph_height = rng.range(12, 21);
        let x0 = rng.range(24, 65).min(p.w.saturating_sub(1));
        let available = p.w.saturating_sub(x0 + 24).max(1);
        let end = x0 + available * rng.range(30, 96) / 100;
        let mut x = x0;
        while x < end {
            let word_end = (x + rng.range(16, 81)).min(end);
            let salt = rng.next();
            for yy in y..(y + glyph_height).min(p.h) {
                for xx in x..word_end {
                    if mix(salt ^ (u64::from(xx) << 20) ^ u64::from(yy)) % 100 < 45 {
                        p.set(xx, yy, ink);
                    }
                }
            }
            x = word_end + rng.range(6, 15);
        }
        y += glyph_height + rng.range(6, 13);
    }
    y
}

/// A solid block of 24 to 120 lines, full width or inset.
fn block(p: &mut Page, rng: &mut Rng, y0: u32) -> u32 {
    let height = rng.range(24, 121);
    let x0 = rng.range(0, 3) * 24;
    let x1 = p.w.saturating_sub(rng.range(0, 3) * 24);
    let rgb = [
        rng.range(40, 230) as u8,
        rng.range(40, 230) as u8,
        rng.range(40, 230) as u8,
    ];
    p.fill(x0, y0, x1, y0 + height, rgb);
    y0 + height
}

/// 4 × 4 squares of random colour, 40 to 160 lines.
fn texture(p: &mut Page, rng: &mut Rng, y0: u32) -> u32 {
    let height = rng.range(40, 161);
    let salt = rng.next();
    for y in y0..(y0 + height).min(p.h) {
        for x in 0..p.w {
            let v = mix(salt ^ (u64::from(x / 4) << 24) ^ u64::from(y / 4));
            p.set(x, y, [v as u8, (v >> 8) as u8, (v >> 16) as u8]);
        }
    }
    y0 + height
}

/// The BGRA pixels of `w` × `h` at (`x`, `y`) of `page`.
pub(crate) fn crop(page: &Page, x: u32, y: u32, w: u32, h: u32) -> Vec<u8> {
    assert!(x + w <= page.w && y + h <= page.h, "crop outside the page");
    let mut out = Vec::with_capacity(w as usize * h as usize * 4);
    for row in y..y + h {
        let start = (row as usize * page.w as usize + x as usize) * 4;
        out.extend_from_slice(&page.bgra[start..start + w as usize * 4]);
    }
    out
}

/// What a stitched result must hold for that area: RGBA, opaque.
pub(crate) fn expected(page: &Page, x: u32, y: u32, w: u32, h: u32) -> Vec<u8> {
    to_rgba(&crop(page, x, y, w, h))
}

pub(crate) fn to_rgba(bgra: &[u8]) -> Vec<u8> {
    bgra.chunks_exact(4)
        .flat_map(|p| [p[2], p[1], p[0], 255])
        .collect()
}

/// Overwrites rows of a `w`-wide BGRA frame, from `y0` on, with `rows` (BGRA).
pub(crate) fn paste_rows(frame: &mut [u8], w: u32, y0: u32, rows: &[u8]) {
    let start = y0 as usize * w as usize * 4;
    frame[start..start + rows.len()].copy_from_slice(rows);
}

/// Fills a rectangle of a `w`-wide BGRA frame.
pub(crate) fn fill_rect(
    frame: &mut [u8],
    w: u32,
    x0: u32,
    y0: u32,
    x1: u32,
    y1: u32,
    rgb: [u8; 3],
) {
    for y in y0..y1 {
        for x in x0..x1 {
            let i = (y as usize * w as usize + x as usize) * 4;
            frame[i..i + 4].copy_from_slice(&[rgb[2], rgb[1], rgb[0], 255]);
        }
    }
}

/// Fills `x0..x1` × `y0..y1` of a `w`-wide BGRA frame with new random
/// pixels, clipped to the frame: a video, an animation.
pub(crate) fn noise(
    frame: &mut [u8],
    w: u32,
    (x0, y0, x1, y1): (u32, u32, u32, u32),
    rng: &mut Rng,
) {
    let h = (frame.len() / (w as usize * 4)) as u32;
    for y in y0..y1.min(h) {
        for x in x0..x1.min(w) {
            let i = (y as usize * w as usize + x as usize) * 4;
            frame[i..i + 3].copy_from_slice(&[rng.byte(), rng.byte(), rng.byte()]);
        }
    }
}

/// The part of the page area `x0..x1` × `y0..y1` that a frame at `y` of
/// height `h` shows, in frame coordinates (empty when it shows none).
pub(crate) fn on_frame(
    (x0, y0, x1, y1): (u32, u32, u32, u32),
    y: u32,
    h: u32,
) -> (u32, u32, u32, u32) {
    let top = y0.max(y).min(y + h) - y;
    let bottom = y1.min(y + h).max(y) - y;
    (x0, top, x1, bottom.max(top))
}

/// How the items of a feed, a list or a table follow one another: `item`
/// lines of content, then a `gap`, with a dark rule across the gap when
/// `ruled`.
#[derive(Clone, Copy, Debug)]
pub(crate) struct Items {
    pub item: u32,
    pub gap: u32,
    pub ruled: bool,
}

impl Items {
    /// Cards, list rows or table rows, as `kind` is 0, 1 or 2.
    pub fn of_kind(kind: u32, rng: &mut Rng) -> Items {
        match kind % 3 {
            0 => Items {
                item: rng.range(120, 201),
                gap: rng.range(12, 41),
                ruled: false,
            },
            1 => Items {
                item: rng.range(30, 71),
                gap: rng.range(6, 17),
                ruled: false,
            },
            _ => Items {
                item: rng.range(22, 41),
                gap: 1,
                ruled: true,
            },
        }
    }
}

/// A `w` × `h` page of `items`, every item with the same content when
/// `repeat` and each with its own otherwise. When `offset`, every second
/// item's content starts a line further down, its last line cut: rows at
/// fractional heights.
pub(crate) fn items_page(
    w: u32,
    h: u32,
    items: Items,
    seed: u64,
    repeat: bool,
    offset: bool,
) -> Page {
    let mut p = Page::filled(w, h, BACKGROUND);
    let line = w as usize * 4;
    let shared = repeat.then(|| page(w, items.item, seed));
    let (mut y, mut k) = (0, 0u64);
    while y < h {
        let own;
        let content = match &shared {
            Some(c) => c,
            None => {
                own = page(w, items.item, mix(seed ^ (k + 1)));
                &own
            }
        };
        let down = u32::from(offset && k % 2 == 1);
        for r in 0..(items.item - down).min(h - y - down) {
            let (from, to) = (r as usize * line, (y + down + r) as usize * line);
            p.bgra[to..to + line].copy_from_slice(&content.bgra[from..from + line]);
        }
        if items.ruled && y + items.item < h {
            p.fill(0, y + items.item, w, y + items.item + 1, [70, 70, 76]);
        }
        y += items.item + items.gap;
        k += 1;
    }
    p
}

/// Two frames of a page of items and how far the content moved between
/// them: `a` is the reference, and line `i` of `b` is line `i + d` of `a`,
/// rows or columns along `axis`.
pub(crate) struct ItemsCase {
    pub a: Vec<u8>,
    pub b: Vec<u8>,
    pub w: u32,
    pub h: u32,
    pub axis: super::lines::Axis,
    pub d: i32,
}

/// What keeps the repeats of a page, or a frame and the next, from being
/// the same bit for bit.
#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub(crate) enum Perturb {
    /// Nothing: as drawn.
    None,
    /// The low bit of each channel of each pixel flipped at random, in each
    /// frame differently: the dither of a video frame.
    LowBits,
    /// Every second item's content a line further down (`items_page`).
    Offset,
    /// 2 added to or taken from one channel of each pixel, chosen at random
    /// in each frame differently: a tint, noise.
    Noise,
}

impl Perturb {
    /// Disturbs the BGRA `frames` as `self` says, each differently.
    fn apply(self, frames: [&mut Vec<u8>; 2], seed: u64) {
        let mut rng = Rng::new(mix(seed ^ 0xD17E));
        for f in frames {
            for px in f.as_chunks_mut::<4>().0 {
                match self {
                    Perturb::LowBits => {
                        let bits = rng.byte();
                        for (c, v) in px[..3].iter_mut().enumerate() {
                            *v ^= bits >> c & 1;
                        }
                    }
                    Perturb::Noise => {
                        let r = rng.byte();
                        let v = &mut px[usize::from(r % 3)];
                        *v = if r & 0x80 == 0 {
                            v.saturating_add(2)
                        } else {
                            v.saturating_sub(2)
                        };
                    }
                    Perturb::None | Perturb::Offset => return,
                }
            }
        }
    }
}

/// A random case: frames of 800 × 600, 1440 × 900 or 600 × 1000 of cards,
/// list rows or table rows, the same over and over when `repeat`; steps up
/// to the frame's length, so some leave no overlap; half of them sideways.
/// When `playing`, a block or a band as wide as the page, moving with it,
/// gets new pixels in each frame. Then `perturb` disturbs the page or the
/// frames; the case is the same otherwise.
pub(crate) fn items_case(seed: u64, repeat: bool, playing: bool, perturb: Perturb) -> ItemsCase {
    let mut rng = Rng::new(seed);
    let (w, h) = [(800, 600), (1440, 900), (600, 1000)][rng.range(0, 3) as usize];
    let items = Items::of_kind(rng.range(0, 3), &mut rng);
    let p = items_page(
        w,
        case_length(h),
        items,
        seed,
        repeat,
        perturb == Perturb::Offset,
    );
    case_of(&p, h, seed, &mut rng, playing, perturb)
}

/// How long the page of a random case is, for frames of `h` lines.
fn case_length(h: u32) -> u32 {
    3 * h + 600
}

/// The rest of a random case: two frames `h` lines high of the page `p`.
fn case_of(
    p: &Page,
    h: u32,
    seed: u64,
    rng: &mut Rng,
    playing: bool,
    perturb: Perturb,
) -> ItemsCase {
    let w = p.w;
    let last = (p.h - h) as i32;
    let y0 = rng.range(0, last as u32 + 1) as i32;
    let step = rng.range(1, h) as i32;
    let d = if (0..=last).contains(&(y0 + step))
        && (rng.range(0, 2) == 0 || !(0..=last).contains(&(y0 - step)))
    {
        step
    } else {
        -step
    };
    let y1 = y0 + d;
    let (y0, y1) = (y0 as u32, y1 as u32);
    let (mut a, mut b) = (crop(p, 0, y0, w, h), crop(p, 0, y1, w, h));
    if playing {
        let (vw, vh) = if rng.range(0, 2) == 0 {
            (rng.range(w / 10, w / 2), rng.range(h / 10, h / 2))
        } else {
            (w, rng.range(h / 10, h / 2))
        };
        let x = rng.range(0, w - vw + 1);
        let py = y0.min(y1) + rng.range(0, h);
        for (f, y) in [(&mut a, y0), (&mut b, y1)] {
            noise(f, w, on_frame((x, py, x + vw, py + vh), y, h), rng);
        }
    }
    perturb.apply([&mut a, &mut b], seed);
    if rng.range(0, 2) == 0 {
        ItemsCase {
            a,
            b,
            w,
            h,
            axis: super::lines::Axis::Vertical,
            d,
        }
    } else {
        ItemsCase {
            a: transpose(&a, w, h),
            b: transpose(&b, w, h),
            w: h,
            h: w,
            axis: super::lines::Axis::Horizontal,
            d,
        }
    }
}

/// A `w` × `h` table whose rows, `row` lines high, share their structure, as
/// the rows of real tables do: a rule on top, padding, an icon column with a
/// square in it, and lines between the columns. Each row has its own
/// content, or that of the row `cycle` rows before it. Laid out for a width
/// of 2880 and scaled to `w`.
pub(crate) fn table_page(w: u32, h: u32, row: u32, seed: u64, cycle: Option<u64>) -> Page {
    let mut p = Page::filled(w, h, BACKGROUND);
    let line = w as usize * 4;
    let x = |x: u32| x * w / 2880;
    for (y, k) in (0..h).step_by(row as usize).zip(0u64..) {
        let k = cycle.map_or(k, |c| k % c);
        let content = page(w, row, mix(seed ^ (k + 1)));
        p.fill(0, y, w, y + 1, [200, 200, 206]);
        for r in (7..row - 4).filter(|r| y + r < h) {
            let (from, to) = ((r - 7) as usize * line, (y + r) as usize * line);
            p.bgra[to..to + line].copy_from_slice(&content.bgra[from..from + line]);
        }
        p.fill(0, y + 1, x(260), y + row, BACKGROUND);
        let icon = [
            (40 + k * 37 % 180) as u8,
            (60 + k * 53 % 160) as u8,
            (80 + k * 71 % 150) as u8,
        ];
        p.fill(x(100), y + 10, x(160), y + row - 10, icon);
    }
    for column in [700, 1300, 1900, 2500] {
        p.fill(x(column), 0, x(column) + 2, h, [215, 215, 220]);
    }
    p
}

/// A random case as `items_case` makes them, of a table (`table_page`) with
/// rows of 44 or 64 lines: each its own, or, when `repeat`, the same again
/// after 1 to 12 rows.
pub(crate) fn table_case(seed: u64, repeat: bool, playing: bool) -> ItemsCase {
    let mut rng = Rng::new(seed);
    let (w, h) = [(800, 600), (1440, 900), (600, 1000)][rng.range(0, 3) as usize];
    let row = [44, 64][rng.range(0, 2) as usize];
    let cycle = repeat.then(|| u64::from(rng.range(1, 13)));
    let p = table_page(w, case_length(h), row, seed, cycle);
    case_of(&p, h, seed, &mut rng, playing, Perturb::None)
}

/// A `w` × `h` BGRA image turned on its diagonal: `h` × `w`.
pub(crate) fn transpose(bgra: &[u8], w: u32, h: u32) -> Vec<u8> {
    let (w, h) = (w as usize, h as usize);
    let mut out = vec![0; bgra.len()];
    for y in 0..h {
        for x in 0..w {
            let (from, to) = ((y * w + x) * 4, (x * h + y) * 4);
            out[to..to + 4].copy_from_slice(&bgra[from..from + 4]);
        }
    }
    out
}

/// A fixed band with content of its own: a dark bar with light marks, so
/// its lines are informative and never match the page.
pub(crate) fn bar(w: u32, h: u32, seed: u64) -> Vec<u8> {
    let mut p = Page::filled(w, h, [32, 36, 44]);
    let mut rng = Rng::new(seed);
    for y in 0..h {
        for x in 0..w {
            if y % 7 != 0 && rng.range(0, 100) < 30 {
                p.set(x, y, [220, 224, 230]);
            }
        }
    }
    p.bgra
}
