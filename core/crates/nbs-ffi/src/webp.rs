//! WebP writing as one call. A panic maps to `WebpError::Internal` instead of
//! unwinding into Swift.

use std::panic::{AssertUnwindSafe, catch_unwind};

use nbs_core::webp as core;

#[derive(Debug, Clone, Copy, PartialEq, Eq, uniffi::Error)]
pub enum WebpError {
    BadSize,
    BadBuffer,
    Internal,
}

impl std::fmt::Display for WebpError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.write_str(match self {
            WebpError::BadSize => "the size is out of range",
            WebpError::BadBuffer => "the pixel buffer does not match the size",
            WebpError::Internal => "the WebP writer failed internally",
        })
    }
}

impl std::error::Error for WebpError {}

impl From<core::WebpError> for WebpError {
    fn from(e: core::WebpError) -> Self {
        match e {
            core::WebpError::BadSize => WebpError::BadSize,
            core::WebpError::BadBuffer => WebpError::BadBuffer,
            core::WebpError::Internal => WebpError::Internal,
        }
    }
}

/// A lossy WebP of premultiplied RGBA pixels (sides 1 to 16,383), keeping
/// transparency, the colour profile `icc` (empty for none) and `dpi`.
#[uniffi::export]
pub fn encode_webp(
    rgba: Vec<u8>,
    width: u32,
    height: u32,
    icc: Vec<u8>,
    dpi: f64,
    quality: u8,
) -> Result<Vec<u8>, WebpError> {
    catch_unwind(AssertUnwindSafe(|| {
        Ok(core::encode(&rgba, width, height, &icc, dpi, quality)?)
    }))
    .unwrap_or(Err(WebpError::Internal))
}
