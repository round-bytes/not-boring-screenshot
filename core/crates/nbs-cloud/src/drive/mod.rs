//! Google Drive as an upload destination.

mod auth;
mod endpoints;
mod upload;

pub use auth::{Account, DriveClient};
pub use endpoints::Endpoints;
pub use upload::{CHUNK_SIZE, CHUNK_TIMEOUT, FOLDER_NAME};

/// Where the long-lived refresh token is kept in the `SecretStore`.
pub const KEY_REFRESH_TOKEN: &str = "google.refresh_token";
/// Where the id of the app's Drive folder is kept in the `SecretStore`.
pub const KEY_FOLDER_ID: &str = "google.folder_id";
/// The only scope ever requested: files this app created.
pub const SCOPE: &str = "https://www.googleapis.com/auth/drive.file";

#[derive(Clone)]
pub struct DriveConfig {
    pub client_id: String,
    pub client_secret: String,
    pub endpoints: Endpoints,
}

// Written by hand so that logging a config never prints the secret.
impl std::fmt::Debug for DriveConfig {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        f.debug_struct("DriveConfig")
            .field("endpoints", &self.endpoints)
            .finish_non_exhaustive()
    }
}
