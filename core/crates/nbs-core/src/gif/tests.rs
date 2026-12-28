use super::*;

const W: usize = 40;
const H: usize = 30;

fn options() -> GifOptions {
    GifOptions {
        fps: 30,
        colors: 256,
        dithers: false,
        optimizes: true,
    }
}

type Pixel = [u8; 3];

/// A `W` × `H` frame of BGRA, from RGB.
fn frame(color: impl Fn(usize, usize) -> Pixel) -> Vec<u8> {
    (0..W * H)
        .flat_map(|i| {
            let [r, g, b] = color(i % W, i / W);
            [b, g, r, 255]
        })
        .collect()
}

fn plain(color: Pixel) -> Vec<u8> {
    frame(|_, _| color)
}

/// Frame `i` of a film in which everything changes.
fn changing(i: usize) -> Vec<u8> {
    plain([
        (i * 37 % 256) as u8,
        (i * 91 % 256) as u8,
        (i * 53 % 256) as u8,
    ])
}

fn encode(
    options: GifOptions,
    frames: impl IntoIterator<Item = (f64, Vec<u8>)>,
    end: f64,
) -> Vec<u8> {
    let mut writer = GifWriter::new(W as u32, H as u32, options).unwrap();
    let mut file = Vec::new();
    for (time, frame) in frames {
        file.extend(writer.push(&frame, time).unwrap());
    }
    file.extend(writer.finish(end).unwrap());
    file
}

struct Shown {
    delay: u32,
    /// Left, top, width, height of what was written.
    part: [usize; 4],
    colors: usize,
    /// What is on the screen, in RGB.
    picture: Vec<Pixel>,
}

/// The file as a viewer shows it.
fn decode(file: &[u8]) -> (Vec<Shown>, ::gif::Repeat) {
    let mut decoder = ::gif::DecodeOptions::new().read_info(file).unwrap();
    assert_eq!(
        (decoder.width() as usize, decoder.height() as usize),
        (W, H)
    );
    let (mut picture, mut shown) = (vec![[0, 0, 0]; W * H], Vec::new());
    while let Some(f) = decoder.read_next_frame().unwrap() {
        assert_eq!(f.dispose, ::gif::DisposalMethod::Keep);
        let palette = f.palette.as_ref().unwrap();
        for (i, index) in f.buffer.iter().enumerate() {
            if Some(*index) == f.transparent {
                continue;
            }
            let (x, y, c) = (
                f.left as usize + i % f.width as usize,
                f.top as usize + i / f.width as usize,
                *index as usize * 3,
            );
            picture[y * W + x] = [palette[c], palette[c + 1], palette[c + 2]];
        }
        let used: std::collections::HashSet<_> = f.buffer.iter().collect();
        shown.push(Shown {
            delay: f.delay as u32,
            part: [f.left, f.top, f.width, f.height].map(usize::from),
            colors: used.len(),
            picture: picture.clone(),
        });
    }
    (shown, decoder.repeat())
}

fn length(shown: &[Shown]) -> u32 {
    shown.iter().map(|s| s.delay).sum()
}

fn rgb(frame: &[u8]) -> Vec<Pixel> {
    frame.chunks(4).map(|p| [p[2], p[1], p[0]]).collect()
}

/// The largest difference in any channel.
fn distance(a: &[Pixel], b: &[Pixel]) -> u8 {
    a.iter()
        .flatten()
        .zip(b.iter().flatten())
        .map(|(a, b)| a.abs_diff(*b))
        .max()
        .unwrap()
}

#[test]
fn every_frame_has_its_time() {
    let file = encode(
        options(),
        (0..20).map(|i| (i as f64 / 10.0, changing(i))),
        2.0,
    );
    let (shown, repeat) = decode(&file);
    assert_eq!(repeat, ::gif::Repeat::Infinite);
    assert_eq!(shown.iter().map(|s| s.delay).collect::<Vec<_>>(), [10; 20]);
    for (i, s) in shown.iter().enumerate() {
        assert_eq!(s.picture, rgb(&changing(i)), "{i}");
    }
}

/// 15 frames a second are 6.67 hundredths each, which a GIF cannot say.
#[test]
fn the_times_add_up_to_the_movie() {
    let (shown, _) = decode(&encode(
        GifOptions {
            fps: 15,
            ..options()
        },
        (0..150).map(|i| (i as f64 / 15.0, changing(i))),
        10.0,
    ));
    assert_eq!((shown.len(), length(&shown)), (150, 1000));
    assert!(shown.iter().all(|s| s.delay == 6 || s.delay == 7));
}

#[test]
fn a_still_screen_is_one_frame() {
    let still = |i: usize| (i as f64 / 10.0, plain([20, 90, 200]));
    let (shown, _) = decode(&encode(options(), (0..10).map(still), 1.0));
    assert_eq!((shown.len(), length(&shown)), (1, 100));
    let (shown, _) = decode(&encode(
        GifOptions {
            optimizes: false,
            ..options()
        },
        (0..10).map(still),
        1.0,
    ));
    assert_eq!((shown.len(), length(&shown)), (10, 100));
    assert!(shown.iter().all(|s| s.part == [0, 0, W, H]));
}

/// A movie has a picture only when the screen changed.
#[test]
fn a_gap_between_pictures_is_kept() {
    let (shown, _) = decode(&encode(
        options(),
        [(0.0, changing(1)), (0.1, changing(2)), (1.1, changing(3))],
        1.5,
    ));
    assert_eq!(
        shown.iter().map(|s| s.delay).collect::<Vec<_>>(),
        [10, 100, 40]
    );
    // The first one is on from the start, whenever it was taken.
    let (shown, _) = decode(&encode(
        options(),
        [(0.25, changing(1)), (0.5, changing(2))],
        1.0,
    ));
    assert_eq!(shown.iter().map(|s| s.delay).collect::<Vec<_>>(), [50, 50]);
}

/// One frame can last 655.35 seconds at the most.
#[test]
fn a_very_long_still_is_split() {
    let (shown, _) = decode(&encode(
        options(),
        [(0.0, changing(1)), (1400.0, changing(2))],
        1401.0,
    ));
    assert_eq!(length(&shown), 140_100);
    assert_eq!(shown.len(), 4);
    assert_eq!(shown[2].picture, rgb(&changing(1)));
    assert_eq!(shown[3].picture, rgb(&changing(2)));
}

#[test]
fn only_what_changed_is_written() {
    let square = |on: bool| {
        frame(move |x, y| {
            if on && (5..9).contains(&x) && (7..12).contains(&y) {
                [255, 0, 0]
            } else {
                [(x * 6) as u8, (y * 8) as u8, 90]
            }
        })
    };
    let file = encode(
        options(),
        [
            (0.0, square(false)),
            (0.5, square(true)),
            (1.0, square(false)),
        ],
        1.5,
    );
    let (shown, _) = decode(&file);
    assert_eq!(
        shown.iter().map(|s| s.part).collect::<Vec<_>>(),
        [[0, 0, W, H], [5, 7, 4, 5], [5, 7, 4, 5]]
    );
    // Fewer colours than the square needs of its own are no problem either.
    assert!(
        shown[2].picture[8 * W + 6]
            .iter()
            .zip([36, 64, 90])
            .all(|(a, b)| a.abs_diff(b) < 4)
    );
}

/// A movie's still parts are never quite still.
#[test]
fn what_no_one_can_see_is_not_written() {
    let noisy = |i: usize| frame(move |x, y| [100 + ((x + y + i) % 3) as u8, 100, 100]);
    let (shown, _) = decode(&encode(
        options(),
        (0..10).map(|i| (i as f64 / 10.0, noisy(i))),
        1.0,
    ));
    assert_eq!((shown.len(), length(&shown)), (1, 100));
    // Slow changes add up to one that can be seen.
    let fade = |i: usize| plain([100 + i as u8, 100, 100]);
    let (shown, _) = decode(&encode(
        options(),
        (0..60).map(|i| (i as f64 / 10.0, fade(i))),
        6.0,
    ));
    assert!(shown.len() > 8, "{}", shown.len());
    assert!(distance(&shown.last().unwrap().picture, &rgb(&fade(59))) <= 3);
}

/// Of the pictures in one frame's time the last one counts: nothing may
/// come after it.
#[test]
fn a_faster_movie_is_thinned_out() {
    let (shown, _) = decode(&encode(
        GifOptions {
            fps: 15,
            ..options()
        },
        (0..60).map(|i| (i as f64 / 60.0, changing(i))),
        1.0,
    ));
    assert_eq!((shown.len(), length(&shown)), (15, 100));
    assert_eq!(shown[14].picture, rgb(&changing(59)));
    // Pictures come a little early and late: none of these is too many.
    let late = [0.0, 0.004, -0.006, 0.01];
    let (shown, _) = decode(&encode(
        GifOptions {
            fps: 15,
            ..options()
        },
        (0..60).map(|i| (i as f64 / 15.0 + late[i % 4], changing(i))),
        4.0,
    ));
    assert_eq!((shown.len(), length(&shown)), (60, 400));
}

/// Every colour there is, more or less.
fn rainbow() -> Vec<u8> {
    frame(|x, y| {
        [
            (x * 255 / (W - 1)) as u8,
            (y * 255 / (H - 1)) as u8,
            ((x * 7 + y * 13) % 256) as u8,
        ]
    })
}

#[test]
fn a_frame_keeps_to_its_colors() {
    for colors in [2, 64, 100, 256] {
        for (dithers, optimizes) in [(false, false), (false, true), (true, false), (true, true)] {
            let (shown, _) = decode(&encode(
                GifOptions {
                    colors,
                    dithers,
                    optimizes,
                    ..options()
                },
                [(0.0, rainbow()), (0.5, changing(4)), (1.0, rainbow())],
                1.5,
            ));
            for s in &shown {
                assert!(s.colors <= colors as usize, "{} of {colors}", s.colors);
            }
            assert!(shown[2].colors > colors as usize / 2);
        }
    }
}

#[test]
fn more_colors_come_closer() {
    let error = |colors| {
        let (shown, _) = decode(&encode(
            GifOptions {
                colors,
                ..options()
            },
            [(0.0, rainbow())],
            1.0,
        ));
        shown[0]
            .picture
            .iter()
            .flatten()
            .zip(rgb(&rainbow()).iter().flatten())
            .map(|(a, b)| (*a as f64 - *b as f64).powi(2))
            .sum::<f64>()
            / (3 * W * H) as f64
    };
    let (few, many) = (error(64), error(256));
    assert!(many < few / 1.5, "{many} {few}");
    assert!(many < 250.0, "{many}");
}

/// A colour is kept as it is while there is room for all.
#[test]
fn few_colors_are_exact() {
    let text = frame(|x, y| {
        if (x / 3 + y / 5) % 2 == 0 {
            [251, 250, 249]
        } else {
            [(x * 5) as u8, 3, 7]
        }
    });
    let (shown, _) = decode(&encode(options(), [(0.0, text.clone())], 1.0));
    assert_eq!(shown[0].picture, rgb(&text));
}

/// Seen from afar a dithered ramp is a ramp.
#[test]
fn dithering_keeps_the_mean() {
    let ramp = frame(|x, _| [(100 + x) as u8; 3]);
    let error = |dithers| {
        let (shown, _) = decode(&encode(
            GifOptions {
                colors: 2,
                dithers,
                optimizes: false,
                ..options()
            },
            [(0.0, ramp.clone())],
            1.0,
        ));
        // Between the two colours: no mix is darker or lighter than both.
        (3..7)
            .map(|c| {
                let mean = |p: &[Pixel]| {
                    (0..W * H)
                        .filter(|i| i % W / 4 == c)
                        .map(|i| p[i][0] as f64)
                        .sum::<f64>()
                        / (4 * H) as f64
                };
                (mean(&shown[0].picture) - mean(&rgb(&ramp))).abs()
            })
            .fold(0.0, f64::max)
    };
    let (with, without) = (error(true), error(false));
    assert!(with < without / 1.5, "{with} {without}");
}

/// Each frame leaves as soon as it is known how long it lasts.
#[test]
fn nothing_piles_up() {
    let mut writer = GifWriter::new(W as u32, H as u32, options()).unwrap();
    writer.push(&changing(0), 0.0).unwrap();
    for i in 1..50 {
        let bytes = writer.push(&changing(i), i as f64 / 10.0).unwrap().len();
        assert!((1..5000).contains(&bytes), "{i}: {bytes}");
    }
    assert_eq!(writer.finish(5.0).unwrap().last(), Some(&0x3B));
}

#[test]
fn what_makes_no_sense_is_refused() {
    for (w, h) in [(0, 10), (10, 0), (65_536, 10), (10, 65_536)] {
        assert_eq!(
            GifWriter::new(w, h, options()).err(),
            Some(GifError::BadSize)
        );
    }
    let mut writer = GifWriter::new(W as u32, H as u32, options()).unwrap();
    assert_eq!(writer.push(&[0; 12], 0.0), Err(GifError::BadBuffer));
    assert_eq!(
        GifWriter::new(4, 4, options()).unwrap().finish(1.0),
        Err(GifError::Empty)
    );
    // Times that run backwards, are none, or end too early.
    writer.push(&changing(1), 1.0).unwrap();
    writer.push(&changing(2), 0.5).unwrap();
    writer.push(&changing(3), f64::NAN).unwrap();
    assert_eq!(writer.finish(-1.0).unwrap().last(), Some(&0x3B));
    // More colours than there can be, and none.
    for colors in [0, 1, 100_000] {
        encode(
            GifOptions {
                colors,
                fps: 0,
                ..options()
            },
            [(0.0, rainbow()), (1.0, changing(1))],
            2.0,
        );
    }
}
