//! The cloud clients as UniFFI objects: Google Drive and Not Boring Cloud. Records and the
//! error mirror the core types 1:1. Every call that can reach the network blocks, so the app
//! makes it off the main thread. The secret store and the progress sink are implemented by the
//! app.

use std::sync::Arc;

use nbs_cloud::{self as core, drive, notboring};

/// The longest `finish_sign_in` waits for the browser, so a huge value cannot overflow the
/// deadline the core computes from it.
const MAX_SIGN_IN_TIMEOUT_SECS: u64 = 600;

/// The wait `finish_sign_in` hands to the core for the one the app asked for.
fn sign_in_timeout(requested_secs: u64) -> u64 {
    requested_secs.min(MAX_SIGN_IN_TIMEOUT_SECS)
}

// ---- errors ----

/// Everything that can go wrong. Messages never carry tokens, codes or response bodies.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum CloudError {
    NotConfigured,
    NotConnected,
    ReconnectRequired,
    /// Google refused the client ID or secret. The stored sign-in is kept.
    ClientRejected,
    Cancelled,
    TimedOut,
    StateMismatch,
    AccessDenied,
    Network(String),
    QuotaExceeded,
    TooLarge,
    UnsupportedType,
    Server {
        status: u16,
        message: String,
    },
    Io(String),
    Store(String),
}

impl std::fmt::Display for CloudError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            CloudError::NotConfigured => f.write_str("the destination is not set up"),
            CloudError::NotConnected => f.write_str("the account is not connected"),
            CloudError::ReconnectRequired => f.write_str("the account must be connected again"),
            CloudError::ClientRejected => f.write_str("the client ID or secret was not accepted"),
            CloudError::Cancelled => f.write_str("cancelled"),
            CloudError::TimedOut => f.write_str("timed out"),
            CloudError::StateMismatch => {
                f.write_str("the sign-in answer did not belong to this sign-in")
            }
            CloudError::AccessDenied => f.write_str("access was not granted"),
            CloudError::Network(message) => write!(f, "network: {message}"),
            CloudError::QuotaExceeded => f.write_str("the storage is full"),
            CloudError::TooLarge => f.write_str("the file is too large"),
            CloudError::UnsupportedType => f.write_str("the file type is not accepted"),
            CloudError::Server { status, message } => write!(f, "server {status}: {message}"),
            CloudError::Io(message) => write!(f, "file: {message}"),
            CloudError::Store(message) => write!(f, "secret store: {message}"),
        }
    }
}

impl std::error::Error for CloudError {}

impl From<core::CloudError> for CloudError {
    fn from(e: core::CloudError) -> Self {
        match e {
            core::CloudError::NotConfigured => CloudError::NotConfigured,
            core::CloudError::NotConnected => CloudError::NotConnected,
            core::CloudError::ReconnectRequired => CloudError::ReconnectRequired,
            core::CloudError::ClientRejected => CloudError::ClientRejected,
            core::CloudError::Cancelled => CloudError::Cancelled,
            core::CloudError::TimedOut => CloudError::TimedOut,
            core::CloudError::StateMismatch => CloudError::StateMismatch,
            core::CloudError::AccessDenied => CloudError::AccessDenied,
            core::CloudError::Network(message) => CloudError::Network(message),
            core::CloudError::QuotaExceeded => CloudError::QuotaExceeded,
            core::CloudError::TooLarge => CloudError::TooLarge,
            core::CloudError::UnsupportedType => CloudError::UnsupportedType,
            core::CloudError::Server { status, message } => CloudError::Server { status, message },
            core::CloudError::Io(message) => CloudError::Io(message),
            core::CloudError::Store(message) => CloudError::Store(message),
        }
    }
}

/// How the app's secret store reports a failure. The message never holds a stored value.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Error)]
pub enum SecretStoreError {
    Failed { message: String },
}

impl std::fmt::Display for SecretStoreError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            SecretStoreError::Failed { message } => write!(f, "secret store: {message}"),
        }
    }
}

impl std::error::Error for SecretStoreError {}

/// Something the app threw that is not a `SecretStoreError` still arrives as a failure,
/// instead of a panic.
impl From<uniffi::UnexpectedUniFFICallbackError> for SecretStoreError {
    fn from(e: uniffi::UnexpectedUniFFICallbackError) -> Self {
        SecretStoreError::Failed { message: e.reason }
    }
}

// ---- what the app implements ----

/// Where tokens and other secrets are kept. The app backs it with the Keychain.
#[uniffi::export(foreign)]
pub trait SecretStore: Send + Sync {
    fn get(&self, key: String) -> Option<String>;
    fn set(&self, key: String, value: String) -> Result<(), SecretStoreError>;
    fn delete(&self, key: String) -> Result<(), SecretStoreError>;
}

/// Receives the number of bytes sent so far while an upload runs.
#[uniffi::export(foreign)]
pub trait UploadProgress: Send + Sync {
    fn on_progress(&self, sent: u64, total: u64);
}

/// The app's store, as the core's: a failure becomes its message.
struct StoreBridge(Arc<dyn SecretStore>);

impl core::SecretStore for StoreBridge {
    fn get(&self, key: String) -> Option<String> {
        self.0.get(key)
    }

    fn set(&self, key: String, value: String) -> Result<(), String> {
        self.0.set(key, value).map_err(message)
    }

    fn delete(&self, key: String) -> Result<(), String> {
        self.0.delete(key).map_err(message)
    }
}

fn message(e: SecretStoreError) -> String {
    match e {
        SecretStoreError::Failed { message } => message,
    }
}

/// The app's progress sink, as the core's.
struct ProgressBridge(Arc<dyn UploadProgress>);

impl core::UploadProgress for ProgressBridge {
    fn on_progress(&self, sent: u64, total: u64) {
        self.0.on_progress(sent, total);
    }
}

// ---- records ----

/// The URLs the Drive client talks to.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Endpoints {
    pub auth: String,
    pub token: String,
    pub revoke: String,
    pub api: String,
    pub upload: String,
}

impl From<drive::Endpoints> for Endpoints {
    fn from(e: drive::Endpoints) -> Self {
        Endpoints {
            auth: e.auth,
            token: e.token,
            revoke: e.revoke,
            api: e.api,
            upload: e.upload,
        }
    }
}

impl From<Endpoints> for drive::Endpoints {
    fn from(e: Endpoints) -> Self {
        drive::Endpoints {
            auth: e.auth,
            token: e.token,
            revoke: e.revoke,
            api: e.api,
            upload: e.upload,
        }
    }
}

/// The Google app the Drive client signs in as. An empty secret is allowed. Not `Debug`, so
/// the secret is never printed.
#[derive(Clone, uniffi::Record)]
pub struct DriveConfig {
    pub client_id: String,
    pub client_secret: String,
    pub endpoints: Endpoints,
}

impl From<DriveConfig> for drive::DriveConfig {
    fn from(c: DriveConfig) -> Self {
        drive::DriveConfig {
            client_id: c.client_id,
            client_secret: c.client_secret,
            endpoints: c.endpoints.into(),
        }
    }
}

/// The signed-in Google account. Both fields are empty when Google does not share them.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Account {
    pub email: Option<String>,
    pub display_name: Option<String>,
}

impl From<drive::Account> for Account {
    fn from(a: drive::Account) -> Self {
        Account {
            email: a.email,
            display_name: a.display_name,
        }
    }
}

/// Which Not Boring Cloud server to talk to.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct CloudConfig {
    pub base_url: String,
}

impl From<CloudConfig> for notboring::CloudConfig {
    fn from(c: CloudConfig) -> Self {
        notboring::CloudConfig {
            base_url: c.base_url,
        }
    }
}

/// What a Not Boring Cloud server says about itself.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct Instance {
    pub name: String,
    pub max_size: u64,
    pub part_size: u64,
}

impl From<notboring::Instance> for Instance {
    fn from(i: notboring::Instance) -> Self {
        Instance {
            name: i.name,
            max_size: i.max_size,
            part_size: i.part_size,
        }
    }
}

/// A file to upload.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct UploadRequest {
    pub path: String,
    pub name: String,
    pub mime_type: String,
    pub make_public: bool,
}

impl From<UploadRequest> for core::UploadRequest {
    fn from(r: UploadRequest) -> Self {
        core::UploadRequest {
            path: r.path,
            name: r.name,
            mime_type: r.mime_type,
            make_public: r.make_public,
        }
    }
}

/// What a Not Boring Cloud link is asked to do besides opening.
#[derive(Clone, PartialEq, Eq, uniffi::Record)]
pub struct LinkOptions {
    pub expires_in: Option<u64>,
    pub password: Option<String>,
}

impl From<LinkOptions> for notboring::LinkOptions {
    fn from(o: LinkOptions) -> Self {
        notboring::LinkOptions {
            expires_in: o.expires_in,
            password: o.password,
        }
    }
}

/// Where an uploaded file ended up.
#[derive(Debug, Clone, PartialEq, Eq, uniffi::Record)]
pub struct UploadResult {
    pub remote_id: String,
    pub link: String,
    pub is_public: bool,
}

impl From<core::UploadResult> for UploadResult {
    fn from(r: core::UploadResult) -> Self {
        UploadResult {
            remote_id: r.remote_id,
            link: r.link,
            is_public: r.is_public,
        }
    }
}

/// Google's own addresses.
#[uniffi::export]
pub fn google_endpoints() -> Endpoints {
    drive::Endpoints::google().into()
}

// ---- objects ----

/// A flag the app raises to stop a running upload.
#[derive(uniffi::Object)]
pub struct CancelToken {
    inner: Arc<core::CancelToken>,
}

#[uniffi::export]
impl CancelToken {
    #[uniffi::constructor]
    pub fn new() -> Arc<Self> {
        Arc::new(CancelToken {
            inner: core::CancelToken::new(),
        })
    }

    pub fn cancel(&self) {
        self.inner.cancel();
    }

    pub fn is_cancelled(&self) -> bool {
        self.inner.is_cancelled()
    }
}

/// Google Drive: sign-in over a loopback redirect, uploads into the app's folder, and links.
#[derive(uniffi::Object)]
pub struct DriveClient {
    inner: drive::DriveClient,
}

#[uniffi::export]
impl DriveClient {
    /// `NotConfigured` without a client ID.
    #[uniffi::constructor]
    pub fn new(config: DriveConfig, store: Arc<dyn SecretStore>) -> Result<Arc<Self>, CloudError> {
        let inner = drive::DriveClient::new(config.into(), Arc::new(StoreBridge(store)))?;
        Ok(Arc::new(DriveClient { inner }))
    }

    /// True when a refresh token issued to this client ID is stored. Asks only the store.
    pub fn is_connected(&self) -> bool {
        self.inner.is_connected()
    }

    /// Opens the loopback listener and returns the URL the browser must visit.
    pub fn begin_sign_in(&self) -> Result<String, CloudError> {
        Ok(self.inner.begin_sign_in()?)
    }

    /// Waits for the browser to return, at most `timeout_secs` (and never more than 600 s).
    pub fn finish_sign_in(&self, timeout_secs: u64) -> Result<Account, CloudError> {
        Ok(self
            .inner
            .finish_sign_in(sign_in_timeout(timeout_secs))?
            .into())
    }

    /// Stops a sign-in that is waiting and frees its port.
    pub fn cancel_sign_in(&self) {
        self.inner.cancel_sign_in();
    }

    /// The signed-in account.
    pub fn account(&self) -> Result<Account, CloudError> {
        Ok(self.inner.account()?.into())
    }

    /// Forgets whatever sign-in is stored at once, then revokes the token (best effort). Only a
    /// token issued to this client ID is revoked.
    pub fn sign_out(&self) -> Result<(), CloudError> {
        Ok(self.inner.sign_out()?)
    }

    /// Uploads a file and, when asked, makes it readable by anyone with the link.
    pub fn upload(
        &self,
        request: UploadRequest,
        progress: Arc<dyn UploadProgress>,
        cancel: Arc<CancelToken>,
    ) -> Result<UploadResult, CloudError> {
        let progress = Arc::new(ProgressBridge(progress));
        Ok(self
            .inner
            .upload(request.into(), progress, cancel.inner.clone())?
            .into())
    }
}

/// Not Boring Cloud: the small server a person hosts themselves.
#[derive(uniffi::Object)]
pub struct CloudClient {
    inner: notboring::CloudClient,
}

#[uniffi::export]
impl CloudClient {
    /// `NotConfigured` for an address the client may not use.
    #[uniffi::constructor]
    pub fn new(config: CloudConfig, store: Arc<dyn SecretStore>) -> Result<Arc<Self>, CloudError> {
        let inner = notboring::CloudClient::new(config.into(), Arc::new(StoreBridge(store)))?;
        Ok(Arc::new(CloudClient { inner }))
    }

    /// True when a token is stored for this client's address. Asks only the store.
    pub fn is_connected(&self) -> bool {
        self.inner.is_connected()
    }

    /// Asks the server about itself with this token and keeps the token only if it works.
    pub fn connect(&self, token: String) -> Result<Instance, CloudError> {
        Ok(self.inner.connect(token)?.into())
    }

    /// What the server says about itself, asked with the stored token.
    pub fn instance(&self) -> Result<Instance, CloudError> {
        Ok(self.inner.instance()?.into())
    }

    /// Forgets the token and the address it belongs to.
    pub fn disconnect(&self) -> Result<(), CloudError> {
        Ok(self.inner.disconnect()?)
    }

    /// Uploads a file and returns its share link.
    pub fn upload(
        &self,
        request: UploadRequest,
        options: LinkOptions,
        progress: Arc<dyn UploadProgress>,
        cancel: Arc<CancelToken>,
    ) -> Result<UploadResult, CloudError> {
        let progress = Arc::new(ProgressBridge(progress));
        Ok(self
            .inner
            .upload_with(
                request.into(),
                options.into(),
                progress,
                cancel.inner.clone(),
            )?
            .into())
    }

    /// Removes an upload. One that is already gone counts as removed.
    pub fn delete(&self, remote_id: String) -> Result<(), CloudError> {
        Ok(self.inner.delete(remote_id)?)
    }
}

#[cfg(test)]
mod tests {
    use std::collections::HashMap;
    use std::sync::{Arc, Mutex};
    use std::thread;
    use std::time::{Duration, Instant};

    use nbs_cloud as core;

    use super::*;

    /// A store kept in memory. With `failure` set, every write and delete fails with it.
    #[derive(Default)]
    struct MemoryStore {
        values: Mutex<HashMap<String, String>>,
        failure: Option<String>,
    }

    impl SecretStore for MemoryStore {
        fn get(&self, key: String) -> Option<String> {
            self.values.lock().unwrap().get(&key).cloned()
        }

        fn set(&self, key: String, value: String) -> Result<(), SecretStoreError> {
            if let Some(message) = &self.failure {
                return Err(SecretStoreError::Failed {
                    message: message.clone(),
                });
            }
            self.values.lock().unwrap().insert(key, value);
            Ok(())
        }

        fn delete(&self, key: String) -> Result<(), SecretStoreError> {
            if let Some(message) = &self.failure {
                return Err(SecretStoreError::Failed {
                    message: message.clone(),
                });
            }
            self.values.lock().unwrap().remove(&key);
            Ok(())
        }
    }

    fn store() -> Arc<dyn SecretStore> {
        Arc::new(MemoryStore::default())
    }

    fn drive(store: Arc<dyn SecretStore>) -> Arc<DriveClient> {
        let config = DriveConfig {
            client_id: "client".into(),
            client_secret: String::new(),
            endpoints: google_endpoints(),
        };
        DriveClient::new(config, store).unwrap()
    }

    #[test]
    fn every_core_error_has_a_bridge_case() {
        let every = [
            core::CloudError::NotConfigured,
            core::CloudError::NotConnected,
            core::CloudError::ReconnectRequired,
            core::CloudError::ClientRejected,
            core::CloudError::Cancelled,
            core::CloudError::TimedOut,
            core::CloudError::StateMismatch,
            core::CloudError::AccessDenied,
            core::CloudError::Network("could not connect".into()),
            core::CloudError::QuotaExceeded,
            core::CloudError::TooLarge,
            core::CloudError::UnsupportedType,
            core::CloudError::Server {
                status: 503,
                message: "Service Unavailable".into(),
            },
            core::CloudError::Io("the file is gone".into()),
            core::CloudError::Store("the keychain is locked".into()),
        ];
        for error in every {
            // No wildcard arm: a new core case does not compile until it is listed here.
            let expected = match &error {
                core::CloudError::NotConfigured => CloudError::NotConfigured,
                core::CloudError::NotConnected => CloudError::NotConnected,
                core::CloudError::ReconnectRequired => CloudError::ReconnectRequired,
                core::CloudError::ClientRejected => CloudError::ClientRejected,
                core::CloudError::Cancelled => CloudError::Cancelled,
                core::CloudError::TimedOut => CloudError::TimedOut,
                core::CloudError::StateMismatch => CloudError::StateMismatch,
                core::CloudError::AccessDenied => CloudError::AccessDenied,
                core::CloudError::Network(message) => CloudError::Network(message.clone()),
                core::CloudError::QuotaExceeded => CloudError::QuotaExceeded,
                core::CloudError::TooLarge => CloudError::TooLarge,
                core::CloudError::UnsupportedType => CloudError::UnsupportedType,
                core::CloudError::Server { status, message } => CloudError::Server {
                    status: *status,
                    message: message.clone(),
                },
                core::CloudError::Io(message) => CloudError::Io(message.clone()),
                core::CloudError::Store(message) => CloudError::Store(message.clone()),
            };
            assert_eq!(CloudError::from(error), expected);
        }
    }

    #[test]
    fn a_rejected_client_crosses_the_bridge_without_any_secret() {
        let bridged = CloudError::from(core::CloudError::ClientRejected);
        assert_eq!(bridged, CloudError::ClientRejected);
        // A case without a payload: what it says is fixed text of ours.
        assert_eq!(
            bridged.to_string(),
            "the client ID or secret was not accepted"
        );
        assert_eq!(format!("{bridged:?}"), "ClientRejected");
    }

    #[test]
    fn a_failing_store_becomes_a_store_error() {
        let failing: Arc<dyn SecretStore> = Arc::new(MemoryStore {
            failure: Some("keychain status -25308".into()),
            ..Default::default()
        });
        // The core sees the app's failure as its own `Err(message)`.
        let bridged = StoreBridge(failing.clone());
        assert_eq!(
            core::SecretStore::set(&bridged, "k".into(), "v".into()),
            Err("keychain status -25308".to_string())
        );
        assert_eq!(
            core::SecretStore::delete(&bridged, "k".into()),
            Err("keychain status -25308".to_string())
        );
        // And reports it as `Store`. Both calls only delete, so nothing is sent anywhere.
        let cloud = CloudClient::new(
            CloudConfig {
                base_url: "https://cloud.example.com".into(),
            },
            failing.clone(),
        )
        .unwrap();
        assert_eq!(
            cloud.disconnect(),
            Err(CloudError::Store("keychain status -25308".into()))
        );
        assert_eq!(
            drive(failing).sign_out(),
            Err(CloudError::Store("keychain status -25308".into()))
        );
        // Something else the app throws arrives as a failure too, not as a panic.
        let unexpected = uniffi::UnexpectedUniFFICallbackError::new("some other error");
        assert_eq!(
            SecretStoreError::from(unexpected),
            SecretStoreError::Failed {
                message: "some other error".into()
            }
        );
    }

    #[test]
    fn an_unusable_address_is_not_configured() {
        for address in ["ftp://x", "", "http://example.com"] {
            let client = CloudClient::new(
                CloudConfig {
                    base_url: address.into(),
                },
                store(),
            );
            assert_eq!(client.err(), Some(CloudError::NotConfigured), "{address:?}");
        }
    }

    #[test]
    fn the_sign_in_timeout_is_at_most_ten_minutes() {
        assert_eq!(sign_in_timeout(0), 0);
        assert_eq!(sign_in_timeout(600), 600);
        assert_eq!(sign_in_timeout(601), 600);
        assert_eq!(sign_in_timeout(u64::MAX), 600);
    }

    #[test]
    fn a_huge_sign_in_timeout_is_clamped() {
        let client = drive(store());
        let started = Instant::now();
        // No sign-in begun: an error at once.
        assert_eq!(client.finish_sign_in(u64::MAX), Err(CloudError::Cancelled));
        // A begun one waits, without its deadline overflowing, until it is cancelled.
        client.begin_sign_in().unwrap();
        let canceller = {
            let client = client.clone();
            thread::spawn(move || {
                thread::sleep(Duration::from_millis(100));
                client.cancel_sign_in();
            })
        };
        assert_eq!(client.finish_sign_in(u64::MAX), Err(CloudError::Cancelled));
        canceller.join().unwrap();
        assert!(started.elapsed() < Duration::from_secs(10));
    }
}
