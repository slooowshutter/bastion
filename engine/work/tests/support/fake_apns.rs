//! The fake of Apple's push service for the tests of card E708
//! (CONTRACTS-7.md 7.3, decision D45): a plain HTTP/1.1 server on
//! `127.0.0.1:0`, in the form of `support/http.rs`. It reads a request
//! line, the headers up to an empty line, and a body of `content-length`
//! bytes; records the request; and answers what the test set for the
//! device token in the path (`/3/device/<token>`), with `content-length` and
//! `connection: close`. With nothing set: 200 and an empty body, as Apple.
//! curl speaks HTTP/1.1 to an `http` URL, so no HTTP/2 here.
//!
//! Included by `#[path]` from the test file, not through `support/mod.rs`.

use std::collections::HashMap;
use std::collections::VecDeque;
use std::sync::{Arc, Mutex};

use tokio::io::{AsyncBufReadExt, AsyncReadExt, AsyncWriteExt, BufReader};
use tokio::net::{TcpListener, TcpStream};

/// One request that the fake got.
#[derive(Debug, Clone)]
pub struct Request {
    pub method: String,
    pub path: String,
    /// Names in lower case, in their order.
    pub headers: Vec<(String, String)>,
    pub body: Vec<u8>,
}

impl Request {
    pub fn header(&self, name: &str) -> Option<&str> {
        let name = name.to_ascii_lowercase();
        self.headers.iter().find(|(n, _)| *n == name).map(|(_, v)| v.as_str())
    }

    /// The device token of the path, when it is `/3/device/<token>`.
    pub fn token(&self) -> Option<&str> {
        self.path.strip_prefix("/3/device/")
    }

    pub fn text(&self) -> String {
        String::from_utf8_lossy(&self.body).into_owned()
    }
}

/// The answers for each token: each request takes the first one; the last
/// one stays for every later request.
type Answers = Arc<Mutex<HashMap<String, VecDeque<(u16, String)>>>>;

/// The fake. It stops when dropped.
pub struct FakeApns {
    port: u16,
    requests: Arc<Mutex<Vec<Request>>>,
    answers: Answers,
    task: tokio::task::JoinHandle<()>,
}

impl Drop for FakeApns {
    fn drop(&mut self) {
        self.task.abort();
    }
}

impl FakeApns {
    pub async fn start() -> FakeApns {
        let listener = TcpListener::bind("127.0.0.1:0").await.expect("a test port");
        let port = listener.local_addr().expect("its address").port();
        let requests = Arc::new(Mutex::new(Vec::new()));
        let answers: Answers = Arc::new(Mutex::new(HashMap::new()));
        let (seen, given) = (requests.clone(), answers.clone());
        let task = tokio::spawn(async move {
            while let Ok((stream, _)) = listener.accept().await {
                tokio::spawn(serve(stream, seen.clone(), given.clone()));
            }
        });
        FakeApns {
            port,
            requests,
            answers,
            task,
        }
    }

    /// `http://127.0.0.1:<port>`: the address that a test gives in place of
    /// Apple's.
    pub fn origin(&self) -> String {
        format!("http://127.0.0.1:{}", self.port)
    }

    /// The next answer for `token`: `status`, and `body` as it is (Apple
    /// gives `{"reason":"…"}` for an error, nothing for 200).
    pub fn answer(&self, token: &str, status: u16, body: &str) {
        self.answers
            .lock()
            .expect("lock")
            .entry(token.to_string())
            .or_default()
            .push_back((status, body.to_string()));
    }

    pub fn requests(&self) -> Vec<Request> {
        self.requests.lock().expect("lock").clone()
    }
}

/// The answer for a path: the first one set for its token, which stays when
/// it is the last; else 200 with no body.
fn answer_for(answers: &Answers, path: &str) -> (u16, String) {
    let token = path.strip_prefix("/3/device/").unwrap_or_default();
    let mut answers = answers.lock().expect("lock");
    match answers.get_mut(token) {
        Some(queue) if queue.len() > 1 => queue.pop_front().unwrap_or((200, String::new())),
        Some(queue) => queue.front().cloned().unwrap_or((200, String::new())),
        None => (200, String::new()),
    }
}

/// One request on one connection, then the connection closes.
async fn serve(stream: TcpStream, seen: Arc<Mutex<Vec<Request>>>, answers: Answers) {
    let mut reader = BufReader::new(stream);
    let mut line = String::new();
    if reader.read_line(&mut line).await.unwrap_or(0) == 0 {
        return;
    }
    let mut parts = line.split_whitespace();
    let method = parts.next().unwrap_or_default().to_string();
    let path = parts.next().unwrap_or_default().to_string();
    let mut headers = Vec::new();
    loop {
        let mut header = String::new();
        if reader.read_line(&mut header).await.unwrap_or(0) == 0 {
            return;
        }
        let header = header.trim_end_matches(['\r', '\n']);
        if header.is_empty() {
            break;
        }
        if let Some((name, value)) = header.split_once(':') {
            headers.push((name.trim().to_ascii_lowercase(), value.trim().to_string()));
        }
    }
    let find = |name: &str| headers.iter().find(|(n, _)| n == name).map(|(_, v)| v.clone());
    // curl waits for this before a large body; Apple's bodies are small, but
    // a fake that never says it would hang the test.
    if find("expect").is_some_and(|value| value.eq_ignore_ascii_case("100-continue")) {
        let _ = reader.get_mut().write_all(b"HTTP/1.1 100 Continue\r\n\r\n").await;
    }
    let length: usize = find("content-length").and_then(|value| value.parse().ok()).unwrap_or(0);
    let mut body = vec![0u8; length];
    if reader.read_exact(&mut body).await.is_err() {
        return;
    }
    let (status, reply) = answer_for(&answers, &path);
    seen.lock().expect("lock").push(Request {
        method,
        path,
        headers,
        body,
    });
    let head = format!(
        "HTTP/1.1 {status} X\r\ncontent-type: application/json\r\ncontent-length: {}\r\nconnection: close\r\n\r\n",
        reply.len()
    );
    let mut stream = reader.into_inner();
    let _ = stream.write_all(head.as_bytes()).await;
    let _ = stream.write_all(reply.as_bytes()).await;
    let _ = stream.shutdown().await;
}
