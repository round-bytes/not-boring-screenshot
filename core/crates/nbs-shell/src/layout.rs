//! Sizes and places from docs/design-guide.md, in points from the top left.

#[derive(Clone, Copy, Debug, Default, PartialEq)]
pub struct Rect {
    pub x: f64,
    pub y: f64,
    pub w: f64,
    pub h: f64,
}

pub const CARD_WIDTH: f64 = 210.0;
pub const CARD_HEIGHT: f64 = 150.0;
pub const CORNER_RADIUS: f64 = 18.0;
pub const MOST_CARDS: usize = 5;
const SIDE: f64 = 40.0;
const FOOT: f64 = 100.0;
const BETWEEN: f64 = 10.0;

/// Where `count` cards go in a display's work area: the oldest at the bottom,
/// the newest on top, which is also their order here.
pub fn cards(work: Rect, right: bool, count: usize) -> Vec<Rect> {
    let x = if right { work.x + work.w - SIDE - CARD_WIDTH } else { work.x + SIDE };
    let lowest = work.y + work.h - FOOT - CARD_HEIGHT;
    (0..count.min(MOST_CARDS))
        .map(|i| Rect { x, y: lowest - i as f64 * (CARD_HEIGHT + BETWEEN), w: CARD_WIDTH, h: CARD_HEIGHT })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cards_stack_upwards_from_the_corner() {
        let work = Rect { x: 100.0, y: 0.0, w: 1000.0, h: 800.0 };
        let left = cards(work, false, 2);
        assert_eq!((left[0].x, left[0].y), (140.0, 550.0));
        assert_eq!(left[1].y, 390.0);
        assert_eq!(cards(work, true, 1)[0].x, 850.0);
        assert_eq!(cards(work, true, 9).len(), MOST_CARDS);
    }
}
