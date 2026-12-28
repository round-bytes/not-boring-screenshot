//! The GIF writer as one UniFFI object. Every call is blocking; a panic or a
//! poisoned lock maps to `GifError::Internal` instead of unwinding into
//! Swift. `finish` spends the writer: afterwards every call is `Finished`.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, Mutex};

use nbs_core::gif::{self as core, GifWriter};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Error)]
pub enum GifError {
    BadSize,
    BadBuffer,
    /// There was no frame.
    Empty,
    /// The writer was finished.
    Finished,
    Internal,
}

impl std::fmt::Display for GifError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            GifError::BadSize => "the size is out of range",
            GifError::BadBuffer => "the frame buffer does not match the frame size",
            GifError::Empty => "there was no frame",
            GifError::Finished => "the GIF was already finished",
            GifError::Internal => "the GIF writer failed internally",
        })
    }
}

impl std::error::Error for GifError {}

impl From<core::GifError> for GifError {
    fn from(e: core::GifError) -> Self {
        match e {
            core::GifError::BadSize => GifError::BadSize,
            core::GifError::BadBuffer => GifError::BadBuffer,
            core::GifError::Empty => GifError::Empty,
        }
    }
}

#[derive(uniffi::Object)]
pub struct GifWriterHandle {
    /// `None` once finished.
    inner: Mutex<Option<GifWriter>>,
}

impl GifWriterHandle {
    /// Runs `f` on the slot; a panic or a poisoned lock is `Internal`.
    fn with<T>(
        &self,
        f: impl FnOnce(&mut Option<GifWriter>) -> Result<T, GifError>,
    ) -> Result<T, GifError> {
        catch_unwind(AssertUnwindSafe(|| {
            f(&mut *self.inner.lock().map_err(|_| GifError::Internal)?)
        }))
        .unwrap_or(Err(GifError::Internal))
    }
}

#[uniffi::export]
impl GifWriterHandle {
    /// Frames are `width` × `height` pixels (sides 1 to 65,535), at most
    /// `fps` a second, with at most `colors` (2 to 256) each. `dithers`
    /// mixes them for those that are missing; `optimizes` writes only what
    /// changed.
    #[uniffi::constructor]
    pub fn new(
        width: u32,
        height: u32,
        fps: u32,
        colors: u32,
        dithers: bool,
        optimizes: bool,
    ) -> Result<Arc<Self>, GifError> {
        let writer = GifWriter::new(
            width,
            height,
            core::GifOptions {
                fps,
                colors,
                dithers,
                optimizes,
            },
        )?;
        Ok(Arc::new(GifWriterHandle {
            inner: Mutex::new(Some(writer)),
        }))
    }

    /// Adds the frame that is on from `time`, in seconds: BGRA, rows without
    /// padding. Returns the next piece of the file.
    pub fn push(&self, bgra: &[u8], time: f64) -> Result<Vec<u8>, GifError> {
        self.with(|slot| Ok(slot.as_mut().ok_or(GifError::Finished)?.push(bgra, time)?))
    }

    /// Ends the last frame at `end`, in seconds, and returns the rest of the
    /// file.
    pub fn finish(&self, end: f64) -> Result<Vec<u8>, GifError> {
        self.with(|slot| Ok(slot.take().ok_or(GifError::Finished)?.finish(end)?))
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_file_comes_out_in_pieces() {
        let gif = GifWriterHandle::new(2, 2, 15, 256, false, true).unwrap();
        let mut file = gif.push(&[10; 16], 0.0).unwrap();
        file.extend(gif.push(&[200; 16], 0.5).unwrap());
        file.extend(gif.finish(1.0).unwrap());
        assert_eq!((&file[..6], file.last()), (&b"GIF89a"[..], Some(&0x3B)));
        assert_eq!(gif.push(&[0; 16], 2.0), Err(GifError::Finished));
        assert_eq!(gif.finish(2.0), Err(GifError::Finished));
    }

    #[test]
    fn errors_reach_the_app() {
        assert_eq!(
            GifWriterHandle::new(0, 2, 15, 256, false, true).err(),
            Some(GifError::BadSize)
        );
        let gif = GifWriterHandle::new(2, 2, 15, 256, false, true).unwrap();
        assert_eq!(gif.push(&[0; 3], 0.0), Err(GifError::BadBuffer));
        assert_eq!(gif.finish(1.0), Err(GifError::Empty));
    }
}
