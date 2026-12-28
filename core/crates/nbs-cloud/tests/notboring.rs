mod support;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use nbs_cloud::notboring::{CloudClient, CloudConfig, Instance, KEY_CLOUD_TOKEN};
use nbs_cloud::{
    CancelToken, CloudError, SecretStore, UploadProgress, UploadRequest, UploadResult,
};
use support::*;

const KIB: usize = 1024;
const PART: u64 = 256 * 1024;
const ID: &str = "abc123DEF4";
const ME: &str = "/api/v1/me";
const UPLOADS: &str = "/api/v1/uploads";
const ITEM: &str = "/api/v1/uploads/abc123DEF4";
const COMPLETE: &str = "/api/v1/uploads/abc123DEF4/complete";
const ME_BODY: &str = r#"{"name":"My Cloud","max_size":5368709120,"part_size":8388608}"#;

type Hook = Box<dyn Fn(u64, u64) + Send + Sync>;

/// Collects every progress report; an optional hook runs on each one.
#[derive(Default)]
struct Progress {
    seen: Mutex<Vec<(u64, u64)>>,
    hook: Mutex<Option<Hook>>,
}

impl Progress {
    fn new() -> Arc<Self> {
        Arc::default()
    }

    fn with_hook(hook: impl Fn(u64, u64) + Send + Sync + 'static) -> Arc<Self> {
        let progress = Self::default();
        *progress.hook.lock().unwrap() = Some(Box::new(hook));
        Arc::new(progress)
    }

    fn seen(&self) -> Vec<(u64, u64)> {
        self.seen.lock().unwrap().clone()
    }
}

impl UploadProgress for Progress {
    fn on_progress(&self, sent: u64, total: u64) {
        self.seen.lock().unwrap().push((sent, total));
        if let Some(hook) = self.hook.lock().unwrap().as_ref() {
            hook(sent, total);
        }
    }
}

/// Bytes that differ from place to place, so a misplaced part is noticed.
fn pattern(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8).collect()
}

/// What `connect` keeps for a token issued by the server at `base`.
fn stored(token: &str, base: &str) -> String {
    serde_json::json!({ "origin": base, "token": token }).to_string()
}

/// A store whose writes can be made to fail.
struct FlakyStore {
    inner: Arc<MemoryStore>,
    fail_sets: std::sync::atomic::AtomicBool,
}

impl SecretStore for FlakyStore {
    fn get(&self, key: String) -> Option<String> {
        self.inner.get(key)
    }
    fn set(&self, key: String, value: String) -> Result<(), String> {
        if self.fail_sets.load(Ordering::SeqCst) {
            return Err("disk full".into());
        }
        self.inner.set(key, value)
    }
    fn delete(&self, key: String) -> Result<(), String> {
        self.inner.delete(key)
    }
}

fn part(n: u32) -> String {
    format!("{ITEM}/parts/{n}")
}

struct Setup {
    server: MockServer,
    store: Arc<MemoryStore>,
    cloud: CloudClient,
    dir: tempfile::TempDir,
}

impl Setup {
    /// A connected client whose server answers a whole successful upload in parts of `PART`.
    fn new() -> Self {
        let server = MockServer::start();
        server.reply(ME, 200, ME_BODY);
        server.reply(
            UPLOADS,
            201,
            &format!(
                r#"{{"id":"{ID}","link":"{}/from-create","part_size":{PART}}}"#,
                server.base
            ),
        );
        for n in 1..=10 {
            server.reply(&part(n), 200, &format!(r#"{{"n":{n},"etag":"e{n}"}}"#));
        }
        server.reply(
            COMPLETE,
            200,
            &format!(r#"{{"id":"{ID}","link":"{}/{ID}"}}"#, server.base),
        );
        server.reply(ITEM, 204, "");
        let store = MemoryStore::new();
        store
            .set(KEY_CLOUD_TOKEN.into(), stored("t1", &server.base))
            .unwrap();
        let cloud = client(&server, &store);
        Self {
            server,
            store,
            cloud,
            dir: tempfile::tempdir().unwrap(),
        }
    }

    fn request(&self, content: &[u8]) -> UploadRequest {
        let path = self.dir.path().join("capture.bin");
        std::fs::write(&path, content).unwrap();
        UploadRequest {
            path: path.to_string_lossy().into_owned(),
            name: "shot.png".into(),
            mime_type: "image/png".into(),
            make_public: false,
        }
    }

    fn upload(&self, content: &[u8]) -> (Result<UploadResult, CloudError>, Arc<Progress>) {
        let progress = Progress::new();
        let result = self
            .cloud
            .upload(self.request(content), progress.clone(), CancelToken::new());
        (result, progress)
    }

    /// Method and path of every request, in order.
    fn calls(&self) -> Vec<String> {
        self.server
            .log()
            .iter()
            .map(|r| format!("{} {}", r.method, r.path))
            .collect()
    }

    fn count(&self, method: &str, path: &str) -> usize {
        self.server
            .requests(path)
            .iter()
            .filter(|r| r.method == method)
            .count()
    }

    fn deletes(&self) -> usize {
        self.count("DELETE", ITEM)
    }
}

fn client(server: &MockServer, store: &Arc<MemoryStore>) -> CloudClient {
    CloudClient::new(
        CloudConfig {
            base_url: server.base.clone(),
        },
        store.clone(),
    )
    .unwrap()
    .with_backoff(Duration::ZERO)
}

fn config(url: &str) -> Result<CloudClient, CloudError> {
    CloudClient::new(
        CloudConfig {
            base_url: url.into(),
        },
        MemoryStore::new(),
    )
}

#[test]
fn an_address_must_be_https_or_local() {
    for ok in [
        "https://cloud.example.com",
        "https://cloud.example.com/",
        "  https://cloud.example.com/  ",
        "https://cloud.example.com:8443",
        "http://localhost:8787",
        "http://localhost",
        "http://127.0.0.1:8787",
        "http://127.0.0.1",
        // An empty user info is dropped by the parser; the address is the plain host.
        "https://@cloud.example.com",
        // A trailing dot is a valid, fully qualified https host and is kept as given.
        "https://cloud.example.com.",
    ] {
        assert!(config(ok).is_ok(), "{ok}");
    }
    for bad in [
        "",
        "   ",
        "cloud.example.com",
        "http://cloud.example.com",
        "ftp://x",
        "https://cloud.example.com/x",
        "https://user:pw@cloud.example.com",
        "https://user@cloud.example.com",
        "https://cloud.example.com?a=b",
        "https://cloud.example.com/#top",
        "http://localhost.example.com",
        "http://127.0.0.1.example.com",
        "http://127.0.0.2:8787",
        "http://localhost/x",
        // The `@` makes everything before it user info, so these are not loopback at all.
        "http://127.0.0.1@evil.example",
        "http://localhost:80@evil.example",
        "http://[::1]:8787",
        "https://",
    ] {
        assert!(
            matches!(config(bad), Err(CloudError::NotConfigured)),
            "{bad}"
        );
    }
}

#[test]
fn a_trailing_slash_does_not_change_where_requests_go() {
    let s = Setup::new();
    let cloud = CloudClient::new(
        CloudConfig {
            base_url: format!(" {}/ ", s.server.base),
        },
        s.store.clone(),
    )
    .unwrap();
    cloud.instance().unwrap();
    assert_eq!(s.calls(), ["GET /api/v1/me"]);
}

#[test]
fn connect_checks_the_token_and_stores_it_only_when_it_works() {
    let server = MockServer::start();
    let store = MemoryStore::new();
    let cloud = client(&server, &store);
    assert!(!cloud.is_connected());

    // A token that is refused is not kept.
    server.reply(ME, 401, r#"{"error":"unauthorized"}"#);
    assert_eq!(cloud.connect("bad".into()), Err(CloudError::AccessDenied));
    assert!(!cloud.is_connected());
    assert_eq!(store.get(KEY_CLOUD_TOKEN.into()), None);

    // Neither is one whose answer is not the instance's.
    for (status, body) in [
        (200, r#"{"name":"x","max_size":1}"#),
        (200, r#"{"name":"x","max_size":1,"part_size":0}"#),
        (200, "<html>captive portal</html>"),
        (500, "{}"),
        (403, "{}"),
    ] {
        server.reply(ME, status, body);
        assert!(cloud.connect("t1".into()).is_err(), "{status} {body}");
        assert!(!cloud.is_connected(), "{status} {body}");
    }

    // An empty token never reaches the network.
    let before = server.log().len();
    assert_eq!(cloud.connect("  \n".into()), Err(CloudError::AccessDenied));
    assert_eq!(cloud.connect("a b".into()), Err(CloudError::AccessDenied));
    assert_eq!(server.log().len(), before);

    // The token is trimmed, checked and kept.
    server.reply(ME, 200, ME_BODY);
    let instance = cloud.connect("  t1\n".into()).unwrap();
    assert_eq!(
        instance,
        Instance {
            name: "My Cloud".into(),
            max_size: 5_368_709_120,
            part_size: 8_388_608
        }
    );
    assert!(cloud.is_connected());
    assert_eq!(
        store.get(KEY_CLOUD_TOKEN.into()),
        Some(stored("t1", &server.base))
    );
    let last = server.log().pop().unwrap();
    assert_eq!(last.header("authorization").as_deref(), Some("Bearer t1"));
    assert!(last.query.is_empty() && !last.path.contains("t1"));

    cloud.disconnect().unwrap();
    assert!(!cloud.is_connected());
}

#[test]
fn the_instance_is_read_with_the_stored_token() {
    let s = Setup::new();
    assert_eq!(s.cloud.instance().unwrap().name, "My Cloud");

    s.server.reply(ME, 401, r#"{"error":"unauthorized"}"#);
    assert_eq!(s.cloud.instance(), Err(CloudError::ReconnectRequired));
    assert!(!s.cloud.is_connected());
    assert_eq!(s.cloud.instance(), Err(CloudError::NotConnected));
}

#[test]
fn uploads_a_small_file_in_one_part() {
    let s = Setup::new();
    let content = pattern(100 * KIB);
    // The link of the answer is not used: the client builds its own.
    s.server.reply(
        COMPLETE,
        200,
        r#"{"id":"abc123DEF4","link":"https://elsewhere.example/zzz"}"#,
    );
    let (result, progress) = s.upload(&content);
    let result = result.unwrap();
    assert_eq!(result.remote_id, ID);
    assert_eq!(result.link, format!("{}/{ID}", s.server.base));
    assert!(result.is_public);
    assert_eq!(
        s.calls(),
        [
            "POST /api/v1/uploads".to_string(),
            format!("PUT {ITEM}/parts/1"),
            format!("POST {ITEM}/complete"),
        ]
    );
    let log = s.server.log();
    for request in &log {
        assert_eq!(
            request.header("authorization").as_deref(),
            Some("Bearer t1")
        );
    }
    let create: serde_json::Value = serde_json::from_str(&log[0].body).unwrap();
    assert_eq!(
        create,
        serde_json::json!({"name": "shot.png", "mime_type": "image/png", "size": 100 * KIB})
    );
    assert_eq!(log[1].body_bytes, content);
    let total = content.len() as u64;
    let seen = progress.seen();
    assert_eq!(seen.last(), Some(&(total, total)));
    assert_eq!(seen.iter().filter(|&&(sent, _)| sent == total).count(), 1);
}

#[test]
fn every_request_names_the_app_and_its_version_only() {
    let s = Setup::new();
    s.cloud.instance().unwrap();
    let (result, _) = s.upload(&pattern(1000));
    assert!(result.is_ok(), "{result:?}");
    s.cloud.delete(ID.into()).unwrap();
    let log = s.server.log();
    assert_eq!(log.len(), 5, "{:?}", s.calls());
    let expected = concat!("NotBoringScreenshot/", env!("CARGO_PKG_VERSION"));
    for request in &log {
        assert_eq!(
            request.header("user-agent").as_deref(),
            Some(expected),
            "{} {}",
            request.method,
            request.path
        );
    }
}

#[test]
fn make_public_is_ignored_and_every_link_is_public() {
    let s = Setup::new();
    let mut request = s.request(&pattern(10 * KIB));
    request.make_public = false;
    let result = s
        .cloud
        .upload(request, Progress::new(), CancelToken::new())
        .unwrap();
    assert!(result.is_public);
}

#[test]
fn uploads_a_large_file_in_parts_of_the_size_the_server_named() {
    let s = Setup::new();
    let content = pattern(600 * KIB);
    let (result, progress) = s.upload(&content);
    assert!(result.is_ok(), "{result:?}");
    let puts: Vec<_> = (1..=3)
        .map(|n| s.server.requests(&part(n)).pop().unwrap())
        .collect();
    let sizes: Vec<_> = puts.iter().map(|p| p.body_bytes.len()).collect();
    assert_eq!(sizes, [262_144, 262_144, 90_112]);
    let joined: Vec<u8> = puts.iter().flat_map(|p| p.body_bytes.clone()).collect();
    assert_eq!(joined, content);
    assert!(s.server.requests(&part(4)).is_empty());
    let seen = progress.seen();
    assert!(seen.windows(2).all(|w| w[0].0 <= w[1].0), "{seen:?}");
    assert_eq!(seen.last(), Some(&(614_400, 614_400)));
    assert_eq!(seen.iter().filter(|&&(sent, _)| sent == 614_400).count(), 1);
    // Whole parts are reported as they are acknowledged.
    assert!(seen.iter().any(|&(sent, _)| sent == 524_288), "{seen:?}");
}

#[test]
fn progress_moves_within_a_single_part() {
    let s = Setup::new();
    let total = 200 * KIB as u64;
    let (result, progress) = s.upload(&pattern(200 * KIB));
    assert!(result.is_ok());
    let seen = progress.seen();
    assert!(seen.len() > 2, "{seen:?}");
    assert_eq!(seen.last(), Some(&(total, total)));
    let before_final = &seen[..seen.len() - 1];
    assert!(
        before_final.iter().all(|&(sent, _)| sent < total),
        "{seen:?}"
    );
    assert!(seen.windows(2).all(|w| w[0].0 <= w[1].0), "{seen:?}");
    assert!(before_final.iter().any(|&(sent, _)| sent > 0));
}

#[test]
fn the_last_progress_report_waits_for_complete() {
    let s = Setup::new();
    let progress = Progress::new();
    let seen_at_complete = Arc::new(Mutex::new(Vec::new()));
    let base = s.server.base.clone();
    s.server.route(COMPLETE, {
        let p = progress.clone();
        let out = seen_at_complete.clone();
        move |_| {
            *out.lock().unwrap() = p.seen();
            Reply::json(200, &format!(r#"{{"id":"{ID}","link":"{base}/{ID}"}}"#))
        }
    });
    let request = s.request(&pattern(300 * KIB));
    s.cloud
        .upload(request, progress.clone(), CancelToken::new())
        .unwrap();
    let total = 300 * KIB as u64;
    let before = seen_at_complete.lock().unwrap().clone();
    assert!(!before.is_empty());
    assert!(before.iter().all(|&(sent, _)| sent < total), "{before:?}");
}

#[test]
fn sends_a_failed_part_again() {
    let s = Setup::new();
    s.server.route_sequence(
        &part(2),
        vec![
            Reply::json(503, "{}"),
            Reply::json(200, r#"{"n":2,"etag":"e"}"#),
        ],
    );
    let content = pattern(600 * KIB);
    let (result, _) = s.upload(&content);
    assert!(result.is_ok(), "{result:?}");
    let sent = s.server.requests(&part(2));
    assert_eq!(sent.len(), 2);
    assert_eq!(sent[0].body_bytes, sent[1].body_bytes);
    assert_eq!(s.server.requests(&part(1)).len(), 1);
    assert_eq!(s.deletes(), 0);
}

#[test]
fn failures_are_counted_per_part() {
    let s = Setup::new();
    for n in [1, 2] {
        s.server.route_sequence(
            &part(n),
            vec![
                Reply::json(500, "{}"),
                Reply::dropped(),
                Reply::json(200, r#"{"n":1,"etag":"e"}"#),
            ],
        );
    }
    let (result, _) = s.upload(&pattern(300 * KIB));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(s.server.requests(&part(1)).len(), 3);
    assert_eq!(s.server.requests(&part(2)).len(), 3);
}

#[test]
fn create_and_complete_are_retried_too() {
    let s = Setup::new();
    let created = format!(
        r#"{{"id":"{ID}","link":"{}/x","part_size":{PART}}}"#,
        s.server.base
    );
    s.server.route_sequence(
        UPLOADS,
        vec![Reply::json(429, "{}"), Reply::json(201, &created)],
    );
    let done = format!(r#"{{"id":"{ID}","link":"{}/{ID}"}}"#, s.server.base);
    s.server.route_sequence(
        COMPLETE,
        vec![Reply::json(500, "{}"), Reply::json(200, &done)],
    );
    let (result, _) = s.upload(&pattern(10 * KIB));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(s.count("POST", UPLOADS), 2);
    assert_eq!(s.count("POST", COMPLETE), 2);
}

#[test]
fn gives_up_after_three_failed_attempts() {
    let s = Setup::new();
    s.server.reply(&part(2), 503, r#"{"error":"server_error"}"#);
    let (result, _) = s.upload(&pattern(600 * KIB));
    assert!(
        matches!(result, Err(CloudError::Server { status: 503, .. })),
        "{result:?}"
    );
    assert_eq!(s.server.requests(&part(2)).len(), 3);
    assert_eq!(s.count("POST", COMPLETE), 0);
    // Nothing is left behind on the server.
    assert_eq!(s.deletes(), 1);

    // The same when the connection keeps dropping.
    let s = Setup::new();
    s.server.route(&part(1), |_| Reply::dropped());
    let (result, _) = s.upload(&pattern(10 * KIB));
    assert!(matches!(result, Err(CloudError::Network(_))), "{result:?}");
    assert_eq!(s.server.requests(&part(1)).len(), 3);
    assert_eq!(s.deletes(), 1);
}

#[test]
fn a_dead_token_requires_reconnect_and_is_deleted() {
    // On create.
    let s = Setup::new();
    s.server.reply(UPLOADS, 401, r#"{"error":"unauthorized"}"#);
    let (result, _) = s.upload(&pattern(10 * KIB));
    assert_eq!(result, Err(CloudError::ReconnectRequired));
    assert_eq!(s.store.get(KEY_CLOUD_TOKEN.into()), None);
    let before = s.server.log().len();
    let (result, _) = s.upload(&pattern(10 * KIB));
    assert_eq!(result, Err(CloudError::NotConnected));
    assert_eq!(s.server.log().len(), before);

    // On a part: the same, and no delete (it would be refused too).
    let s = Setup::new();
    s.server.reply(&part(1), 401, r#"{"error":"unauthorized"}"#);
    let (result, _) = s.upload(&pattern(10 * KIB));
    assert_eq!(result, Err(CloudError::ReconnectRequired));
    assert_eq!(s.store.get(KEY_CLOUD_TOKEN.into()), None);
    assert_eq!(s.server.requests(&part(1)).len(), 1);
    assert_eq!(s.deletes(), 0);
}

#[test]
fn too_large_and_unsupported_have_their_own_errors() {
    let s = Setup::new();
    s.server.reply(UPLOADS, 413, r#"{"error":"too_large"}"#);
    assert_eq!(s.upload(&pattern(KIB)).0, Err(CloudError::TooLarge));
    s.server
        .reply(UPLOADS, 415, r#"{"error":"unsupported_type"}"#);
    assert_eq!(s.upload(&pattern(KIB)).0, Err(CloudError::UnsupportedType));
    // Refused at create: nothing was started, so nothing is deleted and nothing is retried.
    assert_eq!(s.count("POST", UPLOADS), 2);
    assert_eq!(s.deletes(), 0);
    // The token stays.
    assert!(s.cloud.is_connected());
}

#[test]
fn other_client_errors_carry_the_servers_code_only_when_it_is_a_code() {
    let cases = [
        (400, r#"{"error":"bad_request"}"#, "bad_request"),
        (400, r#"{"error":"incomplete"}"#, "incomplete"),
        (400, r#"{"error":"Bad Request <b>"}"#, "Bad Request"),
        (400, r#"{"error":"has-dash"}"#, "Bad Request"),
        (400, r#"{"error":""}"#, "Bad Request"),
        (400, r#"{"error":5}"#, "Bad Request"),
        (400, "plain text with a secret", "Bad Request"),
        (409, r#"{"error":"already_complete"}"#, "already_complete"),
        (404, "", "Not Found"),
    ];
    for (status, body, message) in cases {
        let s = Setup::new();
        s.server.reply(UPLOADS, status, body);
        let (result, _) = s.upload(&pattern(KIB));
        assert_eq!(
            result,
            Err(CloudError::Server {
                status,
                message: message.into()
            }),
            "{body}"
        );
        assert_eq!(s.count("POST", UPLOADS), 1);
    }
    let long = format!(r#"{{"error":"{}"}}"#, "a".repeat(65));
    let s = Setup::new();
    s.server.reply(UPLOADS, 400, &long);
    let result = s.upload(&pattern(KIB)).0;
    assert_eq!(
        result,
        Err(CloudError::Server {
            status: 400,
            message: "Bad Request".into()
        })
    );
    let ok = format!(r#"{{"error":"{}"}}"#, "a".repeat(64));
    s.server.reply(UPLOADS, 400, &ok);
    assert!(matches!(
        s.upload(&pattern(KIB)).0,
        Err(CloudError::Server { message, .. }) if message.len() == 64
    ));
}

#[test]
fn a_part_the_server_no_longer_knows_is_not_retried_and_leaves_nothing() {
    let s = Setup::new();
    s.server.reply(&part(1), 404, r#"{"error":"not_found"}"#);
    let (result, _) = s.upload(&pattern(KIB));
    assert_eq!(
        result,
        Err(CloudError::Server {
            status: 404,
            message: "not_found".into()
        })
    );
    assert_eq!(s.server.requests(&part(1)).len(), 1);
    assert_eq!(s.deletes(), 1);
}

#[test]
fn an_upload_that_cannot_complete_is_deleted() {
    let s = Setup::new();
    s.server.reply(COMPLETE, 400, r#"{"error":"incomplete"}"#);
    let (result, _) = s.upload(&pattern(KIB));
    assert!(matches!(
        result,
        Err(CloudError::Server { status: 400, .. })
    ));
    assert_eq!(s.count("POST", COMPLETE), 1);
    assert_eq!(s.deletes(), 1);
}

#[test]
fn cancel_before_the_second_part_deletes_the_upload() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    s.server.route(&part(1), move |_| {
        hook.cancel();
        Reply::json(200, r#"{"n":1,"etag":"e"}"#)
    });
    s.server.reply(ITEM, 499, "");
    let result = s
        .cloud
        .upload(s.request(&pattern(600 * KIB)), Progress::new(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    assert_eq!(s.server.requests(&part(1)).len(), 1);
    assert!(s.server.requests(&part(2)).is_empty());
    assert_eq!(s.count("POST", COMPLETE), 0);
    // The answer to the delete does not matter.
    assert_eq!(s.deletes(), 1);
}

#[test]
fn cancel_during_a_part_stops_the_upload() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    let progress = Progress::with_hook(move |sent, _| {
        if sent > 0 {
            hook.cancel();
        }
    });
    let request = s.request(&pattern(200 * KIB));
    let result = s.cloud.upload(request, progress.clone(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    // The part never arrived whole, so the server stored nothing, and the upload is removed.
    assert!(
        s.server
            .requests(&part(1))
            .iter()
            .all(|r| r.body_bytes.len() < 200 * KIB)
    );
    assert_eq!(s.count("POST", COMPLETE), 0);
    assert_eq!(s.deletes(), 1);
    assert!(progress.seen().iter().all(|&(sent, total)| sent < total));
}

#[test]
fn a_cancel_after_complete_removes_the_upload() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    let done = format!(r#"{{"id":"{ID}","link":"{}/{ID}"}}"#, s.server.base);
    s.server.route(COMPLETE, move |_| {
        hook.cancel();
        Reply::json(200, &done)
    });
    let progress = Progress::new();
    let result = s
        .cloud
        .upload(s.request(&pattern(100 * KIB)), progress.clone(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    assert_eq!(s.deletes(), 1);
    let total = 100 * KIB as u64;
    assert!(progress.seen().iter().all(|&(sent, _)| sent < total));
}

#[test]
fn a_cancel_before_anything_sends_nothing() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    cancel.cancel();
    let result = s
        .cloud
        .upload(s.request(&pattern(KIB)), Progress::new(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    assert!(s.server.log().is_empty());
}

#[test]
fn not_connected_and_empty_file_fail_without_any_request() {
    let s = Setup::new();
    s.cloud.disconnect().unwrap();
    let (result, _) = s.upload(&pattern(KIB));
    assert_eq!(result, Err(CloudError::NotConnected));

    let s = Setup::new();
    let (result, _) = s.upload(&[]);
    assert!(matches!(result, Err(CloudError::Io(_))), "{result:?}");
    let mut missing = s.request(b"x");
    missing.path = s.dir.path().join("gone.png").to_string_lossy().into_owned();
    let result = s.cloud.upload(missing, Progress::new(), CancelToken::new());
    assert!(matches!(result, Err(CloudError::Io(_))), "{result:?}");
    assert!(s.server.log().is_empty());
}

#[test]
fn delete_treats_not_found_as_done() {
    let s = Setup::new();
    assert_eq!(s.cloud.delete(ID.into()), Ok(()));
    s.server.reply(ITEM, 404, r#"{"error":"not_found"}"#);
    assert_eq!(s.cloud.delete(ID.into()), Ok(()));
    assert_eq!(s.deletes(), 2);
    let sent = s.server.requests(ITEM).pop().unwrap();
    assert_eq!(sent.header("authorization").as_deref(), Some("Bearer t1"));

    // A storage failure is tried again, then reported.
    s.server
        .route_sequence(ITEM, vec![Reply::json(500, "{}"), Reply::json(204, "")]);
    assert_eq!(s.cloud.delete(ID.into()), Ok(()));
    s.server.reply(ITEM, 500, "{}");
    assert!(matches!(
        s.cloud.delete(ID.into()),
        Err(CloudError::Server { status: 500, .. })
    ));

    // An id that could change the address is never put in it.
    let before = s.server.log().len();
    for bad in ["", "../x", "a/b", "a?b", "a b", &"a".repeat(65)] {
        assert!(s.cloud.delete(bad.into()).is_err(), "{bad}");
    }
    assert_eq!(s.server.log().len(), before);

    // A dead token.
    s.server.reply(ITEM, 401, "{}");
    assert_eq!(
        s.cloud.delete(ID.into()),
        Err(CloudError::ReconnectRequired)
    );
    assert!(!s.cloud.is_connected());
    assert_eq!(s.cloud.delete(ID.into()), Err(CloudError::NotConnected));
}

#[test]
fn the_link_is_built_from_the_configured_address_whatever_the_answer_says() {
    for answer in [
        r#"{"id":"abc123DEF4","link":"https://evil.example.com/abc123DEF4"}"#.to_string(),
        r#"{"id":"abc123DEF4","link":"https://x.test/a\nb"}"#.to_string(),
        r#"{"link":"javascript:alert(1)"}"#.to_string(),
        r#"{"id":"abc123DEF4"}"#.to_string(),
        "{}".to_string(),
        "not json at all".to_string(),
    ] {
        let s = Setup::new();
        s.server.reply(COMPLETE, 200, &answer);
        let (result, _) = s.upload(&pattern(KIB));
        let result = result.unwrap_or_else(|e| panic!("{answer}: {e:?}"));
        assert_eq!(result.link, format!("{}/{ID}", s.server.base), "{answer}");
        assert_eq!(s.deletes(), 0, "{answer}");
    }
}

#[test]
fn a_token_is_only_sent_to_the_server_it_was_issued_for() {
    let s = Setup::new();
    let other = MockServer::start();
    let elsewhere = client(&other, &s.store);
    // Same store, another address: the token does not follow.
    assert!(s.cloud.is_connected());
    assert!(!elsewhere.is_connected());
    let (result, _) = {
        let progress = Progress::new();
        let r = elsewhere.upload(
            s.request(&pattern(KIB)),
            progress.clone(),
            CancelToken::new(),
        );
        (r, progress)
    };
    assert_eq!(result, Err(CloudError::NotConnected));
    assert_eq!(elsewhere.instance(), Err(CloudError::NotConnected));
    assert_eq!(elsewhere.delete(ID.into()), Err(CloudError::NotConnected));
    assert!(other.log().is_empty());

    // A plain token (an older store) counts as not connected and is never sent.
    s.store.set(KEY_CLOUD_TOKEN.into(), "t1".into()).unwrap();
    assert!(!s.cloud.is_connected());
    assert_eq!(s.cloud.instance(), Err(CloudError::NotConnected));
    assert_eq!(s.cloud.delete(ID.into()), Err(CloudError::NotConnected));
    assert!(s.server.log().is_empty());

    // Connecting keeps one value; disconnecting removes it.
    s.cloud.connect("t2".into()).unwrap();
    assert_eq!(
        s.store.get(KEY_CLOUD_TOKEN.into()),
        Some(stored("t2", &s.server.base))
    );
    assert!(s.cloud.is_connected());
    s.cloud.disconnect().unwrap();
    assert_eq!(s.store.get(KEY_CLOUD_TOKEN.into()), None);
}

#[test]
fn connecting_to_another_server_replaces_the_connection_in_one_value() {
    let a = Setup::new();
    let b = MockServer::start();
    b.reply(ME, 200, ME_BODY);
    let to_b = client(&b, &a.store);
    to_b.connect("tb".into()).unwrap();
    assert_eq!(
        a.store.get(KEY_CLOUD_TOKEN.into()),
        Some(stored("tb", &b.base))
    );
    assert!(to_b.is_connected());
    assert!(!a.cloud.is_connected());
}

#[test]
fn a_failing_write_keeps_the_previous_connection() {
    let a = Setup::new();
    let flaky = Arc::new(FlakyStore {
        inner: a.store.clone(),
        fail_sets: true.into(),
    });
    let cloud = CloudClient::new(
        CloudConfig {
            base_url: a.server.base.clone(),
        },
        flaky,
    )
    .unwrap();
    let result = cloud.connect("t9".into());
    assert!(matches!(result, Err(CloudError::Store(_))), "{result:?}");
    assert_eq!(
        a.store.get(KEY_CLOUD_TOKEN.into()),
        Some(stored("t1", &a.server.base))
    );
}

#[test]
fn a_dead_token_is_forgotten_whole() {
    let s = Setup::new();
    s.server.reply(ME, 401, "{}");
    assert_eq!(s.cloud.instance(), Err(CloudError::ReconnectRequired));
    assert_eq!(s.store.get(KEY_CLOUD_TOKEN.into()), None);
}

#[test]
fn a_refused_token_is_forgotten_even_when_a_cancel_arrives_with_it() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    s.server.route(&part(1), move |_| {
        hook.cancel();
        Reply::json(401, r#"{"error":"unauthorized"}"#)
    });
    let result = s
        .cloud
        .upload(s.request(&pattern(KIB)), Progress::new(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    // The token is dead: no clean-up request is sent with it.
    assert_eq!(s.deletes(), 0);
    assert_eq!(s.store.get(KEY_CLOUD_TOKEN.into()), None);
}

#[test]
fn a_file_that_shrinks_during_the_upload_is_an_io_error_and_not_retried() {
    let s = Setup::new();
    let request = s.request(&pattern(600 * KIB));
    let path = request.path.clone();
    s.server.route(&part(1), move |_| {
        std::fs::write(&path, pattern(300 * KIB)).unwrap();
        Reply::json(200, r#"{"n":1,"etag":"e"}"#)
    });
    let result = s.cloud.upload(request, Progress::new(), CancelToken::new());
    assert!(matches!(result, Err(CloudError::Io(_))), "{result:?}");
    assert_eq!(s.server.requests(&part(1)).len(), 1);
    assert!(s.server.requests(&part(2)).is_empty());
    assert_eq!(s.count("POST", COMPLETE), 0);
    assert_eq!(s.deletes(), 1);
}

#[test]
fn an_upload_id_that_could_change_the_address_is_refused() {
    for id in [
        "../../etc",
        "a/b",
        "",
        "a?b=c",
        "a b",
        "a%2Fb",
        &"a".repeat(65),
    ] {
        let s = Setup::new();
        let body = format!(
            r#"{{"id":"{id}","link":"{}/x","part_size":{PART}}}"#,
            s.server.base
        );
        s.server.reply(UPLOADS, 201, &body);
        let (result, _) = s.upload(&pattern(KIB));
        assert_eq!(
            result,
            Err(CloudError::Server {
                status: 201,
                message: "unexpected upload id".into()
            }),
            "{id}"
        );
        assert_eq!(s.calls(), ["POST /api/v1/uploads"], "{id}");
    }
    // Underscores, dashes and 64 characters are fine.
    let s = Setup::new();
    let id = format!("a-_{}", "Z".repeat(61));
    assert_eq!(id.len(), 64);
    let body = format!(r#"{{"id":"{id}","link":"x","part_size":{PART}}}"#);
    s.server.reply(UPLOADS, 201, &body);
    s.server
        .reply(&format!("/api/v1/uploads/{id}/parts/1"), 200, "{}");
    s.server.reply(
        &format!("/api/v1/uploads/{id}/complete"),
        200,
        &format!(r#"{{"link":"{}/{id}"}}"#, s.server.base),
    );
    assert!(s.upload(&pattern(KIB)).0.is_ok());
}

#[test]
fn a_part_size_that_makes_no_sense_is_refused() {
    // Zero, one byte, under 64 KiB, over 64 MiB, and more than 10,000 parts for the file.
    for part_size in [0u64, 1, 65_535, 64 * 1024 * 1024 + 1] {
        let s = Setup::new();
        let body = format!(r#"{{"id":"{ID}","link":"x","part_size":{part_size}}}"#);
        s.server.reply(UPLOADS, 201, &body);
        let (result, _) = s.upload(&pattern(KIB));
        assert_eq!(
            result,
            Err(CloudError::Server {
                status: 201,
                message: "unexpected part size".into()
            }),
            "{part_size}"
        );
        assert_eq!(s.deletes(), 1, "{part_size}");
        assert!(s.server.requests(&part(1)).is_empty());
    }
    // 65,536-byte parts for a file that needs 10,001 of them.
    let s = Setup::new();
    let body = format!(r#"{{"id":"{ID}","link":"x","part_size":65536}}"#);
    s.server.reply(UPLOADS, 201, &body);
    let path = s.dir.path().join("big.bin");
    let file = std::fs::File::create(&path).unwrap();
    file.set_len(65_536 * 10_000 + 1).unwrap();
    let request = UploadRequest {
        path: path.to_string_lossy().into_owned(),
        name: "big.mp4".into(),
        mime_type: "video/mp4".into(),
        make_public: false,
    };
    let result = s.cloud.upload(request, Progress::new(), CancelToken::new());
    assert!(
        matches!(result, Err(CloudError::Server { status: 201, .. })),
        "{result:?}"
    );
    assert!(s.server.requests(&part(1)).is_empty());
    assert_eq!(s.deletes(), 1);
}

#[test]
fn a_redirect_is_an_error_and_is_not_followed() {
    let s = Setup::new();
    s.server.route(ME, |_| {
        Reply::json(302, "").with_header("Location", "/elsewhere")
    });
    s.server.reply("/elsewhere", 200, ME_BODY);
    assert!(matches!(
        s.cloud.instance(),
        Err(CloudError::Server { status: 302, .. })
    ));
    assert!(s.server.requests("/elsewhere").is_empty());
}

#[test]
fn a_part_that_is_never_answered_is_sent_again() {
    let s = Setup::new();
    let seen = AtomicUsize::new(0);
    s.server.route(&part(1), move |_| {
        if seen.fetch_add(1, Ordering::SeqCst) == 0 {
            std::thread::sleep(Duration::from_millis(700));
        }
        Reply::json(200, r#"{"n":1,"etag":"e"}"#)
    });
    let cloud = client(&s.server, &s.store).with_chunk_timeout(Duration::from_millis(300));
    let started = Instant::now();
    let result = cloud.upload(
        s.request(&pattern(50 * KIB)),
        Progress::new(),
        CancelToken::new(),
    );
    assert!(result.is_ok(), "{result:?}");
    assert!(started.elapsed() < Duration::from_secs(3));
    assert_eq!(s.server.requests(&part(1)).len(), 2);

    // Never answered at all: a network error after three tries, and the upload is removed.
    let s = Setup::new();
    s.server.route(&part(1), |_| {
        std::thread::sleep(Duration::from_millis(600));
        Reply::json(200, "{}")
    });
    let cloud = client(&s.server, &s.store).with_chunk_timeout(Duration::from_millis(200));
    let started = Instant::now();
    let result = cloud.upload(
        s.request(&pattern(50 * KIB)),
        Progress::new(),
        CancelToken::new(),
    );
    assert!(matches!(result, Err(CloudError::Network(_))), "{result:?}");
    assert!(started.elapsed() < Duration::from_secs(3));
    assert_eq!(s.server.requests(&part(1)).len(), 3);
    assert_eq!(s.deletes(), 1);
}

#[test]
fn errors_never_contain_the_token() {
    let token = "tok-secret-xyz";
    let quote = format!(r#"{{"error":"bad_request","echo":"{token}","token":"{token}"}}"#);
    let server = MockServer::start();
    let store = MemoryStore::new();
    let cloud = client(&server, &store);
    let dir = tempfile::tempdir().unwrap();
    for status in [400, 401, 403, 404, 413, 415, 500, 503] {
        for path in [ME, UPLOADS, &part(1), COMPLETE, ITEM] {
            server.reply(path, status, &quote);
        }
        server.reply(
            UPLOADS,
            if status == 401 { 401 } else { 201 },
            &format!(
                r#"{{"id":"{ID}","link":"{}/x","part_size":{PART}}}"#,
                server.base
            ),
        );
        store
            .set(KEY_CLOUD_TOKEN.into(), stored(token, &server.base))
            .unwrap();
        let path = dir.path().join(format!("token-test-{status}"));
        std::fs::write(&path, b"abc").unwrap();
        let request = UploadRequest {
            path: path.to_string_lossy().into_owned(),
            name: "a.png".into(),
            mime_type: "image/png".into(),
            make_public: true,
        };
        let outcomes = [
            format!(
                "{:?}",
                cloud.upload(request, Progress::new(), CancelToken::new())
            ),
            format!("{:?}", cloud.connect(token.into())),
            format!("{:?}", cloud.instance()),
            format!("{:?}", cloud.delete(ID.into())),
        ];
        for shown in outcomes {
            assert!(!shown.contains(token), "{status}: {shown}");
        }
    }
    for request in server.log() {
        assert!(!request.path.contains(token) && !request.query.contains(token));
        assert!(!request.body.contains(token));
    }
    // A connection that fails altogether does not name the token either.
    let dead = CloudClient::new(
        CloudConfig {
            base_url: "http://127.0.0.1:1".into(),
        },
        store.clone(),
    )
    .unwrap();
    let shown = format!("{:?}", dead.connect(token.into()));
    assert!(
        shown.contains("Network") && !shown.contains(token),
        "{shown}"
    );
}

#[test]
#[ignore]
fn uploads_to_a_local_server() {
    let url = std::env::var("NBS_CLOUD_E2E_URL").expect("NBS_CLOUD_E2E_URL");
    let token = std::env::var("NBS_CLOUD_E2E_TOKEN").expect("NBS_CLOUD_E2E_TOKEN");
    let store = MemoryStore::new();
    let cloud = CloudClient::new(CloudConfig { base_url: url }, store).unwrap();
    let instance = cloud.connect(token).unwrap();
    assert!(instance.part_size > 0);

    let dir = tempfile::tempdir().unwrap();
    let path = dir.path().join("recording.mp4");
    let content = pattern(9 * 1024 * 1024);
    std::fs::write(&path, &content).unwrap();
    let progress = Progress::new();
    let result = cloud
        .upload(
            UploadRequest {
                path: path.to_string_lossy().into_owned(),
                name: "end-to-end.mp4".into(),
                mime_type: "video/mp4".into(),
                make_public: true,
            },
            progress.clone(),
            CancelToken::new(),
        )
        .unwrap();
    let total = content.len() as u64;
    assert_eq!(progress.seen().last(), Some(&(total, total)));

    let http = reqwest::blocking::Client::builder()
        .no_proxy()
        .build()
        .unwrap();
    let raw = http.get(format!("{}/raw", result.link)).send().unwrap();
    assert_eq!(raw.status(), 200);
    assert_eq!(raw.bytes().unwrap().as_ref(), content.as_slice());
    let page = http.get(&result.link).send().unwrap();
    assert_eq!(page.status(), 200);
    assert!(page.text().unwrap().contains("end-to-end.mp4"));

    cloud.delete(result.remote_id).unwrap();
    assert_eq!(http.get(&result.link).send().unwrap().status(), 404);
    assert_eq!(
        http.get(format!("{}/raw", result.link))
            .send()
            .unwrap()
            .status(),
        404
    );
}

#[test]
fn a_server_that_cannot_protect_a_link_gets_nothing_uploaded() {
    let fixture = Setup::new();
    // The usual answer of this server says neither "protected" nor "expires_at".
    let options = nbs_cloud::notboring::LinkOptions {
        password: Some("secret".into()),
        expires_in: None,
    };
    let request = fixture.request(b"picture");
    let result = fixture.cloud.upload_with(
        request,
        options.clone(),
        Progress::new(),
        CancelToken::new(),
    );
    assert!(
        matches!(result, Err(CloudError::Server { status: 201, .. })),
        "{result:?}"
    );
    assert_eq!(fixture.deletes(), 1);
    assert!(!fixture.calls().iter().any(|call| call.contains("/parts/")));
    assert!(!format!("{options:?}").contains("secret"));
}
