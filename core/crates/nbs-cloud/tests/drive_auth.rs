mod support;

use std::net::TcpStream;
use std::sync::Arc;
use std::time::Duration;

use base64::Engine;
use base64::engine::general_purpose::URL_SAFE_NO_PAD;
use nbs_cloud::CloudError;
use nbs_cloud::drive::{Account, DriveClient, KEY_FOLDER_ID, KEY_REFRESH_TOKEN, SCOPE};
use sha2::{Digest, Sha256};
use support::*;

fn client(server: &MockServer, store: &Arc<MemoryStore>) -> Arc<DriveClient> {
    Arc::new(DriveClient::new(server.config(), store.clone()).unwrap())
}

fn connected(server: &MockServer, refresh: &str) -> (Arc<DriveClient>, Arc<MemoryStore>) {
    let store = MemoryStore::new();
    plant(&store, &google_sign_in("client-id", refresh));
    (client(server, &store), store)
}

/// Puts a raw value where the sign-in is kept.
fn plant(store: &MemoryStore, value: &str) {
    nbs_cloud::SecretStore::set(store, KEY_REFRESH_TOKEN.into(), value.into()).unwrap();
}

fn raw(store: &MemoryStore, key: &str) -> Option<String> {
    nbs_cloud::SecretStore::get(store, key.into())
}

#[test]
fn empty_client_id_is_not_configured() {
    let server = MockServer::start();
    let mut config = server.config();
    config.client_id = "  ".into();
    let result = DriveClient::new(config, MemoryStore::new());
    assert!(matches!(result, Err(CloudError::NotConfigured)));
}

#[test]
fn auth_url_carries_pkce_state_scope_and_loopback_redirect() {
    let server = MockServer::start();
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    assert!(url.starts_with(&format!("{}/auth?", server.base)));
    let p = auth_params(&url);
    assert_eq!(p["scope"], SCOPE);
    assert_eq!(p["response_type"], "code");
    assert_eq!(p["code_challenge_method"], "S256");
    assert_eq!(p["access_type"], "offline");
    assert_eq!(p["prompt"], "consent");
    assert_eq!(p["client_id"], "client-id");
    assert!(!p["state"].is_empty() && !p["code_challenge"].is_empty());
    assert!(p["redirect_uri"].starts_with("http://127.0.0.1:"));
    let addr = p["redirect_uri"].trim_start_matches("http://").to_string();
    assert!(TcpStream::connect(addr).is_ok());
    drive.cancel_sign_in();
}

#[test]
fn sign_in_exchanges_code_with_verifier_and_stores_refresh_token() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r1"), 3600));
    server.reply(
        "/drive/v3/about",
        200,
        r#"{"user":{"emailAddress":"a@b.c","displayName":"Ada"}}"#,
    );
    let store = MemoryStore::new();
    let drive = client(&server, &store);
    let url = drive.begin_sign_in().unwrap();
    let waiting = {
        let drive = drive.clone();
        std::thread::spawn(move || drive.finish_sign_in(10))
    };
    let (status, page) = redirect_with(&url, "code=abc&state={state}");
    assert_eq!(status, 200);
    assert!(page.contains("connected"));
    let account = waiting.join().unwrap().unwrap();
    assert_eq!(
        account,
        Account {
            email: Some("a@b.c".into()),
            display_name: Some("Ada".into())
        }
    );

    let requests = server.requests("/token");
    assert_eq!(requests.len(), 1);
    let p = auth_params(&url);
    let exchange = &requests[0];
    assert_eq!(
        exchange.field("grant_type").as_deref(),
        Some("authorization_code")
    );
    assert_eq!(exchange.field("code").as_deref(), Some("abc"));
    assert_eq!(
        exchange.field("redirect_uri").as_deref(),
        Some(p["redirect_uri"].as_str())
    );
    let verifier = exchange.field("code_verifier").unwrap();
    assert_eq!(
        URL_SAFE_NO_PAD.encode(Sha256::digest(verifier.as_bytes())),
        p["code_challenge"]
    );
    assert_eq!(
        stored_google_sign_in(&store),
        Some(("client-id".into(), "r1".into()))
    );
    assert!(drive.is_connected());
}

#[test]
fn wrong_state_is_rejected_and_nothing_is_exchanged() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r1"), 3600));
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    let waiting = {
        let drive = drive.clone();
        std::thread::spawn(move || drive.finish_sign_in(10))
    };
    let (_, page) = redirect_with(&url, "code=abc&state=forged");
    assert!(page.contains("failed"));
    assert_eq!(waiting.join().unwrap(), Err(CloudError::StateMismatch));
    assert!(server.requests("/token").is_empty());
    assert!(!drive.is_connected());
}

#[test]
fn user_denying_consent_returns_access_denied() {
    let server = MockServer::start();
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    let waiting = {
        let drive = drive.clone();
        std::thread::spawn(move || drive.finish_sign_in(10))
    };
    redirect_with(&url, "error=access_denied&state={state}");
    assert_eq!(waiting.join().unwrap(), Err(CloudError::AccessDenied));
    assert!(server.requests("/token").is_empty());
}

#[test]
fn a_favicon_request_does_not_end_the_sign_in() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r1"), 3600));
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    let waiting = {
        let drive = drive.clone();
        std::thread::spawn(move || drive.finish_sign_in(10))
    };
    let redirect = auth_params(&url)["redirect_uri"].clone();
    let (status, _) = browse(&redirect, "/favicon.ico");
    assert_eq!(status, 404);
    redirect_with(&url, "code=abc&state={state}");
    assert!(waiting.join().unwrap().is_ok());
    assert_eq!(server.requests("/token").len(), 1);
}

#[test]
fn abandoned_sign_in_times_out_and_frees_the_port() {
    let server = MockServer::start();
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    let addr = auth_params(&url)["redirect_uri"]
        .trim_start_matches("http://")
        .to_string();
    assert_eq!(drive.finish_sign_in(1), Err(CloudError::TimedOut));
    assert!(TcpStream::connect(&addr).is_err());
}

#[test]
fn second_begin_cancels_the_first() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r1"), 3600));
    let drive = client(&server, &MemoryStore::new());
    let first = drive.begin_sign_in().unwrap();
    let first_addr = auth_params(&first)["redirect_uri"]
        .trim_start_matches("http://")
        .to_string();
    let waiting = {
        let drive = drive.clone();
        std::thread::spawn(move || drive.finish_sign_in(10))
    };
    std::thread::sleep(Duration::from_millis(200));
    let second = drive.begin_sign_in().unwrap();
    assert_eq!(waiting.join().unwrap(), Err(CloudError::Cancelled));
    assert!(TcpStream::connect(&first_addr).is_err());

    let waiting = {
        let drive = drive.clone();
        std::thread::spawn(move || drive.finish_sign_in(10))
    };
    redirect_with(&second, "code=abc&state={state}");
    assert!(waiting.join().unwrap().is_ok());
}

#[test]
fn access_token_is_cached_then_refreshed_near_expiry() {
    let server = MockServer::start();
    let (drive, _) = connected(&server, "r1");
    server.reply("/token", 200, &token_ok(None, 3600));
    server.reply("/drive/v3/about", 200, "{}");
    drive.account().unwrap();
    drive.account().unwrap();
    assert_eq!(server.requests("/token").len(), 1);
    let refresh = &server.requests("/token")[0];
    assert_eq!(
        refresh.field("grant_type").as_deref(),
        Some("refresh_token")
    );
    assert_eq!(refresh.field("refresh_token").as_deref(), Some("r1"));

    let short = MockServer::start();
    let (drive, _) = connected(&short, "r1");
    short.reply("/token", 200, &token_ok(None, 30));
    short.reply("/drive/v3/about", 200, "{}");
    drive.account().unwrap();
    drive.account().unwrap();
    assert_eq!(short.requests("/token").len(), 2);
}

#[test]
fn invalid_grant_on_refresh_requires_reconnect_and_deletes_the_token() {
    let server = MockServer::start();
    server.reply("/token", 400, r#"{"error":"invalid_grant"}"#);
    let (drive, store) = connected(&server, "r1");
    assert_eq!(drive.account(), Err(CloudError::ReconnectRequired));
    assert_eq!(
        nbs_cloud::SecretStore::get(&*store, KEY_REFRESH_TOKEN.into()),
        None
    );
    assert_eq!(drive.account(), Err(CloudError::NotConnected));
    assert_eq!(server.requests("/token").len(), 1);
}

/// What Google's token endpoint answers when the client ID or secret is wrong.
const INVALID_CLIENT: &str = r#"{"error":"invalid_client","error_description":"Unauthorized"}"#;

#[test]
fn invalid_client_on_the_exchange_is_client_rejected() {
    for status in [401, 400] {
        let server = MockServer::start();
        server.reply("/token", status, INVALID_CLIENT);
        let store = MemoryStore::new();
        let drive = client(&server, &store);
        let url = drive.begin_sign_in().unwrap();
        let handle = waiting(&drive, 10);
        let (_, page) = redirect_with(&url, "code=abc&state={state}");
        assert!(page.contains("failed"));
        let error = handle.join().unwrap().unwrap_err();
        assert_eq!(error, CloudError::ClientRejected, "status {status}");
        assert!(!drive.is_connected());
        assert_eq!(raw(&store, KEY_REFRESH_TOKEN), None);
        let shown = format!("{error:?}");
        for secret in ["client-secret-value", "abc", "Unauthorized"] {
            assert!(!shown.contains(secret), "{shown}");
        }
    }
}

#[test]
fn invalid_client_on_refresh_is_client_rejected_and_keeps_the_sign_in() {
    let server = MockServer::start();
    server.reply("/token", 401, INVALID_CLIENT);
    let (drive, store) = connected(&server, "r1");
    let error = drive.account().unwrap_err();
    assert_eq!(error, CloudError::ClientRejected);
    assert!(!format!("{error:?}").contains("client-secret-value"));
    // The grant is not at fault: it stays, and the next call asks again.
    assert_eq!(
        stored_google_sign_in(&store),
        Some(("client-id".into(), "r1".into()))
    );
    assert!(drive.is_connected());
    assert_eq!(drive.account(), Err(CloudError::ClientRejected));
    assert_eq!(server.requests("/token").len(), 2);
}

#[test]
fn sign_out_revokes_and_clears_both_keys_even_if_revoke_fails() {
    let server = MockServer::start();
    server.reply("/revoke", 500, "{}");
    let (drive, store) = connected(&server, "r1");
    nbs_cloud::SecretStore::set(&*store, KEY_FOLDER_ID.into(), "folder".into()).unwrap();
    assert_eq!(drive.sign_out(), Ok(()));
    let revoke = server.requests("/revoke");
    assert_eq!(revoke.len(), 1);
    assert_eq!(revoke[0].field("token").as_deref(), Some("r1"));
    assert_eq!(
        nbs_cloud::SecretStore::get(&*store, KEY_REFRESH_TOKEN.into()),
        None
    );
    assert_eq!(
        nbs_cloud::SecretStore::get(&*store, KEY_FOLDER_ID.into()),
        None
    );
    assert!(!drive.is_connected());
}

#[test]
fn account_refused_for_scope_yields_empty_account() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(None, 3600));
    server.reply(
        "/drive/v3/about",
        403,
        r#"{"error":{"message":"insufficient scope"}}"#,
    );
    let (drive, _) = connected(&server, "r1");
    assert_eq!(
        drive.account(),
        Ok(Account {
            email: None,
            display_name: None
        })
    );
}

#[test]
fn errors_never_contain_secrets() {
    let server = MockServer::start();
    server.reply(
        "/token",
        500,
        r#"{"refresh_token":"r1","client_secret":"client-secret-value","access_token":"a1"}"#,
    );
    let (drive, _) = connected(&server, "r1");
    let error = drive.account().unwrap_err();
    let shown = format!("{error:?}");
    assert!(matches!(error, CloudError::Server { status: 500, .. }));
    for secret in ["r1", "client-secret-value", "a1"] {
        assert!(!shown.contains(secret), "{shown}");
    }
    assert!(!format!("{:?}", server.config()).contains("client-secret-value"));
}

fn quick(server: &MockServer, store: &Arc<MemoryStore>) -> Arc<DriveClient> {
    let drive = DriveClient::new(server.config(), store.clone())
        .unwrap()
        .with_request_timeout(Duration::from_millis(300));
    Arc::new(drive)
}

fn waiting(
    drive: &Arc<DriveClient>,
    secs: u64,
) -> std::thread::JoinHandle<Result<Account, CloudError>> {
    let drive = drive.clone();
    std::thread::spawn(move || drive.finish_sign_in(secs))
}

#[test]
fn stalled_token_endpoint_fails_within_the_request_timeout() {
    let server = MockServer::start();
    server.route("/token", |_| {
        std::thread::sleep(Duration::from_secs(2));
        Reply::json(200, &token_ok(Some("r1"), 3600))
    });
    let store = MemoryStore::new();
    let drive = quick(&server, &store);
    let url = drive.begin_sign_in().unwrap();
    let started = std::time::Instant::now();
    let handle = waiting(&drive, 30);
    redirect_with(&url, "code=abc&state={state}");
    let result = handle.join().unwrap();
    assert!(matches!(result, Err(CloudError::Network(_))), "{result:?}");
    assert!(started.elapsed() < Duration::from_millis(1500));
    assert!(!drive.is_connected());
}

#[test]
fn cancel_during_the_exchange_stores_nothing() {
    let server = MockServer::start();
    server.route("/token", |_| {
        std::thread::sleep(Duration::from_millis(600));
        Reply::json(200, &token_ok(Some("r1"), 3600))
    });
    let store = MemoryStore::new();
    let drive = client(&server, &store);
    let url = drive.begin_sign_in().unwrap();
    let handle = waiting(&drive, 30);
    let browser = std::thread::spawn(move || redirect_with(&url, "code=abc&state={state}"));
    std::thread::sleep(Duration::from_millis(250));
    drive.cancel_sign_in();
    assert_eq!(handle.join().unwrap(), Err(CloudError::Cancelled));
    browser.join().unwrap();
    assert!(!drive.is_connected());
    assert_eq!(
        nbs_cloud::SecretStore::get(&*store, KEY_REFRESH_TOKEN.into()),
        None
    );
    let revoked = server.requests("/revoke");
    assert_eq!(revoked.len(), 1);
    assert_eq!(revoked[0].field("token").as_deref(), Some("r1"));
}

#[test]
fn a_trickling_client_does_not_outlive_the_sign_in_deadline() {
    let server = MockServer::start();
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    let addr = auth_params(&url)["redirect_uri"]
        .trim_start_matches("http://")
        .to_string();
    let trickler = std::thread::spawn(move || {
        use std::io::Write;
        let mut stream = TcpStream::connect(addr).unwrap();
        for byte in b"GET /?code=abc&state=x HTTP/1.1 padding padding padding" {
            if stream.write_all(&[*byte]).is_err() {
                break;
            }
            std::thread::sleep(Duration::from_millis(100));
        }
    });
    let started = std::time::Instant::now();
    assert_eq!(drive.finish_sign_in(1), Err(CloudError::TimedOut));
    assert!(started.elapsed() < Duration::from_millis(1600));
    trickler.join().unwrap();
}

#[test]
fn error_redirect_needs_the_right_state() {
    let server = MockServer::start();
    let drive = client(&server, &MemoryStore::new());
    let url = drive.begin_sign_in().unwrap();
    let handle = waiting(&drive, 10);
    redirect_with(&url, "error=access_denied");
    assert_eq!(handle.join().unwrap(), Err(CloudError::StateMismatch));

    let url = drive.begin_sign_in().unwrap();
    let handle = waiting(&drive, 10);
    redirect_with(&url, "error=access_denied&state={state}");
    assert_eq!(handle.join().unwrap(), Err(CloudError::AccessDenied));
}

#[test]
fn sign_out_is_prompt_when_revoke_stalls_or_is_unreachable() {
    let server = MockServer::start();
    server.route("/revoke", |_| {
        std::thread::sleep(Duration::from_secs(2));
        Reply::json(200, "{}")
    });
    let store = MemoryStore::new();
    plant(&store, &google_sign_in("client-id", "r1"));
    nbs_cloud::SecretStore::set(&*store, KEY_FOLDER_ID.into(), "f".into()).unwrap();
    let drive = quick(&server, &store);
    let started = std::time::Instant::now();
    assert_eq!(drive.sign_out(), Ok(()));
    assert!(started.elapsed() < Duration::from_millis(1500));
    assert!(!drive.is_connected());
    assert_eq!(
        nbs_cloud::SecretStore::get(&*store, KEY_FOLDER_ID.into()),
        None
    );

    // A port nothing listens on.
    let closed = std::net::TcpListener::bind("127.0.0.1:0")
        .unwrap()
        .local_addr()
        .unwrap();
    let mut config = server.config();
    config.endpoints.revoke = format!("http://{closed}/revoke");
    plant(&store, &google_sign_in("client-id", "r1"));
    let drive = DriveClient::new(config, store.clone()).unwrap();
    let started = std::time::Instant::now();
    assert_eq!(drive.sign_out(), Ok(()));
    assert!(started.elapsed() < Duration::from_secs(2));
    assert!(!drive.is_connected());
}

#[test]
fn a_sign_in_bound_to_this_client_id_is_connected() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(None, 3600));
    server.reply("/drive/v3/about", 200, "{}");
    let store = MemoryStore::new();
    plant(&store, &google_sign_in("client-id", "r1"));
    // The configured ID is compared trimmed.
    let mut config = server.config();
    config.client_id = "  client-id \n".into();
    let drive = DriveClient::new(config, store.clone()).unwrap();
    assert!(drive.is_connected());
    drive.account().unwrap();
    let refresh = server.requests("/token");
    assert_eq!(refresh.len(), 1);
    assert_eq!(refresh[0].field("refresh_token").as_deref(), Some("r1"));
    assert_eq!(refresh[0].field("client_id").as_deref(), Some("client-id"));
}

#[test]
fn a_sign_in_for_another_client_id_is_not_connected_and_sends_nothing() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(None, 3600));
    server.reply("/drive/v3/about", 200, "{}");
    let store = MemoryStore::new();
    let foreign = google_sign_in("other-client-id", "r9");
    plant(&store, &foreign);
    let drive = client(&server, &store);
    assert!(!drive.is_connected());
    assert_eq!(drive.account(), Err(CloudError::NotConnected));
    let request = nbs_cloud::UploadRequest {
        path: "/nonexistent/capture.png".into(),
        name: "capture.png".into(),
        mime_type: "image/png".into(),
        make_public: true,
        folder: String::new(),
    };
    let progress: Arc<dyn nbs_cloud::UploadProgress> = Arc::new(NoProgress);
    let upload = drive.upload(request, progress, nbs_cloud::CancelToken::new());
    assert_eq!(upload, Err(CloudError::NotConnected));
    assert!(server.log().is_empty());
    // The value stays until a sign-in replaces it or a sign-out removes it.
    assert_eq!(raw(&store, KEY_REFRESH_TOKEN), Some(foreign));
}

#[test]
fn a_plain_old_style_value_is_not_connected() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(None, 3600));
    server.reply("/drive/v3/about", 200, "{}");
    let store = MemoryStore::new();
    plant(&store, "r1");
    let drive = client(&server, &store);
    assert!(!drive.is_connected());
    assert_eq!(drive.account(), Err(CloudError::NotConnected));
    assert!(server.log().is_empty());
    assert_eq!(raw(&store, KEY_REFRESH_TOKEN), Some("r1".into()));

    // JSON with a field missing is no better.
    plant(&store, r#"{"refresh_token":"r1"}"#);
    assert!(!drive.is_connected());
    assert_eq!(drive.account(), Err(CloudError::NotConnected));
    assert!(server.log().is_empty());
}

#[test]
fn sign_out_with_a_foreign_value_deletes_it_without_a_revoke() {
    for value in [google_sign_in("other-client-id", "r9"), "r1".to_string()] {
        let server = MockServer::start();
        server.reply("/revoke", 200, "{}");
        let store = MemoryStore::new();
        plant(&store, &value);
        nbs_cloud::SecretStore::set(&*store, KEY_FOLDER_ID.into(), "folder".into()).unwrap();
        let drive = client(&server, &store);
        assert_eq!(drive.sign_out(), Ok(()));
        assert_eq!(raw(&store, KEY_REFRESH_TOKEN), None);
        assert_eq!(raw(&store, KEY_FOLDER_ID), None);
        assert!(server.log().is_empty(), "{value}");
    }
}

#[test]
fn a_new_sign_in_replaces_a_foreign_value_and_clears_the_folder() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r1"), 3600));
    server.reply("/drive/v3/about", 200, "{}");
    let store = MemoryStore::new();
    plant(&store, &google_sign_in("other-client-id", "r9"));
    nbs_cloud::SecretStore::set(&*store, KEY_FOLDER_ID.into(), "old-folder".into()).unwrap();
    let drive = client(&server, &store);
    assert!(!drive.is_connected());
    let url = drive.begin_sign_in().unwrap();
    let handle = waiting(&drive, 10);
    redirect_with(&url, "code=abc&state={state}");
    assert!(handle.join().unwrap().is_ok());
    assert_eq!(
        stored_google_sign_in(&store),
        Some(("client-id".into(), "r1".into()))
    );
    assert_eq!(raw(&store, KEY_FOLDER_ID), None);
    assert!(drive.is_connected());
    assert!(server.requests("/revoke").is_empty());
}

#[test]
fn a_sign_in_clears_the_folder_of_the_previous_account() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r2"), 3600));
    server.reply("/drive/v3/about", 200, "{}");
    let (drive, store) = connected(&server, "r1");
    nbs_cloud::SecretStore::set(&*store, KEY_FOLDER_ID.into(), "old-folder".into()).unwrap();
    let url = drive.begin_sign_in().unwrap();
    let handle = waiting(&drive, 10);
    redirect_with(&url, "code=abc&state={state}");
    assert!(handle.join().unwrap().is_ok());
    assert_eq!(
        stored_google_sign_in(&store),
        Some(("client-id".into(), "r2".into()))
    );
    assert_eq!(raw(&store, KEY_FOLDER_ID), None);
}

struct NoProgress;

impl nbs_cloud::UploadProgress for NoProgress {
    fn on_progress(&self, _sent: u64, _total: u64) {}
}

/// Reads like an empty store and refuses every write.
struct RefusingStore;

impl nbs_cloud::SecretStore for RefusingStore {
    fn get(&self, _key: String) -> Option<String> {
        None
    }
    fn set(&self, _key: String, _value: String) -> Result<(), String> {
        Err("locked".into())
    }
    fn delete(&self, _key: String) -> Result<(), String> {
        Err("locked".into())
    }
}

#[test]
fn a_sign_in_that_cannot_be_kept_revokes_the_new_token() {
    let server = MockServer::start();
    server.reply("/token", 200, &token_ok(Some("r1"), 3600));
    server.reply("/revoke", 200, "{}");
    let drive = Arc::new(DriveClient::new(server.config(), Arc::new(RefusingStore)).unwrap());
    let url = drive.begin_sign_in().unwrap();
    let handle = waiting(&drive, 10);
    let (_, page) = redirect_with(&url, "code=abc&state={state}");
    assert!(page.contains("failed"));
    assert_eq!(
        handle.join().unwrap(),
        Err(CloudError::Store("locked".into()))
    );
    let revoked = server.requests("/revoke");
    assert_eq!(revoked.len(), 1);
    assert_eq!(revoked[0].field("token").as_deref(), Some("r1"));
    assert!(server.requests("/drive/v3/about").is_empty());
}
