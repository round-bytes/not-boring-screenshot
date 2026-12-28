//! WebP files from the premultiplied RGBA pixels the apps hold. macOS can
//! read WebP and not write it.

use image_webp::{ColorType, EncoderParams, WebPEncoder};

/// The largest side a lossy WebP frame can have.
pub const MAX_SIDE: u32 = 16383;

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum WebpError {
    /// A side is 0 or longer than `MAX_SIDE`.
    BadSize,
    BadBuffer,
    Internal,
}

/// Encodes `rgba` (`width × height × 4` bytes, premultiplied) lossily at
/// `quality` (0 to 100), keeping transparency. `icc` is the colour profile of
/// the pixels (empty for none) and `dpi` is stored as EXIF resolution.
pub fn encode(
    rgba: &[u8],
    width: u32,
    height: u32,
    icc: &[u8],
    dpi: f64,
    quality: u8,
) -> Result<Vec<u8>, WebpError> {
    if width == 0 || height == 0 || width > MAX_SIDE || height > MAX_SIDE {
        return Err(WebpError::BadSize);
    }
    if rgba.len() != width as usize * height as usize * 4 {
        return Err(WebpError::BadBuffer);
    }
    let mut out = Vec::new();
    let mut encoder = WebPEncoder::new(&mut out);
    let mut params = EncoderParams::default();
    params.use_lossy = true;
    params.lossy_quality = quality.min(100);
    encoder.set_params(params);
    if !icc.is_empty() {
        encoder.set_icc_profile(icc.to_vec());
    }
    if dpi.is_finite() && dpi >= 1.0 {
        encoder.set_exif_metadata(resolution_exif(dpi.round() as u32));
    }
    let opaque = rgba.chunks_exact(4).all(|p| p[3] == 255);
    let encoded = if opaque {
        let rgb: Vec<u8> = rgba
            .chunks_exact(4)
            .flat_map(|p| [p[0], p[1], p[2]])
            .collect();
        encoder.encode(&rgb, width, height, ColorType::Rgb8)
    } else {
        encoder.encode(&straight(rgba), width, height, ColorType::Rgba8)
    };
    encoded.map_err(|_| WebpError::Internal)?;
    Ok(out)
}

/// The pixels with their colour no longer multiplied by alpha, as WebP
/// stores them.
fn straight(rgba: &[u8]) -> Vec<u8> {
    let mut out = rgba.to_vec();
    for p in out.chunks_exact_mut(4) {
        let a = u32::from(p[3]);
        if a != 0 && a != 255 {
            for c in &mut p[..3] {
                *c = ((u32::from(*c) * 255 + a / 2) / a).min(255) as u8;
            }
        }
    }
    out
}

/// A TIFF block holding only the resolution, in pixels per inch.
fn resolution_exif(dpi: u32) -> Vec<u8> {
    const RATIONAL: u16 = 5;
    const SHORT: u16 = 3;
    const INCH: u32 = 2;
    // Header, entry count, three entries and the next-directory offset.
    const X_AT: u32 = 8 + 2 + 3 * 12 + 4;
    let mut t = b"II*\0".to_vec();
    t.extend(8u32.to_le_bytes());
    t.extend(3u16.to_le_bytes());
    for (tag, kind, value) in [
        (282u16, RATIONAL, X_AT),
        (283, RATIONAL, X_AT + 8),
        (296, SHORT, INCH),
    ] {
        t.extend(tag.to_le_bytes());
        t.extend(kind.to_le_bytes());
        t.extend(1u32.to_le_bytes());
        t.extend(value.to_le_bytes());
    }
    t.extend(0u32.to_le_bytes());
    for _ in 0..2 {
        t.extend(dpi.to_le_bytes());
        t.extend(1u32.to_le_bytes());
    }
    t
}

#[cfg(test)]
mod tests {
    use super::*;
    use image_webp::WebPDecoder;
    use std::io::Cursor;

    fn decoded(bytes: &[u8]) -> (u32, u32, Vec<u8>, bool) {
        let mut d = WebPDecoder::new(Cursor::new(bytes)).unwrap();
        let (w, h) = d.dimensions();
        let mut buffer = vec![0; d.output_buffer_size().unwrap()];
        d.read_image(&mut buffer).unwrap();
        (w, h, buffer, d.has_alpha())
    }

    #[test]
    fn an_opaque_picture_keeps_its_size_and_colour_and_has_no_alpha() {
        let rgba: Vec<u8> = std::iter::repeat_n([200u8, 30, 40, 255], 40 * 24)
            .flatten()
            .collect();
        let (w, h, pixels, alpha) = decoded(&encode(&rgba, 40, 24, &[], 144.0, 90).unwrap());
        assert_eq!((w, h, alpha), (40, 24, false));
        for (got, want) in pixels[..3].iter().zip([200u8, 30, 40]) {
            assert!(got.abs_diff(want) <= 6, "{got} {want}");
        }
    }

    #[test]
    fn transparency_is_kept_and_colour_is_stored_unmultiplied() {
        // Half-transparent red, premultiplied.
        let rgba: Vec<u8> = std::iter::repeat_n([128u8, 0, 0, 128], 16 * 16)
            .flatten()
            .collect();
        let (_, _, pixels, alpha) = decoded(&encode(&rgba, 16, 16, &[], 72.0, 90).unwrap());
        assert!(alpha);
        assert_eq!(pixels[3], 128);
        assert!(pixels[0] > 240, "{}", pixels[0]);
    }

    #[test]
    fn the_profile_and_the_resolution_are_stored() {
        let bytes = encode(&[255; 16], 2, 2, b"profile", 144.0, 90).unwrap();
        let mut d = WebPDecoder::new(Cursor::new(&bytes[..])).unwrap();
        assert_eq!(d.icc_profile().unwrap().as_deref(), Some(&b"profile"[..]));
        assert_eq!(d.exif_metadata().unwrap(), Some(resolution_exif(144)));
    }

    #[test]
    fn a_bad_size_or_buffer_is_an_error() {
        assert_eq!(encode(&[], 0, 1, &[], 72.0, 90), Err(WebpError::BadSize));
        assert_eq!(
            encode(&[], MAX_SIDE + 1, 1, &[], 72.0, 90),
            Err(WebpError::BadSize)
        );
        assert_eq!(
            encode(&[0; 3], 1, 1, &[], 72.0, 90),
            Err(WebpError::BadBuffer)
        );
    }
}
