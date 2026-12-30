//! The scrolling-capture stitcher as one UniFFI object. Records and enums
//! mirror the core types 1:1. Every call is blocking; a panic or a poisoned
//! lock maps to `StitchError::Internal` (or the empty answer of a call that
//! cannot fail) instead of unwinding into Swift.
//!
//! `finish` spends the stitcher: afterwards `push` is `Finished`, `axis` and
//! `preview` and `finish` are `None`, and `length` is 0.

use std::panic::{AssertUnwindSafe, catch_unwind};
use std::sync::{Arc, Mutex};

use nbs_core::stitch::{self as core, Stitcher};

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Error)]
pub enum StitchError {
    BadSize,
    BadBuffer,
    /// The stitcher was finished.
    Finished,
    Internal,
}

impl std::fmt::Display for StitchError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            StitchError::BadSize => "the frame size or longest length is out of range",
            StitchError::BadBuffer => "the frame buffer does not match the frame size",
            StitchError::Finished => "the stitcher was already finished",
            StitchError::Internal => "the stitcher failed internally",
        })
    }
}

impl std::error::Error for StitchError {}

impl From<core::StitchError> for StitchError {
    fn from(e: core::StitchError) -> Self {
        match e {
            core::StitchError::BadSize => StitchError::BadSize,
            core::StitchError::BadBuffer => StitchError::BadBuffer,
        }
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Axis {
    Vertical,
    Horizontal,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Enum)]
pub enum Push {
    First,
    NoMotion,
    Appended { added: u32 },
    Revisited,
    Ambiguous,
    Lost,
    Full,
}

/// RGBA8, opaque, rows without padding.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Stitched {
    pub width: u32,
    pub height: u32,
    pub rgba: Vec<u8>,
}

impl From<core::Axis> for Axis {
    fn from(a: core::Axis) -> Self {
        match a {
            core::Axis::Vertical => Axis::Vertical,
            core::Axis::Horizontal => Axis::Horizontal,
        }
    }
}

impl From<core::Push> for Push {
    fn from(p: core::Push) -> Self {
        match p {
            core::Push::First => Push::First,
            core::Push::NoMotion => Push::NoMotion,
            core::Push::Appended { added } => Push::Appended { added },
            core::Push::Revisited => Push::Revisited,
            core::Push::Ambiguous => Push::Ambiguous,
            core::Push::Lost => Push::Lost,
            core::Push::Full => Push::Full,
        }
    }
}

impl From<core::Stitched> for Stitched {
    fn from(s: core::Stitched) -> Self {
        Stitched {
            width: s.width,
            height: s.height,
            rgba: s.rgba,
        }
    }
}

#[derive(uniffi::Object)]
pub struct StitcherHandle {
    /// `None` once finished.
    inner: Mutex<Option<Stitcher>>,
}

impl StitcherHandle {
    /// Runs `f` on the slot; a panic or a poisoned lock is `Internal`.
    fn with<T>(&self, f: impl FnOnce(&mut Option<Stitcher>) -> T) -> Result<T, StitchError> {
        catch_unwind(AssertUnwindSafe(|| {
            let mut slot = self.inner.lock().map_err(|_| StitchError::Internal)?;
            Ok(f(&mut slot))
        }))
        .unwrap_or(Err(StitchError::Internal))
    }
}

#[uniffi::export]
impl StitcherHandle {
    /// A stitcher for BGRA frames of `width` × `height` (sides 1 to 16,384)
    /// whose result may grow to `max_length` along the axis (from the
    /// longer side to 16,384).
    #[uniffi::constructor]
    pub fn new(width: u32, height: u32, max_length: u32) -> Result<Arc<Self>, StitchError> {
        let stitcher = Stitcher::new(width, height, max_length)?;
        Ok(Arc::new(StitcherHandle {
            inner: Mutex::new(Some(stitcher)),
        }))
    }

    /// Adds a BGRA frame, rows without padding. A buffer of the wrong
    /// length is `BadBuffer` and changes nothing.
    /// By reference, so the bridge does not copy the frame a byte at a time.
    pub fn push(&self, bgra: &[u8]) -> Result<Push, StitchError> {
        self.with(|slot| match slot {
            Some(s) => s.push(bgra).map(Push::from).map_err(StitchError::from),
            None => Err(StitchError::Finished),
        })?
    }

    /// The axis, once the first movement decided it.
    pub fn axis(&self) -> Option<Axis> {
        self.with(|slot| slot.as_ref().and_then(Stitcher::axis).map(Axis::from))
            .unwrap_or(None)
    }

    /// The result's length along the axis, as `finish` would return it.
    pub fn length(&self) -> u32 {
        self.with(|slot| slot.as_ref().map_or(0, Stitcher::length))
            .unwrap_or(0)
    }

    /// The result so far, downscaled to fit `max_side`.
    pub fn preview(&self, max_side: u32) -> Option<Stitched> {
        self.with(|slot| {
            slot.as_ref()
                .map(|s| s.preview(max_side))
                .filter(|p| p.width > 0)
                .map(Stitched::from)
        })
        .unwrap_or(None)
    }

    /// The result, once; `None` when no frame was pushed or already
    /// finished.
    pub fn finish(&self) -> Option<Stitched> {
        self.with(|slot| {
            slot.take()
                .map(Stitcher::finish)
                .filter(|s| s.width > 0)
                .map(Stitched::from)
        })
        .unwrap_or(None)
    }
}
