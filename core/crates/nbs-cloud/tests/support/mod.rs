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
}

impl Recorded {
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
}

impl Reply {
    pub fn json(status: u16, body: &str) -> Self {
        Self {
            status,
            body: body.to_string(),
        }
    }
}

type Handler = Box<dyn Fn(&Recorded) -> Reply + Send + Sync>;

/// Answers requests by path; anything unrouted gets a 404. Records every request.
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
                    Ok((stream, _)) => serve(stream, &r, &l),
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
            .insert(path.to_string(), Box::new(handler));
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
        .set_read_timeout(Some(Duration::from_secs(2)))
        .unwrap();
    let mut data = Vec::new();
    let mut chunk = [0u8; 4096];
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
            Ok(0) | Err(_) => break,
            Ok(n) => data.extend_from_slice(&chunk[..n]),
        }
    }
    let text = String::from_utf8_lossy(&data).into_owned();
    let mut first = text.lines().next().unwrap_or("").split(' ');
    let method = first.next().unwrap_or("").to_string();
    let target = first.next().unwrap_or("/").to_string();
    let (path, query) = target.split_once('?').unwrap_or((target.as_str(), ""));
    let request = Recorded {
        method,
        path: path.to_string(),
        query: query.to_string(),
        body: String::from_utf8_lossy(&data[head_end..]).into_owned(),
    };
    log.lock().unwrap().push(request.clone());
    let reply = match routes.lock().unwrap().get(path) {
        Some(handler) => handler(&request),
        None => Reply::json(404, "{}"),
    };
    let message = format!(
        "HTTP/1.1 {} X\r\nContent-Type: application/json\r\nContent-Length: {}\r\nConnection: close\r\n\r\n{}",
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
