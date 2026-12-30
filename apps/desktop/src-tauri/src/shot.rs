//! A picture in memory and the files it becomes.

use image::codecs::{jpeg::JpegEncoder, png};
use image::{ExtendedColorType, ImageEncoder, RgbaImage, imageops};

/// Straight (not premultiplied) RGBA8, with its pixels per point.
#[derive(Clone, Debug, PartialEq)]
pub struct Shot {
    pub rgba: Vec<u8>,
    pub width: u32,
    pub height: u32,
    pub scale: f32,
}

#[derive(Clone, Copy, Debug, Default, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
pub struct Area {
    pub x: u32,
    pub y: u32,
    pub w: u32,
    pub h: u32,
}

impl Area {
    /// The part of it inside `width` x `height`; None when nothing is.
    pub fn within(self, width: u32, height: u32) -> Option<Area> {
        let (x, y) = (self.x.min(width), self.y.min(height));
        let (w, h) = (self.w.min(width - x), self.h.min(height - y));
        (w > 0 && h > 0).then_some(Area { x, y, w, h })
    }
}

impl Shot {
    pub fn new(image: RgbaImage, scale: f32) -> Shot {
        let (width, height) = image.dimensions();
        Shot { rgba: image.into_raw(), width, height, scale: if scale.is_finite() && scale > 0.0 { scale } else { 1.0 } }
    }

    pub fn image(&self) -> RgbaImage {
        RgbaImage::from_raw(self.width, self.height, self.rgba.clone()).expect("a shot's size fits its pixels")
    }

    pub fn crop(&self, area: Area) -> Option<Shot> {
        let area = area.within(self.width, self.height)?;
        let mut rgba = Vec::with_capacity((area.w * area.h * 4) as usize);
        for y in area.y..area.y + area.h {
            let start = ((y * self.width + area.x) * 4) as usize;
            rgba.extend_from_slice(&self.rgba[start..start + (area.w * 4) as usize]);
        }
        Some(Shot { rgba, width: area.w, height: area.h, scale: self.scale })
    }

    /// No more than `side` pixels on its longer side.
    pub fn fitted(&self, side: u32) -> Shot {
        let longer = self.width.max(self.height);
        if longer <= side {
            return self.clone();
        }
        let size = |length: u32| ((length as u64 * side as u64 / longer as u64) as u32).max(1);
        Shot::new(imageops::thumbnail(&self.image(), size(self.width), size(self.height)), self.scale)
    }

    /// One pixel per point.
    /// Stretched to exactly this size.
    pub fn sized(&self, width: u32, height: u32) -> Shot {
        if (self.width, self.height) == (width, height) {
            return self.clone();
        }
        let image = if width <= self.width && height <= self.height {
            image::imageops::thumbnail(&self.image(), width, height)
        } else {
            image::imageops::resize(&self.image(), width, height, image::imageops::FilterType::Triangle)
        };
        Shot::new(image, self.scale)
    }

    pub fn at_1x(&self) -> Shot {
        if self.scale <= 1.0 {
            return self.clone();
        }
        let size = |length: u32| ((length as f32 / self.scale).round() as u32).max(1);
        Shot::new(imageops::resize(&self.image(), size(self.width), size(self.height), imageops::FilterType::Triangle), 1.0)
    }

    /// A line of one pixel, a quarter black, just inside its edge.
    pub fn bordered(mut self) -> Shot {
        let (w, h) = (self.width, self.height);
        for y in 0..h {
            let edge = y == 0 || y + 1 == h;
            for x in (0..w).filter(|x| edge || *x == 0 || *x + 1 == w) {
                let at = ((y * w + x) * 4) as usize;
                for value in &mut self.rgba[at..at + 3] {
                    *value = (*value as u32 * 3 / 4) as u8;
                }
                self.rgba[at + 3] = self.rgba[at + 3].max(64);
            }
        }
        self
    }

    /// As the core wants it.
    pub fn premultiplied(&self) -> Vec<u8> {
        let mut pixels = self.rgba.clone();
        for p in pixels.chunks_exact_mut(4).filter(|p| p[3] != 255) {
            let a = p[3] as u32;
            for value in &mut p[..3] {
                *value = ((*value as u32 * a + 127) / 255) as u8;
            }
        }
        pixels
    }

    pub fn from_premultiplied(mut pixels: Vec<u8>, width: u32, height: u32, scale: f32) -> Shot {
        straighten(&mut pixels);
        Shot { rgba: pixels, width, height, scale }
    }

    pub fn png(&self) -> Result<Vec<u8>, String> {
        let mut out = Vec::new();
        png::PngEncoder::new_with_quality(&mut out, png::CompressionType::Fast, png::FilterType::Adaptive)
            .write_image(&self.rgba, self.width, self.height, ExtendedColorType::Rgba8)
            .map_err(|e| e.to_string())?;
        Ok(out)
    }

    /// On white where it is see-through.
    pub fn jpeg(&self, quality: u8) -> Result<Vec<u8>, String> {
        let mut rgb = Vec::with_capacity((self.width * self.height * 3) as usize);
        for p in self.rgba.chunks_exact(4) {
            let a = p[3] as u32;
            rgb.extend(p[..3].iter().map(|v| ((*v as u32 * a + 255 * (255 - a) + 127) / 255) as u8));
        }
        let mut out = Vec::new();
        JpegEncoder::new_with_quality(&mut out, quality)
            .write_image(&rgb, self.width, self.height, ExtendedColorType::Rgb8)
            .map_err(|e| e.to_string())?;
        Ok(out)
    }

    pub fn encoded(&self, format: &str) -> Result<Vec<u8>, String> {
        match format {
            "jpg" | "jpeg" => self.jpeg(90),
            "webp" => {
                let mut out = Vec::new();
                image::codecs::webp::WebPEncoder::new_lossless(&mut out)
                    .write_image(&self.rgba, self.width, self.height, ExtendedColorType::Rgba8)
                    .map_err(|e| e.to_string())?;
                Ok(out)
            }
            _ => self.png(),
        }
    }

    /// Not compressed: a web view reads it at once, where a PNG of a whole
    /// screen takes a third of a second to make.
    pub fn bmp(&self) -> Vec<u8> {
        let size = self.rgba.len() as u32;
        let mut out = Vec::with_capacity(54 + size as usize);
        out.extend_from_slice(b"BM");
        for value in [54 + size, 0, 54, 40, self.width, (-(self.height as i32)) as u32] {
            out.extend_from_slice(&value.to_le_bytes());
        }
        out.extend_from_slice(&[1, 0, 32, 0]);
        for value in [0, size, 0, 0, 0, 0u32] {
            out.extend_from_slice(&value.to_le_bytes());
        }
        out.extend(self.rgba.chunks_exact(4).flat_map(|p| [p[2], p[1], p[0], 255]));
        out
    }

    pub fn decode(bytes: &[u8]) -> Result<Shot, String> {
        let image = image::load_from_memory(bytes).map_err(|e| e.to_string())?;
        Ok(Shot::new(image.into_rgba8(), 1.0))
    }
}

/// Premultiplied pixels to straight ones, in place.
pub fn straighten(pixels: &mut [u8]) {
    for p in pixels.chunks_exact_mut(4).filter(|p| p[3] != 0 && p[3] != 255) {
        let a = p[3] as u32;
        for value in &mut p[..3] {
            *value = ((*value as u32 * 255 + a / 2) / a).min(255) as u8;
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn sample() -> Shot {
        let image = RgbaImage::from_fn(6, 4, |x, y| image::Rgba([x as u8 * 40, y as u8 * 60, 9, 255]));
        Shot::new(image, 2.0)
    }

    #[test]
    fn a_crop_stays_inside() {
        let crop = sample().crop(Area { x: 4, y: 1, w: 10, h: 2 }).unwrap();
        assert_eq!((crop.width, crop.height), (2, 2));
        assert_eq!(&crop.rgba[..4], &[160, 60, 9, 255]);
        assert!(sample().crop(Area { x: 6, y: 0, w: 1, h: 1 }).is_none());
    }

    #[test]
    fn png_and_webp_keep_every_pixel() {
        for format in ["png", "webp"] {
            assert_eq!(Shot::decode(&sample().encoded(format).unwrap()).unwrap().rgba, sample().rgba, "{format}");
        }
        assert!(sample().encoded("jpg").unwrap().starts_with(&[0xFF, 0xD8]));
    }

    #[test]
    fn a_bmp_has_the_right_header() {
        let bmp = sample().bmp();
        assert_eq!(bmp.len(), 54 + 6 * 4 * 4);
        assert_eq!(&bmp[54..58], &[9, 0, 0, 255]);
    }

    #[test]
    fn sizes() {
        assert_eq!((sample().at_1x().width, sample().at_1x().scale), (3, 1.0));
        assert_eq!((sample().fitted(3).width, sample().fitted(3).height), (3, 2));
        assert_eq!(sample().bordered().rgba[3], 255);
    }

    #[test]
    fn premultiplying_goes_there_and_back() {
        let shot = Shot { rgba: vec![200, 100, 50, 128], width: 1, height: 1, scale: 1.0 };
        let back = Shot::from_premultiplied(shot.premultiplied(), 1, 1, 1.0);
        assert!(back.rgba.iter().zip(&shot.rgba).all(|(a, b)| a.abs_diff(*b) <= 1));
    }
}
