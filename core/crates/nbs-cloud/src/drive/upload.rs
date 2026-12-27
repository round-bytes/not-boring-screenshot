//! Resumable uploads to Google Drive, with an optional public link.

use std::fs::File;
use std::io::{self, Read, Seek, SeekFrom};
use std::sync::{Arc, Mutex};
use std::time::Duration;

use reqwest::StatusCode;
use reqwest::blocking::{Body, RequestBuilder, Response};
use reqwest::header::{CONTENT_RANGE, CONTENT_TYPE, LOCATION, RANGE};
use serde::Deserialize;

use super::auth::{percent_encode, unexpected_response};
use super::{DriveClient, KEY_FOLDER_ID};
use crate::{
    CancelToken, CloudError, MAX_ATTEMPTS, UploadProgress, UploadRequest, UploadResult, http,
};

/// The Drive folder every upload goes into.
pub const FOLDER_NAME: &str = "Not Boring Screenshot";
/// Bytes sent per request; Drive wants a multiple of 256 KiB for all but the last one.
pub const CHUNK_SIZE: u64 = 8 * 1024 * 1024;
/// How long one chunk request may take in total. The blocking client has no limit for
/// "no progress", so this bounds a connection that goes quiet; a timed-out chunk is resumed.
pub const CHUNK_TIMEOUT: Duration = Duration::from_secs(10 * 60);

const CHUNK_UNIT: u64 = 256 * 1024;
const DEFAULT_BACKOFF: Duration = Duration::from_millis(500);
/// Progress is passed on only after this many new bytes, or a 200th of the file if larger.
const MIN_REPORT_STEP: u64 = 64 * 1024;
const REPORT_DIVISOR: u64 = 200;
/// Deleting an abandoned session must not keep a cancel waiting.
const SESSION_DELETE_TIMEOUT: Duration = Duration::from_secs(5);
const FOLDER_MIME: &str = "application/vnd.google-apps.folder";

/// What `with_chunk_size`, `with_backoff` and `with_chunk_timeout` adjust.
#[derive(Clone, Copy)]
pub(super) struct Settings {
    chunk_size: u64,
    backoff: Duration,
    chunk_timeout: Duration,
}

impl Default for Settings {
    fn default() -> Self {
        Self {
            chunk_size: CHUNK_SIZE,
            backoff: DEFAULT_BACKOFF,
            chunk_timeout: CHUNK_TIMEOUT,
        }
    }
}

#[derive(Deserialize)]
struct FolderState {
    trashed: Option<bool>,
}

#[derive(Deserialize)]
struct FileId {
    id: Option<String>,
}

#[derive(Deserialize)]
struct ErrorBody {
    error: Option<ErrorDetail>,
}

#[derive(Deserialize)]
struct ErrorDetail {
    errors: Option<Vec<ErrorItem>>,
}

#[derive(Deserialize)]
struct ErrorItem {
    reason: Option<String>,
}

/// What a chunk request or a status query learned.
enum Step {
    /// The file is complete; this is its id.
    Done(String),
    /// The session holds this many bytes.
    Next(u64),
}

/// Passes progress on to the caller: it never goes down, and it stays below the total
/// until `finish`, which is called once the server has acknowledged the last byte.
struct Reporter {
    sink: Arc<dyn UploadProgress>,
    total: u64,
    highest: Mutex<u64>,
}

impl Reporter {
    /// Reports bytes handed to the network, but only once they add up to a visible step.
    fn report(&self, sent: u64) {
        self.pass_on(sent, false);
    }

    /// Reports bytes the server has acknowledged, whatever the step.
    fn report_acknowledged(&self, sent: u64) {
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

    fn finish(&self) {
        let _held = self.highest.lock().unwrap_or_else(|p| p.into_inner());
        self.sink.on_progress(self.total, self.total);
    }
}

/// The body of one chunk: a slice of the file. Every read stops at once when the upload is
/// cancelled and reports how much has been handed over.
struct ChunkReader {
    file: io::Take<File>,
    start: u64,
    handed: u64,
    cancel: Arc<CancelToken>,
    reporter: Arc<Reporter>,
}

impl Read for ChunkReader {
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

impl DriveClient {
    /// Sets how many bytes each chunk request carries, rounded down to a multiple of 256 KiB
    /// (and at least one such unit), as Drive requires.
    pub fn with_chunk_size(mut self, bytes: u64) -> Self {
        self.upload_settings.chunk_size = (bytes / CHUNK_UNIT).max(1) * CHUNK_UNIT;
        self
    }

    /// Sets the wait before the first retry of a chunk; it doubles after each failure.
    pub fn with_backoff(mut self, first: Duration) -> Self {
        self.upload_settings.backoff = first;
        self
    }

    /// Replaces the 10 minute limit on one chunk request.
    #[doc(hidden)]
    pub fn with_chunk_timeout(mut self, timeout: Duration) -> Self {
        self.upload_settings.chunk_timeout = timeout;
        self
    }

    /// Uploads a file into the app's Drive folder and, when asked, makes it readable by
    /// anyone with the link. Blocks until done, failed or cancelled.
    pub fn upload(
        &self,
        request: UploadRequest,
        progress: Arc<dyn UploadProgress>,
        cancel: Arc<CancelToken>,
    ) -> Result<UploadResult, CloudError> {
        if !self.is_connected() {
            return Err(CloudError::NotConnected);
        }
        let total = file_length(&request.path)?;
        if cancel.is_cancelled() {
            return Err(CloudError::Cancelled);
        }
        let folder = self.ensure_folder()?;
        let session = self.start_session(&request, &folder, total)?;
        let reporter = Arc::new(Reporter {
            sink: progress,
            total,
            highest: Mutex::new(0),
        });
        let id = match self.send_chunks(&session, &request.path, total, &reporter, &cancel) {
            Ok(id) => id,
            Err(CloudError::Cancelled) => {
                self.delete_session(&session);
                return Err(CloudError::Cancelled);
            }
            Err(other) => return Err(other),
        };
        if cancel.is_cancelled() {
            // The last bytes were in when the cancel came: nothing may be shared or kept.
            self.delete_file(&id);
            return Err(CloudError::Cancelled);
        }
        reporter.finish();
        let is_public = request.make_public && self.share(&id);
        Ok(UploadResult {
            link: format!("https://drive.google.com/file/d/{id}/view"),
            remote_id: id,
            is_public,
        })
    }

    /// The id of the app's folder: the stored one if it still exists, else a new one.
    fn ensure_folder(&self) -> Result<String, CloudError> {
        let api = &self.config.endpoints.api;
        if let Some(id) = self.store.get(KEY_FOLDER_ID.to_string()) {
            let url = format!("{api}/files/{}?fields=id,trashed", percent_encode(&id));
            let response = self.send(|token| {
                Ok(self
                    .http
                    .get(&url)
                    .timeout(self.request_timeout)
                    .bearer_auth(token))
            })?;
            match response.status() {
                StatusCode::NOT_FOUND => {}
                status if status.is_success() => {
                    let state: FolderState = response.json().map_err(|_| unexpected_response())?;
                    if !state.trashed.unwrap_or(false) {
                        return Ok(id);
                    }
                }
                _ => return Err(failure(response)),
            }
        }
        let url = format!("{api}/files");
        let metadata = serde_json::json!({ "name": FOLDER_NAME, "mimeType": FOLDER_MIME });
        let response = self.send(|token| {
            Ok(self
                .http
                .post(&url)
                .timeout(self.request_timeout)
                .bearer_auth(token)
                .json(&metadata))
        })?;
        if !response.status().is_success() {
            return Err(failure(response));
        }
        let created: FileId = response.json().map_err(|_| unexpected_response())?;
        let id = created.id.ok_or_else(unexpected_response)?;
        self.store
            .set(KEY_FOLDER_ID.to_string(), id.clone())
            .map_err(CloudError::Store)?;
        Ok(id)
    }

    /// Opens a resumable session and returns its address.
    fn start_session(
        &self,
        request: &UploadRequest,
        folder: &str,
        total: u64,
    ) -> Result<String, CloudError> {
        let upload = &self.config.endpoints.upload;
        let url = format!("{upload}/files?uploadType=resumable");
        let metadata = serde_json::json!({ "name": request.name, "parents": [folder] });
        let response = self.send(|token| {
            Ok(self
                .http
                .post(&url)
                .timeout(self.request_timeout)
                .bearer_auth(token)
                .header("X-Upload-Content-Type", &request.mime_type)
                .header("X-Upload-Content-Length", total)
                .header(CONTENT_TYPE, "application/json; charset=UTF-8")
                .body(metadata.to_string()))
        })?;
        if !response.status().is_success() {
            return Err(failure(response));
        }
        let location = response
            .headers()
            .get(LOCATION)
            .and_then(|value| value.to_str().ok())
            .ok_or_else(unexpected_response)?;
        if !same_origin(location, upload) {
            return Err(CloudError::Server {
                status: 200,
                message: "unexpected upload address".into(),
            });
        }
        Ok(location.to_string())
    }

    /// Sends the file piece by piece, resuming after failures, and returns the file's id.
    fn send_chunks(
        &self,
        session: &str,
        path: &str,
        total: u64,
        reporter: &Arc<Reporter>,
        cancel: &Arc<CancelToken>,
    ) -> Result<String, CloudError> {
        let settings = self.upload_settings;
        let mut offset = 0;
        let mut failures = 0u32;
        // The most the server has ever acknowledged; failures are forgiven only past it.
        let mut high_water = 0;
        let mut ask_server = false;
        loop {
            if cancel.is_cancelled() {
                return Err(CloudError::Cancelled);
            }
            let outcome = if ask_server {
                self.query_status(session, total)
            } else {
                let end = (offset + settings.chunk_size).min(total);
                self.put_chunk(session, path, (offset, end), total, reporter, cancel)
            };
            match outcome {
                Ok(Step::Done(id)) => return Ok(id),
                Ok(Step::Next(stored)) if stored >= total => return Err(unexpected_response()),
                Ok(Step::Next(stored)) => {
                    let advanced = stored > high_water;
                    if advanced {
                        high_water = stored;
                        failures = 0;
                        reporter.report_acknowledged(stored);
                    }
                    if ask_server {
                        // The server's count is the truth, even when it is behind our own.
                        offset = stored;
                        ask_server = false;
                    } else if stored > offset {
                        offset = stored;
                    } else {
                        // A chunk that moved the session nowhere is a failure like any other.
                        failures += 1;
                        if failures >= MAX_ATTEMPTS {
                            return Err(CloudError::Server {
                                status: 308,
                                message: "the upload made no progress".into(),
                            });
                        }
                        self.wait_before_retry(failures);
                        ask_server = true;
                    }
                }
                Err(_) if cancel.is_cancelled() => return Err(CloudError::Cancelled),
                Err(error) if is_transient(&error) => {
                    failures += 1;
                    if failures >= MAX_ATTEMPTS {
                        return Err(error);
                    }
                    self.wait_before_retry(failures);
                    ask_server = true;
                }
                Err(error) => return Err(error),
            }
        }
    }

    /// Sends the bytes `range.0..range.1` of the file.
    fn put_chunk(
        &self,
        session: &str,
        path: &str,
        range: (u64, u64),
        total: u64,
        reporter: &Arc<Reporter>,
        cancel: &Arc<CancelToken>,
    ) -> Result<Step, CloudError> {
        let (start, end) = range;
        let response = self.send(|token| {
            let mut file = File::open(path).map_err(file_error)?;
            file.seek(SeekFrom::Start(start)).map_err(file_error)?;
            let reader = ChunkReader {
                file: file.take(end - start),
                start,
                handed: 0,
                cancel: cancel.clone(),
                reporter: reporter.clone(),
            };
            Ok(self
                .http
                .put(session)
                .timeout(self.upload_settings.chunk_timeout)
                .bearer_auth(token)
                .header(CONTENT_RANGE, format!("bytes {start}-{}/{total}", end - 1))
                .body(Body::sized(reader, end - start)))
        })?;
        read_step(response)
    }

    /// Asks the session how many bytes it holds.
    fn query_status(&self, session: &str, total: u64) -> Result<Step, CloudError> {
        let response = self.send(|token| {
            Ok(self
                .http
                .put(session)
                .timeout(self.request_timeout)
                .bearer_auth(token)
                .header(CONTENT_RANGE, format!("bytes */{total}"))
                .body(Vec::new()))
        })?;
        read_step(response)
    }

    fn wait_before_retry(&self, failures: u32) {
        let factor = 1u32 << (failures - 1).min(10);
        let wait = self.upload_settings.backoff.saturating_mul(factor);
        if !wait.is_zero() {
            std::thread::sleep(wait);
        }
    }

    /// Tells Drive to forget a session. Nothing depends on the answer.
    fn delete_session(&self, session: &str) {
        let timeout = self.request_timeout.min(SESSION_DELETE_TIMEOUT);
        let _ = self.send(|token| {
            Ok(self
                .http
                .delete(session)
                .timeout(timeout)
                .bearer_auth(token))
        });
    }

    /// Removes a file that was uploaded but must not stay. Nothing depends on the answer.
    fn delete_file(&self, id: &str) {
        let url = format!("{}/files/{}", self.config.endpoints.api, percent_encode(id));
        let timeout = self.request_timeout.min(SESSION_DELETE_TIMEOUT);
        let _ = self.send(|token| Ok(self.http.delete(&url).timeout(timeout).bearer_auth(token)));
    }

    /// Lets anyone with the link read the file, trying again when the failure is transient.
    /// A refusal leaves the upload private: the file is already there, and failing now would
    /// only invite a duplicate.
    fn share(&self, id: &str) -> bool {
        let url = format!(
            "{}/files/{}/permissions",
            self.config.endpoints.api,
            percent_encode(id)
        );
        let permission = serde_json::json!({ "role": "reader", "type": "anyone" });
        for attempt in 1..=MAX_ATTEMPTS {
            let outcome = self
                .send(|token| {
                    Ok(self
                        .http
                        .post(&url)
                        .timeout(self.request_timeout)
                        .bearer_auth(token)
                        .json(&permission))
                })
                .and_then(|response| {
                    if response.status().is_success() {
                        Ok(())
                    } else {
                        Err(failure(response))
                    }
                });
            match outcome {
                Ok(()) => return true,
                Err(error) if is_transient(&error) && attempt < MAX_ATTEMPTS => {
                    self.wait_before_retry(attempt);
                }
                Err(_) => return false,
            }
        }
        false
    }

    /// Sends a request with the access token. A 401 means the token was refused: it is
    /// replaced once and the same request is built and sent again.
    fn send(
        &self,
        build: impl Fn(&str) -> Result<RequestBuilder, CloudError>,
    ) -> Result<Response, CloudError> {
        let once = || {
            let token = self.access_token()?;
            build(&token)?.send().map_err(|e| http::network_error(&e))
        };
        let response = once()?;
        if response.status() != StatusCode::UNAUTHORIZED {
            return Ok(response);
        }
        self.forget_access_token();
        once()
    }
}

/// The length of a file that exists and is not empty.
fn file_length(path: &str) -> Result<u64, CloudError> {
    let meta = std::fs::metadata(path).map_err(file_error)?;
    if !meta.is_file() || meta.len() == 0 {
        return Err(CloudError::Io(
            "the file is empty or is not a regular file".into(),
        ));
    }
    File::open(path).map_err(file_error)?;
    Ok(meta.len())
}

fn file_error(error: io::Error) -> CloudError {
    CloudError::Io(format!("could not read the file ({:?})", error.kind()))
}

/// Turns the answer to a chunk or a status query into what it says about the session.
fn read_step(response: Response) -> Result<Step, CloudError> {
    let status = response.status();
    if status == StatusCode::PERMANENT_REDIRECT {
        return stored_bytes(&response).map(Step::Next);
    }
    if status.is_success() {
        let file: FileId = response.json().map_err(|_| unexpected_response())?;
        return file.id.map(Step::Done).ok_or_else(unexpected_response);
    }
    Err(failure(response))
}

/// How many bytes the session holds, from `Range: bytes=0-N`. No header means none.
fn stored_bytes(response: &Response) -> Result<u64, CloudError> {
    let Some(value) = response.headers().get(RANGE) else {
        return Ok(0);
    };
    value
        .to_str()
        .ok()
        .and_then(|text| text.strip_prefix("bytes=0-"))
        .and_then(|last| last.parse::<u64>().ok())
        .map(|last| last + 1)
        .ok_or_else(unexpected_response)
}

/// The error for a refused request. Only the status and, for a 403, the reason are read.
/// A 403 for too many requests is a transient failure, so it is reported as a 429.
fn failure(response: Response) -> CloudError {
    let status = response.status();
    if status == StatusCode::FORBIDDEN {
        let reasons = error_reasons(response);
        let has = |name: &str| reasons.iter().any(|reason| reason == name);
        if has("storageQuotaExceeded") {
            return CloudError::QuotaExceeded;
        }
        if has("rateLimitExceeded") || has("userRateLimitExceeded") {
            return http::status_error(StatusCode::TOO_MANY_REQUESTS);
        }
        return http::status_error(status);
    }
    http::status_error(status)
}

/// The `reason` of each error in a Google error body.
fn error_reasons(response: Response) -> Vec<String> {
    response
        .json::<ErrorBody>()
        .ok()
        .and_then(|body| body.error)
        .and_then(|detail| detail.errors)
        .map(|items| items.into_iter().filter_map(|item| item.reason).collect())
        .unwrap_or_default()
}

/// A failure that another try may cure: the network, a busy or broken server.
fn is_transient(error: &CloudError) -> bool {
    match error {
        CloudError::Network(_) => true,
        CloudError::Server { status, .. } => *status == 429 || *status >= 500,
        _ => false,
    }
}

/// True when `address` is on the same scheme, host and port as `endpoint`.
fn same_origin(address: &str, endpoint: &str) -> bool {
    let (Ok(address), Ok(endpoint)) = (reqwest::Url::parse(address), reqwest::Url::parse(endpoint))
    else {
        return false;
    };
    address.scheme() == endpoint.scheme()
        && address.host_str() == endpoint.host_str()
        && address.port_or_known_default() == endpoint.port_or_known_default()
}
