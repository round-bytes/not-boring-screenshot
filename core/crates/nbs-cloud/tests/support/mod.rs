//! Test helpers: a small local HTTP server, an in-memory secret store and a stand-in browser.
#![allow(dead_code)]

use std::collections::HashMap;
use std::io::{Read, Write};
use std::net::{TcpListener, TcpStream};
use std::sync::atomic::{AtomicBool, Ordering};
use std::sync::{Arc, Mutex};
use std::thread::JoinHandle;
use std::time::Duration;

use nbs_cloud::SecretStore;
use nbs_cloud::drive::{DriveConfig, Endpoints};

#[derive(Clone, Debug)]
pub struct Recorded {
    pub method: String,
    pub path: String,
    pub query: String,
    pub body: String,
    /// The body exactly as it arrived.
    pub body_bytes: Vec<u8>,
    /// Header names in lower case, in the order they arrived.
    pub headers: Vec<(String, String)>,
}

impl Recorded {
    /// The value of a header, looked up by lower-case name.
    pub fn header(&self, name: &str) -> Option<String> {
        self.headers
            .iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v.clone())
    }

    /// The value of a form or query field, decoded.
    pub fn field(&self, name: &str) -> Option<String> {
        let source = if self.body.is_empty() {
            &self.query
        } else {
            &self.body
        };
        parse_pairs(source)
            .into_iter()
            .find(|(k, _)| k == name)
            .map(|(_, v)| v)
    }
}

#[derive(Clone)]
pub struct Reply {
    pub status: u16,
    pub body: String,
    pub headers: Vec<(String, String)>,
    /// Close the connection without answering.
    pub drop_connection: bool,
}

impl Reply {
    pub fn json(status: u16, body: &str) -> Self {
        Self {
            status,
            body: body.to_string(),
            headers: Vec::new(),
            drop_connection: false,
        }
    }

    pub fn with_header(mut self, name: &str, value: &str) -> Self {
        self.headers.push((name.to_string(), value.to_string()));
        self
    }

    /// Reads the request, then closes the connection without a response.
    pub fn dropped() -> Self {
        Self {
            drop_connection: true,
            ..Self::json(0, "")
        }
    }
}

type Handler = Arc<dyn Fn(&Recorded) -> Reply + Send + Sync>;

/// Answers requests by path; anything unrouted gets a 404. Records every request.
/// Each connection is served on its own thread, so one slow answer blocks nobody else.
pub struct MockServer {
    pub base: String,
    routes: Arc<Mutex<HashMap<String, Handler>>>,
    log: Arc<Mutex<Vec<Recorded>>>,
    stop: Arc<AtomicBool>,
    thread: Option<JoinHandle<()>>,
}

impl MockServer {
    pub fn start() -> Self {
        let listener = TcpListener::bind("127.0.0.1:0").unwrap();
        listener.set_nonblocking(true).unwrap();
        let base = format!("http://{}", listener.local_addr().unwrap());
        let routes: Arc<Mutex<HashMap<String, Handler>>> = Arc::default();
        let log: Arc<Mutex<Vec<Recorded>>> = Arc::default();
        let stop = Arc::new(AtomicBool::new(false));
        let (r, l, s) = (routes.clone(), log.clone(), stop.clone());
        let thread = std::thread::spawn(move || {
            while !s.load(Ordering::SeqCst) {
                match listener.accept() {
                    Ok((stream, _)) => {
                        let (r, l) = (r.clone(), l.clone());
                        std::thread::spawn(move || serve(stream, &r, &l));
                    }
                    Err(_) => std::thread::sleep(Duration::from_millis(5)),
                }
            }
        });
        Self {
            base,
            routes,
            log,
            stop,
            thread: Some(thread),
        }
    }

    pub fn route(&self, path: &str, handler: impl Fn(&Recorded) -> Reply + Send + Sync + 'static) {
        self.routes
            .lock()
            .unwrap()
            .insert(path.to_string(), Arc::new(handler));
    }

    /// Answers the n-th request to `path` with the n-th reply; the last one repeats.
    pub fn route_sequence(&self, path: &str, replies: Vec<Reply>) {
        let next = std::sync::atomic::AtomicUsize::new(0);
        self.route(path, move |_| {
            let i = next.fetch_add(1, Ordering::SeqCst).min(replies.len() - 1);
            replies[i].clone()
        });
    }

    /// Every request received so far, in order.
    pub fn log(&self) -> Vec<Recorded> {
        self.log.lock().unwrap().clone()
    }

    pub fn reply(&self, path: &str, status: u16, body: &str) {
        let reply = Reply::json(status, body);
        self.route(path, move |_| reply.clone());
    }

    pub fn requests(&self, path: &str) -> Vec<Recorded> {
        self.log
            .lock()
            .unwrap()
            .iter()
            .filter(|r| r.path == path)
            .cloned()
            .collect()
    }

    pub fn config(&self) -> DriveConfig {
        DriveConfig {
            client_id: "client-id".into(),
            client_secret: "client-secret-value".into(),
            endpoints: Endpoints {
                auth: format!("{}/auth", self.base),
                token: format!("{}/token", self.base),
                revoke: format!("{}/revoke", self.base),
                api: format!("{}/drive/v3", self.base),
                upload: format!("{}/upload/drive/v3", self.base),
            },
        }
    }
}

impl Drop for MockServer {
    fn drop(&mut self) {
        self.stop.store(true, Ordering::SeqCst);
        if let Some(thread) = self.thread.take() {
            let _ = thread.join();
        }
    }
}

fn serve(
    mut stream: TcpStream,
    routes: &Mutex<HashMap<String, Handler>>,
    log: &Mutex<Vec<Recorded>>,
) {
    stream.set_nonblocking(false).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    let mut data = Vec::new();
    let mut chunk = [0u8; 16 * 1024];
    let (head_end, length) = loop {
        let n = match stream.read(&mut chunk) {
            Ok(0) | Err(_) => return,
            Ok(n) => n,
        };
        data.extend_from_slice(&chunk[..n]);
        if let Some(pos) = data.windows(4).position(|w| w == b"\r\n\r\n") {
            let head = String::from_utf8_lossy(&data[..pos]).to_lowercase();
            let length = head
                .lines()
                .find_map(|line| line.strip_prefix("content-length:"))
                .and_then(|v| v.trim().parse::<usize>().ok())
                .unwrap_or(0);
            break (pos + 4, length);
        }
    };
    while data.len() < head_end + length {
        match stream.read(&mut chunk) {
            Ok(0) | Err(_) => return, // the client gave up half way: nothing to answer
            Ok(n) => data.extend_from_slice(&chunk[..n]),
        }
    }
    let head = String::from_utf8_lossy(&data[..head_end]).into_owned();
    let mut lines = head.lines();
    let mut first = lines.next().unwrap_or("").split(' ');
    let method = first.next().unwrap_or("").to_string();
    let target = first.next().unwrap_or("/").to_string();
    let headers = lines
        .filter_map(|line| line.split_once(':'))
        .map(|(k, v)| (k.trim().to_lowercase(), v.trim().to_string()))
        .collect();
    let (path, query) = target.split_once('?').unwrap_or((target.as_str(), ""));
    let body_bytes = data[head_end..head_end + length].to_vec();
    let request = Recorded {
        method,
        path: path.to_string(),
        query: query.to_string(),
        body: String::from_utf8_lossy(&body_bytes).into_owned(),
        body_bytes,
        headers,
    };
    log.lock().unwrap().push(request.clone());
    let handler = routes.lock().unwrap().get(path).cloned();
    let reply = match handler {
        Some(handler) => handler(&request),
        None => Reply::json(404, "{}"),
    };
    if reply.drop_connection {
        return;
    }
    let extra: String = reply
        .headers
        .iter()
        .map(|(k, v)| format!("{k}: {v}\r\n"))
        .collect();
    let message = format!(
        "HTTP/1.1 {} X\r\nContent-Type: application/json\r\n{extra}Content-Length: {}\r\nConnection: close\r\n\r\n{}",
        reply.status,
        reply.body.len(),
        reply.body
    );
    let _ = stream.write_all(message.as_bytes());
}

/// A secret store that lives in memory.
#[derive(Default)]
pub struct MemoryStore {
    values: Mutex<HashMap<String, String>>,
}

impl MemoryStore {
    pub fn new() -> Arc<Self> {
        Arc::default()
    }
}

impl SecretStore for MemoryStore {
    fn get(&self, key: String) -> Option<String> {
        self.values.lock().unwrap().get(&key).cloned()
    }
    fn set(&self, key: String, value: String) -> Result<(), String> {
        self.values.lock().unwrap().insert(key, value);
        Ok(())
    }
    fn delete(&self, key: String) -> Result<(), String> {
        self.values.lock().unwrap().remove(&key);
        Ok(())
    }
}

pub fn parse_pairs(text: &str) -> Vec<(String, String)> {
    text.split('&')
        .filter(|p| !p.is_empty())
        .map(|pair| {
            let (k, v) = pair.split_once('=').unwrap_or((pair, ""));
            (decode(k), decode(v))
        })
        .collect()
}

fn decode(text: &str) -> String {
    let bytes = text.as_bytes();
    let mut out = Vec::new();
    let mut i = 0;
    while i < bytes.len() {
        if bytes[i] == b'%'
            && i + 2 < bytes.len()
            && let Ok(v) = u8::from_str_radix(&text[i + 1..i + 3], 16)
        {
            out.push(v);
            i += 3;
            continue;
        }
        out.push(if bytes[i] == b'+' { b' ' } else { bytes[i] });
        i += 1;
    }
    String::from_utf8_lossy(&out).into_owned()
}

/// The query fields of a sign-in URL.
pub fn auth_params(url: &str) -> HashMap<String, String> {
    parse_pairs(url.split_once('?').unwrap().1)
        .into_iter()
        .collect()
}

/// Plays the browser: requests `path_and_query` on the loopback address of `redirect_uri`
/// and returns the status code and body of the answer.
pub fn browse(redirect_uri: &str, path_and_query: &str) -> (u16, String) {
    let addr = redirect_uri.trim_start_matches("http://");
    let mut stream = TcpStream::connect(addr).unwrap();
    stream
        .set_read_timeout(Some(Duration::from_secs(5)))
        .unwrap();
    write!(
        stream,
        "GET {path_and_query} HTTP/1.1\r\nHost: {addr}\r\nConnection: close\r\n\r\n"
    )
    .unwrap();
    let mut raw = String::new();
    let _ = stream.read_to_string(&mut raw);
    let status = raw
        .split(' ')
        .nth(1)
        .and_then(|s| s.parse().ok())
        .unwrap_or(0);
    let body = raw
        .split_once("\r\n\r\n")
        .map(|(_, b)| b.to_string())
        .unwrap_or_default();
    (status, body)
}

/// Completes a sign-in as the browser would, with the given query on the redirect.
/// `query` may contain `{state}`, which is replaced by the state from the sign-in URL.
pub fn redirect_with(url: &str, query: &str) -> (u16, String) {
    let params = auth_params(url);
    let query = query.replace("{state}", &params["state"]);
    browse(&params["redirect_uri"], &format!("/?{query}"))
}

/// The value a finished Google sign-in stores: the refresh token and the client ID it was
/// issued to.
pub fn google_sign_in(client_id: &str, refresh: &str) -> String {
    serde_json::json!({ "client_id": client_id, "refresh_token": refresh }).to_string()
}

/// The stored Google sign-in, read back as (client ID, refresh token).
pub fn stored_google_sign_in(store: &MemoryStore) -> Option<(String, String)> {
    let text = SecretStore::get(store, nbs_cloud::drive::KEY_REFRESH_TOKEN.into())?;
    let value: serde_json::Value = serde_json::from_str(&text).ok()?;
    Some((
        value["client_id"].as_str()?.to_string(),
        value["refresh_token"].as_str()?.to_string(),
    ))
}

pub fn token_ok(refresh: Option<&str>, expires_in: u64) -> String {
    match refresh {
        Some(r) => format!(
            r#"{{"access_token":"a1","expires_in":{expires_in},"refresh_token":"{r}","token_type":"Bearer"}}"#
        ),
        None => {
            format!(r#"{{"access_token":"a1","expires_in":{expires_in},"token_type":"Bearer"}}"#)
        }
    }
}
