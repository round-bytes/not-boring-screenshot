//! Resumable uploads to Google Drive, with an optional public link.

use std::sync::Arc;
use std::time::Duration;

use reqwest::StatusCode;
use reqwest::blocking::{Body, RequestBuilder, Response};
use reqwest::header::{CONTENT_RANGE, CONTENT_TYPE, LOCATION, RANGE};
use serde::Deserialize;

use super::auth::{encode_form, lock, percent_encode, unexpected_response};
use super::{DriveClient, KEY_FOLDER_ID};
use crate::transfer::{
    Reporter, file_length, is_transient, open_slice, same_origin, wait_before_retry,
};
use crate::{
    CancelToken, CloudError, MAX_ATTEMPTS, UploadProgress, UploadRequest, UploadResult, http,
};

/// The Drive folder uploads go into unless they name another.
pub const FOLDER_NAME: &str = "Openshot";
/// Bytes sent per request; Drive wants a multiple of 256 KiB for all but the last one.
pub const CHUNK_SIZE: u64 = 8 * 1024 * 1024;
pub use crate::transfer::CHUNK_TIMEOUT;

const CHUNK_UNIT: u64 = 256 * 1024;
const DEFAULT_BACKOFF: Duration = Duration::from_millis(500);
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

/// Ids Drive has set aside for files to come.
#[derive(Deserialize)]
struct IdList {
    ids: Vec<String>,
}

/// The answer to a folder lookup. An empty list may be left out altogether.
#[derive(Deserialize)]
struct FileList {
    files: Option<Vec<FileId>>,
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

fn file_link(id: &str) -> String {
    format!("https://drive.google.com/file/d/{id}/view")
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

    /// Uploads a file into its Drive folder and, when asked, makes it readable by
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
        let folder = self.ensure_folder(folder_name(&request.folder), &cancel)?;
        // Drive names a file when it is complete, unless it was given a name of its own before.
        let early = if progress.wants_link() {
            self.reserve_id()
        } else {
            None
        };
        let session = self.start_session(&request, &folder, early.as_deref(), total)?;
        if let Some(id) = &early {
            progress.on_link(file_link(id));
        }
        let reporter = Arc::new(Reporter::new(progress, total));
        let id = match self.send_chunks(&session, &request.path, total, &reporter, &cancel) {
            Ok(id) => id,
            Err(error @ (CloudError::Cancelled | CloudError::Io(_))) => {
                self.delete_session(&session);
                return Err(error);
            }
            Err(other) => return Err(other),
        };
        if cancel.is_cancelled() {
            // The last bytes were in when the cancel came: nothing may be shared or kept.
            self.delete_file(&id);
            return Err(CloudError::Cancelled);
        }
        let shared = if request.make_public {
            self.share(&id, &cancel)
        } else {
            Some(false)
        };
        // A cancel during sharing may have left a permission behind; deleting the file ends it.
        let Some(is_public) = shared.filter(|_| !cancel.is_cancelled()) else {
            self.delete_file(&id);
            return Err(CloudError::Cancelled);
        };
        reporter.finish();
        Ok(UploadResult {
            link: file_link(&id),
            remote_id: id,
            is_public,
        })
    }

    /// The id of our folder called `name`: the stored one if it still exists, else one of ours
    /// that Drive still has, else a new one. Whichever it is, it is stored. One upload at a time runs
    /// this, so two started together make one folder: the second finds the one the first stored.
    fn ensure_folder(&self, name: &str, cancel: &CancelToken) -> Result<String, CloudError> {
        let _gate = lock(&self.folder_gate);
        // An upload cancelled while it waited for the gate stops before any request.
        if cancel.is_cancelled() {
            return Err(CloudError::Cancelled);
        }
        let api = &self.config.endpoints.api;
        // Kept with the name it was asked for by, so another choice is looked up again, and a
        // folder renamed in Drive stays the one.
        let stored = self.store.get(KEY_FOLDER_ID.to_string());
        if let Some((id, _)) = stored
            .as_deref()
            .and_then(|stored| stored.split_once('\n'))
            .filter(|(_, asked)| *asked == name)
        {
            let url = format!("{api}/files/{}?fields=id,trashed", percent_encode(id));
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
                        return Ok(id.to_string());
                    }
                }
                _ => return Err(failure(response)),
            }
        }
        if cancel.is_cancelled() {
            return Err(CloudError::Cancelled);
        }
        let id = match self.find_folder(name)? {
            Some(id) => id,
            None => {
                if cancel.is_cancelled() {
                    return Err(CloudError::Cancelled);
                }
                self.create_folder(name)?
            }
        };
        self.store
            .set(KEY_FOLDER_ID.to_string(), format!("{id}\n{name}"))
            .map_err(CloudError::Store)?;
        Ok(id)
    }

    /// The oldest folder of ours called `name` that is not in the trash, wherever
    /// it was moved. Under the `drive.file` scope Drive lists only files this app made for
    /// this account, so whatever it finds is ours. A failed lookup is an error, never "none".
    fn find_folder(&self, name: &str) -> Result<Option<String>, CloudError> {
        let query = encode_form(&[
            ("q", &folder_query(name)),
            ("spaces", "drive"),
            ("orderBy", "createdTime"),
            ("pageSize", "1"),
            ("fields", "files(id)"),
        ]);
        let url = format!("{}/files?{query}", self.config.endpoints.api);
        let response = self.send(|token| {
            Ok(self
                .http
                .get(&url)
                .timeout(self.request_timeout)
                .bearer_auth(token))
        })?;
        if !response.status().is_success() {
            return Err(failure(response));
        }
        let list: FileList = response.json().map_err(|_| unexpected_response())?;
        Ok(list
            .files
            .unwrap_or_default()
            .into_iter()
            .find_map(|file| file.id))
    }

    /// Makes a folder in the root of the account's Drive.
    fn create_folder(&self, name: &str) -> Result<String, CloudError> {
        let url = format!("{}/files", self.config.endpoints.api);
        let metadata = serde_json::json!({ "name": name, "mimeType": FOLDER_MIME });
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
        created.id.ok_or_else(unexpected_response)
    }

    /// An id for a file that does not exist yet; `None` when Drive gives none, and the link is
    /// then known at the end, as usual.
    fn reserve_id(&self) -> Option<String> {
        let url = format!(
            "{}/files/generateIds?count=1&space=drive&type=files",
            self.config.endpoints.api
        );
        let response = self
            .send(|token| {
                Ok(self
                    .http
                    .get(&url)
                    .timeout(self.request_timeout)
                    .bearer_auth(token))
            })
            .ok()?;
        if !response.status().is_success() {
            return None;
        }
        let list: IdList = response.json().ok()?;
        // It becomes part of an address on the clipboard.
        list.ids.into_iter().next().filter(|id| {
            !id.is_empty()
                && id
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b == b'-' || b == b'_')
        })
    }

    /// Opens a resumable session and returns its address.
    fn start_session(
        &self,
        request: &UploadRequest,
        folder: &str,
        id: Option<&str>,
        total: u64,
    ) -> Result<String, CloudError> {
        let upload = &self.config.endpoints.upload;
        let url = format!("{upload}/files?uploadType=resumable");
        let mut metadata = serde_json::json!({ "name": request.name, "parents": [folder] });
        if let Some(id) = id {
            metadata["id"] = id.into();
        }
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
            let reader = open_slice(path, (start, end), cancel, reporter)?;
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
        wait_before_retry(self.upload_settings.backoff, failures);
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
    /// Returns `None` when the upload was cancelled before the sharing was done.
    /// A refusal leaves the upload private: the file is already there, and failing now would
    /// only invite a duplicate.
    fn share(&self, id: &str, cancel: &CancelToken) -> Option<bool> {
        let url = format!(
            "{}/files/{}/permissions",
            self.config.endpoints.api,
            percent_encode(id)
        );
        let permission = serde_json::json!({ "role": "reader", "type": "anyone" });
        for attempt in 1..=MAX_ATTEMPTS {
            if cancel.is_cancelled() {
                return None;
            }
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
                Ok(()) => return Some(true),
                Err(error) if is_transient(&error) && attempt < MAX_ATTEMPTS => {
                    self.wait_before_retry(attempt);
                }
                Err(_) => return Some(false),
            }
        }
        Some(false)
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

/// What the folder of an upload is called.
fn folder_name(asked: &str) -> &str {
    match asked.trim() {
        "" => FOLDER_NAME,
        name => name,
    }
}

/// The Drive search for a folder: its name, the folder type, not in the trash.
fn folder_query(name: &str) -> String {
    format!(
        "name = '{}' and mimeType = '{}' and trashed = false",
        quote_in_query(name),
        quote_in_query(FOLDER_MIME)
    )
}

/// `value` ready to go between single quotes in a Drive search: each `\` and `'` in it gets
/// a `\` in front.
fn quote_in_query(value: &str) -> String {
    let mut quoted = String::with_capacity(value.len());
    for c in value.chars() {
        if c == '\\' || c == '\'' {
            quoted.push('\\');
        }
        quoted.push(c);
    }
    quoted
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

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn quotes_and_backslashes_are_escaped_in_a_search_value() {
        // Google's own example: name contains 'quinn\'s paper\\essay'.
        assert_eq!(
            quote_in_query("quinn's paper\\essay"),
            "quinn\\'s paper\\\\essay"
        );
        assert_eq!(quote_in_query("\\'"), "\\\\\\'");
        assert_eq!(quote_in_query(FOLDER_NAME), FOLDER_NAME);
    }

    #[test]
    fn the_folder_query_names_the_folder_its_type_and_not_the_trash() {
        assert_eq!(
            folder_query(FOLDER_NAME),
            "name = 'Openshot' and mimeType = 'application/vnd.google-apps.folder' \
             and trashed = false"
        );
    }
}
