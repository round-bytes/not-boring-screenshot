//! Cloud destinations for captures. All network code of the app lives here.

use std::sync::Arc;
use std::sync::atomic::{AtomicBool, Ordering};

pub mod drive;
mod http;
mod transfer;

/// Where tokens and other secrets are kept. The app backs it with the Keychain.
pub trait SecretStore: Send + Sync {
    fn get(&self, key: String) -> Option<String>;
    fn set(&self, key: String, value: String) -> Result<(), String>;
    fn delete(&self, key: String) -> Result<(), String>;
}

/// Receives the number of bytes sent so far while an upload runs.
pub trait UploadProgress: Send + Sync {
    fn on_progress(&self, sent: u64, total: u64);

    /// Whether the link is wanted before the upload is over.
    fn wants_link(&self) -> bool {
        false
    }

    /// The link the file will have, once the service has agreed to take it. It opens nothing
    /// until the upload is over, and never will if that fails.
    fn on_link(&self, _link: String) {}
}

/// A flag the caller raises to stop a running operation.
#[derive(Debug, Default)]
pub struct CancelToken {
    cancelled: AtomicBool,
}

impl CancelToken {
    pub fn new() -> Arc<Self> {
        Arc::new(Self::default())
    }

    pub fn cancel(&self) {
        self.cancelled.store(true, Ordering::SeqCst);
    }

    pub fn is_cancelled(&self) -> bool {
        self.cancelled.load(Ordering::SeqCst)
    }
}

/// A file to upload.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UploadRequest {
    pub path: String,
    pub name: String,
    pub mime_type: String,
    pub make_public: bool,
    /// The Drive folder it goes into, made when it is not there; blank is the usual one.
    pub folder: String,
}

/// Where an uploaded file ended up.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct UploadResult {
    pub remote_id: String,
    pub link: String,
    pub is_public: bool,
}

/// Everything that can go wrong. Messages never carry tokens, codes or response bodies.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum CloudError {
    NotConfigured,
    NotConnected,
    ReconnectRequired,
    /// Google refused the client ID or secret (`invalid_client`). The stored sign-in is kept:
    /// the client is wrong, not the grant.
    ClientRejected,
    Cancelled,
    TimedOut,
    StateMismatch,
    AccessDenied,
    Network(String),
    QuotaExceeded,
    Server {
        status: u16,
        message: String,
    },
    Io(String),
    Store(String),
}

/// How many times a transient failure is tried in total.
pub const MAX_ATTEMPTS: u32 = 3;

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn cancel_token_starts_clear_and_stays_cancelled() {
        let token = CancelToken::new();
        assert!(!token.is_cancelled());
        token.cancel();
        assert!(token.is_cancelled());
    }
}
