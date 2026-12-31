//! Uploads to the user's own Google Drive. Everything here that asks the
//! network or the system's key store runs on a thread of its own.

use crate::app::{lock, run, state, tell};
use crate::notice::Notice;
use crate::strings::{filled, text};
use nbs_cloud::drive::{DriveClient, DriveConfig, Endpoints};
use nbs_cloud::{CancelToken, CloudError, SecretStore, UploadProgress, UploadRequest};
use serde_json::{Value, json};
use std::sync::atomic::{AtomicBool, AtomicU64, Ordering};
use std::sync::{Arc, Mutex};
use crate::shell::AppHandle;

const SERVICE: &str = "com.roundbytes.notboringscreenshot";
const CLIENT_SECRET: &str = "google.client_secret";
const SIGN_IN_SECONDS: u64 = 300;

/// The system's own store for passwords.
struct Keys;

impl SecretStore for Keys {
    fn get(&self, key: String) -> Option<String> {
        keyring::Entry::new(SERVICE, &key).ok()?.get_password().ok()
    }

    fn set(&self, key: String, value: String) -> Result<(), String> {
        keyring::Entry::new(SERVICE, &key).and_then(|entry| entry.set_password(&value)).map_err(|e| e.to_string())
    }

    fn delete(&self, key: String) -> Result<(), String> {
        match keyring::Entry::new(SERVICE, &key).and_then(|entry| entry.delete_credential()) {
            Ok(()) | Err(keyring::Error::NoEntry) => Ok(()),
            Err(error) => Err(error.to_string()),
        }
    }
}

#[derive(Clone, Debug, Default, PartialEq)]
struct Status {
    /// "disconnected", "connecting" or "connected".
    phase: &'static str,
    account: String,
    error: String,
}

pub struct Drive {
    client: Mutex<Option<Arc<DriveClient>>>,
    status: Mutex<Status>,
    connected: AtomicBool,
}

fn built_in() -> Option<(&'static str, &'static str)> {
    Some((option_env!("NBS_GOOGLE_CLIENT_ID")?, option_env!("NBS_GOOGLE_CLIENT_SECRET").unwrap_or("")))
}

impl Drive {
    #[allow(clippy::new_without_default)]
    pub fn new() -> Drive {
        Drive { client: Mutex::default(), status: Mutex::new(Status { phase: "disconnected", ..Status::default() }), connected: AtomicBool::new(false) }
    }

    pub fn is_connected(&self) -> bool {
        self.connected.load(Ordering::SeqCst)
    }

    fn client(&self, own_id: &str) -> Result<Arc<DriveClient>, CloudError> {
        let mut client = lock(&self.client);
        if let Some(client) = client.as_ref() {
            return Ok(client.clone());
        }
        let (id, secret) = match built_in() {
            Some((id, secret)) => (id.to_string(), secret.to_string()),
            None => (own_id.to_string(), Keys.get(CLIENT_SECRET.into()).unwrap_or_default()),
        };
        let config = DriveConfig { client_id: id, client_secret: secret, endpoints: Endpoints::google() };
        Ok(client.insert(Arc::new(DriveClient::new(config, Arc::new(Keys))?)).clone())
    }
}

fn client(app: &AppHandle) -> Result<Arc<DriveClient>, CloudError> {
    state(app).drive.client(&state(app).settings().google_client_id)
}

fn set(app: &AppHandle, status: Status) {
    state(app).drive.connected.store(status.phase == "connected", Ordering::SeqCst);
    *lock(&state(app).drive.status) = status;
    tell(app, "drive", drive_state(app));
    app.shell().refresh_tray();
}

/// Looks whether the user is signed in from before.
pub fn wake(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        let Ok(client) = client(&app) else { return };
        if !client.is_connected() {
            return;
        }
        set(&app, Status { phase: "connected", ..Status::default() });
        if let Ok(account) = client.account() {
            set(&app, Status { phase: "connected", account: account.email.unwrap_or_default(), error: String::new() });
        }
    });
}

fn refusal(error: &CloudError) -> String {
    match error {
        CloudError::Cancelled => String::new(),
        CloudError::TimedOut => text("cloud.signInTimedOut"),
        CloudError::AccessDenied => text("cloud.accessDenied"),
        CloudError::Network(_) => text("cloud.noConnection"),
        CloudError::ClientRejected if built_in().is_some() => text("cloud.builtInClientRejected"),
        CloudError::ClientRejected => text("cloud.clientRejected"),
        _ => text("cloud.couldNotConnect"),
    }
}

pub fn drive_state(app: &AppHandle) -> Value {
    let status = lock(&state(app).drive.status).clone();
    let own_id = state(app).settings().google_client_id;
    json!({
        "phase": status.phase, "account": status.account, "error": status.error,
        "builtIn": built_in().is_some(), "configured": built_in().is_some() || !own_id.is_empty(),
    })
}

pub fn drive_connect(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        set(&app, Status { phase: "connecting", ..Status::default() });
        let result = client(&app).and_then(|client| {
            let address = client.begin_sign_in()?;
            app.shell().open_with_system(&address).map_err(|_| CloudError::Io(text("cloud.browserNotOpened")))?;
            client.finish_sign_in(SIGN_IN_SECONDS)
        });
        set(
            &app,
            match result {
                Ok(account) => Status { phase: "connected", account: account.email.unwrap_or_default(), error: String::new() },
                Err(error) => Status { phase: "disconnected", account: String::new(), error: refusal(&error) },
            },
        );
    });
}

pub fn drive_cancel(app: &AppHandle) {
    if let Some(client) = lock(&state(app).drive.client).as_ref() {
        client.cancel_sign_in();
    }
}

pub fn drive_disconnect(app: &AppHandle) {
    let app = app.clone();
    std::thread::spawn(move || {
        let result = client(&app).and_then(|client| client.sign_out());
        let error = if result.is_ok() { String::new() } else { text("cloud.couldNotDisconnect") };
        set(&app, Status { phase: "disconnected", account: String::new(), error });
    });
}

/// Uploads go into the folder of this name from now on.
pub fn drive_folder(app: &AppHandle, name: &str) {
    state(app).change(app, |s| s.use_drive_folder(name));
}

/// The user's own Google client, for a build that has none.
pub fn drive_client(app: &AppHandle, id: &str, secret: &str) -> Result<(), String> {
    let secret = secret.trim().to_string();
    let kept = std::thread::spawn(move || Keys.set(CLIENT_SECRET.into(), secret)).join();
    if !matches!(kept, Ok(Ok(()))) {
        return Err(text("cloud.secretNotSaved"));
    }
    *lock(&state(app).drive.client) = None;
    state(app).change(app, |s| s.google_client_id = id.trim().into());
    tell(app, "drive", drive_state(app));
    Ok(())
}

struct Progress {
    app: AppHandle,
    id: String,
    shown: AtomicU64,
}

impl UploadProgress for Progress {
    fn on_progress(&self, sent: u64, total: u64) {
        let percent = (sent * 100).checked_div(total).unwrap_or(0);
        if self.shown.swap(percent, Ordering::SeqCst) != percent {
            tell(&self.app, "upload", json!({ "id": self.id, "percent": percent }));
        }
    }
}

fn mime(ending: &str) -> &'static str {
    match ending {
        "png" => "image/png",
        "jpg" | "jpeg" => "image/jpeg",
        "webp" => "image/webp",
        "gif" => "image/gif",
        _ => "video/mp4",
    }
}

pub fn upload(app: &AppHandle, id: &str) {
    if !state(app).drive.is_connected() {
        let notice = Notice { icon: "failure", title: text("notice.uploadFailed"), detail: text("upload.notReady"), ..Notice::default() };
        crate::notice::show(app, notice);
        crate::settings_window::open(app, "cloud").ok();
        return;
    }
    let cancel = CancelToken::new();
    if lock(&state(app).uploads).insert(id.into(), cancel.clone()).is_some_and(|before| !before.is_cancelled()) {
        return;
    }
    tell(app, "upload", json!({ "id": id, "percent": 0 }));
    let id = id.to_string();
    run(app, move |app| {
        let result = send(app, &id, cancel);
        lock(&state(app).uploads).remove(&id);
        tell(app, "upload", json!({ "id": id, "percent": null }));
        match result {
            Ok(None) => Ok(()),
            Ok(Some((link, is_public))) => {
                crate::files::copy_text(app, &link)?;
                let detail = if is_public { link.clone() } else { text("notice.linkPrivate") };
                crate::notice::show(app, Notice { icon: "link", title: text("notice.linkCopied"), detail, button: text("notice.open"), link });
                if state(app).settings().close_after_uploading {
                    crate::card::close(app, &id);
                }
                Ok(())
            }
            Err(detail) => {
                crate::notice::show(app, Notice { icon: "failure", title: text("notice.uploadFailed"), detail, ..Notice::default() });
                Ok(())
            }
        }
    });
}

/// The link and whether anyone can open it; None when it was cancelled.
fn send(app: &AppHandle, id: &str, cancel: Arc<CancelToken>) -> Result<Option<(String, bool)>, String> {
    let item = state(app).store.item(id).ok_or_else(|| text("error.historyGone"))?;
    let path = crate::files::outgoing(app, &item)?;
    let name = path.file_name().map(|name| name.to_string_lossy().into_owned()).unwrap_or_default();
    let ending = path.extension().map(|e| e.to_string_lossy().into_owned()).unwrap_or_default();
    let settings = state(app).settings();
    let request = UploadRequest { path: path.display().to_string(), name: name.clone(), mime_type: mime(&ending).into(), make_public: settings.share_publicly, folder: settings.drive_folder };
    let progress = Arc::new(Progress { app: app.clone(), id: id.into(), shown: AtomicU64::new(0) });
    match client(app).and_then(|client| client.upload(request, progress, cancel)) {
        Ok(result) => {
            state(app).change(app, |s| s.remember_upload(&name, &result.link));
            app.shell().refresh_tray();
            Ok(Some((result.link, result.is_public)))
        }
        Err(CloudError::Cancelled) => Ok(None),
        Err(CloudError::QuotaExceeded) => Err(text("upload.driveFull")),
        Err(CloudError::Network(_)) => Err(text("upload.noConnection")),
        Err(CloudError::NotConnected | CloudError::ReconnectRequired) => {
            let service = filled("upload.reconnect", &[("service", "Google Drive")]);
            set(app, Status { phase: "disconnected", account: String::new(), error: service.clone() });
            Err(service)
        }
        Err(_) => Err(text("upload.failed")),
    }
}

pub fn cancel(app: &AppHandle, id: &str) {
    if let Some(token) = lock(&state(app).uploads).get(id) {
        token.cancel();
    }
}
