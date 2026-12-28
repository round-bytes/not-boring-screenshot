//! The client of Not Boring Cloud, the small server a person hosts themselves. A capture is
//! uploaded in parts and answered with a share link.

use std::cell::Cell;
use std::io::Read;
use std::sync::Arc;
use std::time::Duration;

use reqwest::blocking::{Body, Client, Response};
use reqwest::header::CONTENT_TYPE;
use reqwest::{StatusCode, Url};
use serde::Deserialize;
use serde::de::DeserializeOwned;

use crate::transfer::{
    CHUNK_TIMEOUT, Reporter, file_length, is_transient, open_slice, wait_before_retry,
};
use crate::{
    CancelToken, CloudError, MAX_ATTEMPTS, SecretStore, UploadProgress, UploadRequest,
    UploadResult, http,
};

/// Where the connection is kept in the `SecretStore`: one value holding the token and the
/// address it was issued for, so the two can never be read apart.
pub const KEY_CLOUD_TOKEN: &str = "cloud.token";

const DEFAULT_BACKOFF: Duration = Duration::from_millis(500);
/// Removing an abandoned upload must not keep a cancel or a failure waiting.
const DISCARD_TIMEOUT: Duration = Duration::from_secs(5);
/// No answer of the server is longer than this; anything more is not read.
const MAX_BODY: u64 = 64 * 1024;
const MAX_CODE_LEN: usize = 64;
const MAX_ID_LEN: usize = 64;
/// The part sizes a server may ask for, and how many parts a file may need at most.
const MIN_PART_SIZE: u64 = 64 * 1024;
const MAX_PART_SIZE: u64 = 64 * 1024 * 1024;
const MAX_PARTS: u64 = 10_000;

/// Which server to talk to.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CloudConfig {
    pub base_url: String,
}

/// What the server says about itself.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct Instance {
    pub name: String,
    pub max_size: u64,
    pub part_size: u64,
}

/// What a link is asked to do besides opening. `Debug` never shows the password.
#[derive(Clone, Default, PartialEq, Eq)]
pub struct LinkOptions {
    /// Seconds until the link stops working.
    pub expires_in: Option<u64>,
    /// Asked of whoever opens the link.
    pub password: Option<String>,
}

impl std::fmt::Debug for LinkOptions {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("LinkOptions")
            .field("expires_in", &self.expires_in)
            .field("password", &self.password.as_ref().map(|_| "…"))
            .finish()
    }
}

pub struct CloudClient {
    base: String,
    store: Arc<dyn SecretStore>,
    http: Client,
    backoff: Duration,
    chunk_timeout: Duration,
}

#[derive(Deserialize)]
struct MeBody {
    name: Option<String>,
    max_size: Option<u64>,
    part_size: Option<u64>,
}

#[derive(Deserialize)]
struct CreatedBody {
    id: Option<String>,
    part_size: Option<u64>,
    expires_at: Option<u64>,
    protected: Option<bool>,
}

#[derive(Deserialize)]
struct Connection {
    origin: String,
    token: String,
}

/// An upload the server has started.
struct Created {
    id: String,
    part_size: Option<u64>,
    expires: bool,
    protected: bool,
}

impl CloudClient {
    /// The address must be `https://`, or `http://` for `localhost` and `127.0.0.1` only, and
    /// carry no path, query, fragment or user info.
    pub fn new(config: CloudConfig, store: Arc<dyn SecretStore>) -> Result<Self, CloudError> {
        let base = normalize(&config.base_url).ok_or(CloudError::NotConfigured)?;
        let http = http::client(http::is_loopback(&base))?;
        Ok(Self {
            base,
            store,
            http,
            backoff: DEFAULT_BACKOFF,
            chunk_timeout: CHUNK_TIMEOUT,
        })
    }

    /// Sets the wait before the first retry; it doubles after each failure.
    pub fn with_backoff(mut self, first: Duration) -> Self {
        self.backoff = first;
        self
    }

    /// Replaces the 10 minute limit on one part request.
    #[doc(hidden)]
    pub fn with_chunk_timeout(mut self, timeout: Duration) -> Self {
        self.chunk_timeout = timeout;
        self
    }

    /// True when a token is stored for this client's address.
    pub fn is_connected(&self) -> bool {
        self.token().is_ok()
    }

    /// Asks the server about itself with this token and keeps the token only if it works.
    pub fn connect(&self, token: String) -> Result<Instance, CloudError> {
        let token = token.trim().to_string();
        if !is_token(&token) {
            return Err(CloudError::AccessDenied);
        }
        let instance = self.fetch_instance(&token)?;
        let value = serde_json::json!({ "origin": self.base, "token": token }).to_string();
        self.store
            .set(KEY_CLOUD_TOKEN.to_string(), value)
            .map_err(CloudError::Store)?;
        Ok(instance)
    }

    /// What the server says about itself, asked with the stored token.
    pub fn instance(&self) -> Result<Instance, CloudError> {
        let token = self.token()?;
        self.attempt(&CancelToken::new(), || self.fetch_instance(&token))
    }

    /// Forgets the token and the address it belongs to.
    pub fn disconnect(&self) -> Result<(), CloudError> {
        self.store
            .delete(KEY_CLOUD_TOKEN.to_string())
            .map_err(CloudError::Store)
    }

    /// Uploads a file and returns its share link. Blocks until done, failed or cancelled; a
    /// cancelled or failed upload is removed from the server. Every link of this server is
    /// public to whoever has it, so `make_public` changes nothing.
    pub fn upload(
        &self,
        request: UploadRequest,
        progress: Arc<dyn UploadProgress>,
        cancel: Arc<CancelToken>,
    ) -> Result<UploadResult, CloudError> {
        self.upload_with(request, LinkOptions::default(), progress, cancel)
    }

    /// As `upload`, with a link that expires or asks for a password. Fails,
    /// with nothing left on the server, when the server is too old to do
    /// what was asked: a link must not be open when it was to be protected.
    pub fn upload_with(
        &self,
        request: UploadRequest,
        options: LinkOptions,
        progress: Arc<dyn UploadProgress>,
        cancel: Arc<CancelToken>,
    ) -> Result<UploadResult, CloudError> {
        let token = self.token()?;
        let total = file_length(&request.path)?;
        if cancel.is_cancelled() {
            return Err(CloudError::Cancelled);
        }
        let refused = Cell::new(false);
        let created = self.attempt_noting(&cancel, &refused, || {
            self.create(&token, &request, &options, total)
        })?;
        if (options.password.is_some() && !created.protected)
            || (options.expires_in.is_some() && !created.expires)
        {
            self.discard(&token, &created.id);
            return Err(CloudError::Server {
                status: 201,
                message: "the server cannot protect or expire links; update it".into(),
            });
        }
        let reporter = Arc::new(Reporter::new(progress, total));
        let sent = self.send_parts(
            &token,
            &created,
            (&request.path, total),
            (&reporter, &cancel, &refused),
        );
        if let Err(error) = sent {
            // A refused token could not delete anything either.
            if !refused.get() {
                self.discard(&token, &created.id);
            }
            return Err(error);
        }
        if cancel.is_cancelled() {
            self.discard(&token, &created.id);
            return Err(CloudError::Cancelled);
        }
        reporter.finish();
        Ok(UploadResult {
            link: format!("{}/{}", self.base, created.id),
            remote_id: created.id,
            is_public: true,
        })
    }

    /// Removes an upload. An upload that is already gone counts as removed.
    pub fn delete(&self, remote_id: String) -> Result<(), CloudError> {
        let token = self.token()?;
        if !is_id(&remote_id) {
            return Err(CloudError::Server {
                status: 400,
                message: "invalid upload id".into(),
            });
        }
        let url = self.upload_url(&remote_id, "");
        self.attempt(&CancelToken::new(), || {
            let response = self
                .http
                .delete(&url)
                .timeout(http::SHORT_REQUEST_TIMEOUT)
                .bearer_auth(&token)
                .send()
                .map_err(|e| http::network_error(&e))?;
            let status = response.status();
            if status.is_success() || status == StatusCode::NOT_FOUND {
                Ok(())
            } else {
                Err(refusal(response))
            }
        })
    }

    /// The stored token, but only when it was issued for this client's address. A value that
    /// is not the JSON written by `connect` (an older plain token) counts as not connected.
    fn token(&self) -> Result<String, CloudError> {
        let stored = self.store.get(KEY_CLOUD_TOKEN.to_string());
        match stored.and_then(|text| serde_json::from_str::<Connection>(&text).ok()) {
            Some(connection) if connection.origin == self.base => Ok(connection.token),
            _ => Err(CloudError::NotConnected),
        }
    }

    fn forget_token(&self) {
        let _ = self.store.delete(KEY_CLOUD_TOKEN.to_string());
    }

    fn upload_url(&self, id: &str, tail: &str) -> String {
        format!("{}/api/v1/uploads/{id}{tail}", self.base)
    }

    fn fetch_instance(&self, token: &str) -> Result<Instance, CloudError> {
        let response = self
            .http
            .get(format!("{}/api/v1/me", self.base))
            .timeout(http::SHORT_REQUEST_TIMEOUT)
            .bearer_auth(token)
            .send()
            .map_err(|e| http::network_error(&e))?;
        if response.status() != StatusCode::OK {
            return Err(refusal(response));
        }
        let body: Option<MeBody> = read_json(response);
        match body {
            Some(MeBody {
                name: Some(name),
                max_size: Some(max_size),
                part_size: Some(part_size),
            }) if part_size > 0 => Ok(Instance {
                name,
                max_size,
                part_size,
            }),
            _ => Err(bad_answer(200, "unexpected response")),
        }
    }

    fn create(
        &self,
        token: &str,
        request: &UploadRequest,
        options: &LinkOptions,
        total: u64,
    ) -> Result<Created, CloudError> {
        let mut body = serde_json::json!({
            "name": request.name,
            "mime_type": request.mime_type,
            "size": total,
        });
        if let Some(seconds) = options.expires_in {
            body["expires_in"] = seconds.into();
        }
        if let Some(password) = &options.password {
            body["password"] = password.as_str().into();
        }
        let response = self
            .http
            .post(format!("{}/api/v1/uploads", self.base))
            .timeout(http::SHORT_REQUEST_TIMEOUT)
            .bearer_auth(token)
            .json(&body)
            .send()
            .map_err(|e| http::network_error(&e))?;
        let status = response.status();
        if !status.is_success() {
            return Err(refusal(response));
        }
        let created: Option<CreatedBody> = read_json(response);
        match created {
            Some(CreatedBody {
                id: Some(id),
                part_size,
                expires_at,
                protected,
            }) if is_id(&id) => Ok(Created {
                id,
                part_size,
                expires: expires_at.is_some(),
                protected: protected == Some(true),
            }),
            _ => Err(bad_answer(status.as_u16(), "unexpected upload id")),
        }
    }

    /// Sends the file part by part, then completes the upload.
    fn send_parts(
        &self,
        token: &str,
        created: &Created,
        (path, total): (&str, u64),
        (reporter, cancel, refused): (&Arc<Reporter>, &Arc<CancelToken>, &Cell<bool>),
    ) -> Result<(), CloudError> {
        let part_size = created
            .part_size
            .filter(|size| (MIN_PART_SIZE..=MAX_PART_SIZE).contains(size))
            .filter(|&size| total.div_ceil(size) <= MAX_PARTS)
            .ok_or_else(|| bad_answer(201, "unexpected part size"))?;
        for n in 1..=total.div_ceil(part_size) {
            let start = (n - 1) * part_size;
            let end = start.saturating_add(part_size).min(total);
            let url = self.upload_url(&created.id, &format!("/parts/{n}"));
            self.attempt_noting(cancel, refused, || {
                let body = open_slice(path, (start, end), cancel, reporter)?;
                let response = self
                    .http
                    .put(&url)
                    .timeout(self.chunk_timeout)
                    .bearer_auth(token)
                    .header(CONTENT_TYPE, "application/octet-stream")
                    .body(Body::sized(body, end - start))
                    .send()
                    .map_err(|e| http::network_error(&e))?;
                if response.status().is_success() {
                    Ok(())
                } else {
                    Err(refusal(response))
                }
            })?;
            reporter.report_acknowledged(end);
        }
        self.attempt_noting(cancel, refused, || self.complete(token, &created.id))
    }

    /// Finishes the upload. The link is not taken from the answer: the app puts it on the
    /// clipboard, so it is built from the address that was configured.
    fn complete(&self, token: &str, id: &str) -> Result<(), CloudError> {
        let response = self
            .http
            .post(self.upload_url(id, "/complete"))
            .timeout(http::SHORT_REQUEST_TIMEOUT)
            .bearer_auth(token)
            .send()
            .map_err(|e| http::network_error(&e))?;
        if response.status().is_success() {
            Ok(())
        } else {
            Err(refusal(response))
        }
    }

    /// Asks the server to forget an upload. Nothing depends on the answer.
    fn discard(&self, token: &str, id: &str) {
        let _ = self
            .http
            .delete(self.upload_url(id, ""))
            .timeout(DISCARD_TIMEOUT)
            .bearer_auth(token)
            .send();
    }

    /// Runs one request, again after a transient failure, at most `MAX_ATTEMPTS` times in all.
    /// A refused token is forgotten. A cancel ends it at once.
    fn attempt<T>(
        &self,
        cancel: &CancelToken,
        once: impl FnMut() -> Result<T, CloudError>,
    ) -> Result<T, CloudError> {
        self.attempt_noting(cancel, &Cell::new(false), once)
    }

    /// Like `attempt`, and sets `refused` when the server refused the token, whatever error
    /// is finally returned.
    fn attempt_noting<T>(
        &self,
        cancel: &CancelToken,
        refused: &Cell<bool>,
        mut once: impl FnMut() -> Result<T, CloudError>,
    ) -> Result<T, CloudError> {
        let mut failures = 0;
        loop {
            if cancel.is_cancelled() {
                return Err(CloudError::Cancelled);
            }
            match once() {
                Ok(value) => return Ok(value),
                // A refused token is forgotten even when a cancel arrived at the same time.
                Err(CloudError::AccessDenied) => {
                    refused.set(true);
                    self.forget_token();
                    return Err(if cancel.is_cancelled() {
                        CloudError::Cancelled
                    } else {
                        CloudError::ReconnectRequired
                    });
                }
                Err(_) if cancel.is_cancelled() => return Err(CloudError::Cancelled),
                Err(error) if is_transient(&error) => {
                    failures += 1;
                    if failures >= MAX_ATTEMPTS {
                        return Err(error);
                    }
                    wait_before_retry(self.backoff, failures);
                }
                Err(error) => return Err(error),
            }
        }
    }
}

/// The address as scheme, host and port, or `None` when it is not one this client may use.
fn normalize(text: &str) -> Option<String> {
    let url = Url::parse(text.trim()).ok()?;
    let host = url.host_str()?;
    let local = matches!(host, "localhost" | "127.0.0.1");
    let allowed = match url.scheme() {
        "https" => true,
        "http" => local,
        _ => false,
    };
    let bare = url.path() == "/"
        && url.query().is_none()
        && url.fragment().is_none()
        && url.username().is_empty()
        && url.password().is_none()
        // A guard for any `@` left in the authority, e.g. `http://127.0.0.1@evil.example`,
        // where the real host is not the loopback address it starts with.
        && !url.authority().contains('@');
    (allowed && bare).then(|| url.origin().ascii_serialization())
}

/// A token is sent in a header: visible ASCII only, no spaces.
fn is_token(token: &str) -> bool {
    !token.is_empty() && token.bytes().all(|b| (0x21..=0x7e).contains(&b))
}

/// An upload id goes into addresses, so it may only be letters, digits, `_` and `-`.
fn is_id(id: &str) -> bool {
    (1..=MAX_ID_LEN).contains(&id.len())
        && id
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'_' || b == b'-')
}

/// The body of an answer, if it is JSON of the wanted shape and not unreasonably long.
fn read_json<T: DeserializeOwned>(response: Response) -> Option<T> {
    let mut body = Vec::new();
    response.take(MAX_BODY).read_to_end(&mut body).ok()?;
    serde_json::from_slice(&body).ok()
}

/// An answer that is not what the API promises. The message is fixed.
fn bad_answer(status: u16, message: &str) -> CloudError {
    CloudError::Server {
        status,
        message: message.into(),
    }
}

/// The error for a refused request. A 401 is `AccessDenied`; the caller decides what that
/// means. For other 4xx the server's error code is the message, if it looks like one.
fn refusal(response: Response) -> CloudError {
    let status = response.status();
    match status.as_u16() {
        401 => CloudError::AccessDenied,
        413 => CloudError::TooLarge,
        415 => CloudError::UnsupportedType,
        400..=499 if status != StatusCode::TOO_MANY_REQUESTS => match error_code(response) {
            Some(message) => CloudError::Server {
                status: status.as_u16(),
                message,
            },
            None => http::status_error(status),
        },
        _ => http::status_error(status),
    }
}

/// The `error` of a JSON error body, when it is 1 to 64 characters of `a-z`, `0-9` and `_`.
fn error_code(response: Response) -> Option<String> {
    let body: serde_json::Value = read_json(response)?;
    let code = body.get("error")?.as_str()?;
    let fine = !code.is_empty()
        && code.len() <= MAX_CODE_LEN
        && code
            .bytes()
            .all(|b| matches!(b, b'a'..=b'z' | b'0'..=b'9' | b'_'));
    fine.then(|| code.to_string())
}
