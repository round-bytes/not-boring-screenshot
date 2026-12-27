//! The pieces every upload client needs: reading a slice of a file under a cancel flag,
//! throttled and clamped progress, backoff and the test for a failure worth another try.

use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use crate::{CancelToken, CloudError, UploadProgress};

/// How long one chunk or part request may take in total. The blocking client has no limit
/// for "no progress", so this bounds a connection that goes quiet; the piece is then sent again.
pub const CHUNK_TIMEOUT: Duration = Duration::from_secs(10 * 60);

/// Progress is passed on only after this many new bytes, or a 200th of the file if larger.
const MIN_REPORT_STEP: u64 = 64 * 1024;
const REPORT_DIVISOR: u64 = 200;

/// Passes progress on to the caller: it never goes down, and it stays below the total
/// until `finish`, which is called once the server has acknowledged the last byte.
pub(crate) struct Reporter {
    sink: Arc<dyn UploadProgress>,
    total: u64,
    highest: Mutex<u64>,
}

impl Reporter {
    pub(crate) fn new(sink: Arc<dyn UploadProgress>, total: u64) -> Self {
        Self {
            sink,
            total,
            highest: Mutex::new(0),
        }
    }

    /// Reports bytes handed to the network, but only once they add up to a visible step.
    pub(crate) fn report(&self, sent: u64) {
        self.pass_on(sent, false);
    }

    /// Reports bytes the server has acknowledged, whatever the step.
    pub(crate) fn report_acknowledged(&self, sent: u64) {
        self.pass_on(sent, true);
    }

    fn pass_on(&self, sent: u64, always: bool) {
        let step = MIN_REPORT_STEP.max(self.total / REPORT_DIVISOR);
        let sent = sent.min(self.total.saturating_sub(1));
        let mut highest = self.highest.lock().unwrap_or_else(|p| p.into_inner());
        if sent > *highest && (always || sent - *highest >= step) {
            *highest = sent;
            // Held across the call so two reports cannot arrive out of order.
            self.sink.on_progress(sent, self.total);
        }
    }

    pub(crate) fn finish(&self) {
        let _held = self.highest.lock().unwrap_or_else(|p| p.into_inner());
        self.sink.on_progress(self.total, self.total);
    }
}

/// The body of one request: a slice of the file. Every read stops at once when the upload is
/// cancelled and reports how much has been handed over.
pub(crate) struct SliceReader {
    file: io::Take<File>,
    start: u64,
    handed: u64,
    cancel: Arc<CancelToken>,
    reporter: Arc<Reporter>,
}

impl Read for SliceReader {
    fn read(&mut self, buf: &mut [u8]) -> io::Result<usize> {
        if self.cancel.is_cancelled() {
            return Err(io::Error::other("cancelled"));
        }
        let n = self.file.read(buf)?;
        if n > 0 {
            self.handed += n as u64;
            self.reporter.report(self.start + self.handed);
        }
        Ok(n)
    }
}

/// Opens the bytes `start..end` of a file as a request body.
pub(crate) fn open_slice(
    path: &str,
    range: (u64, u64),
    cancel: &Arc<CancelToken>,
    reporter: &Arc<Reporter>,
) -> Result<SliceReader, CloudError> {
    let (start, end) = range;
    let mut file = File::open(path).map_err(file_error)?;
    // A file that shrank since the upload began cannot be sent whole; trying again won't help.
    if file.metadata().map_err(file_error)?.len() < end {
        return Err(CloudError::Io("the file became shorter".into()));
    }
    file.seek(SeekFrom::Start(start)).map_err(file_error)?;
    Ok(SliceReader {
        file: file.take(end - start),
        start,
        handed: 0,
        cancel: cancel.clone(),
        reporter: reporter.clone(),
    })
}

/// The length of a file that exists and is not empty.
pub(crate) fn file_length(path: &str) -> Result<u64, CloudError> {
    let meta = std::fs::metadata(path).map_err(file_error)?;
    if !meta.is_file() || meta.len() == 0 {
        return Err(CloudError::Io(
            "the file is empty or is not a regular file".into(),
        ));
    }
    File::open(path).map_err(file_error)?;
    Ok(meta.len())
}

pub(crate) fn file_error(error: io::Error) -> CloudError {
    CloudError::Io(format!("could not read the file ({:?})", error.kind()))
}

/// Waits before the next try: `first` after the first failure, doubling after each one.
pub(crate) fn wait_before_retry(first: Duration, failures: u32) {
    let factor = 1u32 << (failures - 1).min(10);
    let wait = first.saturating_mul(factor);
    if !wait.is_zero() {
        std::thread::sleep(wait);
    }
}

/// A failure that another try may cure: the network, a busy or broken server.
pub(crate) fn is_transient(error: &CloudError) -> bool {
    match error {
        CloudError::Network(_) => true,
        CloudError::Server { status, .. } => *status == 429 || *status >= 500,
        _ => false,
    }
}

/// True when `address` is on the same scheme, host and port as `endpoint`.
pub(crate) fn same_origin(address: &str, endpoint: &str) -> bool {
    let (Ok(address), Ok(endpoint)) = (reqwest::Url::parse(address), reqwest::Url::parse(endpoint))
    else {
        return false;
    };
    address.scheme() == endpoint.scheme()
        && address.host_str() == endpoint.host_str()
        && address.port_or_known_default() == endpoint.port_or_known_default()
}
