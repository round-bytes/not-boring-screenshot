mod support;

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::{Arc, Mutex};
use std::time::{Duration, Instant};

use nbs_cloud::drive::{DriveClient, KEY_FOLDER_ID, KEY_REFRESH_TOKEN};
use nbs_cloud::{
    CancelToken, CloudError, SecretStore, UploadProgress, UploadRequest, UploadResult,
};
use support::*;

const KIB: usize = 1024;
const CHUNK: u64 = 256 * 1024;
const SESSION: &str = "/session/s1";
const FILES: &str = "/drive/v3/files";
const START: &str = "/upload/drive/v3/files";
const PERMISSIONS: &str = "/drive/v3/files/F1/permissions";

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

/// How the usual folder is stored.
fn folder(id: &str) -> String {
    format!("{id}\nOpenshot")
}

/// Bytes that differ from place to place, so a misplaced chunk is noticed.
fn pattern(len: usize) -> Vec<u8> {
    (0..len).map(|i| (i % 251) as u8).collect()
}

struct Setup {
    server: MockServer,
    store: Arc<MemoryStore>,
    drive: DriveClient,
    dir: tempfile::TempDir,
}

impl Setup {
    /// A connected client whose server answers a whole successful upload.
    fn new() -> Self {
        let server = MockServer::start();
        server.reply("/token", 200, &token_ok(None, 3600));
        route_files(
            &server,
            Reply::json(200, r#"{"files":[]}"#),
            Reply::json(200, r#"{"id":"D1"}"#),
        );
        let location = format!("{}{SESSION}?upload_id=U1", server.base);
        server.route(START, move |_| {
            Reply::json(200, "{}").with_header("Location", &location)
        });
        server.reply(SESSION, 200, r#"{"id":"F1"}"#);
        server.reply(PERMISSIONS, 200, "{}");
        let store = MemoryStore::new();
        store
            .set(KEY_REFRESH_TOKEN.into(), google_sign_in("client-id", "r1"))
            .unwrap();
        let drive = DriveClient::new(server.config(), store.clone())
            .unwrap()
            .with_chunk_size(CHUNK)
            .with_backoff(Duration::ZERO);
        Self {
            server,
            store,
            drive,
            dir: tempfile::tempdir().unwrap(),
        }
    }

    fn request(&self, content: &[u8], mime: &str, make_public: bool) -> UploadRequest {
        let path = self.dir.path().join("capture.bin");
        std::fs::write(&path, content).unwrap();
        UploadRequest {
            path: path.to_string_lossy().into_owned(),
            name: "shot.png".into(),
            mime_type: mime.into(),
            make_public,
            folder: String::new(),
        }
    }

    fn upload(&self, request: UploadRequest) -> (Result<UploadResult, CloudError>, Arc<Progress>) {
        let progress = Progress::new();
        let result = self
            .drive
            .upload(request, progress.clone(), CancelToken::new());
        (result, progress)
    }

    /// Method and path of every request except token refreshes, in order.
    fn calls(&self) -> Vec<String> {
        self.server
            .log()
            .iter()
            .filter(|r| r.path != "/token")
            .map(|r| format!("{} {}", r.method, r.path))
            .collect()
    }

    /// The folder lookups: `GET` on the files path.
    fn lookups(&self) -> Vec<Recorded> {
        self.files_requests("GET")
    }

    /// The folder creates: `POST` on the files path.
    fn creates(&self) -> Vec<Recorded> {
        self.files_requests("POST")
    }

    fn files_requests(&self, method: &str) -> Vec<Recorded> {
        self.server
            .requests(FILES)
            .into_iter()
            .filter(|r| r.method == method)
            .collect()
    }

    fn puts(&self) -> Vec<Recorded> {
        self.server
            .requests(SESSION)
            .into_iter()
            .filter(|r| r.method == "PUT")
            .collect()
    }
}

/// Answers the folder lookup (`GET` on the files path) with `lookup` and a folder create
/// (`POST` on it) with `create`.
fn route_files(server: &MockServer, lookup: Reply, create: Reply) {
    server.route(FILES, move |r| {
        if r.method == "GET" {
            lookup.clone()
        } else {
            create.clone()
        }
    });
}

fn resume_at(last: u64) -> Reply {
    Reply::json(308, "").with_header("Range", &format!("bytes=0-{last}"))
}

fn is_status_query(request: &Recorded) -> bool {
    request
        .header("content-range")
        .is_some_and(|v| v.starts_with("bytes */"))
}

#[test]
fn uploads_small_file_into_new_folder_and_shares_it() {
    let s = Setup::new();
    let content = pattern(100 * KIB);
    let (result, progress) = s.upload(s.request(&content, "image/png", true));
    assert_eq!(
        result,
        Ok(UploadResult {
            remote_id: "F1".into(),
            link: "https://drive.google.com/file/d/F1/view".into(),
            is_public: true,
        })
    );
    assert_eq!(
        s.calls(),
        [
            format!("GET {FILES}"),
            format!("POST {FILES}"),
            format!("POST {START}"),
            format!("PUT {SESSION}"),
            format!("POST {PERMISSIONS}"),
        ]
    );
    assert_eq!(s.store.get(KEY_FOLDER_ID.into()), Some(folder("D1")));

    let folder: serde_json::Value = serde_json::from_str(&s.creates()[0].body).unwrap();
    assert_eq!(folder["name"], "Openshot");
    assert_eq!(folder["mimeType"], "application/vnd.google-apps.folder");

    let start = &s.server.requests(START)[0];
    assert_eq!(start.query, "uploadType=resumable");
    let metadata: serde_json::Value = serde_json::from_str(&start.body).unwrap();
    assert_eq!(metadata["name"], "shot.png");
    assert_eq!(metadata["parents"], serde_json::json!(["D1"]));
    assert_eq!(start.header("x-upload-content-type").unwrap(), "image/png");
    assert_eq!(
        start.header("x-upload-content-length").unwrap(),
        content.len().to_string()
    );
    assert_eq!(start.header("authorization").unwrap(), "Bearer a1");
    assert_eq!(
        start.header("content-type").unwrap(),
        "application/json; charset=UTF-8"
    );

    let put = &s.puts()[0];
    assert_eq!(
        put.header("content-range").unwrap(),
        format!("bytes 0-{}/{}", content.len() - 1, content.len())
    );
    assert_eq!(put.body_bytes, content);

    let permission: serde_json::Value =
        serde_json::from_str(&s.server.requests(PERMISSIONS)[0].body).unwrap();
    assert_eq!(
        permission,
        serde_json::json!({"role":"reader","type":"anyone"})
    );
    assert_eq!(
        progress.seen().last(),
        Some(&(100 * KIB as u64, 100 * KIB as u64))
    );
}

#[test]
fn every_request_names_the_app_and_its_version_only() {
    let s = Setup::new();
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
    assert!(result.is_ok(), "{result:?}");
    let log = s.server.log();
    // The token refresh, the lookup, the create, the session, the chunk and the permission.
    assert_eq!(log.len(), 6, "{:?}", s.calls());
    let expected = concat!("Openshot/", env!("CARGO_PKG_VERSION"));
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

/// Two uploads started together, right after a sign-in, look for the folder at the same time.
#[test]
fn two_uploads_at_once_make_one_folder() {
    let s = Setup::new();
    let lookups = Arc::new(AtomicUsize::new(0));
    let seen = lookups.clone();
    s.server.route(FILES, move |r| {
        if r.method != "GET" {
            return Reply::json(200, r#"{"id":"D1"}"#);
        }
        // Hold the answer until a second lookup arrives, or long enough for one to.
        seen.fetch_add(1, Ordering::SeqCst);
        let deadline = Instant::now() + Duration::from_millis(500);
        while seen.load(Ordering::SeqCst) < 2 && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(5));
        }
        Reply::json(200, r#"{"files":[]}"#)
    });
    s.server
        .reply("/drive/v3/files/D1", 200, r#"{"id":"D1","trashed":false}"#);
    let first = s.request(&pattern(1000), "image/png", false);
    let second = first.clone();
    let results = std::thread::scope(|scope| {
        let a = scope.spawn(|| s.drive.upload(first, Progress::new(), CancelToken::new()));
        let b = scope.spawn(|| s.drive.upload(second, Progress::new(), CancelToken::new()));
        [a.join().unwrap(), b.join().unwrap()]
    });
    for result in &results {
        assert!(result.is_ok(), "{result:?}");
    }
    assert_eq!(s.creates().len(), 1, "{:?}", s.calls());
    // The second upload waited for the first and took the folder it stored.
    assert_eq!(lookups.load(Ordering::SeqCst), 1, "{:?}", s.calls());
    assert_eq!(s.server.requests("/drive/v3/files/D1").len(), 1);
    let starts = s.server.requests(START);
    assert_eq!(starts.len(), 2);
    for start in starts {
        let metadata: serde_json::Value = serde_json::from_str(&start.body).unwrap();
        assert_eq!(metadata["parents"], serde_json::json!(["D1"]));
    }
}

#[test]
fn an_upload_cancelled_while_another_finds_the_folder_ends_cancelled_without_a_request() {
    let s = Setup::new();
    let lookups = Arc::new(AtomicUsize::new(0));
    let cancel = CancelToken::new();
    let (seen, waiting) = (lookups.clone(), cancel.clone());
    s.server.route(FILES, move |r| {
        if r.method != "GET" {
            return Reply::json(200, r#"{"id":"D1"}"#);
        }
        // Hold the first upload's lookup until the second upload has been cancelled.
        seen.fetch_add(1, Ordering::SeqCst);
        let deadline = Instant::now() + Duration::from_secs(5);
        while !waiting.is_cancelled() && Instant::now() < deadline {
            std::thread::sleep(Duration::from_millis(5));
        }
        Reply::json(200, r#"{"files":[]}"#)
    });
    s.server
        .reply("/drive/v3/files/D1", 200, r#"{"id":"D1","trashed":false}"#);
    let first = s.request(&pattern(1000), "image/png", false);
    let second = first.clone();
    let (a, b) = std::thread::scope(|scope| {
        let a = scope.spawn(|| s.drive.upload(first, Progress::new(), CancelToken::new()));
        while lookups.load(Ordering::SeqCst) == 0 {
            std::thread::sleep(Duration::from_millis(5));
        }
        let raise = cancel.clone();
        let b = scope.spawn(|| s.drive.upload(second, Progress::new(), raise));
        std::thread::sleep(Duration::from_millis(100));
        cancel.cancel();
        (a.join().unwrap(), b.join().unwrap())
    });
    assert!(a.is_ok(), "{a:?}");
    assert_eq!(b, Err(CloudError::Cancelled));
    assert_eq!(lookups.load(Ordering::SeqCst), 1, "{:?}", s.calls());
    assert!(s.server.requests("/drive/v3/files/D1").is_empty());
    assert_eq!(s.creates().len(), 1);
    assert_eq!(s.server.requests(START).len(), 1);
}

#[test]
fn the_mime_type_of_a_recording_is_passed_through() {
    let s = Setup::new();
    let (result, _) = s.upload(s.request(&pattern(1000), "video/mp4", true));
    assert!(result.is_ok());
    let start = &s.server.requests(START)[0];
    assert_eq!(start.header("x-upload-content-type").unwrap(), "video/mp4");
}

#[test]
fn reuses_stored_folder() {
    let s = Setup::new();
    s.store.set(KEY_FOLDER_ID.into(), folder("D9")).unwrap();
    s.server
        .reply("/drive/v3/files/D9", 200, r#"{"id":"D9","trashed":false}"#);
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok());
    assert!(s.server.requests(FILES).is_empty());
    let check = &s.server.requests("/drive/v3/files/D9")[0];
    assert_eq!(check.method, "GET");
    assert_eq!(check.query, "fields=id,trashed");
    let metadata: serde_json::Value =
        serde_json::from_str(&s.server.requests(START)[0].body).unwrap();
    assert_eq!(metadata["parents"], serde_json::json!(["D9"]));
}

#[test]
fn a_folder_of_ones_own_is_made_once_and_the_usual_one_left_alone() {
    let s = Setup::new();
    // As an earlier version stored it, without the name.
    for stored in [folder("D9"), "D9".into()] {
        s.store.set(KEY_FOLDER_ID.into(), stored).unwrap();
        s.server
            .reply("/drive/v3/files/D1", 200, r#"{"id":"D1","trashed":false}"#);
        let mut request = s.request(&pattern(1000), "image/png", false);
        request.folder = " Ana's clips ".into();
        for _ in 0..2 {
            let (result, _) = s.upload(request.clone());
            assert!(result.is_ok(), "{result:?}");
        }
        assert!(s.server.requests("/drive/v3/files/D9").is_empty());
        assert_eq!(
            s.store.get(KEY_FOLDER_ID.into()),
            Some("D1\nAna's clips".into())
        );
    }
    let q = parse_pairs(&s.lookups()[0].query).remove(0).1;
    assert!(q.starts_with("name = 'Ana\\'s clips' and "), "{q}");
    assert_eq!(s.creates().len(), 2);
    let made: serde_json::Value = serde_json::from_str(&s.creates()[0].body).unwrap();
    assert_eq!(made["name"], "Ana's clips");
}

#[test]
fn recreates_trashed_or_missing_folder() {
    for (status, body) in [(404, "{}"), (200, r#"{"id":"D9","trashed":true}"#)] {
        let s = Setup::new();
        s.store.set(KEY_FOLDER_ID.into(), folder("D9")).unwrap();
        s.server.reply("/drive/v3/files/D9", status, body);
        let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
        assert!(result.is_ok(), "{status}: {result:?}");
        assert_eq!(s.lookups().len(), 1);
        assert_eq!(s.creates().len(), 1);
        assert_eq!(s.store.get(KEY_FOLDER_ID.into()), Some(folder("D1")));
        let metadata: serde_json::Value =
            serde_json::from_str(&s.server.requests(START)[0].body).unwrap();
        assert_eq!(metadata["parents"], serde_json::json!(["D1"]));
    }
}

/// The lookup's query, written out by hand.
const FOLDER_QUERY: &str = "name = 'Openshot' and \
mimeType = 'application/vnd.google-apps.folder' and trashed = false";

#[test]
fn the_lookup_asks_drive_for_a_folder_of_ours_exactly() {
    let s = Setup::new();
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    let lookup = &s.lookups()[0];
    assert_eq!(
        parse_pairs(&lookup.query),
        [
            ("q".to_string(), FOLDER_QUERY.to_string()),
            ("spaces".to_string(), "drive".to_string()),
            ("orderBy".to_string(), "createdTime".to_string()),
            ("pageSize".to_string(), "1".to_string()),
            ("fields".to_string(), "files(id)".to_string()),
        ]
    );
    assert_eq!(lookup.header("authorization").unwrap(), "Bearer a1");
    assert!(lookup.body.is_empty());
}

#[test]
fn an_existing_folder_is_found_reused_and_stored_without_a_create() {
    let s = Setup::new();
    route_files(
        &s.server,
        Reply::json(200, r#"{"files":[{"id":"D7"}]}"#),
        Reply::json(200, r#"{"id":"D1"}"#),
    );
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(
        s.calls(),
        [
            format!("GET {FILES}"),
            format!("POST {START}"),
            format!("PUT {SESSION}"),
        ]
    );
    assert!(s.creates().is_empty());
    assert_eq!(s.store.get(KEY_FOLDER_ID.into()), Some(folder("D7")));
    let metadata: serde_json::Value =
        serde_json::from_str(&s.server.requests(START)[0].body).unwrap();
    assert_eq!(metadata["parents"], serde_json::json!(["D7"]));
}

#[test]
fn with_no_folder_found_one_is_created() {
    let s = Setup::new();
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(
        s.calls()[..2],
        [format!("GET {FILES}"), format!("POST {FILES}")]
    );
    assert_eq!(s.store.get(KEY_FOLDER_ID.into()), Some(folder("D1")));
}

#[test]
fn a_stored_folder_that_is_gone_is_looked_up_and_the_found_one_reused() {
    let s = Setup::new();
    s.store.set(KEY_FOLDER_ID.into(), folder("D9")).unwrap();
    s.server.reply("/drive/v3/files/D9", 404, "{}");
    route_files(
        &s.server,
        Reply::json(200, r#"{"files":[{"id":"D7"}]}"#),
        Reply::json(200, r#"{"id":"D1"}"#),
    );
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(
        s.calls(),
        [
            "GET /drive/v3/files/D9".to_string(),
            format!("GET {FILES}"),
            format!("POST {START}"),
            format!("PUT {SESSION}"),
        ]
    );
    assert_eq!(s.store.get(KEY_FOLDER_ID.into()), Some(folder("D7")));
}

#[test]
fn a_trashed_stored_folder_is_looked_up_then_a_folder_is_created() {
    let s = Setup::new();
    s.store.set(KEY_FOLDER_ID.into(), folder("D9")).unwrap();
    s.server
        .reply("/drive/v3/files/D9", 200, r#"{"id":"D9","trashed":true}"#);
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(
        s.calls()[..3],
        [
            "GET /drive/v3/files/D9".to_string(),
            format!("GET {FILES}"),
            format!("POST {FILES}"),
        ]
    );
    // The lookup leaves trashed folders out, so the trashed one is never found again.
    let q = parse_pairs(&s.lookups()[0].query).remove(0).1;
    assert!(q.ends_with(" and trashed = false"), "{q}");
    assert_eq!(s.store.get(KEY_FOLDER_ID.into()), Some(folder("D1")));
}

#[test]
fn a_failed_lookup_fails_the_upload_and_creates_nothing() {
    let forbidden = r#"{"error":{"code":403,"errors":[{"reason":"insufficientPermissions"}]}}"#;
    for (status, body) in [(403, forbidden), (503, "{}")] {
        let s = Setup::new();
        route_files(
            &s.server,
            Reply::json(status, body),
            Reply::json(200, r#"{"id":"D1"}"#),
        );
        let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
        assert!(
            matches!(result, Err(CloudError::Server { status: got, .. }) if got == status),
            "{status}: {result:?}"
        );
        // Like the other folder requests, the lookup is not retried by itself.
        assert_eq!(s.calls(), [format!("GET {FILES}")], "{status}");
        assert_eq!(s.store.get(KEY_FOLDER_ID.into()), None);
    }
}

#[test]
fn a_lookup_answer_without_a_list_finds_none_and_one_that_is_not_json_creates_nothing() {
    // An empty list may be left out of the answer altogether.
    let s = Setup::new();
    route_files(
        &s.server,
        Reply::json(200, "{}"),
        Reply::json(200, r#"{"id":"D1"}"#),
    );
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(
        s.calls()[..2],
        [format!("GET {FILES}"), format!("POST {FILES}")]
    );

    let s = Setup::new();
    route_files(
        &s.server,
        Reply::json(200, "<html>"),
        Reply::json(200, r#"{"id":"D1"}"#),
    );
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(
        matches!(result, Err(CloudError::Server { status: 200, .. })),
        "{result:?}"
    );
    assert_eq!(s.calls(), [format!("GET {FILES}")]);
}

#[test]
fn a_cancel_during_a_folder_request_stops_before_the_next_one() {
    // Raised while the stored folder is checked: no lookup follows.
    let s = Setup::new();
    let cancel = CancelToken::new();
    s.store.set(KEY_FOLDER_ID.into(), folder("D9")).unwrap();
    let raise = cancel.clone();
    s.server.route("/drive/v3/files/D9", move |_| {
        raise.cancel();
        Reply::json(404, "{}")
    });
    let result = s.drive.upload(
        s.request(&pattern(1000), "image/png", false),
        Progress::new(),
        cancel,
    );
    assert_eq!(result, Err(CloudError::Cancelled));
    assert_eq!(s.calls(), ["GET /drive/v3/files/D9".to_string()]);

    // Raised while the lookup runs: no folder is created.
    let s = Setup::new();
    let cancel = CancelToken::new();
    let raise = cancel.clone();
    s.server.route(FILES, move |r| {
        if r.method == "GET" {
            raise.cancel();
            Reply::json(200, r#"{"files":[]}"#)
        } else {
            Reply::json(200, r#"{"id":"D1"}"#)
        }
    });
    let result = s.drive.upload(
        s.request(&pattern(1000), "image/png", false),
        Progress::new(),
        cancel,
    );
    assert_eq!(result, Err(CloudError::Cancelled));
    assert_eq!(s.calls(), [format!("GET {FILES}")]);
    assert_eq!(s.store.get(KEY_FOLDER_ID.into()), None);
}

#[test]
fn sends_large_file_in_chunks_with_correct_ranges_and_reports_progress() {
    let s = Setup::new();
    s.server.route_sequence(
        SESSION,
        vec![
            resume_at(262143),
            resume_at(524287),
            Reply::json(200, r#"{"id":"F1"}"#),
        ],
    );
    let content = pattern(600 * KIB);
    let (result, progress) = s.upload(s.request(&content, "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    let puts = s.puts();
    let ranges: Vec<String> = puts
        .iter()
        .map(|p| p.header("content-range").unwrap())
        .collect();
    assert_eq!(
        ranges,
        [
            "bytes 0-262143/614400",
            "bytes 262144-524287/614400",
            "bytes 524288-614399/614400"
        ]
    );
    let sent: Vec<u8> = puts.iter().flat_map(|p| p.body_bytes.clone()).collect();
    assert_eq!(sent, content);

    let seen = progress.seen();
    assert_eq!(seen.last(), Some(&(614400, 614400)));
    assert!(seen.iter().all(|&(_, total)| total == 614400));
    assert!(seen.windows(2).all(|w| w[0].0 <= w[1].0), "{seen:?}");
    assert_eq!(seen.iter().filter(|&&(sent, _)| sent == 614400).count(), 1);
    assert!(seen.len() <= 20, "{} reports: {seen:?}", seen.len());
    assert!(
        seen.iter()
            .any(|&(sent, _)| (262144..614400).contains(&sent))
    );
}

#[test]
fn resumes_from_server_offset_after_a_failed_chunk() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            return resume_at(399999);
        }
        match puts.fetch_add(1, Ordering::SeqCst) {
            0 => resume_at(262143),
            1 => Reply::json(503, "{}"),
            _ => Reply::json(200, r#"{"id":"F1"}"#),
        }
    });
    let content = pattern(600 * KIB);
    let (result, progress) = s.upload(s.request(&content, "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    let ranges: Vec<String> = s
        .server
        .requests(SESSION)
        .iter()
        .map(|r| r.header("content-range").unwrap())
        .collect();
    assert_eq!(
        ranges,
        [
            "bytes 0-262143/614400",
            "bytes 262144-524287/614400",
            "bytes */614400",
            "bytes 400000-614399/614400"
        ]
    );
    let last = s.puts().pop().unwrap();
    assert_eq!(last.body_bytes, content[400000..]);
    assert_eq!(s.server.requests(START).len(), 1);
    let seen = progress.seen();
    assert!(seen.windows(2).all(|w| w[0].0 <= w[1].0), "{seen:?}");
    assert_eq!(seen.last(), Some(&(614400, 614400)));
}

#[test]
fn a_status_query_without_a_range_resumes_from_zero() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            return Reply::json(308, "");
        }
        match puts.fetch_add(1, Ordering::SeqCst) {
            0 => Reply::json(503, "{}"),
            _ => Reply::json(200, r#"{"id":"F1"}"#),
        }
    });
    let content = pattern(100 * KIB);
    let (result, _) = s.upload(s.request(&content, "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    let puts = s.puts();
    // Chunk, status query and the chunk again: the query is a PUT as well.
    assert_eq!(puts.len(), 3);
    let starts: Vec<String> = puts
        .iter()
        .map(|p| p.header("content-range").unwrap())
        .collect();
    assert_eq!(
        starts,
        [
            "bytes 0-102399/102400",
            "bytes */102400",
            "bytes 0-102399/102400"
        ]
    );
}

#[test]
fn a_status_query_that_finds_the_file_complete_does_not_send_again() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            return Reply::json(200, r#"{"id":"F1"}"#);
        }
        puts.fetch_add(1, Ordering::SeqCst);
        Reply::json(503, "{}")
    });
    let (result, progress) = s.upload(s.request(&pattern(100 * KIB), "image/png", false));
    assert_eq!(result.unwrap().remote_id, "F1");
    let ranges: Vec<String> = s
        .server
        .requests(SESSION)
        .iter()
        .map(|r| r.header("content-range").unwrap())
        .collect();
    assert_eq!(ranges, ["bytes 0-102399/102400", "bytes */102400"]);
    assert_eq!(progress.seen().last(), Some(&(102400, 102400)));
}

#[test]
fn a_vanished_session_is_not_restarted() {
    let s = Setup::new();
    s.server.route(SESSION, |request| {
        if is_status_query(request) {
            Reply::json(404, "{}")
        } else {
            Reply::json(503, "{}")
        }
    });
    let (result, _) = s.upload(s.request(&pattern(100 * KIB), "image/png", false));
    assert!(
        matches!(result, Err(CloudError::Server { status: 404, .. })),
        "{result:?}"
    );
    assert_eq!(s.server.requests(START).len(), 1);
}

#[test]
fn gives_up_after_three_failed_attempts() {
    let s = Setup::new();
    s.server.route(SESSION, |request| {
        if is_status_query(request) {
            return resume_at(262143);
        }
        if request
            .header("content-range")
            .unwrap()
            .starts_with("bytes 0-")
        {
            resume_at(262143)
        } else {
            Reply::json(503, "{}")
        }
    });
    let (result, _) = s.upload(s.request(&pattern(300_000), "image/png", false));
    assert!(
        matches!(result, Err(CloudError::Server { status: 503, .. })),
        "{result:?}"
    );
    let second_chunk = s
        .puts()
        .iter()
        .filter(|p| {
            p.header("content-range")
                .unwrap()
                .starts_with("bytes 262144-")
        })
        .count();
    assert_eq!(second_chunk, 3);
}

#[test]
fn a_dropped_connection_is_resumed() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            return Reply::json(308, "");
        }
        match puts.fetch_add(1, Ordering::SeqCst) {
            0 => Reply::dropped(),
            _ => Reply::json(200, r#"{"id":"F1"}"#),
        }
    });
    let (result, _) = s.upload(s.request(&pattern(50 * KIB), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(s.server.requests(START).len(), 1);
}

#[test]
fn too_many_requests_is_retried() {
    let s = Setup::new();
    s.server.route_sequence(
        SESSION,
        vec![
            Reply::json(429, "{}"),
            Reply::json(308, ""),
            Reply::json(200, r#"{"id":"F1"}"#),
        ],
    );
    let (result, _) = s.upload(s.request(&pattern(50 * KIB), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
}

#[test]
fn sharing_forbidden_still_succeeds_privately() {
    let s = Setup::new();
    s.server
        .reply(PERMISSIONS, 403, r#"{"error":{"message":"no"}}"#);
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
    assert_eq!(
        result,
        Ok(UploadResult {
            remote_id: "F1".into(),
            link: "https://drive.google.com/file/d/F1/view".into(),
            is_public: false,
        })
    );
}

#[test]
fn make_public_false_sends_no_permission_request() {
    let s = Setup::new();
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(!result.unwrap().is_public);
    assert!(s.server.requests(PERMISSIONS).is_empty());
}

#[test]
fn quota_exceeded_is_reported() {
    let quota = r#"{"error":{"code":403,"errors":[{"reason":"storageQuotaExceeded"}]}}"#;
    let s = Setup::new();
    s.server.reply(START, 403, quota);
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert_eq!(result, Err(CloudError::QuotaExceeded));

    let s = Setup::new();
    s.server.reply(SESSION, 403, quota);
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert_eq!(result, Err(CloudError::QuotaExceeded));
    assert_eq!(s.puts().len(), 1);
}

#[test]
fn cancel_before_second_chunk_stops_and_deletes_session() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if request.method == "DELETE" {
            return Reply::json(499, "");
        }
        puts.fetch_add(1, Ordering::SeqCst);
        hook.cancel();
        resume_at(262143)
    });
    let request = s.request(&pattern(600 * KIB), "image/png", true);
    let result = s.drive.upload(request, Progress::new(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    assert_eq!(s.puts().len(), 1);
    let deletes: Vec<_> = s
        .server
        .requests(SESSION)
        .into_iter()
        .filter(|r| r.method == "DELETE")
        .collect();
    assert_eq!(deletes.len(), 1);
    assert!(s.server.requests(PERMISSIONS).is_empty());
}

#[test]
fn cancel_during_a_chunk_stops_the_upload() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    let progress = Progress::with_hook(move |sent, _| {
        if sent > 0 {
            hook.cancel();
        }
    });
    s.server.route(SESSION, |request| {
        if request.method == "DELETE" {
            Reply::json(499, "")
        } else {
            Reply::json(200, r#"{"id":"F1"}"#)
        }
    });
    let request = s.request(&pattern(200 * KIB), "image/png", true);
    let result = s.drive.upload(request, progress.clone(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    // The chunk never arrived whole, so the server created nothing.
    assert!(s.puts().is_empty());
    let deletes = s
        .server
        .requests(SESSION)
        .into_iter()
        .filter(|r| r.method == "DELETE")
        .count();
    assert_eq!(deletes, 1);
    assert!(s.server.requests(PERMISSIONS).is_empty());
    assert!(progress.seen().iter().all(|&(sent, total)| sent < total));
}

#[test]
fn progress_moves_within_a_single_chunk() {
    let s = Setup::new();
    let total = 200 * KIB as u64;
    let (result, progress) = s.upload(s.request(&pattern(200 * KIB), "image/png", false));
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
fn expired_access_token_is_refreshed_once_and_the_call_retried() {
    let s = Setup::new();
    s.server.route_sequence(
        "/token",
        vec![
            Reply::json(200, r#"{"access_token":"old","expires_in":3600}"#),
            Reply::json(200, r#"{"access_token":"new","expires_in":3600}"#),
        ],
    );
    // The lookup is the first request of the upload: its 401 is answered with a fresh token.
    let lookups = AtomicUsize::new(0);
    s.server.route(FILES, move |r| match r.method.as_str() {
        "GET" if lookups.fetch_add(1, Ordering::SeqCst) == 0 => Reply::json(401, "{}"),
        "GET" => Reply::json(200, r#"{"files":[]}"#),
        _ => Reply::json(200, r#"{"id":"D1"}"#),
    });
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(s.server.requests("/token").len(), 2);
    let lookups = s.lookups();
    assert_eq!(lookups.len(), 2);
    assert_eq!(lookups[0].header("authorization").unwrap(), "Bearer old");
    assert_eq!(lookups[1].header("authorization").unwrap(), "Bearer new");
    let creates = s.creates();
    assert_eq!(creates.len(), 1);
    assert_eq!(creates[0].header("authorization").unwrap(), "Bearer new");
    assert_eq!(
        s.server.requests(START)[0].header("authorization").unwrap(),
        "Bearer new"
    );
}

#[test]
fn a_second_401_is_an_error_not_a_loop() {
    let s = Setup::new();
    s.server.reply(FILES, 401, "{}");
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(
        matches!(result, Err(CloudError::Server { status: 401, .. })),
        "{result:?}"
    );
    assert_eq!(s.lookups().len(), 2);
    assert!(s.creates().is_empty());
}

#[test]
fn not_connected_fails_without_any_request() {
    let s = Setup::new();
    s.store.delete(KEY_REFRESH_TOKEN.into()).unwrap();
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
    assert_eq!(result, Err(CloudError::NotConnected));
    assert!(s.server.log().is_empty());
}

#[test]
fn a_sign_in_for_another_client_or_in_the_old_form_uploads_nothing() {
    for value in [google_sign_in("other-client-id", "r9"), "r1".to_string()] {
        let s = Setup::new();
        s.store
            .set(KEY_REFRESH_TOKEN.into(), value.clone())
            .unwrap();
        s.store.set(KEY_FOLDER_ID.into(), folder("D1")).unwrap();
        let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
        assert_eq!(result, Err(CloudError::NotConnected), "{value}");
        assert!(s.server.log().is_empty(), "{value}");
    }
}

#[test]
fn empty_file_is_an_io_error() {
    let s = Setup::new();
    let (result, _) = s.upload(s.request(&[], "image/png", true));
    assert!(matches!(result, Err(CloudError::Io(_))), "{result:?}");
    assert!(s.server.log().is_empty());
}

#[test]
fn missing_file_is_an_io_error() {
    let s = Setup::new();
    let mut request = s.request(&pattern(10), "image/png", true);
    request.path = s.dir.path().join("gone.png").to_string_lossy().into_owned();
    let (result, _) = s.upload(request);
    assert!(matches!(result, Err(CloudError::Io(_))), "{result:?}");
    assert!(s.server.log().is_empty());
}

#[test]
fn a_chunk_that_is_never_answered_does_not_hang() {
    // Never answered: every attempt times out and the upload fails.
    let s = Setup::new();
    s.server.route(SESSION, |request| {
        if !is_status_query(request) {
            std::thread::sleep(Duration::from_secs(4));
        }
        Reply::json(308, "")
    });
    let drive = DriveClient::new(s.server.config(), s.store.clone())
        .unwrap()
        .with_backoff(Duration::ZERO)
        .with_chunk_timeout(Duration::from_millis(300));
    let started = Instant::now();
    let request = s.request(&pattern(50 * KIB), "image/png", false);
    let result = drive.upload(request, Progress::new(), CancelToken::new());
    assert!(matches!(result, Err(CloudError::Network(_))), "{result:?}");
    assert!(started.elapsed() < Duration::from_secs(3));
    assert_eq!(s.puts().len(), 3 + 2 /* two status queries */);

    // Answered on the second try: the upload resumes and finishes.
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            return Reply::json(308, "");
        }
        if puts.fetch_add(1, Ordering::SeqCst) == 0 {
            std::thread::sleep(Duration::from_secs(4));
        }
        Reply::json(200, r#"{"id":"F1"}"#)
    });
    let drive = DriveClient::new(s.server.config(), s.store.clone())
        .unwrap()
        .with_backoff(Duration::ZERO)
        .with_chunk_timeout(Duration::from_millis(300));
    let started = Instant::now();
    let request = s.request(&pattern(50 * KIB), "image/png", false);
    let result = drive.upload(request, Progress::new(), CancelToken::new());
    assert_eq!(result.unwrap().remote_id, "F1");
    assert!(started.elapsed() < Duration::from_secs(3));
}

#[test]
fn a_session_address_on_another_host_is_refused() {
    let s = Setup::new();
    s.server.route(START, |_| {
        Reply::json(200, "{}").with_header(
            "Location",
            "http://elsewhere.invalid/session/s1?upload_id=SECRET-ID",
        )
    });
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    let Err(CloudError::Server { message, .. }) = &result else {
        panic!("{result:?}");
    };
    assert!(!message.contains("elsewhere") && !message.contains("SECRET-ID"));
    assert!(s.puts().is_empty());

    // A missing Location is refused the same way.
    let s = Setup::new();
    s.server.reply(START, 200, "{}");
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", false));
    assert!(
        matches!(result, Err(CloudError::Server { .. })),
        "{result:?}"
    );
}

#[test]
fn the_name_goes_into_the_metadata_only() {
    let s = Setup::new();
    let mut request = s.request(&pattern(1000), "image/png", false);
    request.name = "a \"quoted\" \\ name/with é.png".into();
    let (result, _) = s.upload(request);
    assert!(result.is_ok());
    let metadata: serde_json::Value =
        serde_json::from_str(&s.server.requests(START)[0].body).unwrap();
    assert_eq!(metadata["name"], "a \"quoted\" \\ name/with é.png");
    let start = &s.server.requests(START)[0];
    assert_eq!(
        format!("{}?{}", start.path, start.query),
        format!("{START}?uploadType=resumable")
    );
}

#[test]
fn upload_errors_never_contain_secrets() {
    let secrets = ["tok-secret-123", "UPLOAD-SECRET", "FILE-CONTENT-MARKER"];
    let body = format!(
        r#"{{"access_token":"{}","session":"{}","echo":"{}"}}"#,
        secrets[0], secrets[1], secrets[2]
    );

    // The server answers with an error that quotes everything.
    let s = Setup::new();
    s.server.reply(
        "/token",
        200,
        r#"{"access_token":"tok-secret-123","expires_in":3600}"#,
    );
    let location = format!("{}{SESSION}?upload_id=UPLOAD-SECRET", s.server.base);
    s.server.route(START, move |_| {
        Reply::json(200, "{}").with_header("Location", &location)
    });
    s.server.reply(SESSION, 500, &body);
    let (result, _) = s.upload(s.request(b"FILE-CONTENT-MARKER and more", "image/png", false));
    let shown = format!("{:?}", result.unwrap_err());
    assert!(shown.contains("500"), "{shown}");
    for secret in secrets {
        assert!(!shown.contains(secret), "{shown}");
    }

    // The session address stops answering: every connection to it is dropped.
    let s = Setup::new();
    s.server.reply(
        "/token",
        200,
        r#"{"access_token":"tok-secret-123","expires_in":3600}"#,
    );
    let location = format!("{}{SESSION}?upload_id=UPLOAD-SECRET", s.server.base);
    s.server.route(START, move |_| {
        Reply::json(200, "{}").with_header("Location", &location)
    });
    s.server.route(SESSION, |_| Reply::dropped());
    let (result, _) = s.upload(s.request(b"FILE-CONTENT-MARKER and more", "image/png", false));
    let shown = format!("{:?}", result.unwrap_err());
    assert!(shown.contains("Network"), "{shown}");
    assert!(!s.server.requests(SESSION).is_empty());
    for secret in secrets.iter().chain(&["upload_id", "/session"]) {
        assert!(!shown.contains(secret), "{shown}");
    }
}

#[test]
fn a_cancel_after_the_last_byte_shares_nothing_and_removes_the_file() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    s.server.route(SESSION, move |_| {
        hook.cancel();
        Reply::json(200, r#"{"id":"F1"}"#)
    });
    s.server.reply("/drive/v3/files/F1", 204, "");
    let request = s.request(&pattern(100 * KIB), "image/png", true);
    let result = s.drive.upload(request, Progress::new(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    assert!(s.server.requests(PERMISSIONS).is_empty());
    let deletes = s.server.requests("/drive/v3/files/F1");
    assert_eq!(deletes.len(), 1);
    assert_eq!(deletes[0].method, "DELETE");
}

#[test]
fn an_expired_token_on_a_chunk_is_refreshed_and_the_same_range_sent_again() {
    let s = Setup::new();
    s.server.route_sequence(
        "/token",
        vec![
            Reply::json(200, r#"{"access_token":"old","expires_in":3600}"#),
            Reply::json(200, r#"{"access_token":"new","expires_in":3600}"#),
        ],
    );
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        match puts.fetch_add(1, Ordering::SeqCst) {
            0 => resume_at(262143),
            1 => Reply::json(401, "{}"),
            2 => {
                assert_eq!(request.header("authorization").unwrap(), "Bearer new");
                resume_at(524287)
            }
            _ => Reply::json(200, r#"{"id":"F1"}"#),
        }
    });
    let content = pattern(600 * KIB);
    let (result, _) = s.upload(s.request(&content, "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    assert_eq!(s.server.requests("/token").len(), 2);
    let puts = s.puts();
    let ranges: Vec<String> = puts
        .iter()
        .map(|p| p.header("content-range").unwrap())
        .collect();
    assert_eq!(
        ranges,
        [
            "bytes 0-262143/614400",
            "bytes 262144-524287/614400",
            "bytes 262144-524287/614400",
            "bytes 524288-614399/614400"
        ]
    );
    // The refused request is not part of the file; the three accepted ones are, in full.
    let accepted: Vec<u8> = [0, 2, 3]
        .iter()
        .flat_map(|&i| puts[i].body_bytes.clone())
        .collect();
    assert_eq!(accepted, content);
}

#[test]
fn a_cancel_while_sharing_fails_removes_the_file_and_stops_retrying() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    s.server.route(PERMISSIONS, move |_| {
        hook.cancel();
        Reply::json(503, "{}")
    });
    s.server.reply("/drive/v3/files/F1", 204, "");
    let request = s.request(&pattern(100 * KIB), "image/png", true);
    let result = s.drive.upload(request, Progress::new(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    assert_eq!(s.server.requests(PERMISSIONS).len(), 1);
    let deletes = s.server.requests("/drive/v3/files/F1");
    assert_eq!(deletes.len(), 1);
    assert_eq!(deletes[0].method, "DELETE");
}

#[test]
fn a_cancel_while_the_permission_is_granted_removes_the_file() {
    let s = Setup::new();
    let cancel = CancelToken::new();
    let hook = cancel.clone();
    s.server.route(PERMISSIONS, move |_| {
        hook.cancel();
        Reply::json(200, "{}")
    });
    s.server.reply("/drive/v3/files/F1", 204, "");
    let progress = Progress::new();
    let request = s.request(&pattern(100 * KIB), "image/png", true);
    let result = s.drive.upload(request, progress.clone(), cancel);
    assert_eq!(result, Err(CloudError::Cancelled));
    let deletes = s.server.requests("/drive/v3/files/F1");
    assert_eq!(deletes.len(), 1);
    assert_eq!(deletes[0].method, "DELETE");
    let total = 100 * KIB as u64;
    assert!(!progress.seen().contains(&(total, total)));
}

#[test]
fn sharing_is_retried_when_the_failure_is_transient() {
    let s = Setup::new();
    s.server.route_sequence(
        PERMISSIONS,
        vec![Reply::json(503, "{}"), Reply::json(200, "{}")],
    );
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
    assert!(result.unwrap().is_public);
    assert_eq!(s.server.requests(PERMISSIONS).len(), 2);

    let s = Setup::new();
    s.server.reply(PERMISSIONS, 503, "{}");
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
    assert!(!result.unwrap().is_public);
    assert_eq!(s.server.requests(PERMISSIONS).len(), 3);

    // A refusal is final at once.
    let s = Setup::new();
    s.server.reply(PERMISSIONS, 403, "{}");
    let (result, _) = s.upload(s.request(&pattern(1000), "image/png", true));
    assert!(!result.unwrap().is_public);
    assert_eq!(s.server.requests(PERMISSIONS).len(), 1);
}

#[test]
fn a_403_for_too_many_requests_is_retried() {
    for reason in ["rateLimitExceeded", "userRateLimitExceeded"] {
        let s = Setup::new();
        let body = format!(r#"{{"error":{{"errors":[{{"reason":"{reason}"}}]}}}}"#);
        s.server.route_sequence(
            SESSION,
            vec![
                Reply::json(403, &body),
                Reply::json(308, ""),
                Reply::json(200, r#"{"id":"F1"}"#),
            ],
        );
        let (result, _) = s.upload(s.request(&pattern(50 * KIB), "image/png", false));
        assert!(result.is_ok(), "{reason}: {result:?}");
    }
}

#[test]
fn failures_are_forgiven_while_the_server_keeps_gaining_bytes() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    let queries = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            let n = queries.fetch_add(1, Ordering::SeqCst) as u64;
            return resume_at(99_999 + n * 100_000);
        }
        if puts.fetch_add(1, Ordering::SeqCst) < 4 {
            Reply::json(503, "{}")
        } else {
            Reply::json(200, r#"{"id":"F1"}"#)
        }
    });
    let (result, progress) = s.upload(s.request(&pattern(600 * KIB), "image/png", false));
    assert!(result.is_ok(), "{result:?}");
    let seen = progress.seen();
    assert!(seen.windows(2).all(|w| w[0].0 <= w[1].0), "{seen:?}");
}

#[test]
fn chunks_that_time_out_but_gain_bytes_do_not_fail_the_upload() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    let queries = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            let n = queries.fetch_add(1, Ordering::SeqCst) as u64;
            return resume_at(99_999 + n * 100_000);
        }
        if puts.fetch_add(1, Ordering::SeqCst) < 4 {
            std::thread::sleep(Duration::from_secs(2));
        }
        Reply::json(200, r#"{"id":"F1"}"#)
    });
    let drive = DriveClient::new(s.server.config(), s.store.clone())
        .unwrap()
        .with_chunk_size(CHUNK)
        .with_backoff(Duration::ZERO)
        .with_chunk_timeout(Duration::from_millis(200));
    let request = s.request(&pattern(600 * KIB), "image/png", false);
    let result = drive.upload(request, Progress::new(), CancelToken::new());
    assert!(result.is_ok(), "{result:?}");
}

#[test]
fn a_server_that_goes_back_and_forth_still_runs_out_of_attempts() {
    let s = Setup::new();
    let puts = AtomicUsize::new(0);
    s.server.route(SESSION, move |request| {
        if is_status_query(request) {
            return resume_at(99_999);
        }
        // Acknowledges the chunk once, then fails; the status query reports less than the ack.
        if puts.fetch_add(1, Ordering::SeqCst) == 0 {
            resume_at(199_999)
        } else {
            Reply::json(503, "{}")
        }
    });
    let (result, _) = s.upload(s.request(&pattern(600 * KIB), "image/png", false));
    assert!(
        matches!(result, Err(CloudError::Server { status: 503, .. })),
        "{result:?}"
    );
}

#[test]
fn a_file_that_shrinks_during_the_upload_is_an_io_error_and_the_session_is_deleted() {
    let s = Setup::new();
    let request = s.request(&pattern(600 * KIB), "image/png", false);
    let path = request.path.clone();
    s.server.route(SESSION, move |request| {
        if request.method == "DELETE" {
            return Reply::json(499, "");
        }
        std::fs::write(&path, pattern(300 * KIB)).unwrap();
        resume_at(262143)
    });
    let result = s.drive.upload(request, Progress::new(), CancelToken::new());
    assert!(matches!(result, Err(CloudError::Io(_))), "{result:?}");
    assert_eq!(s.puts().len(), 1);
    let deletes = s
        .server
        .requests(SESSION)
        .into_iter()
        .filter(|r| r.method == "DELETE")
        .count();
    assert_eq!(deletes, 1);
}

/// Wants the link early, and notes how much had been sent when it came.
#[derive(Default)]
struct EarlyLink {
    sent: Mutex<u64>,
    links: Mutex<Vec<(String, u64)>>,
}

impl UploadProgress for EarlyLink {
    fn on_progress(&self, sent: u64, _total: u64) {
        *self.sent.lock().unwrap() = sent;
    }

    fn wants_link(&self) -> bool {
        true
    }

    fn on_link(&self, link: String) {
        let sent = *self.sent.lock().unwrap();
        self.links.lock().unwrap().push((link, sent));
    }
}

#[test]
fn a_link_wanted_early_comes_before_the_first_byte_and_stays_the_same() {
    let s = Setup::new();
    let ids = format!("{FILES}/generateIds");
    s.server.reply(&ids, 200, r#"{"ids":["E-1_x"]}"#);
    s.server.reply(SESSION, 200, r#"{"id":"E-1_x"}"#);
    s.server
        .reply(&PERMISSIONS.replace("F1", "E-1_x"), 200, "{}");
    let early = Arc::new(EarlyLink::default());
    let request = s.request(&pattern(100 * KIB), "image/png", true);
    let result = s
        .drive
        .upload(request, early.clone(), CancelToken::new())
        .unwrap();
    let link = "https://drive.google.com/file/d/E-1_x/view".to_string();
    assert_eq!(result.link, link);
    assert_eq!(*early.links.lock().unwrap(), [(link, 0)]);
    let start: serde_json::Value = serde_json::from_str(&s.server.requests(START)[0].body).unwrap();
    assert_eq!(start["id"], "E-1_x");
}

#[test]
fn without_an_id_set_aside_the_link_comes_at_the_end() {
    for (status, body) in [
        (500, "{}"),
        (200, r#"{"ids":[]}"#),
        (200, r#"{"ids":["../x?y"]}"#),
    ] {
        let s = Setup::new();
        s.server
            .reply(&format!("{FILES}/generateIds"), status, body);
        let early = Arc::new(EarlyLink::default());
        let request = s.request(&pattern(1000), "image/png", true);
        let result = s.drive.upload(request, early.clone(), CancelToken::new());
        assert!(result.is_ok(), "{result:?}");
        assert!(early.links.lock().unwrap().is_empty(), "{body}");
        let start: serde_json::Value =
            serde_json::from_str(&s.server.requests(START)[0].body).unwrap();
        assert!(start.get("id").is_none());
    }
}
