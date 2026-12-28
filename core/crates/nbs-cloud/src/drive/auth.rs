//! Google sign-in for desktop apps: loopback redirect with PKCE, token caching and refresh.

use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex, MutexGuard};
use std::time::{Duration, Instant};

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use reqwest::StatusCode;
use reqwest::blocking::Client;
use serde::Deserialize;
use sha2::{Digest, Sha256};

use super::{DriveConfig, KEY_FOLDER_ID, KEY_REFRESH_TOKEN, SCOPE};
use crate::{CloudError, SecretStore, http};

/// How long before its expiry an access token is replaced.
const REFRESH_MARGIN: Duration = Duration::from_secs(60);
/// How often the listener looks for a connection, a cancel or the deadline.
const POLL_INTERVAL: Duration = Duration::from_millis(50);
/// How long one browser connection may take to send its request line.
const REQUEST_READ_TIMEOUT: Duration = Duration::from_millis(500);

/// The signed-in Google account. Both fields are empty when Google does not share them.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct Account {
    pub email: Option<String>,
    pub display_name: Option<String>,
}

/// One sign-in that has started and waits for the browser to come back.
struct PendingSignIn {
    listener: TcpListener,
    state: String,
    verifier: String,
    redirect_uri: String,
    cancelled: AtomicBool,
}

struct CachedToken {
    value: String,
    expires_at: Instant,
}

/// The cached access token. `epoch` changes whenever the credentials change under it
/// (sign-in, sign-out), so a refresh that finishes late can tell its result is stale.
#[derive(Default)]
struct TokenState {
    cached: Option<CachedToken>,
    epoch: u64,
}

pub struct DriveClient {
    pub(super) config: DriveConfig,
    pub(super) store: Arc<dyn SecretStore>,
    pub(super) http: Client,
    token: Mutex<TokenState>,
    /// Lets one refresh run at a time without holding `token` during the request.
    refresh_gate: Mutex<()>,
    /// Lets one upload at a time find or create the app's folder. Only that step takes it, and
    /// before any other lock; sign-in, sign-out and `account` never wait for it.
    pub(super) folder_gate: Mutex<()>,
    pending: Mutex<Option<Arc<PendingSignIn>>>,
    pub(super) request_timeout: Duration,
    pub(super) upload_settings: super::upload::Settings,
}

#[derive(Deserialize)]
struct TokenResponse {
    access_token: String,
    expires_in: Option<u64>,
    refresh_token: Option<String>,
}

/// What a finished sign-in keeps under `KEY_REFRESH_TOKEN`: the refresh token and the client
/// ID it was issued to, so a client with another ID never sends it.
#[derive(Deserialize)]
struct StoredSignIn {
    client_id: String,
    refresh_token: String,
}

#[derive(Deserialize)]
struct TokenErrorBody {
    error: Option<String>,
}

#[derive(Deserialize)]
struct AboutResponse {
    user: Option<AboutUser>,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct AboutUser {
    email_address: Option<String>,
    display_name: Option<String>,
}

/// What the browser asked for on the loopback address.
enum Callback {
    Ignore,
    Failed(CloudError),
    Code(String),
}

impl DriveClient {
    pub fn new(mut config: DriveConfig, store: Arc<dyn SecretStore>) -> Result<Self, CloudError> {
        config.client_id = config.client_id.trim().to_string();
        if config.client_id.is_empty() {
            return Err(CloudError::NotConfigured);
        }
        let endpoints = &config.endpoints;
        let bypass_proxy = [
            &endpoints.token,
            &endpoints.revoke,
            &endpoints.api,
            &endpoints.upload,
        ]
        .into_iter()
        .any(|url| http::is_loopback(url));
        Ok(Self {
            config,
            store,
            http: http::client(bypass_proxy)?,
            token: Mutex::new(TokenState::default()),
            refresh_gate: Mutex::new(()),
            folder_gate: Mutex::new(()),
            pending: Mutex::new(None),
            request_timeout: http::SHORT_REQUEST_TIMEOUT,
            upload_settings: super::upload::Settings::default(),
        })
    }

    /// Replaces the 30 s limit on token, revoke and account requests.
    #[doc(hidden)]
    pub fn with_request_timeout(mut self, timeout: Duration) -> Self {
        self.request_timeout = timeout;
        self
    }

    /// True when a refresh token issued to this client ID is stored.
    pub fn is_connected(&self) -> bool {
        self.refresh_token().is_some()
    }

    /// The stored refresh token, but only when it was issued to this client ID. A value that is
    /// not the JSON a sign-in writes (an older plain token) or that belongs to another client ID
    /// counts as not connected. It stays where it is until a sign-in replaces it or `sign_out`
    /// removes it.
    fn refresh_token(&self) -> Option<String> {
        let text = self.store.get(KEY_REFRESH_TOKEN.to_string())?;
        let stored: StoredSignIn = serde_json::from_str(&text).ok()?;
        (stored.client_id == self.config.client_id).then_some(stored.refresh_token)
    }

    /// Opens the loopback listener and returns the URL the browser must visit.
    pub fn begin_sign_in(&self) -> Result<String, CloudError> {
        let listener = TcpListener::bind(("127.0.0.1", 0))
            .and_then(|l| l.set_nonblocking(true).map(|()| l))
            .map_err(|_| CloudError::Network("could not open the sign-in listener".into()))?;
        let port = listener
            .local_addr()
            .map_err(|_| CloudError::Network("could not open the sign-in listener".into()))?
            .port();
        let verifier = random_token(32)?;
        let state = random_token(16)?;
        let redirect_uri = format!("http://127.0.0.1:{port}");
        let challenge = URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes()));

        let query = encode_form(&[
            ("client_id", &self.config.client_id),
            ("redirect_uri", &redirect_uri),
            ("response_type", "code"),
            ("scope", SCOPE),
            ("access_type", "offline"),
            ("prompt", "consent"),
            ("code_challenge", &challenge),
            ("code_challenge_method", "S256"),
            ("state", &state),
        ]);
        let url = format!("{}?{query}", self.config.endpoints.auth);

        let pending = Arc::new(PendingSignIn {
            listener,
            state,
            verifier,
            redirect_uri,
            cancelled: AtomicBool::new(false),
        });
        // An earlier sign-in that is still waiting gives way to this one.
        if let Some(earlier) = lock(&self.pending).replace(pending) {
            earlier.cancelled.store(true, Ordering::SeqCst);
        }
        Ok(url)
    }

    /// Waits for the browser to return, then exchanges the code and stores the refresh token.
    pub fn finish_sign_in(&self, timeout_secs: u64) -> Result<Account, CloudError> {
        let pending = lock(&self.pending).clone().ok_or(CloudError::Cancelled)?;
        let outcome = self.wait_for_redirect(&pending, timeout_secs);
        // Dropping the last reference closes the listener, whatever the outcome.
        let mut slot = lock(&self.pending);
        if slot.as_ref().is_some_and(|p| Arc::ptr_eq(p, &pending)) {
            *slot = None;
        }
        drop(slot);
        outcome
    }

    /// Stops a sign-in that is waiting and frees its port.
    pub fn cancel_sign_in(&self) {
        if let Some(pending) = lock(&self.pending).take() {
            pending.cancelled.store(true, Ordering::SeqCst);
        }
    }

    /// The signed-in account. Empty when Google refuses to share it for this scope.
    pub fn account(&self) -> Result<Account, CloudError> {
        let url = format!(
            "{}/about?fields={}",
            self.config.endpoints.api,
            percent_encode("user(emailAddress,displayName)")
        );
        for attempt in 0..2 {
            let token = self.access_token()?;
            let response = self
                .http
                .get(&url)
                .timeout(self.request_timeout)
                .bearer_auth(&token)
                .send()
                .map_err(|e| http::network_error(&e))?;
            match response.status() {
                StatusCode::FORBIDDEN => return Ok(Account::default()),
                StatusCode::UNAUTHORIZED if attempt == 0 => {
                    // The cached token was rejected: drop it and try once with a fresh one.
                    self.forget_access_token();
                }
                status if status.is_success() => {
                    let about: AboutResponse =
                        response.json().map_err(|_| unexpected_response())?;
                    let user = about.user;
                    return Ok(Account {
                        email: user.as_ref().and_then(|u| u.email_address.clone()),
                        display_name: user.and_then(|u| u.display_name),
                    });
                }
                status => return Err(http::status_error(status)),
            }
        }
        Err(http::status_error(StatusCode::UNAUTHORIZED))
    }

    /// Drops the cached access token, so the next call gets a fresh one.
    pub(super) fn forget_access_token(&self) {
        lock(&self.token).cached = None;
    }

    /// Forgets whatever sign-in is stored at once, then revokes the token (best effort). Only a
    /// token issued to this client ID is revoked.
    pub fn sign_out(&self) -> Result<(), CloudError> {
        self.cancel_sign_in();
        let (refresh, deleted) = {
            let mut state = lock(&self.token);
            let refresh = self.refresh_token();
            state.cached = None;
            state.epoch += 1;
            let first = self.store.delete(KEY_REFRESH_TOKEN.to_string());
            let second = self.store.delete(KEY_FOLDER_ID.to_string());
            (refresh, first.and(second))
        };
        if let Some(refresh) = refresh {
            self.revoke(&refresh);
        }
        deleted.map_err(CloudError::Store)
    }

    /// Asks Google to invalidate a token. A failure changes nothing for the user.
    fn revoke(&self, token: &str) {
        let _ = self
            .http
            .post(&self.config.endpoints.revoke)
            .timeout(self.request_timeout)
            .form(&[("token", token)])
            .send();
    }

    /// A valid access token: the cached one, or a fresh one when it is about to expire.
    pub(crate) fn access_token(&self) -> Result<String, CloudError> {
        if let Some(value) = self.cached_token() {
            return Ok(value);
        }
        // One refresh at a time; the token lock is not held while the request runs.
        let _gate = lock(&self.refresh_gate);
        if let Some(value) = self.cached_token() {
            return Ok(value);
        }
        let (refresh, epoch) = {
            let state = lock(&self.token);
            let refresh = self.refresh_token().ok_or(CloudError::NotConnected)?;
            (refresh, state.epoch)
        };
        let result = self.request_token(&[
            ("grant_type", "refresh_token"),
            ("refresh_token", refresh.as_str()),
        ]);
        let mut state = lock(&self.token);
        if state.epoch != epoch {
            // Signed out or in again while the request ran: its answer no longer applies.
            return Err(CloudError::NotConnected);
        }
        match result {
            Ok(fresh) => {
                let lifetime = Duration::from_secs(fresh.expires_in.unwrap_or(3600));
                state.cached = Some(CachedToken {
                    value: fresh.access_token.clone(),
                    expires_at: Instant::now() + lifetime,
                });
                Ok(fresh.access_token)
            }
            Err(CloudError::ReconnectRequired) => {
                // Google no longer accepts this token, so keeping it only repeats the failure.
                // Another client may have stored a sign-in of its own meanwhile: that one stays.
                state.cached = None;
                state.epoch += 1;
                if self.refresh_token().as_deref() == Some(refresh.as_str()) {
                    self.store
                        .delete(KEY_REFRESH_TOKEN.to_string())
                        .map_err(CloudError::Store)?;
                }
                Err(CloudError::ReconnectRequired)
            }
            Err(other) => Err(other),
        }
    }

    fn cached_token(&self) -> Option<String> {
        let state = lock(&self.token);
        state
            .cached
            .as_ref()
            .filter(|cached| Instant::now() + REFRESH_MARGIN < cached.expires_at)
            .map(|cached| cached.value.clone())
    }

    /// Posts a grant to the token endpoint with the client credentials added.
    fn request_token(&self, grant: &[(&str, &str)]) -> Result<TokenResponse, CloudError> {
        let mut form: Vec<(&str, &str)> = grant.to_vec();
        form.push(("client_id", &self.config.client_id));
        form.push(("client_secret", &self.config.client_secret));
        let response = self
            .http
            .post(&self.config.endpoints.token)
            .timeout(self.request_timeout)
            .form(&form)
            .send()
            .map_err(|e| http::network_error(&e))?;
        let status = response.status();
        if status == StatusCode::BAD_REQUEST || status == StatusCode::UNAUTHORIZED {
            // Only the error code is read; the body never reaches an error value.
            let code = response
                .json::<TokenErrorBody>()
                .ok()
                .and_then(|body| body.error);
            return Err(match code.as_deref() {
                Some("invalid_grant") => CloudError::ReconnectRequired,
                // The client ID or secret is wrong, whatever grant was sent.
                Some("invalid_client") => CloudError::ClientRejected,
                _ => http::status_error(status),
            });
        }
        if !status.is_success() {
            return Err(http::status_error(status));
        }
        response.json().map_err(|_| unexpected_response())
    }

    /// Polls the listener until the redirect arrives, the sign-in is cancelled or time runs out.
    fn wait_for_redirect(
        &self,
        pending: &PendingSignIn,
        timeout_secs: u64,
    ) -> Result<Account, CloudError> {
        let deadline = Instant::now() + Duration::from_secs(timeout_secs);
        loop {
            if pending.cancelled.load(Ordering::SeqCst) {
                return Err(CloudError::Cancelled);
            }
            if Instant::now() >= deadline {
                return Err(CloudError::TimedOut);
            }
            match pending.listener.accept() {
                Ok((mut stream, _)) => match read_callback(&mut stream, pending, deadline) {
                    Callback::Ignore => {}
                    Callback::Failed(error) => {
                        respond(&mut stream, 200, &failure_page(&error));
                        return Err(error);
                    }
                    Callback::Code(code) => {
                        let result = self.complete_sign_in(&code, pending);
                        match &result {
                            Ok(_) => respond(&mut stream, 200, SUCCESS_PAGE),
                            Err(error) => respond(&mut stream, 200, &failure_page(error)),
                        }
                        return result;
                    }
                },
                Err(_) => std::thread::sleep(POLL_INTERVAL),
            }
        }
    }

    fn complete_sign_in(&self, code: &str, pending: &PendingSignIn) -> Result<Account, CloudError> {
        let tokens = self
            .request_token(&[
                ("grant_type", "authorization_code"),
                ("code", code),
                ("code_verifier", pending.verifier.as_str()),
                ("redirect_uri", pending.redirect_uri.as_str()),
            ])
            .map_err(|error| match error {
                // A rejected code is a failed exchange, not an expired stored token.
                CloudError::ReconnectRequired => http::status_error(StatusCode::BAD_REQUEST),
                other => other,
            })?;
        let refresh = tokens.refresh_token.ok_or(CloudError::Server {
            status: 200,
            message: "no refresh token was returned".into(),
        })?;
        let stored = {
            // The slot lock is the one cancel_sign_in and begin_sign_in take, so a cancel
            // either happened before this check or waits until the token is stored.
            let _slot = lock(&self.pending);
            if pending.cancelled.load(Ordering::SeqCst) {
                Err(CloudError::Cancelled)
            } else {
                let mut state = lock(&self.token);
                let value = serde_json::json!({
                    "client_id": self.config.client_id,
                    "refresh_token": refresh,
                })
                .to_string();
                // This may be another account: the folder found for the last one is not its own.
                let saved = self
                    .store
                    .delete(KEY_FOLDER_ID.to_string())
                    .and_then(|()| self.store.set(KEY_REFRESH_TOKEN.to_string(), value))
                    .map_err(CloudError::Store);
                if saved.is_ok() {
                    let lifetime = Duration::from_secs(tokens.expires_in.unwrap_or(3600));
                    state.cached = Some(CachedToken {
                        value: tokens.access_token,
                        expires_at: Instant::now() + lifetime,
                    });
                    state.epoch += 1;
                }
                saved
            }
        };
        match stored {
            // The account name is a nicety: a failure must not undo a finished sign-in.
            Ok(()) => Ok(self.account().unwrap_or_default()),
            Err(error) => {
                // Cancelled while the code was being exchanged, or the token could not be kept:
                // keep nothing, and revoke the new token.
                self.revoke(&refresh);
                Err(error)
            }
        }
    }
}

const SUCCESS_PAGE: &str = "<!doctype html><meta charset=\"utf-8\"><title>Connected</title>\
<body style=\"font-family:-apple-system,sans-serif;text-align:center;margin-top:20vh\">\
<h2>Google Drive is connected</h2><p>You can close this tab and go back to the app.</p></body>";

fn failure_page(error: &CloudError) -> String {
    let reason = match error {
        CloudError::AccessDenied => "Access was not granted.",
        CloudError::StateMismatch => {
            "The answer did not belong to this sign-in. Start again from the app."
        }
        _ => "Something went wrong while connecting. Start again from the app.",
    };
    format!(
        "<!doctype html><meta charset=\"utf-8\"><title>Sign-in failed</title>\
<body style=\"font-family:-apple-system,sans-serif;text-align:center;margin-top:20vh\">\
<h2>Sign-in failed</h2><p>{reason}</p><p>You can close this tab.</p></body>"
    )
}

pub(super) fn unexpected_response() -> CloudError {
    CloudError::Server {
        status: 200,
        message: "unexpected response".into(),
    }
}

/// Locks a mutex, carrying on after a panic elsewhere since the data stays valid.
pub(super) fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
    mutex
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

/// Reads one browser request and decides what it means for the sign-in.
/// Anything that is not the redirect gets a 404 here and is waited past.
fn read_callback(
    stream: &mut TcpStream,
    pending: &PendingSignIn,
    sign_in_deadline: Instant,
) -> Callback {
    let _ = stream.set_nonblocking(false);
    let _ = stream.set_write_timeout(Some(REQUEST_READ_TIMEOUT));
    // One absolute limit for the whole request, so a trickling client cannot stall the sign-in.
    let deadline = sign_in_deadline.min(Instant::now() + REQUEST_READ_TIMEOUT);
    let Some(target) = read_request_target(stream, pending, deadline) else {
        return Callback::Ignore;
    };
    let (path, query) = target.split_once('?').unwrap_or((target.as_str(), ""));
    let params = parse_query(query);
    let param = |name: &str| {
        params
            .iter()
            .find(|(key, _)| key == name)
            .map(|(_, value)| value.as_str())
    };
    let is_redirect = path == "/" && (param("code").is_some() || param("error").is_some());
    if !is_redirect {
        respond(stream, 404, "Not found");
        return Callback::Ignore;
    }
    // Neither a code nor an error is acted on without the state of this sign-in.
    if param("state") != Some(pending.state.as_str()) {
        return Callback::Failed(CloudError::StateMismatch);
    }
    if param("error").is_some() {
        return Callback::Failed(CloudError::AccessDenied);
    }
    match param("code") {
        Some(code) => Callback::Code(code.to_string()),
        None => Callback::Ignore,
    }
}

/// Reads up to the end of the request headers and returns the target of a GET request.
/// Gives up at `deadline` or when the sign-in is cancelled.
fn read_request_target(
    stream: &mut TcpStream,
    pending: &PendingSignIn,
    deadline: Instant,
) -> Option<String> {
    let mut data = Vec::new();
    let mut chunk = [0u8; 1024];
    while !data.windows(4).any(|w| w == b"\r\n\r\n") && data.len() < 16 * 1024 {
        let remaining = deadline.checked_duration_since(Instant::now())?;
        if remaining.is_zero() || pending.cancelled.load(Ordering::SeqCst) {
            return None;
        }
        stream.set_read_timeout(Some(remaining)).ok()?;
        match stream.read(&mut chunk) {
            Ok(0) | Err(_) => break,
            Ok(n) => data.extend_from_slice(&chunk[..n]),
        }
    }
    let text = String::from_utf8_lossy(&data);
    let mut parts = text.lines().next()?.split(' ');
    (parts.next()? == "GET").then(|| parts.next().map(str::to_string))?
}

fn respond(stream: &mut TcpStream, status: u16, body: &str) {
    let reason = if status == 200 { "OK" } else { "Not Found" };
    let message = format!(
        "HTTP/1.1 {status} {reason}\r\nContent-Type: text/html; charset=utf-8\r\n\
Content-Length: {}\r\nConnection: close\r\n\r\n{body}",
        body.len()
    );
    let _ = stream.write_all(message.as_bytes());
    let _ = stream.flush();
}

/// Random URL-safe text made of `bytes` random bytes.
fn random_token(bytes: usize) -> Result<String, CloudError> {
    let mut buffer = vec![0u8; bytes];
    getrandom::fill(&mut buffer)
        .map_err(|_| CloudError::Network("no source of randomness".into()))?;
    Ok(URL_SAFE_NO_PAD.encode(buffer))
}

pub(super) fn encode_form(pairs: &[(&str, &str)]) -> String {
    pairs
        .iter()
        .map(|(key, value)| format!("{}={}", percent_encode(key), percent_encode(value)))
        .collect::<Vec<_>>()
        .join("&")
}

pub(super) fn percent_encode(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for byte in text.bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                out.push(byte as char)
            }
            _ => out.push_str(&format!("%{byte:02X}")),
        }
    }
    out
}

fn parse_query(query: &str) -> Vec<(String, String)> {
    query
        .split('&')
        .filter(|pair| !pair.is_empty())
        .map(|pair| {
            let (key, value) = pair.split_once('=').unwrap_or((pair, ""));
            (percent_decode(key), percent_decode(value))
        })
        .collect()
}

fn percent_decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::with_capacity(bytes.len());
    let mut i = 0;
    while i < bytes.len() {
        match bytes[i] {
            b'+' => out.push(b' '),
            b'%' if i + 2 < bytes.len()
                && hex(bytes[i + 1]).is_some()
                && hex(bytes[i + 2]).is_some() =>
            {
                out.push(hex(bytes[i + 1]).unwrap_or(0) * 16 + hex(bytes[i + 2]).unwrap_or(0));
                i += 2;
            }
            other => out.push(other),
        }
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

fn hex(byte: u8) -> Option<u8> {
    (byte as char).to_digit(16).map(|d| d as u8)
}
